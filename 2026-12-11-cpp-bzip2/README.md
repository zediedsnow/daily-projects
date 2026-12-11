# birch: bzip2 from scratch in C++17

birch is a complete bzip2 compressor and decompressor in about 1,400 lines of C++17. It has no dependencies. Its output is **byte-for-byte identical to bzip2 1.0.8** at every block size, which is a much stricter goal than "produces valid .bz2 files". To get there, every place the format leaves a choice to the encoder has to make the same choice bzip2 makes.

It is also faster than bzip2 in two places. It decompresses about 1.4x faster on one core, and it can decompress a single ordinary `.bz2` file on several threads, even though bzip2 blocks are not byte-aligned and have no index.

```
$ birch -kv python3.bin
  python3.bin: 6536120 -> 2497841 bytes, 3.057 bits/byte, 0.31 s, 20.9 MB/s
$ bzip2 -kc python3.bin | cmp - python3.bin.bz2 && echo "identical to bzip2 -9"
identical to bzip2 -9
$ birch -tv python3.bin.bz2
  python3.bin.bz2: ok
```

## Why it's interesting

- **Byte-identical, verified.** On 954 (file, level) pairs, `birch -N` writes exactly the bytes that `bzip2 -N` writes. The test files cover every run length around the RLE limits, periodic data, blocks cut at the exact boundary, binaries, headers and random data. The same holds for 3,000 random structured inputs (115 MB) from a differential fuzzer.
- **The hard part is the parts nobody specifies.** To match bzip2 you must copy:
  - its block cut rule: a full block is closed *without* flushing the pending run, which moves to the next block;
  - its seeding of the Huffman table partitions, including a quirk that steps the boundary back on odd partitions;
  - exactly four refinement passes;
  - its Huffman builder, which breaks ties by depth on a heap and, if a code exceeds 17 bits, halves every weight and starts again.
- **A sorting quirk decides some output bytes.** When a block is periodic (`abab…`), several rotations are identical. The BWT output doesn't depend on their order, but the stored `origPtr` does. bzip2 sends those blocks through its `fallbackSort`, either directly (under 10,000 bytes) or after comparing identical rotations exhausts its main sort's budget. Inside that sort, the tie order comes from a 3-way quicksort with pseudo-random pivots (`r = (r*7621+1) % 32768`) and a shell sort. birch detects periodic blocks with a prefix function and runs a faithful port of that routine for them. For `xxxy` repeated 50 times, the result is that rotation 0 lands in slot 24 (counting from 0) of its 50 identical rotations.
- **A BWT on half the input.** bzip2 sorts *cyclic* rotations, but suffix-array algorithms sort suffixes. The usual fix is to build the suffix array of the doubled block. birch instead rotates a non-periodic block to its least rotation, which is then a Lyndon word. For a Lyndon word, suffix order and rotation order are the same, so one linear-time SA-IS pass over n+1 symbols is enough. That made compression 1.6x faster.
- **Parallel decompression of ordinary .bz2 files.** The block decoder takes a bit offset and returns the block's output, its CRCs and where the block ends, without touching shared state. birch scans the whole file for the 48-bit block magic at every bit offset. Worker threads then decode the candidate blocks speculatively, and the main thread walks the real chain of blocks in order. A false candidate (the magic appearing by chance inside compressed data) is never used. A real block gives exactly the result the sequential decoder would, so output and error messages don't depend on the thread count. The corruption fuzzer checks this on every damaged file.
- **Decodes damaged files the way libbz2 does.** The Huffman decoder is bzip2's own limit/base/perm algorithm. In front of it sits a 10-bit lookup table that is built *by running that algorithm* on every 10-bit prefix, so even malformed (over-subscribed) tables decode exactly as libbz2 decodes them. On 5,000 damaged files (bit flips, truncation, inserted/deleted bytes, header damage), a sanitizer build (ASan + UBSan) had zero reports. It agreed with bzip2 on accept/reject in 5,000 of 5,000 cases, and every file it accepted produced bzip2's exact output.
- **`--ultra`: still plain bzip2, a little smaller.** This mode tries every table count from 2 to 6. It uses two different seeds: bzip2's own, and quantiles of each 50-symbol group's mean log MTF rank. It refines with optimal length-limited codes (package-merge), and keeps refining until the *real* encoded size, table and selector overhead included, stops shrinking. Stock `bzip2 -d` reads the result. The gain is small, 0.1-0.2%, and that is a finding in itself: bzip2's 4-pass heuristic is already close to the best that format can do at its entropy-coding stage.

## Benchmark

A 71 MB tar of `/usr/share/doc` and `/usr/include`, 2 cores, best of 3 runs (`tests/bench.sh`):

```
compress:
  bzip2 -9                         4.37 s     16.4 MB/s  12446854 bytes
  birch -9 -p1                     4.89 s     14.6 MB/s  12446854 bytes, identical
  birch -9 -p2                     2.70 s     26.4 MB/s  12446854 bytes, identical
  birch --ultra -p2                5.85 s     12.2 MB/s  12433709 bytes (.10% smaller)
decompress (bzip2's file):
  bzip2 -d                         1.77 s     40.5 MB/s
  birch -d -p1                     1.26 s     56.9 MB/s  correct
  birch -d -p2                     0.97 s     73.5 MB/s  correct
```

## Build and run

Needs a C++17 compiler (tested with g++ 13). The tests also need Python 3 and the `bzip2` command.

```sh
make
./birch file              # -> file.bz2 (removes file unless -k)
./birch -d file.bz2       # -> file
./birch -c -5 < in > out.bz2
./birch -t *.bz2          # integrity check
./birch -u -k big.tar     # --ultra
./birch -dc -p8 big.tar.bz2 | tar x

make test                 # compat.py + fuzz.py + corrupt.py (sanitizer build)
tests/bench.sh [file]
```

The options follow bzip2: `-z -d -t -c -k -f -v -1..-9`, plus `-u/--ultra` and `-p N/--threads N` (default: all cores). Concatenated streams decode as one file, and trailing garbage gets the same warning bzip2 prints.

## Test results

```
$ python3 tests/compat.py
  ...
  periodic-xxxy-50                   200 bytes  levels 1-9  ok
  straddle-L1                    100,681 bytes  levels 1-9  ok
  zeros-L2                     2,039,809 bytes  levels 1-9  ok
  file:/usr/bin/python3        4,000,000 bytes  levels 1-9  ok
954/954 (file, level) pairs byte-identical to bzip2; 108 files restored both ways

$ python3 tests/fuzz.py 3000
fuzz: 3000/3000 random inputs (114.7 MB) byte-identical to bzip2 and restored both ways

$ python3 tests/corrupt.py 5000
corrupt: 5000 damaged files, 0 crashes/sanitizer reports, 0 mismatches; accept/reject agrees with bzip2 on 5000/5000; 6 accepted (all identical to bzip2's output)
```

## How it works

| File | What it does |
|------|--------------|
| `src/bitio.hpp` | MSB-first bit writer/reader (with append, used to stitch blocks encoded in parallel) and bzip2's non-reflected CRC-32 |
| `src/bwt.hpp` | SA-IS suffix array, least rotation (Lyndon) trick, prefix-function period test, and the port of bzip2's `fallbackSort` for periodic blocks |
| `src/huffman.hpp` | bzip2's exact Huffman heuristic, optimal package-merge lengths, canonical codes, and the limit/base/perm decoder with its generated lookup table |
| `src/encoder.hpp` | RLE1 front end (bzip2's `ADD_CHAR_TO_BLOCK` state machine), MTF + RUNA/RUNB, table selection (exact or ultra), block writer, parallel stream compressor |
| `src/decoder.hpp` | Position-independent block decoder, inverse BWT with bzip2's packed `tt` array, bit-level magic scanner, speculative parallel stream walker |
| `src/main.cpp` | bzip2-style command line |

A block's journey through the compressor:

1. **RLE1.** Runs of 4 to 255 equal bytes become 4 bytes plus a count byte. This happens as bytes stream in, and a block is cut when it reaches 100000·N − 19 bytes.
2. **BWT.** The block is sorted by rotation, and the output is the last column plus `origPtr`, the rank of the unrotated block.
3. **MTF.** Move-to-front turns the BWT's local repetition into small numbers. Runs of zeros are written in bijective base 2 using the symbols RUNA and RUNB.
4. **Entropy coding.** Symbols are coded in groups of 50. Each group picks the best of 2 to 6 Huffman tables, and the selectors themselves are MTF- and unary-coded. Code lengths are delta-coded.
5. The decoder runs the same steps backwards. The inverse BWT stores each byte and its successor link in one 32-bit word, and the block CRC is checked against the original bytes.

What it doesn't do: "randomised" blocks, which only bzip2 0.9.0 and older wrote, are rejected with a clear message.
