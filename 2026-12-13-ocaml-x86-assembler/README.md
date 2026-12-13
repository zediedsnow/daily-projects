# anvil: an x86-64 assembler and disassembler that matches GNU binutils byte for byte

**anvil** is an x86-64 assembler and disassembler written from scratch in OCaml, using only the standard library. It reads GNU-as Intel syntax (`.intel_syntax noprefix`). It writes ELF64 relocatable objects that `ld` can link. It can also write static ELF executables directly, with no linker. Its disassembler prints the same text as `objdump -d -M intel`.

What it outputs is not "roughly right". The goal was **identical** output, and three differential fuzzers check that against binutils 2.42:

| check | result |
|---|---|
| random instructions (every operand form, prefixes, SSE, relocations) | **1,500,000** instructions produce bytes and relocations identical to `as`, 500,000 of them on the final build |
| random whole programs (labels, branch relaxation, aligns, data, `.equ`, numeric labels, 4 sections) | **10,000 / 10,000** on the final build: every section byte-identical and every relocation identical. An earlier 10,000-program run found the 2 relaxation cases described below, which are now fixed |
| disassembly of gas-built objects | **2,215,547** lines of `objdump -d -M intel` output reproduced exactly, character for character, across 5,000 files |
| one 250,000-line file with 50,000 labels and 33,000 relaxable branches | its 1 MB `.text` is identical to `as` |

It also ships three demo programs written in its own dialect: an SSE2 Mandelbrot renderer, a 10-million-entry prime sieve, and a Brainfuck interpreter. anvil builds each one into a ~9 KB static executable that runs directly on Linux.

## Why it's interesting

An assembler sounds like a lookup table, and matching another assembler *exactly* is a different problem. The fuzzers turned up the decisions gas makes that the Intel manual leaves open, and anvil reproduces all of them:

- **Encoding choices.** One instruction often has several valid encodings, and gas has a fixed preference for each case:
  - `add eax, 1` uses the imm8 form `83 /0`, but `add eax, 1000` uses the short accumulator form `05 id`.
  - `mov rax, 1` is `48 c7 c0` (sign-extended imm32), while `mov rax, 0xffffffff` silently becomes `movabs`.
  - `xchg rax, rax` is a plain `90`, but `xchg eax, eax` must be `87 c0` because it zero-extends.
  - `int 3` becomes `cc`.
  - `[rbp]` needs a zero disp8, and `[rsp]` needs a SIB byte.
- **Relocation choices.**
  - `call` to a global or undefined symbol is `R_X86_64_PLT32`. A rip-relative load is `PC32` with addend `-4-(immediate bytes after the displacement)`.
  - A 16/32-bit `lea` of a symbol uses `R_X86_64_32`, not `32S`.
  - References to local labels in other sections are rewritten against the section symbol.
  - A `jmp` to a *global* label in the same section is still relaxed and resolved locally, but a `call` to it keeps a relocation.
- **Memory or immediate?** In Intel syntax a bare `sym` means memory, but `L9 - L11` is an immediate, because a symbol difference is absolute. `offset sym` is an immediate too.
- **Branch relaxation like gas's `relax_segment`.** Every branch starts short and grows when its target is out of reach. The final layout depends on *how* you iterate, because alignment padding can shrink while branches grow. gas has a rule: within a pass, a forward target only gets the accumulated "stretch" if no alignment frag lies in between. anvil implements that rule, and the fuzzer found one more detail: `.p2align 0` creates no frag at all, so it doesn't split regions.
- **NOP padding.** gas pads code alignment with 11-byte `66 66 2e 0f 1f 84 ..` NOPs, longest first, then one shorter NOP for the remainder. If the bytes just before the padding were data rather than an instruction, it emits a single `90` first. A max-skip of `0` means "no limit".
- **objdump's text.** The disassembler reproduces objdump's formatting rules:
  - Mnemonic padding, `data16 cs nop WORD PTR [rax+rax*1+0x0]`, `rep stos QWORD PTR es:[rdi],rax`, and `ds:0x1000` absolute addressing.
  - `[rip+0xffffffffffffffc6]` with a `# 401000 <_start>` comment.
  - Address columns that drop leading zeros in groups of four.
  - `...` for zero runs, bounded by the next symbol.
  - Which symbol names a target. objdump sorts symbols with globals first, prefers symbols from the section being disassembled when the target lies inside that section, and also considers absolute `.equ` symbols.

## Build and run

Requires OCaml (tested with 4.14) and nothing else. GNU binutils is only needed for the comparison tests.

```sh
make                       # builds ./anvil and ./fuzz
make examples              # assembles the demos into build/
make test                  # demos + comparisons against as/ld/objdump + quick fuzz

./anvil prog.s -o prog     # static ELF executable, entry at _start
./anvil -c prog.s -o prog.o  # relocatable object for ld
./anvil -d file            # disassemble any ELF (objdump -d -M intel format)

./fuzz insn 100 1          # 100 batches x 500 random instructions vs as
./fuzz prog 1000 1         # 1000 random programs vs as
./fuzz dis 100 1           # disassembly of 100 gas-built files vs objdump
```

## Sample output

The demos, built by anvil alone (no `as`, no `ld`):

```
$ ./anvil examples/sieve.s -o sieve && ./sieve
664579 primes below 10000000; the largest five: 9999991 9999973 9999971 9999943 9999937

$ ./anvil examples/bf.s -o bf && ./bf examples/hello.bf
Hello World!

$ ./anvil examples/mandel.s -o mandel && ./mandel
....................................:::::::::::::::::::::::::::::::::::::::::...................
................................:::::::::::::::::::::::::::::::::::::::::::::::::...............
............................:::::::::::::::::::::::::::::::::::::---:::::::::::::::::...........
..........................::::::::::::::::::::::::::::::::::::::::-------::::::::::::::.........
.......................::::::::::::::::::::::::::::::::::::::::::----+---:::::::::::::::::......
.....................::::::::::::::::::::::::::::::::::::::::::----==+=---::::::::::::::::::....
...................:::::::::::::::::::::::::::::::::::::::::::-====@*+=-=--:::::::::::::::::::..
..................::::::::::::::::::::::::::::::::::::::::::----=+@@@@@*----:::::::::::::::::::.
................:::::::::::::::::::::::::::::::::::::-----------=@@@@@@#=-----::::::::::::::::::
...............::::::::::::::::::::::::::::::::::::--===----*======@@@====*-=@-------:::::::::::
..............:::::::::::::::::::::::::::::::::::::---+@@+=*+@@@@@@@@@@@@@@@@==--====-::::::::::
.............:::::::::::::::::::::::::::::::::::::----=@@@@@@@@@@@@@@@@@@@@@@@@#@@@=--::::::::::
............::::::::::::::::::::::::::::::::::::---=-=#@@@@@@@@@@@@@@@@@@@@@@@@@@==---::::::::::
...........::::::::::::::::::::--:::::::::::-------+@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@+---:::::::::
..........:::::::::::::::::::::--------=---------==#@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=+-::::::::
..........::::::::::::::::::::----++=--=+-=------=*@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=---::::::::
.........::::::::::::::::::::-----=@@*@@@@@+==---@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=-:::::::::
.........::::::::::::::::::----===*@@@@@@@@@@@+==@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@--:::::::::
.........:::::::::::::::--------+@@@@@@@@@@@@@@@=@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=-::::::::::
.........::::::---:::-------=@@+#@@@@@@@@@@@@@@@+@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=--::::::::::
........@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=---:::::::::::
.........::::::---:::-------=@@+#@@@@@@@@@@@@@@@+@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=--::::::::::
.........:::::::::::::::--------+@@@@@@@@@@@@@@@=@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=-::::::::::
.........::::::::::::::::::----===*@@@@@@@@@@@+==@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@--:::::::::
.........::::::::::::::::::::-----=@@*@@@@@+==---@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=-:::::::::
..........::::::::::::::::::::----++=--=+-=------=*@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=---::::::::
..........:::::::::::::::::::::--------=---------==#@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@=+-::::::::
...........::::::::::::::::::::--:::::::::::-------+@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@+---:::::::::
............::::::::::::::::::::::::::::::::::::---=-=#@@@@@@@@@@@@@@@@@@@@@@@@@@==---::::::::::
.............:::::::::::::::::::::::::::::::::::::----=@@@@@@@@@@@@@@@@@@@@@@@@#@@@=--::::::::::
..............:::::::::::::::::::::::::::::::::::::---+@@+=*+@@@@@@@@@@@@@@@@==--====-::::::::::
...............::::::::::::::::::::::::::::::::::::--===----*======@@@====*-=@-------:::::::::::
................:::::::::::::::::::::::::::::::::::::-----------=@@@@@@#=-----::::::::::::::::::
..................::::::::::::::::::::::::::::::::::::::::::----=+@@@@@*----:::::::::::::::::::.
...................:::::::::::::::::::::::::::::::::::::::::::-====@*+=-=--:::::::::::::::::::..
.....................::::::::::::::::::::::::::::::::::::::::::----==+=---::::::::::::::::::....
.......................::::::::::::::::::::::::::::::::::::::::::----+---:::::::::::::::::......
..........................::::::::::::::::::::::::::::::::::::::::-------::::::::::::::.........
............................:::::::::::::::::::::::::::::::::::::---:::::::::::::::::...........
................................:::::::::::::::::::::::::::::::::::::::::::::::::...............
```

anvil disassembling its own output:

```
$ ./anvil -d bf | head -13

Disassembly of section .text:

0000000000401000 <_start>:
  401000:	48 8b 04 24          	mov    rax,QWORD PTR [rsp]
  401004:	48 83 f8 02          	cmp    rax,0x2
  401008:	0f 8c 1a 02 00 00    	jl     401228 <usage>
  40100e:	48 8b 7c 24 10       	mov    rdi,QWORD PTR [rsp+0x10]
  401013:	31 f6                	xor    esi,esi
  401015:	b8 02 00 00 00       	mov    eax,0x2
  40101a:	0f 05                	syscall
  40101c:	48 85 c0             	test   rax,rax
  40101f:	0f 88 11 02 00 00    	js     401236 <open_failed>
```

A failing fuzz case, from development: this is how the `lea` relocation rule was found.

```
MISMATCH (relocations differ: mine .text+0x336 type 11 gfun+0 / gas .text+0x336 type 10 gfun+0)
  lea edx, [r11+gfun]
    anvil: 41 8d 93 00 00 00 00
    gas:   41 8d 93 00 00 00 00
```

## How it works

| file | role |
|---|---|
| `parse.ml` | Tokenizer and parser for the gas Intel dialect: gas operator precedence (`&` binds tighter than `+`), `byte/word/dword/qword/xmmword ptr`, `[base+index*scale+disp]`, `sym[rbx*8]`, `offset`, `1f`/`1b` local labels, strings with escapes, `.double`/`.float`, about 30 directives |
| `encode.ml` | Instruction encoder. Builds prefixes, REX, opcode, ModRM, SIB, displacement and immediates, choosing the encoding gas chooses. Unresolved values become typed fixups (`F32S`, `Pc32`, `Branch32`...). Covers the integer ISA (ALU, shifts, bit ops, cmov/setcc, string ops with rep, xchg/xadd/cmpxchg with lock) and the common SSE/SSE2 scalar, packed and conversion instructions |
| `asm.ml` | The assembler proper. Builds sections of items (code, relaxable jumps, data, space, alignment), runs gas-compatible Gauss–Seidel relaxation with stretch and regions, then resolves every fixup to bytes or an ELF relocation (PC32, PLT32, 32, 32S, 64, PC64...) |
| `elf.ml` | ELF64 writer for relocatables (section symbols, local and global symbols, `.rela.*`) and static executables (one page-aligned PT_LOAD per section, NOBITS last, relocations applied with overflow checks), plus an ELF reader |
| `disasm.ml` | Decoder for the same instruction set, plus a reimplementation of objdump's `disassemble_section`/`disassemble_bytes`/`find_symbol_for_address` logic |
| `fuzz.ml` | Three differential fuzzers that drive `as` and `objdump`, compare objects section by section and relocation by relocation, and shrink a failing batch to the first differing instruction |
| `examples/` | `mandel.s` (SSE2 doubles, `bsr` shading), `sieve.s` (10 MB `.bss`, `div`-based number printing, call/ret), `bf.s` (Brainfuck: `open`/`read` syscalls, bracket matching into a jump table, a computed-`jmp` dispatch table, buffered output) |

Scope: 64-bit mode only, Intel syntax only, no macros, no AVX/x87, and segment overrides are accepted but not encoded. Everything inside that scope is checked against binutils.
