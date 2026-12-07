# bramble: Brotli from scratch in TypeScript

`bramble` is a complete implementation of **Brotli** ([RFC 7932](https://www.rfc-editor.org/rfc/rfc7932)),
the compression format behind `Content-Encoding: br` and WOFF2 fonts. It has a **decoder** and an
**encoder**, both written from the RFC with zero runtime dependencies. The encoder has hash-chain and
lazy LZ77, static-dictionary matching through all 121 word transforms, Viterbi block splitting,
literal context modelling with histogram clustering, and a Zopfli-style optimal parser.

About 2,600 lines of TypeScript, plus a ~500-line verification suite.

```
$ bramble c -q 11 GPL-3
35149 -> 9664 bytes (27.49%, 2.200 bits/byte) q11 in 2600 ms; 3254 commands, 1065 dictionary words, 1 meta-blocks

$ bramble info GPL-3.br
window          2^16 - 16 bytes
output          35149 bytes from 9664 (2.200 bits/byte)
meta-blocks     1 (0 uncompressed) + 0 metadata
commands        3254
literals        2710 (7.7% of output)
dictionary      1065 word references, 66 distinct transforms
block switches  2
context modes   UTF8
NPOSTFIX        0   NDIRECT 0
```

That file is 2.4 KB smaller than `gzip -9` makes it. Google's own encoder at its maximum setting
produces 9,696 bytes, so bramble's output is 32 bytes smaller.

## Why it's interesting

Brotli is DEFLATE's successor, and nearly every part of it is more elaborate:

- **A 122 KB built-in dictionary** of words and phrases taken from web text. A backward reference
  that reaches past the start of the data selects a dictionary word. One of **121 transforms** is
  applied to it first, e.g. `" " + word + "."`, `UppercaseFirst(word) + "\""`, or "drop the first 3
  bytes". In the GPL-3 example above, 1,065 of 3,254 commands are dictionary words.
- **Context modelling.** Each literal is coded with one of up to 256 Huffman codes. The code is
  chosen from a 6-bit context of the two previous bytes. There are four context functions; the
  UTF-8 one sorts bytes into classes like "lowercase letter", "space" and "UTF-8 continuation
  byte". A *context map* links contexts to codes. The map is itself compressed with move-to-front
  and zero-run coding.
- **Block splitting.** Literals, commands and distances each switch between up to 256 "block
  types" during the stream, so the codes can change as the data changes, e.g. between the code and
  data sections of an ELF file.
- **Distance tricks.** A ring of the last 4 distances with 16 "nearby" codes, plus
  NPOSTFIX/NDIRECT parameters that reshape the distance alphabet for structured data.

All of these have to agree **bit for bit** with Google's reference implementation, so the whole
suite uses Node's built-in `zlib`, which links that C library (libbrotli), as the oracle:

| check | result |
|---|---|
| **decoder**: libbrotli streams over 18 corpus files × qualities 0-11, windows 2^10-2^24, generic/text/font modes, plus 3,000 fuzz inputs | **3,450 / 3,450 byte-exact** (147 MB) |
| **chaos**: random LZ77 "programs" written with *random legal stream structure* (random block splits in all 3 categories, up to 256 types and trees, random context modes and maps, NPOSTFIX 0-3, NDIRECT, simple and complex prefix codes, IMTF/RLE, every ring-buffer code, dictionary words with **all 121 transforms**, uncompressed and metadata blocks) | **20,000 / 20,000** decode to the intended bytes in **both** libbrotli and bramble (220 MB) |
| **encoder**: bramble streams at qualities 0-11 over the corpus and 2,000 fuzz inputs | **2,144 / 2,144** round-trip through libbrotli and through bramble |
| **corruption**: bit flips, byte overwrites, truncation and trailing junk applied to 30,000 streams | **30,000 / 30,000** accepted or rejected **exactly like libbrotli**, with identical output when accepted; 0 crashes |

The chaos fuzzer tests both sides at once. Its streams use format features that Google's encoder
never emits, such as 200 literal block types, NDIRECT = 120 with NPOSTFIX = 3, and
"all-transform" dictionary words. libbrotli has to decode each one to the bytes the program
describes. That checks the encoder's bit-writer against the reference decoder. bramble's decoder
has to produce the same bytes, which tests it on paths that real-world streams do not reach.

Testing against the C reference caught one bug and settled one subtle point:

1. **Bug:** part of the RFC's UTF-8 context table (`Lut1` for bytes 0xC0-0xDF) was wrong in my
   first draft. The first 347,366 bytes of a 1.5 MB file decoded correctly. Then the `4` in
   `4×4` (× is U+00D7, bytes C3 97) chose the wrong Huffman tree. Comparing all 2,048 table
   entries against libbrotli's showed 32 mismatches.
2. **Subtle point:** the reference decoder "double-rolls" the distance ring when distance code 0
   resolves to a dictionary word, then compensates for it. bramble follows the simpler reading in
   the RFC. I checked that the two have the same effect, and the chaos and corruption fuzzers both
   exercise that path.

## Compression vs. gzip and libbrotli

Corpus: public system files (license texts, Python stdlib, TypeScript's DOM typings, ELF binaries,
a PNG) and synthetic data. Sizes in bytes, ours in **bold**, % relative to libbrotli at the same
quality number:

| file | size | gzip -9 | q1 libbrotli / ours | q5 libbrotli / ours | q9 libbrotli / ours | q11 libbrotli / ours |
|---|---|---|---|---|---|---|
| GPL-3 (text) | 35149 | 12091 | 13661 / **12896** (-5.6%) | 11601 / **11677** (+0.7%) | 11517 / **10184** (-11.6%) | 9696 / **9664** (-0.3%) |
| Apache-2.0 (text) | 11358 | 3928 | 4543 / **4096** (-9.8%) | 3681 / **3868** (+5.1%) | 3674 / **3227** (-12.2%) | 3056 / **3071** (+0.5%) |
| argparse.py | 101750 | 21427 | 25618 / **24134** (-5.8%) | 21040 / **20927** (-0.5%) | 20306 / **19720** (-2.9%) | 18509 / **18730** (+1.2%) |
| typing.py | 117428 | 30451 | 35334 / **33044** (-6.5%) | 29342 / **29075** (-0.9%) | 28344 / **27374** (-3.4%) | 25867 / **26172** (+1.2%) |
| mime.xml | 134622 | 15239 | 18184 / **16431** (-9.6%) | 14581 / **14486** (-0.7%) | 14309 / **13967** (-2.4%) | 13017 / **13309** (+2.2%) |
| lib.es5.d.ts | 218439 | 18120 | 20838 / **20215** (-3.0%) | 16322 / **16353** (+0.2%) | 15788 / **15067** (-4.6%) | 14070 / **14191** (+0.9%) |
| lib.dom.d.ts | 1874901 | 264464 | 296314 / **265919** (-10.3%) | 223932 / **220400** (-1.6%) | 213162 / **211551** (-0.8%) | 193201 / **199133** (+3.1%) |
| ls (ELF) | 142312 | 64069 | 72514 / **63577** (-12.3%) | 60062 / **57444** (-4.4%) | 59819 / **56844** (-5.0%) | 54777 / **55618** (+1.5%) |
| tar (ELF) | 440264 | 213978 | 238852 / **211037** (-11.6%) | 198949 / **190752** (-4.1%) | 197469 / **190187** (-3.7%) | 181574 / **184854** (+1.8%) |
| icon.png | 44848 | 41967 | 43305 / **42136** (-2.7%) | 42427 / **41978** (-1.1%) | 41906 / **41956** (+0.1%) | 41925 / **41912** (-0.0%) |
| random 300K | 300000 | 300113 | 300005 / **300014** (+0.0%) | 300005 / **300005** (0.0%) | 300005 / **300005** (0.0%) | 300005 / **300005** (0.0%) |
| period-6 200K | 200000 | 331 | 52 / **18** (-65.4%) | 18 / **18** (0.0%) | 18 / **18** (0.0%) | 18 / **18** (0.0%) |
| word salad 200K | 200000 | 48364 | 55579 / **59320** (+6.7%) | 53348 / **50773** (-4.8%) | 47951 / **48306** (+0.7%) | 43879 / **45249** (+3.1%) |
| multilingual UTF-8 | 291000 | 1116 | 169 / **104** (-38.5%) | 100 / **131** (+31.0%) | 105 / **110** (+4.8%) | 96 / **110** (+14.6%) |
| **total** | 4112071 | 1035658 | 1124968 / **1052941** (-6.4%) | 975408 / **957887** (-1.8%) | 954373 / **938516** (-1.7%) | 899690 / **912036** (+1.4%) |

- At maximum quality, bramble's output is **11.9% smaller than gzip -9** on this corpus and
  **1.4% larger than libbrotli q11**. It beats libbrotli q11 on GPL-3 and the PNG.
- At q1, q5 and q9 its output is smaller than libbrotli's at the same setting. **That is not an
  equal comparison:** libbrotli's low qualities are tuned for speed (hundreds of MB/s in C), while
  bramble's q-levels only choose search effort. Speeds here are 6.6 MB/s (q1), 3.4 MB/s (q5),
  1.1 MB/s (q9) and 0.2 MB/s (q11), and q9 includes a one-time ~2 s dictionary index build.
- **Decoding** runs at **106 MB/s**, against 473 MB/s for native libbrotli through Node, so pure
  TypeScript is about 4.5× slower than C.

Reproduce with `npm run bench`.

## Build & run

Needs Node 18+ (tested on Node 22).

```sh
npm install        # dev-only: typescript + @types/node
npm run build      # tsc -> dist/
npm test           # full verification suite against libbrotli (~3 min); add -- --quick for ~30 s
npm run bench      # the table above

node dist/src/cli.js c -q 11 file.txt          # -> file.txt.br   (-q 0..11, -w 10..24 window bits)
node dist/src/cli.js d file.txt.br out.txt
node dist/src/cli.js info file.txt.br           # what's inside a .br stream
```

Library use:

```ts
import { compress } from "./dist/src/encoder.js";
import { decompress } from "./dist/src/decoder.js";
const br = compress(bytes, { quality: 11 });   // valid for any browser / curl --compressed
const back = decompress(br);
```

## How it works

```
encode: bytes ─► LZ77 parse ─► meta-blocks ─► block split + context model ─► prefix codes ─► bits
                 (hash chains,               (Viterbi over K histograms;     (package-merge,
                  ring distances,             64 contexts × types → ≤256      length ≤ 15,
                  dictionary,                 clustered trees)                RLE code-length
                  optimal parse)                                              coding)
decode: bits ─► header ─► block types/counts ─► context maps ─► prefix codes ─► commands ─► bytes
```

**Decoder** (`src/decoder.ts`). This is a direct reading of the RFC. A 32-bit LSB-first bit
buffer feeds prefix-code lookups through a 10-bit root table; longer codes fall back to a canonical
bit-by-bit walk. All three block categories track their two-entry type ring and remaining counts.
Literal context is `LUT[mode][p1] | LUT[mode][p2]`. Distances are resolved through the 16 ring
codes or the NPOSTFIX/NDIRECT formula. When a distance exceeds `min(window, bytes so far)` it
selects a dictionary word and transform instead. In 30,000 corruption trials it accepted and rejected exactly what
libbrotli did. It checks for non-zero padding, "exuberant" length nibbles, oversubscribed or incomplete codes, out-of-range
symbols, copies past the meta-block end, bad transforms, truncation.

**Writer** (`src/writer.ts`). This takes a command list and a *plan*: block splits, context modes,
context maps, NPOSTFIX/NDIRECT. From those it emits a meta-block. The writer:

- Resolves each distance against the ring exactly as the decoder will.
- Picks the implicit-distance command cells when it can.
- Chooses simple prefix codes (1-4 symbols) or complex ones. Complex code lengths are coded with
  the "repeat" codes 16/17, whose repeat counts are bijective base-4/base-8 numbers.
- Tries 18 IMTF × RLEMAX variants for each context map and keeps the shortest.

Everything the format can express can be written, which is what lets the chaos fuzzer reach every
path.

**Encoder** (`src/encoder.ts`, `lz77.ts`, `zopfli.ts`, `blocksplit.ts`):

- *Parsing.* Hash chains over 4-byte hashes. Each match is scored as bits saved against literals,
  using an approximate cost for its distance; the four ring distances are checked first because
  they are nearly free. Lazy matching looks 1-2 bytes ahead. The dictionary index holds all 121
  transforms of all 13,504 words (1.39 M distinct outputs). Words are bucketed by their first 5 or
  8 bytes, so `" the …"` phrases do not end up in a single bucket.
- *Optimal parsing (q10-11).* This is a shortest-path DP over byte positions. Edge costs come from
  the previous parse's entropy statistics. Literal costs are per position under the chosen context
  model, and command, copy-length and distance costs come from the symbol histograms. Every DP node
  stores the distance ring of its best path, so ring codes are priced for the path that actually
  reaches that node. q11 runs two re-pricing rounds.
- *Block splitting.* Initial histograms come from evenly spaced samples. The splitter then
  alternates a Viterbi pass (cost of each symbol under each histogram, plus a fixed penalty per
  switch) with re-estimating the histograms. Afterwards, types are merged whenever that saves bits.
- *Context modelling.* For each literal block type, 64 context histograms are clustered by greedy
  agglomerative merging, using a cached matrix of pairwise merge costs. The per-type clusters are
  then clustered again globally into at most 256 trees. The context mode (UTF8, Signed, LSB6 or
  MSB6) with the lowest estimated cost is used.
- *Huffman.* Optimal length-limited codes come from package-merge (max 15 bits for symbols, 5 for
  the code-length code). A meta-block that would grow is stored uncompressed.

**Not implemented:** large-window Brotli (the non-RFC extension) and shared/compound dictionaries.

## Files

```
src/decoder.ts     RFC 7932 decoder
src/writer.ts      bit-exact stream writer (all format features)
src/encoder.ts     quality levels, meta-blocks, literal context model
src/lz77.ts        hash-chain + lazy parser, dictionary index
src/zopfli.ts      cost-model optimal parser
src/blocksplit.ts  Viterbi block splitter, histogram clustering
src/huffman.ts     decode tables, package-merge
src/tables.ts      RFC constant tables; transforms.ts: the 121 transforms
data/dictionary.bin  the RFC 7932 static dictionary (122,784 bytes, from google/brotli, MIT)
test/run-all.ts    differential suite; chaos.ts: structural fuzzer; bench.ts
```
