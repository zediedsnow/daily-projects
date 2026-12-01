//! oxide65 -- assemble and run 6502 programs on a tiny virtual machine.
//!
//!   oxide65 run  prog.s [--png out.png] [--trace N] [--max-cycles N]
//!   oxide65 asm  prog.s -o out.bin           (writes the first emitted range as a flat file)
//!   oxide65 dis  file.bin [--org $addr] [--count N]
//!
//! Machine: 64 KiB RAM, framebuffer at $2000 (128x96, one byte per pixel),
//! console out at $F001, halt at $F000. Execution starts at the RESET vector.

use oxide65::asm::{assemble, disasm};
use oxide65::cpu::{Bus, Cpu};
use std::io::Write;

const FB: usize = 0x2000;
const FB_W: usize = 128;
const FB_H: usize = 96;

struct Machine {
    mem: Vec<u8>,
    out: Vec<u8>,
    halted: Option<u8>,
}

impl Bus for Machine {
    #[inline(always)]
    fn read(&mut self, addr: u16) -> u8 {
        self.mem[addr as usize]
    }
    #[inline(always)]
    fn write(&mut self, addr: u16, val: u8) {
        match addr {
            0xF000 => self.halted = Some(val),
            0xF001 => {
                self.out.push(val);
                if val == b'\n' {
                    let mut so = std::io::stdout().lock();
                    so.write_all(&self.out).ok();
                    so.flush().ok();
                    self.out.clear();
                }
            }
            _ => self.mem[addr as usize] = val,
        }
    }
}

fn arg(args: &[String], flag: &str) -> Option<String> {
    args.iter().position(|a| a == flag).and_then(|i| args.get(i + 1).cloned())
}

fn num(s: &str) -> u64 {
    if let Some(h) = s.strip_prefix('$').or_else(|| s.strip_prefix("0x")) {
        u64::from_str_radix(h, 16).expect("hex number")
    } else {
        s.replace('_', "").parse().expect("number")
    }
}

/// Smooth palette: dark blue -> cyan -> gold -> white, black for the set.
pub fn palette(maxit: usize) -> Vec<[u8; 3]> {
    let stops: [(f64, [f64; 3]); 5] = [
        (0.0, [8.0, 8.0, 40.0]),
        (0.18, [20.0, 60.0, 160.0]),
        (0.42, [40.0, 200.0, 220.0]),
        (0.7, [250.0, 200.0, 60.0]),
        (1.0, [255.0, 250.0, 235.0]),
    ];
    let mut pal = vec![[0u8; 3]; 256];
    for (i, p) in pal.iter_mut().enumerate().take(maxit) {
        let t = (i as f64 / (maxit - 1) as f64).powf(0.6);
        let k = stops.windows(2).position(|w| t <= w[1].0).unwrap_or(stops.len() - 2);
        let (t0, c0) = stops[k];
        let (t1, c1) = stops[k + 1];
        let f = (t - t0) / (t1 - t0);
        for ch in 0..3 {
            p[ch] = (c0[ch] + (c1[ch] - c0[ch]) * f).round() as u8;
        }
    }
    pal
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let usage = "usage: oxide65 run|asm|dis FILE [options]";
    let (cmd, file) = match (args.get(1), args.get(2)) {
        (Some(c), Some(f)) => (c.as_str(), f.as_str()),
        _ => {
            eprintln!("{usage}");
            std::process::exit(2)
        }
    };
    match cmd {
        "run" | "asm" => {
            let src = std::fs::read_to_string(file).unwrap_or_else(|e| panic!("{file}: {e}"));
            let img = match assemble(&src) {
                Ok(i) => i,
                Err(e) => {
                    eprintln!("{file}: {e}");
                    std::process::exit(1)
                }
            };
            let size: u32 = img.ranges.iter().map(|&(s, e)| e - s as u32).sum();
            if cmd == "asm" {
                let out = arg(&args, "-o").unwrap_or_else(|| "a.bin".into());
                // the first emitted range (vectors etc. in later .org blocks are listed, not written)
                let (s, e) = img.ranges[0];
                for &(rs, re) in &img.ranges[1..] {
                    eprintln!("  (not written: ${rs:04x}-${:04x})", re - 1);
                }
                std::fs::write(&out, img.bytes(s, e)).unwrap();
                eprintln!("{file}: {size} bytes in {} range(s); wrote ${s:04x}-${:04x} to {out}", img.ranges.len(), e - 1);
                return;
            }
            let mut m = Machine { mem: img.mem, out: Vec::new(), halted: None };
            let mut cpu = Cpu::new();
            cpu.reset(&mut m);
            let max = arg(&args, "--max-cycles").map(|s| num(&s)).unwrap_or(20_000_000_000);
            let mut trace = arg(&args, "--trace").map(|s| num(&s)).unwrap_or(0);
            let t0 = std::time::Instant::now();
            while m.halted.is_none() && cpu.cycles < max && !cpu.jammed {
                if trace > 0 {
                    trace -= 1;
                    let (txt, _) = disasm(|a| m.mem[a as usize], cpu.pc);
                    eprintln!(
                        "{:04x}  {:<16} a={:02x} x={:02x} y={:02x} s={:02x} p={:02x}  cyc={}",
                        cpu.pc, txt, cpu.a, cpu.x, cpu.y, cpu.s, cpu.p, cpu.cycles
                    );
                }
                cpu.step(&mut m);
            }
            std::io::stdout().write_all(&m.out).ok();
            let secs = t0.elapsed().as_secs_f64();
            eprintln!(
                "[{} cycles = {:.1} s on a 1 MHz 6502; emulated in {:.2} s ({:.0} MHz)]",
                cpu.cycles,
                cpu.cycles as f64 / 1e6,
                secs,
                cpu.cycles as f64 / secs / 1e6
            );
            if let Some(png) = arg(&args, "--png") {
                let fb = &m.mem[FB..FB + FB_W * FB_H];
                let maxit = img.symbols.get("MAXIT").copied().unwrap_or(256) as usize;
                // nearest-neighbour upscale x4 for viewing
                let sc = 4;
                let mut big = vec![0u8; FB_W * sc * FB_H * sc];
                for y in 0..FB_H * sc {
                    for x in 0..FB_W * sc {
                        let v = fb[(y / sc) * FB_W + x / sc] as usize;
                        big[y * FB_W * sc + x] = if v >= maxit { 255 } else { v as u8 };
                    }
                }
                let pal = palette(maxit);
                let bytes = oxide65::png::encode_indexed((FB_W * sc) as u32, (FB_H * sc) as u32, &big, &pal);
                std::fs::write(&png, bytes).unwrap();
                eprintln!("[framebuffer written to {png}]");
            }
            if cpu.jammed {
                eprintln!("CPU jammed at ${:04x}", cpu.pc);
                std::process::exit(3);
            }
            std::process::exit(m.halted.unwrap_or(4) as i32);
        }
        "dis" => {
            let bin = std::fs::read(file).unwrap_or_else(|e| panic!("{file}: {e}"));
            let org = arg(&args, "--org").map(|s| num(&s)).unwrap_or(0) as usize;
            let count = arg(&args, "--count").map(|s| num(&s)).unwrap_or(u64::MAX);
            let mut mem = vec![0u8; 65536 + 3];
            mem[org..org + bin.len()].copy_from_slice(&bin);
            let mut pc = org;
            let mut n = 0;
            while pc < org + bin.len() && n < count {
                let (txt, len) = disasm(|a| mem[a as usize], pc as u16);
                let bytes: Vec<String> = mem[pc..pc + len as usize].iter().map(|b| format!("{b:02x}")).collect();
                println!("{pc:04x}  {:<9} {txt}", bytes.join(" "));
                pc += len as usize;
                n += 1;
            }
        }
        _ => {
            eprintln!("{usage}");
            std::process::exit(2)
        }
    }
}
