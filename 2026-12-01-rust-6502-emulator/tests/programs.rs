//! Exhaustive checks of the 6502 Mandelbrot program's arithmetic, and a
//! bit-exact comparison of its framebuffer against a Rust model.

use oxide65::asm::{assemble, Image};
use oxide65::cpu::{Bus, Cpu, Ram};

const SENTINEL: u16 = 0xFFF0;

fn load(path: &str) -> (Image, Ram) {
    let src = std::fs::read_to_string(path).unwrap();
    let img = assemble(&src).unwrap();
    let mut ram = Ram::new();
    ram.0.copy_from_slice(&img.mem);
    (img, ram)
}

/// Call a subroutine: fake a JSR from SENTINEL-1 and run until RTS lands there.
fn call(cpu: &mut Cpu, ram: &mut Ram, addr: u16) {
    cpu.s = 0xFF;
    let ret = SENTINEL - 1;
    ram.write(0x1FF, (ret >> 8) as u8);
    ram.write(0x1FE, ret as u8);
    cpu.s = 0xFD;
    cpu.pc = addr;
    let mut guard = 0;
    while cpu.pc != SENTINEL {
        cpu.step(ram);
        guard += 1;
        assert!(guard < 1_000_000, "subroutine at {addr:04x} did not return");
    }
}

fn sym(img: &Image, name: &str) -> u16 {
    *img.symbols.get(name).unwrap_or_else(|| panic!("no symbol {name}")) as u16
}

#[test]
fn mandelbrot_mul8_is_exact_for_all_65536_pairs() {
    let (img, mut ram) = load("programs/mandelbrot.s");
    let mut cpu = Cpu::new();
    call(&mut cpu, &mut ram, sym(&img, "mktab"));
    let (mul8, m1, m2, pr) = (sym(&img, "mul8"), sym(&img, "M1"), sym(&img, "M2"), sym(&img, "PR"));
    for a in 0..=255u16 {
        for b in 0..=255u16 {
            ram.0[m1 as usize] = a as u8;
            ram.0[m2 as usize] = b as u8;
            call(&mut cpu, &mut ram, mul8);
            let got = ram.0[pr as usize] as u16 | (ram.0[pr as usize + 1] as u16) << 8;
            assert_eq!(got, a * b, "{a} * {b}");
        }
    }
}

fn sqr_model(v: u16) -> u16 {
    let a = (v as i16).unsigned_abs() as u32;
    ((a * a) >> 11) as u16
}

#[test]
fn mandelbrot_sqr16_matches_model_for_every_16_bit_input() {
    let (img, mut ram) = load("programs/mandelbrot.s");
    let mut cpu = Cpu::new();
    call(&mut cpu, &mut ram, sym(&img, "mktab"));
    let (sqr, v, s) = (sym(&img, "sqr16"), sym(&img, "V") as usize, sym(&img, "S") as usize);
    for x in 0..=0xFFFFu16 {
        ram.0[v] = x as u8;
        ram.0[v + 1] = (x >> 8) as u8;
        call(&mut cpu, &mut ram, sqr);
        let got = ram.0[s] as u16 | (ram.0[s + 1] as u16) << 8;
        assert_eq!(got, sqr_model(x), "sqr16({})", x as i16);
    }
}

/// The same 5.11 fixed-point algorithm, written in Rust.
fn mandel_model(img: &Image) -> Vec<u8> {
    let g = |n: &str| *img.symbols.get(n).unwrap();
    let (w, h, maxit, step) = (g("WIDTH"), g("HEIGHT"), g("MAXIT") as u8, g("STEP") as u16);
    let (cr0, ci0) = (g("CR0") as u16, g("CI0") as u16);
    let out_of_range = |z: u16| {
        let hb = (z >> 8) as u8;
        (if hb & 0x80 != 0 { !hb } else { hb }) >= 0x10
    };
    let mut fb = Vec::new();
    let mut ci = ci0;
    for _ in 0..h {
        let mut cr = cr0;
        for _ in 0..w {
            let (mut zr, mut zi, mut it) = (0u16, 0u16, 0u8);
            loop {
                if out_of_range(zr) || out_of_range(zi) {
                    break;
                }
                let (zr2, zi2) = (sqr_model(zr), sqr_model(zi));
                if (zr2.wrapping_add(zi2) >> 8) >= 0x20 {
                    break;
                }
                let t = sqr_model(zr.wrapping_add(zi));
                zi = t.wrapping_sub(zr2).wrapping_sub(zi2).wrapping_add(ci);
                zr = zr2.wrapping_sub(zi2).wrapping_add(cr);
                it += 1;
                if it == maxit {
                    break;
                }
            }
            fb.push(it);
            cr = cr.wrapping_add(step);
        }
        ci = ci.wrapping_add(step);
    }
    fb
}

#[test]
fn mandelbrot_framebuffer_is_bit_exact_and_close_to_f64() {
    struct M {
        ram: Ram,
        halted: bool,
    }
    impl Bus for M {
        fn read(&mut self, a: u16) -> u8 {
            self.ram.0[a as usize]
        }
        fn write(&mut self, a: u16, v: u8) {
            match a {
                0xF000 => self.halted = true,
                0xF001 => {}
                _ => self.ram.0[a as usize] = v,
            }
        }
    }
    let (img, ram) = load("programs/mandelbrot.s");
    let mut m = M { ram, halted: false };
    let mut cpu = Cpu::new();
    cpu.reset(&mut m);
    while !m.halted {
        cpu.step(&mut m);
        assert!(cpu.cycles < 2_000_000_000);
    }
    let fb = &m.ram.0[0x2000..0x2000 + 128 * 96];
    let model = mandel_model(&img);
    assert_eq!(fb, &model[..], "6502 framebuffer differs from the fixed-point model");

    // How close is 5.11 fixed point to the real thing? (informational)
    let maxit = *img.symbols.get("MAXIT").unwrap() as u32;
    let (mut same_class, mut n) = (0, 0);
    for (i, &it) in fb.iter().enumerate() {
        let (x, y) = ((i % 128) as f64, (i / 128) as f64);
        let (cr, ci) = (-2.0 + x * 40.0 / 2048.0, -0.9375 + y * 40.0 / 2048.0);
        let (mut zr, mut zi, mut k) = (0.0f64, 0.0f64, 0);
        while k < maxit && zr * zr + zi * zi < 4.0 {
            let t = zr * zr - zi * zi + cr;
            zi = 2.0 * zr * zi + ci;
            zr = t;
            k += 1;
        }
        n += 1;
        if (k == maxit) == (it as u32 == maxit) {
            same_class += 1;
        }
    }
    println!("inside/outside agreement with f64: {same_class}/{n} pixels ({:.2}%)", 100.0 * same_class as f64 / n as f64);
    assert!(same_class as f64 / n as f64 > 0.98);
}

#[test]
fn sieve_prints_all_1028_primes_below_8192() {
    struct M {
        ram: Ram,
        out: Vec<u8>,
        halted: bool,
    }
    impl Bus for M {
        fn read(&mut self, a: u16) -> u8 {
            self.ram.0[a as usize]
        }
        fn write(&mut self, a: u16, v: u8) {
            match a {
                0xF000 => self.halted = true,
                0xF001 => self.out.push(v),
                _ => self.ram.0[a as usize] = v,
            }
        }
    }
    let (_, ram) = load("programs/sieve.s");
    let mut m = M { ram, out: Vec::new(), halted: false };
    let mut cpu = Cpu::new();
    cpu.reset(&mut m);
    while !m.halted {
        cpu.step(&mut m);
    }
    let text = String::from_utf8(m.out).unwrap();
    let (body, tail) = text.split_once("primes below 8192:").unwrap();
    let printed: Vec<u32> = body.split_whitespace().map(|t| t.parse().unwrap()).collect();
    let expect: Vec<u32> = (2..8192u32).filter(|&n| (2..n).take_while(|d| d * d <= n).all(|d| n % d != 0)).collect();
    assert_eq!(printed, expect);
    assert_eq!(tail.trim(), "1028");
}
