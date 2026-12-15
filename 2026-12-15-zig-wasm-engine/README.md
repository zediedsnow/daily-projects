# tide: a WebAssembly 2.0 engine in Zig

tide is a WebAssembly engine written from scratch in Zig 0.14 with zero dependencies. It has a strict binary decoder, the spec's validation algorithm (which also compiles each function into flat IR with resolved branch targets), Wasm 2.0 instantiation semantics, a threaded-dispatch interpreter with fused super-instructions, and a small WASI layer that runs real C programs.

It covers all of **WebAssembly 2.0 except SIMD**: the MVP plus multi-value, reference types (`funcref`/`externref`, multiple tables, `table.*`), bulk memory (`memory.copy/fill/init`, `data.drop`, `elem.drop`), non-trapping float-to-int, sign-extension ops, and mutable-global import/export.

How it was checked:

- **The official WebAssembly 2.0 core test suite passes completely: 27,416 / 27,416 assertions across all 90 scripts.** That is every `assert_return`, `assert_trap`, `assert_exhaustion`, `assert_invalid`, `assert_unlinkable` and binary `assert_malformed`. The suite comes from the spec repository, tag `wg-2.0`. It runs in 0.13 s, and it also passes in a Debug build where Zig traps on every overflow and out-of-bounds access.
- **The 581 skipped assertions are the text-format `assert_malformed (module quote ...)` cases.** They test a `.wat` parser, which tide doesn't have and doesn't need, so they don't apply to an engine.
- **Differential fuzzing against wasmtime turned up no disagreements: 0 mismatches** in
  - 10,000 random `wasm-smith` modules executed: 13,749 export calls (7,999 of them trapping) and 241 instantiation traps, with every result, trap kind, global, table and memory hash compared,
  - 24,000 modules containing deliberately invalid function bodies (accept/reject compared with wasmtime's validator),
  - 30,000 valid modules with 1–4 bytes randomly overwritten (decoder accept/reject).

  The fuzzers ran against a ReleaseSafe build, so any out-of-bounds access or overflow inside tide would have shown up as a crash. There were none.
- **Five C programs (compiled by clang to wasm32 with no libc) print byte-identical output under tide, Node's WASI and wasmi.** On them tide runs at **30–45% of the speed of [wasmi](https://github.com/wasmi-labs/wasmi)**, a mature optimizing register-based interpreter in Rust (numbers below).

```
$ ./zig-out/bin/tide spec /tmp/tide-spec/out/*/*.jsonl
address.jsonl: 259 passed, 0 failed, 1 skipped
align.jsonl: 116 passed, 0 failed, 46 skipped
binary-leb128.jsonl: 91 passed, 0 failed, 0 skipped
binary.jsonl: 136 passed, 0 failed, 0 skipped
...
utf8-invalid-encoding.jsonl: 0 passed, 0 failed, 176 skipped
TOTAL: 27416 passed, 0 failed, 581 skipped
```

## Why it's interesting

WebAssembly is precisely specified, and the official test suite is designed to make engines fail. Getting it fully green means getting a long list of details exactly right:

- **The decoder** has to separate *malformed* from *invalid*. It rejects over-long LEB128 encodings, LEBs with stray high bits, a limits flag written as a two-byte LEB, sections out of order, a data-count section that disagrees with the data section, `memory.init` without a data-count section, non-UTF-8 names, and alignment exponents of 32 or more. Malformedness anywhere in the module has to win over a validation error in an earlier function body.
- **The validator** has to model *stack polymorphism* after `unreachable`, `br`, `br_table` and `return`. `br_if` re-pushes its label's types, while `br_table` re-pushes whatever it popped, so `(block (result f64) (block (result f32) unreachable (br_table 0 1 1 (i32.const 1))))` is valid but the analogous `br_if` code is not. Untyped `select` rejects references, `ref.func` needs a prior declaration, and constant expressions may only read imported immutable globals.
- **The numerics** have to be bit-exact. That covers NaN propagation (signalling NaNs are quieted, but `abs`/`neg`/`copysign` must keep the payload), `min`/`max` with signed zeros, ties-to-even `nearest`, exact range checks in trapping `trunc`, and saturating conversions.
- **Instantiation** follows Wasm 2.0's segment-by-segment semantics. If an element or data segment traps, the writes already made to *imported* tables and memories stay visible (`linking.wast` checks this).

## Build & run

Needs **Zig 0.14**. `pip install ziglang==0.14.1` works too; in that case use `python3 -m ziglang` in place of `zig`.

```sh
zig build -Doptimize=ReleaseFast          # takes ~3 min: LLVM chews on one very large dispatch function
./zig-out/bin/tide run demos/nbody.wasm 1000000      # WASI command (_start)
./zig-out/bin/tide invoke examples/fib.wasm fib 30   # call an export, print results
./zig-out/bin/tide validate demos/sha256.wasm        # decode + validate only
```

```
$ ./zig-out/bin/tide invoke examples/fib.wasm fib 30
832040
(54.008 ms)
$ ./zig-out/bin/tide invoke examples/fib.wasm gcd 1071 462     # multi-value result
21
3
$ ./zig-out/bin/tide run demos/fannkuch.wasm 10
73196
Pfannkuchen(10) = 38
$ ./zig-out/bin/tide run demos/nbody.wasm 1000
-0.169075164
-0.169087605
```

Plain `zig build` (Debug) compiles in a few seconds and keeps every safety check on.

### Spec suite

```sh
pip install wasmtime                 # used only to turn .wat text into binary
tools/run-spec.sh                    # clones spec@wg-2.0, lowers every .wast, runs it
```

`tools/wast.py` parses the `.wast` scripts itself. For each module it writes a `.wasm` file, and for each command it writes one JSON line. Float literals in assertions are converted to exact bit patterns by compiling them inside a throwaway module, so tide is never compared against Python's float rounding. One file, `names.wast`, uses export names with Unicode bidi controls that wasmtime's text parser refuses. For that file `run-spec.sh` falls back to wabt.js through `tools/w2b.js`, which needs `(cd tools && npm i wabt)`.

### Fuzzing

```sh
cargo install wasm-tools
python3 tools/fuzz.py exec 10000      # run random modules, diff against wasmtime
python3 tools/fuzz.py validate 10000  # invalid function bodies, diff accept/reject
python3 tools/fuzz.py mutate 10000    # byte-flipped modules, diff accept/reject
```

```
$ python3 tools/fuzz.py exec 10000 21
...
FINAL {'modules': 10000, 'calls': 13749, 'traps': 7999, 'invalid': 0, 'exhausted': 0, 'inst_trap': 241, 'mismatch': 0}
$ python3 tools/fuzz.py mutate 10000 22
...
FINAL {'modules': 10000, 'calls': 0, 'traps': 0, 'invalid': 9460, 'exhausted': 0, 'inst_trap': 0, 'mismatch': 0}
```

In exec mode the modules come from `wasm-smith` with `--canonicalize-nans` and `--ensure-termination`. Half of them also use `--disallow-traps`, so long computations run to completion instead of stopping at the first trap. LEB encodings are randomly padded (`--min-uleb-size`) to exercise the decoder. Stack-overflow depth differs between engines by design, so a module's comparison stops at the first `call stack exhausted`. Any disagreement is saved to `fuzz-failures/`.

### C demos and benchmark

```sh
demos/build.sh          # clang --target=wasm32 -O2 -nostdlib (WASI imports, no libc)
python3 demos/bench.py  # tide vs wasmi (cargo install wasmi_cli) vs Node, best of 3, checks outputs agree
```

| program | tide | wasmi 2.0.6 | node 22 (V8 JIT) | outputs identical | last line of output |
|---|---:|---:|---:|---|---|
| mandelbrot 4 | 0.37 s | 0.15 s | 0.10 s | yes | `iterations: 17076956` |
| nbody 1000000 | 1.55 s | 0.57 s | 0.14 s | yes | `-0.169086185` |
| sha256 16 (MiB) | 2.46 s | 0.98 s | 0.14 s | yes | `f4e55fb9b28e1789fc8908957e037df0c9435e2c5afe17eb3d5d4188155d66fa` |
| fannkuch 10 | 3.81 s | 1.05 s | 0.47 s | yes | `Pfannkuchen(10) = 38` |
| spectral 1000 | 0.98 s | 0.44 s | 0.13 s | yes | `1.274224148` |

(Two-core cloud VM, wall time including process start, best of 3. Before the dispatch work, a plain `switch` loop with no fused ops was 1.5–2.6x slower than the tide column.)

All three engines print identical output on every program, and the results match the published Benchmarks Game values (n-body energies, fannkuch(10) = 73196/38, spectral-norm). The SHA-256 digest also matches Python's `hashlib`. Node (V8's optimizing JIT) is listed as a speed reference; the meaningful comparison is with wasmi, which is also an interpreter.

## How it works

```
 .wasm ─► module.zig ─► compile.zig ───────────────► runtime.zig ◄── wasi.zig / spec.zig
          decoder        validator + IR generator     store, instantiate, interpreter
          (malformed)    (invalid)                    (traps)
```

**Decoding** (`module.zig`) reads the module in one pass with checked LEB128 readers. The 32/64/33-bit variants reject over-long encodings and checks that the unused bits of the last byte are zero (or a proper sign extension). Constant expressions are decoded into a small tagged union. A non-constant initializer is noted as a *validation* error, but decoding continues, because a malformed byte later in the file must take precedence. Before any type checking, a syntax-only pass walks every function body so that malformedness anywhere wins over invalidity.

**Validation and compilation in one pass** (`compile.zig`). The validator is the spec appendix algorithm: an operand stack of `?ValType` (where `null` means "unknown", produced by unreachable code) plus a stack of control frames. Because it knows the exact operand-stack height at every reachable instruction, it can emit flat IR as it goes:

- `block` and `loop` emit nothing; `if` becomes `br_unless`, and `else` becomes a `jump`.
- Every branch carries `keep` (the label's arity) and `height` (the slot its values must land in), so at run time a branch is a single memmove plus a jump, with no control stack. Forward targets are patched when the frame's `end` is reached; loop targets are known immediately.
- `br_table` gets a side table of `{pc, keep, height}` entries.
- A branch to the function's own label becomes `return`.

**Super-instructions.** A peephole step folds an instruction into the one before it, but only when no branch can land between them (the validator records the most recent branch-target pc):

- `local.get x; i32.add` becomes `i32_add__l x`, and the same for every binary op and compare, with a constant operand too (`__k`).
- `i32.lt_s; br_if L` becomes `i32_lt_s__br L`.
- `local.get p; i32.load off` becomes `i32_load__la p off`.

The fused opcodes are generated at comptime from the base enum with `@Type`. The enum is numbered densely so that every dispatch site compiles to a compact jump table.

**The interpreter** (`runtime.zig`) keeps all values in one `u64` slot array. Locals sit at the frame pointer, followed by the operand stack. Frames live in a separate array, so deep wasm recursion never consumes native stack, and running out of either array produces the spec's `call stack exhausted` trap. Dispatch uses Zig 0.14's labeled `switch` with `continue :dispatch`. That gives each handler its own indirect jump, the same effect as computed-goto threaded code. Each handler is generated at comptime with `inline` switch prongs, so `i32.add`, `i64.rotl` and `f64.min` all come from a few generic helpers. The base pointer and length of memory 0 are cached in locals and refreshed only after calls, returns and `memory.grow`. Function references are pointers to `FuncInst`s, so `call_indirect` is a null check, a structural signature check and a jump.

**Numerics** (`num.zig`) implement the spec's float rules directly:

- `nearest` is ties-to-even with sign-of-zero preservation.
- `min`/`max` give `-0 < +0` and propagate NaNs as arithmetic NaNs.
- `abs`/`neg`/`copysign` are pure bit operations, so NaN payloads survive.
- Rounding ops quiet signalling NaNs.
- `trunc` checks its range in `f64` against exact bounds (for example `-2147483649 < x < 2147483648` for `i32.trunc_f*_s`) before converting.

**Linking and instantiation** follow Wasm 2.0:

- import matching uses limits subtyping on the *current* size of tables and memories;
- globals are matched by type and mutability;
- function imports need structurally equal signatures;
- element segments are applied before data segments, each segment as a `table.init`/`memory.init` that may trap halfway through, followed by the start function.

**WASI** (`wasi.zig`) provides the preview1 calls a freestanding C program needs: `fd_write`, `fd_read`, `args_*`, `environ_*`, `clock_time_get`, `random_get`, `fd_fdstat_get` and `proc_exit`. Any other preview1 import links to a stub that returns `ENOSYS`.

## Layout

```
src/module.zig    binary format: types, LEB128, sections, segments
src/compile.zig   syntax pass, validator, IR generation, super-instruction folding
src/ir.zig        IR opcodes (base + comptime-generated fused variants)
src/runtime.zig   store, linking/instantiation, the interpreter
src/num.zig       IEEE-754 edge cases as the spec defines them
src/spec.zig      runner for lowered spec scripts (+ the "spectest" host module)
src/wasi.zig      WASI preview1 subset
src/fuzz.zig      deterministic execution report for differential fuzzing
tools/            wast.py (script lowering), run-spec.sh, fuzz.py, w2b.js
demos/            C programs + rt.h (freestanding runtime), build.sh, bench.py
examples/         fib.wat / fib.wasm
```

## Limits

- No SIMD (`v128`). Its proposal folder is not part of the core-suite numbers above.
- No text-format parser (tide consumes binaries).
- Memory is capped at 65,536 pages (4 GiB), as Wasm 2.0 requires, and tables at 10 M entries.
- The WASI layer has no filesystem (no preopens).
