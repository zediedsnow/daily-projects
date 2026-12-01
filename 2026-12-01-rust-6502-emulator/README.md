# oxide65: a bus-cycle-exact 6502 in Rust

A from-scratch **NMOS 6502 emulator** (the CPU in the Apple II, C64, NES and BBC Micro), with a **two-pass assembler** and a **disassembler**. There are zero dependencies. The CPU reproduces every bus access the real chip makes, cycle by cycle. That includes the dummy reads and the double write of read-modify-write instructions, and all 105 undocumented opcodes. To show it works, it runs a Mandelbrot renderer written in 6502 assembly that multiplies with quarter-square tables, because the 6502 has no multiply instruction.

![Mandelbrot set rendered by 6502 machine code running on oxide65](screenshot.png)

*128×96, 48 iterations, signed 5.11 fixed point. The program takes 339,170,437 cycles, which is 5½ minutes on a real 1 MHz 6502. The emulator runs it in under a second.*

## Why it's interesting

Most 6502 emulators only count cycles with a lookup table. This one doesn't: **each cycle is one call to `Bus::read` or `Bus::write`**, in the same order and to the same address as the silicon. The timing details all follow from that bus traffic rather than from special cases:

- page-crossing penalties
- the extra cycles of taken branches
- the `INC $1234,X` dummy read from the not-yet-carried address
- the `JMP ($10FF)` page-wrap bug
- `JSR` fetching its high byte *after* pushing the return address

Hardware that watches the bus (memory-mapped I/O with read side effects, like a C64's VIC or an NES PPU) needs exactly this.

It is checked against two independent test suites:

| Suite | What it checks | Result |
|---|---|---|
| [Tom Harte's SingleStepTests](https://github.com/SingleStepTests/65x02) (6502/v1) | 256 opcodes × 10,000 random cases. Each case is checked on the final registers, the final RAM **and the full per-cycle bus trace** (address, value, read/write) | **2,560,000 / 2,560,000** (all 256 opcodes, including the unstable `ANE`/`LXA`/`SHA`/`SHX`/`SHY`/`TAS` and the `JAM` lock-up pattern) |
| [Klaus Dormann's 6502 functional test](https://github.com/Klaus2m5/6502_65C02_functional_tests) | Every documented instruction, addressing mode and flag, including BCD | **PASS**: success trap at `$3469` after 96,241,367 cycles, emulated at about 600–680 MHz |

Some of the less obvious things it gets right:

- **NMOS decimal mode**: `Z` comes from the binary sum, `N`/`V` from the half-adjusted intermediate, and `C` from the BCD result. `SBC` takes all its flags from the binary subtraction. `ARR` in decimal mode has its own odd nibble fix-ups.
- **The `SHA/SHX/SHY/TAS` bus conflict**: the stored value is ANDed with *high byte + 1*, and when indexing crosses a page, that value replaces the high byte of the target address.
- **`ANE`/`LXA` "magic constant"** (`$EE`), which varies from chip to chip on real hardware.
- **`JAM`**: the CPU parks its address bus on `$FFFF`/`$FFFE` and stops.
- **Interrupts**: IRQ, NMI and BRK all take 7 cycles. The `B` flag only exists on the stack copy that `PHP`/`BRK` push.

## The demo programs

### `programs/mandelbrot.s`

Each Mandelbrot iteration needs three 16-bit squarings and no general multiply:

```
zr' = zr² − zi² + cr
zi' = (zr + zi)² − zr² − zi² + ci        (= 2·zr·zi + ci)
```

A 16-bit square, `(256h + l)² = h²·2¹⁶ + 2hl·2⁸ + l²`, breaks down into three 8×8 products. Each one is a table lookup and a subtraction:

```
a·b = ⌊(a+b)²/4⌋ − ⌊(a−b)²/4⌋
```

The 512-entry quarter-square table is built at start-up with only additions, since `(n+1)² = n² + 2n + 1`. The test suite checks the 6502 code against Rust exhaustively:

- `mul8` is correct for **all 65,536** input pairs.
- `sqr16` matches the model for **every** 16-bit input.
- The finished framebuffer is **byte-identical** to a Rust model of the same fixed-point algorithm.
- The finished framebuffer agrees with an `f64` reference on inside/outside for **99.51%** of pixels.

### `programs/sieve.s`

A sieve of Eratosthenes up to 8191, with a 16-bit binary-to-decimal printer that works by repeated subtraction. The test checks that it prints exactly the 1,028 primes.

## Build and run

Needs a Rust toolchain (stable; tested on 1.97). Nothing else.

```sh
cargo build --release

# assemble + run a program; --png dumps the 128x96 framebuffer (scaled x4)
./target/release/oxide65 run programs/mandelbrot.s --png mandel.png
./target/release/oxide65 run programs/sieve.s
./target/release/oxide65 run programs/mandelbrot.s --trace 20    # instruction trace to stderr

# assembler / disassembler
./target/release/oxide65 asm programs/sieve.s -o sieve.bin
./target/release/oxide65 dis sieve.bin --org '$0800'

# unit + program tests (no downloads needed)
cargo test --release

# the external suites (~1.1 GB of JSON, git-ignored)
scripts/fetch-tests.sh
./target/release/harte testdata/6502          # all 2.56M SingleStepTests
./target/release/harte testdata/6502 6b 93    # just ARR and SHA (zp),y
./target/release/klaus                        # Klaus Dormann functional test
```

## Sample output

```
$ ./target/release/harte testdata/6502
opcodes fully passing: 256/256   cases: 2560000/2560000   (documented opcodes: 1790000/1790000)   [9.3s]

$ ./target/release/klaus
PASS: success trap reached at $3469 after 30646177 instructions / 96241367 cycles (96.24 s on a 1 MHz 6502; emulated in 0.141 s = 681 MHz)

$ ./target/release/oxide65 run programs/mandelbrot.s --png mandel.png
6502 mandelbrot: building quarter-square table...
done.
[339170437 cycles = 339.2 s on a 1 MHz 6502; emulated in 0.69 s (489 MHz)]
[framebuffer written to mandel.png]

$ ./target/release/oxide65 run programs/sieve.s | tail -3
 8117  8123  8147  8161  8167  8171  8179  8191
primes below 8192:  1028
[2482875 cycles = 2.5 s on a 1 MHz 6502; emulated in 0.01 s (432 MHz)]

$ ./target/release/oxide65 run programs/mandelbrot.s --trace 4
c000  ldx #$ff         a=00 x=00 y=00 s=fa p=24  cyc=7
c002  txs              a=00 x=ff y=00 s=fa p=a4  cyc=9
c003  cld              a=00 x=ff y=00 s=ff p=a4  cyc=11
c004  ldx #$00         a=00 x=ff y=00 s=ff p=a4  cyc=13
```

## How it works

| File | Contents |
|---|---|
| `src/ops.rs` | The full 256-entry opcode matrix `(mnemonic, addressing mode)`, shared by the CPU, assembler and disassembler |
| `src/cpu.rs` | The core. `step()` decodes through the matrix into a few families (read, store, RMW, branch, stack, control flow). Effective-address helpers issue each mode's exact dummy-read pattern: `ea_read` pays the index fix-up cycle only on a page cross, `ea_write` always pays it. RMW does read → write-back-old → write-new. |
| `src/asm.rs` | Two-pass assembler: labels, `@local` labels, constants, `.org/.byte/.word/.text/.fill/.align`, a full expression grammar with `<`/`>` byte selectors and `*`. Pass 1 decides each instruction's size: zero page when the value is known and fits, absolute otherwise, and `$00xx` forces absolute. Pass 2 replays those decisions, so addresses never shift between passes. The disassembler is about 30 lines on top of the same table, and a test round-trips all 256 opcodes through it. |
| `src/bin/harte.rs` | SingleStepTests runner. A tracing bus logs every access, and runs are compared against the recorded traces on all cores. |
| `src/bin/klaus.rs` | Functional-test runner. It detects the `JMP *` trap. |
| `src/bin/oxide65.rs` | The virtual machine: RAM, a framebuffer at `$2000`, console output at `$F001` and a halt port at `$F000`. Also the `run` / `asm` / `dis` command-line tool. |
| `src/json.rs`, `src/png.rs` | A hand-written JSON parser for the test data, and an indexed-PNG writer with greedy LZ77 and fixed-Huffman DEFLATE |
| `programs/*.s` | The 6502 demo programs |
| `tests/` | Cycle counts for every documented opcode, page-cross and branch penalties, IRQ/NMI/BRK/RTI, assembler round-trip and error reporting, exhaustive Mandelbrot arithmetic, bit-exact framebuffer, sieve output |
