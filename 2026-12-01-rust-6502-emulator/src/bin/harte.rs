//! Runs Tom Harte's SingleStepTests (github.com/SingleStepTests/65x02, 6502/v1):
//! 256 opcodes x 10,000 randomized single-instruction cases. Each case is
//! checked on final registers, final RAM and the complete per-cycle bus
//! trace (address, value, read/write) -- not just the cycle count.
//!
//! usage: harte <dir-with-xx.json> [hex opcodes...]

use oxide65::cpu::{Bus, Cpu};
use oxide65::json::{self, Json};
use oxide65::ops::OPS;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

struct TraceBus {
    mem: Vec<u8>,
    log: Vec<(u16, u8, bool)>,
}

impl Bus for TraceBus {
    fn read(&mut self, addr: u16) -> u8 {
        let v = self.mem[addr as usize];
        self.log.push((addr, v, false));
        v
    }
    fn write(&mut self, addr: u16, val: u8) {
        self.mem[addr as usize] = val;
        self.log.push((addr, val, true));
    }
}

fn regs(j: &Json) -> (u16, u8, u8, u8, u8, u8) {
    (
        j.field("pc").num() as u16,
        j.field("s").num() as u8,
        j.field("a").num() as u8,
        j.field("x").num() as u8,
        j.field("y").num() as u8,
        j.field("p").num() as u8,
    )
}

fn ram(j: &Json) -> Vec<(u16, u8)> {
    j.field("ram").arr().iter().map(|e| (e.arr()[0].num() as u16, e.arr()[1].num() as u8)).collect()
}

/// Returns None on pass, or a description of the first mismatch.
fn run_case(bus: &mut TraceBus, t: &Json) -> Option<String> {
    let init = t.field("initial");
    let fin = t.field("final");
    let (pc, s, a, x, y, p) = regs(init);
    let mut cpu = Cpu { pc, s, a, x, y, p, ..Cpu::default() };
    let init_ram = ram(init);
    for &(ad, v) in &init_ram {
        bus.mem[ad as usize] = v;
    }
    bus.log.clear();
    cpu.step(bus);

    let mut err = None;
    let (epc, es, ea, ex, ey, ep) = regs(fin);
    let got = (cpu.pc, cpu.s, cpu.a, cpu.x, cpu.y, cpu.p);
    if got != (epc, es, ea, ex, ey, ep) {
        err = Some(format!(
            "regs: got pc={:04x} s={:02x} a={:02x} x={:02x} y={:02x} p={:02x}, want pc={:04x} s={:02x} a={:02x} x={:02x} y={:02x} p={:02x}",
            got.0, got.1, got.2, got.3, got.4, got.5, epc, es, ea, ex, ey, ep
        ));
    }
    let fin_ram = ram(fin);
    if err.is_none() {
        for &(ad, v) in &fin_ram {
            if bus.mem[ad as usize] != v {
                err = Some(format!("ram[{ad:04x}] = {:02x}, want {v:02x}", bus.mem[ad as usize]));
                break;
            }
        }
    }
    if err.is_none() {
        let want: Vec<(u16, u8, bool)> = t
            .field("cycles")
            .arr()
            .iter()
            .map(|c| {
                let c = c.arr();
                (c[0].num() as u16, c[1].num() as u8, c[2].str() == "write")
            })
            .collect();
        if want != bus.log {
            let i = want.iter().zip(bus.log.iter()).position(|(a, b)| a != b).unwrap_or(want.len().min(bus.log.len()));
            err = Some(format!(
                "bus cycle {i}: got {:?}, want {:?} ({} vs {} cycles)",
                bus.log.get(i),
                want.get(i),
                bus.log.len(),
                want.len()
            ));
        }
    }
    // clean up for the next case
    for &(ad, _) in init_ram.iter().chain(fin_ram.iter()) {
        bus.mem[ad as usize] = 0;
    }
    for &(ad, _, _) in &bus.log {
        bus.mem[ad as usize] = 0;
    }
    err
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let dir = args.get(1).cloned().unwrap_or_else(|| "testdata/6502".into());
    let ops: Vec<u8> = if args.len() > 2 {
        args[2..].iter().map(|h| u8::from_str_radix(h, 16).expect("hex opcode")).collect()
    } else {
        (0..=255).collect()
    };
    let next = AtomicUsize::new(0);
    let results: Mutex<Vec<(u8, usize, usize, Option<String>)>> = Mutex::new(Vec::new());
    let t0 = std::time::Instant::now();
    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4);
    std::thread::scope(|sc| {
        for _ in 0..threads {
            sc.spawn(|| {
                let mut bus = TraceBus { mem: vec![0; 65536], log: Vec::with_capacity(16) };
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    if i >= ops.len() {
                        break;
                    }
                    let op = ops[i];
                    let path = format!("{dir}/{op:02x}.json");
                    let Ok(src) = std::fs::read_to_string(&path) else {
                        results.lock().unwrap().push((op, 0, 0, Some(format!("missing {path}"))));
                        continue;
                    };
                    let cases = json::parse(&src).expect("valid json");
                    let (mut pass, mut first) = (0, None);
                    for t in cases.arr() {
                        match run_case(&mut bus, t) {
                            None => pass += 1,
                            Some(e) if first.is_none() => first = Some(format!("{}: {e}", t.field("name").str())),
                            _ => {}
                        }
                    }
                    results.lock().unwrap().push((op, pass, cases.arr().len(), first));
                }
            });
        }
    });
    let mut res = results.into_inner().unwrap();
    res.sort();
    let (mut tp, mut tn, mut ok_ops) = (0, 0, 0);
    let (mut doc_p, mut doc_n) = (0, 0);
    for (op, pass, n, err) in &res {
        tp += pass;
        tn += n;
        if pass == n && *n > 0 {
            ok_ops += 1;
        }
        if !OPS[*op as usize].0.is_illegal() {
            doc_p += pass;
            doc_n += n;
        }
        if let Some(e) = err {
            let (mn, mode) = OPS[*op as usize];
            println!("FAIL {op:02x} {} {:?}: {pass}/{n}  first: {e}", mn.name(), mode);
        }
    }
    println!(
        "opcodes fully passing: {ok_ops}/{}   cases: {tp}/{tn}   (documented opcodes: {doc_p}/{doc_n})   [{:.1}s]",
        res.len(),
        t0.elapsed().as_secs_f64()
    );
    if tp != tn {
        std::process::exit(1);
    }
}
