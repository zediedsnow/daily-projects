//! Runs Klaus Dormann's 6502 functional test (6502_functional_test.bin).
//! The test exercises every documented opcode/addressing mode and traps in a
//! `JMP *` loop on failure; reaching $3469 means every test passed.

use oxide65::cpu::{Cpu, Ram};

fn main() {
    let path = std::env::args().nth(1).unwrap_or_else(|| "testdata/6502_functional_test.bin".into());
    let bin = std::fs::read(&path).unwrap_or_else(|e| panic!("{path}: {e} (run scripts/fetch-tests.sh)"));
    let mut ram = Ram::new();
    ram.0[..bin.len()].copy_from_slice(&bin);
    let mut cpu = Cpu::new();
    cpu.pc = 0x0400;
    let t0 = std::time::Instant::now();
    let mut instrs: u64 = 0;
    loop {
        let pc = cpu.pc;
        cpu.step(&mut ram);
        instrs += 1;
        if cpu.pc == pc {
            break; // trapped in a JMP * / branch-to-self loop
        }
    }
    let secs = t0.elapsed().as_secs_f64();
    let ok = cpu.pc == 0x3469;
    println!(
        "{} at ${:04x} after {} instructions / {} cycles ({:.2} s on a 1 MHz 6502; emulated in {:.3} s = {:.0} MHz)",
        if ok { "PASS: success trap reached" } else { "FAIL: trapped" },
        cpu.pc,
        instrs,
        cpu.cycles,
        cpu.cycles as f64 / 1e6,
        secs,
        cpu.cycles as f64 / secs / 1e6
    );
    if !ok {
        println!("test number (zp $0200) = ${:02x}", ram.0[0x200]);
        std::process::exit(1);
    }
}
