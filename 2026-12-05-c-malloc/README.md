# mallard: a drop-in `malloc` for Linux, from scratch

`mallard` is a complete replacement for glibc's memory allocator in about 900 lines of C,
with no dependencies. Build it as a shared library, put it in `LD_PRELOAD`, and unmodified
programs (Python, gcc, clang, git, Node, Ruby, Perl, sort, tar, bash) run on it with
byte-identical output. On allocation-heavy work it is often faster than glibc: Python with
every object on the C heap runs 26% faster.

It implements the full interface glibc lets you replace: `malloc`, `free`, `calloc`, `realloc`,
`reallocarray`, `memalign`, `posix_memalign`, `aligned_alloc`, `valloc`, `pvalloc` and
`malloc_usable_size`.

## Why it's interesting

An allocator sits under everything else, so it can't take shortcuts. It must be thread-safe
without becoming a bottleneck, survive `fork()` while another thread holds its lock, handle
alignments up to 2 MiB, give memory back to the kernel without causing page-fault storms, and
cope with `free()` calls on pointers it never handed out (ld.so's bootstrap allocator does that
before the preloaded library has seen a single `malloc`). Bugs don't crash at the point of
error. They show up later as corrupted data somewhere else, so the testing matters as much as
the code.

## Results

**Real programs**: `tests/real_programs.sh` runs each one with and without mallard (best of
3) and requires identical output. Each run also asks mallard for its exit report, which proves
it really was the allocator. The bash case uses 302 processes because of the forks.

```
program                              glibc s mallard s  result
python3 (PYTHONMALLOC=malloc)          3.334     2.462  identical output  (mallard reports from 1 processes)
gcc -O2 (cc1 output)                   0.273     0.264  identical output  (mallard reports from 4 processes)
clang -O2 (LLVM output)                0.042     0.043  identical output  (mallard reports from 2 processes)
git log -p over this repo              0.106      0.11  identical output  (mallard reports from 2 processes)
git cat-file every object              0.055     0.057  identical output  (mallard reports from 3 processes)
sort 1M lines, 2 threads               0.325     0.344  identical output  (mallard reports from 1 processes)
perl hashes + regex                    0.318     0.286  identical output  (mallard reports from 1 processes)
ruby objects + GC                      0.181     0.162  identical output  (mallard reports from 1 processes)
node (V8 + libuv)                       0.17     0.173  identical output  (mallard reports from 1 processes)
bash: 300 forks + pipes                0.429      0.45  identical output  (mallard reports from 302 processes)
tar + gzip this repo                   0.773     0.759  identical output  (mallard reports from 2 processes)
11 passed, 0 failed
```

**Micro-benchmarks**: `tests/run_bench.sh`, best of 3, on a 2-core VM, against glibc 2.39:

```
workload   glibc Mops/s (RSS) mallard Mops/s (RSS)
churn           37.10 (  9.9 MiB)        64.22 (  9.4 MiB)   random malloc/free, realistic size mix
threads         71.79 ( 18.3 MiB)        97.22 ( 14.6 MiB)   the same on 2 threads
xthread          2.08 (  2.5 MiB)         6.53 (  2.8 MiB)   one thread allocates, another frees
strings         23.75 ( 99.7 MiB)        43.70 (140.3 MiB)   200k strings grown by realloc
large            3.79 ( 99.1 MiB)         2.24 ( 10.0 MiB)   64 KiB - 2 MiB blocks
```

Mallard loses two of these, for known reasons:

- **`strings` uses 40% more memory.** Size-class allocators can't merge neighbouring free
  blocks of different classes. Strings that grow through many classes leave partly-empty runs
  behind them, and glibc's boundary-tag coalescing reclaims that space.
- **`large` is slower.** Mallard returns idle memory to the kernel and keeps a tenth of the RSS,
  but it pays for that in page faults. Blocks just over 2 MiB also get their own mappings (only
  partly absorbed by the mapping cache).

**Correctness**: `make test` runs the stress test on 1, 2 and 8 threads.

```
threads=1 ops=400000 cross-thread moves=22625 aligned=17273 calloc=25946 invariant-errors=0 failures=0
threads=2 ops=2000000 cross-thread moves=113697 aligned=86056 calloc=129332 invariant-errors=0 failures=0
threads=8 ops=2000000 cross-thread moves=113342 aligned=86805 calloc=130113 invariant-errors=0 failures=0
```

The stress test (`tests/stress.c`) is linked directly to mallard, so libc and the test both
use it:

- Sizes run from 0 bytes to 7 MiB.
- It mixes `malloc`, `calloc` (checks the memory is zero), `realloc` (checks contents survive),
  and all three aligned APIs with alignments from 16 B to 2 MiB.
- Every live block is filled with a pattern based on its id and re-checked before it is resized
  or freed, so overlaps and stray writes are caught.
- Blocks pass between threads through a shared exchange, so cross-thread frees happen all the
  time.
- In single-thread mode, `mallard_check()` audits every allocator invariant every 20k
  operations:
  - each run's marks
  - free-list membership and double frees
  - `used + free == carved`
  - free-run coalescing and bucket placement
  - partial-list membership
  - per-segment span accounting

**Mutation check**: `tests/mutants.sh` plants 5 realistic bugs, one at a time, and the stress
test catches all 5:

```
size class one too small     caught: FAIL: usable size too small (block 0x7f48be5a0d90 size 116 ...
live count not decremented   caught: mallard_check: run 1: used 3 + free 2 != carved 4
coalesces into a live run    caught: mallard: free(): invalid pointer
memalign picks odd class     caught: FAIL: misaligned (block 0x7f0c58506c00 size 143 ...
realloc copies half          caught: FAIL: realloc lost contents (block 0x7f0bd2aa0330 size 47 ...
5/5 mutants caught
```

## Build and run

```sh
make                       # libmallard.so, stress, bench
make test                  # stress tests + real-program comparison
make benchmark             # micro-benchmarks vs glibc
./tests/mutants.sh         # mutation check

LD_PRELOAD=$PWD/libmallard.so MALLARD_STATS=1 python3 -c 'print(sum(range(10**6)))'
```

`MALLARD_STATS=1` prints a report when the program exits:

```
mallard: segments live 2 (peak 3, mapped 3, unmapped 0)
mallard: small blocks in use 2212.1 KiB of 2504.2 KiB carved; large runs 256.0 KiB
mallard: huge allocs 2 (cache hits 0, live 0.0 KiB, peak 19064.0 KiB, page-moving reallocs 2)
mallard: cache refills 113, flushes 45, large allocs 21, purges 0 (0.0 MiB)
```

Programs that close stderr before exiting print nothing (`ls` is one). Requires Linux x86-64 and
glibc. Tested with gcc 13 and clang 18.

## How it works

**Segments.** Memory comes from the kernel in 4 MiB segments aligned to 4 MiB. The segment
that owns any pointer is therefore `p & ~(4 MiB - 1)`, with no search and no per-block header.
Each segment is 64 spans of 64 KiB. Span 0 holds the header: one 48-byte record per span
(state, run head, size class, counts). Only its first page is ever touched.

**Is this pointer mine?** One byte per 4 MiB region covers the whole 47-bit address space. That
is 32 MiB of address space reserved with `MAP_NORESERVE`, and only the pages that get used
become real memory. `free()` checks it first, so pointers from ld.so's bootstrap allocator are
ignored safely instead of crashing.

**Small blocks (≤ 128 KiB)** use 48 size classes: steps of 16 B up to 128 B, then four per
power of two. Internal waste is at most 25%. A class carves a run of 1 to 8 spans into equal
blocks. It uses a lazy bump pointer first, so it never touches memory it hasn't handed out,
then an intrusive free list of returned blocks. Runs that still have free blocks sit on their
class's partial list. Power-of-two classes are naturally aligned to their size, which is how
`memalign` up to 64 KiB costs nothing extra.

**Thread caches.** Every thread has a free list per class (initial-exec TLS, so no
`__tls_get_addr` call). The common `malloc` and `free` are a pop or push with no lock and no
atomics. When a cache runs dry it takes half its capacity in one locked refill. When it
overflows, it keeps the most recently freed half (still hot in the CPU cache) and returns the
rest. A block freed by a thread that didn't allocate it simply joins that thread's cache. This
is why the producer/consumer benchmark is 3× faster: glibc sends every remote free back to the
arena that owns it. A pthread-key destructor flushes a cache when its thread exits.

**Large blocks (≤ 2 MiB)** are runs of whole spans. They are taken first-fit from 63 free-run
buckets indexed by length. Only the first and last span of a free run carry its length, so on
`free` the run merges with both neighbours in O(1), like boundary tags but one level up. A
segment that becomes completely empty is kept as a spare, up to 8 of them.

**Huge blocks (> 2 MiB)** get their own 4 MiB-aligned `mmap`, with the header in the first page.
`realloc` first grows the mapping in place with `mremap`. If that fails, it reserves an aligned
destination and lets the kernel move the pages there (`MREMAP_FIXED`), so a buffer doubling up
to 512 MiB never copies a byte. Up to 64 MiB of freed mappings are cached and reused best-fit,
with the tail trimmed.

**Giving memory back.** Every 16 MiB of frees (at most once per 0.5 s) an epoch ends:

- Free runs that were already free at the previous epoch and haven't been reused are handed
  back with `madvise(MADV_DONTNEED)`.
- Idle cached mappings and extra spare segments are unmapped.

Memory freed during the current epoch is never touched. A program that frees and reallocates
in a loop pays no page faults, while a program that shrinks for good gets its memory back within
about a second.

**Fork.** `pthread_atfork` takes the global lock before `fork()` and re-initialises it in the
child. A thread that was half-way through a refill can't leave the child's heap locked forever.

## Limitations

- One global lock sits behind the thread caches. That's fine on a few cores, but many-core
  machines would want per-class or per-CPU locking (as in mimalloc and tcmalloc).
- Alignments above 2 MiB return `ENOMEM`/`EINVAL`.
- Freeing an interior or garbage pointer is undefined behaviour, as in glibc. Only a pointer
  into a non-block span is detected (`free(): invalid pointer`).
- `mallinfo` and `malloc_trim` still point to glibc's (now idle) arena.
