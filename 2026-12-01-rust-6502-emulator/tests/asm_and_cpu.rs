use oxide65::asm::{assemble, disasm};
use oxide65::cpu::{self, Bus, Cpu, Ram};
use oxide65::ops::{Mode, OPS};

fn asm_bytes(src: &str) -> Vec<u8> {
    let img = assemble(src).unwrap_or_else(|e| panic!("{e}\n{src}"));
    let (s, e) = img.ranges[0];
    img.bytes(s, e).to_vec()
}

/// Every one of the 256 opcodes, with many operand values: disassemble,
/// reassemble, disassemble again -- the text must be a fixed point and the
/// bytes must decode to the same instruction.
#[test]
fn disasm_asm_round_trip_all_opcodes() {
    let mut seed = 0x1234_5678u32;
    let mut rnd = || {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        seed
    };
    for op in 0..=255u8 {
        for _ in 0..200 {
            let org: u16 = 0x0200 + (rnd() % 0xF000) as u16;
            let (b1, b2) = (rnd() as u8, rnd() as u8);
            let mem = [op, b1, b2];
            let (text, len) = disasm(|a| mem[a.wrapping_sub(org) as usize % 3], org);
            let src = format!(".org ${org:04x}\n {text}\n");
            let bytes = asm_bytes(&src);
            assert_eq!(bytes.len() as u16, len, "{op:02x}: {text}");
            let (text2, _) = disasm(|a| bytes.get(a.wrapping_sub(org) as usize).copied().unwrap_or(0), org);
            assert_eq!(text, text2, "opcode {op:02x}");
            // same mnemonic + mode (duplicate encodings may pick the canonical opcode)
            assert_eq!(OPS[bytes[0] as usize], OPS[op as usize]);
            assert_eq!(&bytes[1..], &mem[1..len as usize]);
        }
    }
}

#[test]
fn zero_page_selection_forward_refs_and_locals() {
    let b = asm_bytes(
        "
        .org $1000
zp = $42
start:  lda zp          ; zero page
        lda $0042       ; forced absolute
        lda later       ; forward reference -> absolute
        lda zp,x
        ldx zp,y
        lda (zp),y
        lda (zp,x)
        jmp (vec)
@loop:  dex
        bne @loop
        beq start
later:  .byte <later, >later, 'A', %1010
vec:    .word start, [2+3]*4, -1
        ",
    );
    #[rustfmt::skip]
    let want = [
        0xA5, 0x42, 0xAD, 0x42, 0x00, 0xAD, 0x18, 0x10, 0xB5, 0x42, 0xB6, 0x42, 0xB1, 0x42,
        0xA1, 0x42, 0x6C, 0x1C, 0x10, 0xCA, 0xD0, 0xFD, 0xF0, 0xE8,
        0x18, 0x10, 0x41, 0x0A, 0x00, 0x10, 0x14, 0x00, 0xFF, 0xFF,
    ];
    assert_eq!(b, want);
}

#[test]
fn assembler_reports_errors_with_line_numbers() {
    let cases = [
        ("  jmp #1", "addressing mode"),
        ("  bne far\n  .fill 300\nfar: nop", "branch out of range"),
        ("  lda nowhere", "undefined symbol"),
        ("x: nop\nx: nop", "defined twice"),
        ("  frob #1", "unknown instruction"),
        ("  lda #300", "does not fit"),
    ];
    for (src, needle) in cases {
        let Err(e) = assemble(src) else { panic!("{src:?} should fail") };
        assert!(e.msg.contains(needle), "{src:?}: got '{}'", e.msg);
    }
}

#[test]
fn undocumented_opcodes_assemble() {
    let b = asm_bytes("lax $10\n sax $20\n dcp ($30),y\n isb $4000,x\n slo $50,x\n anc #$0f\n sbx #3\n jam");
    assert_eq!(b, [0xA7, 0x10, 0x87, 0x20, 0xD3, 0x30, 0xFF, 0x00, 0x40, 0x17, 0x50, 0x0B, 0x0F, 0xCB, 0x03, 0x02]);
}

fn run_until(cpu: &mut Cpu, ram: &mut Ram, pc: u16) {
    for _ in 0..10_000 {
        if cpu.pc == pc {
            return;
        }
        cpu.step(ram);
    }
    panic!("never reached {pc:04x}");
}

#[test]
fn irq_nmi_brk_and_rti() {
    let img = assemble(
        "
        .org $0200
main:   cli
        ldx #0
spin:   inx
        jmp spin
irq:    inc $10
        rti
nmi:    inc $11
        rti
        .org $FFFA
        .word nmi, main, irq
        ",
    )
    .unwrap();
    let mut ram = Ram::new();
    ram.0.copy_from_slice(&img.mem);
    let mut cpu = Cpu::new();
    cpu.reset(&mut ram);
    assert_eq!((cpu.pc, cpu.cycles), (0x0200, 7));
    run_until(&mut cpu, &mut ram, 0x0204);
    // IRQ: 7 cycles, pushes P without B, sets I
    cpu.irq_line = true;
    let c0 = cpu.cycles;
    cpu.step(&mut ram);
    assert_eq!(cpu.cycles - c0, 7);
    assert_eq!(cpu.pc, *img.symbols.get("irq").unwrap() as u16);
    assert_eq!(ram.0[0x100 + cpu.s as usize + 1] & cpu::B, 0);
    assert!(cpu.p & cpu::I != 0);
    cpu.irq_line = false;
    cpu.step(&mut ram); // inc $10
    cpu.step(&mut ram); // rti
    assert_eq!(ram.0[0x10], 1);
    assert!(cpu.p & cpu::I == 0);
    // NMI is taken even with I set
    cpu.p |= cpu::I;
    cpu.nmi();
    cpu.step(&mut ram);
    assert_eq!(cpu.pc, *img.symbols.get("nmi").unwrap() as u16);
    cpu.step(&mut ram);
    cpu.step(&mut ram);
    assert_eq!(ram.0[0x11], 1);
    // BRK pushes P with B set and skips its signature byte
    let mut ram2 = Ram::new();
    ram2.0[0x300] = 0x00;
    ram2.0[0xFFFE] = 0x00;
    ram2.0[0xFFFF] = 0x40;
    let mut c = Cpu::new();
    c.pc = 0x300;
    c.step(&mut ram2);
    assert_eq!((c.pc, c.cycles), (0x4000, 7));
    assert_ne!(ram2.0[0x100 + c.s as usize + 1] & cpu::B, 0);
    let ret = u16::from_le_bytes([ram2.0[0x100 + c.s as usize + 2], ram2.0[0x100 + c.s as usize + 3]]);
    assert_eq!(ret, 0x302);
}

/// Cycle counts of the documented instruction set against the classic table
/// (no page crossings, branches not taken).
#[test]
fn documented_base_cycle_counts() {
    #[rustfmt::skip]
    let table: [u8; 256] = [
        7,6,0,0,0,3,5,0,3,2,2,0,0,4,6,0, 2,5,0,0,0,4,6,0,2,4,0,0,0,4,7,0,
        6,6,0,0,3,3,5,0,4,2,2,0,4,4,6,0, 2,5,0,0,0,4,6,0,2,4,0,0,0,4,7,0,
        6,6,0,0,0,3,5,0,3,2,2,0,3,4,6,0, 2,5,0,0,0,4,6,0,2,4,0,0,0,4,7,0,
        6,6,0,0,0,3,5,0,4,2,2,0,5,4,6,0, 2,5,0,0,0,4,6,0,2,4,0,0,0,4,7,0,
        0,6,0,0,3,3,3,0,2,0,2,0,4,4,4,0, 2,6,0,0,4,4,4,0,2,5,2,0,0,5,0,0,
        2,6,2,0,3,3,3,0,2,2,2,0,4,4,4,0, 2,5,0,0,4,4,4,0,2,4,2,0,4,4,4,0,
        2,6,0,0,3,3,5,0,2,2,2,0,4,4,6,0, 2,5,0,0,0,4,6,0,2,4,0,0,0,4,7,0,
        2,6,0,0,3,3,5,0,2,2,2,2,4,4,6,0, 2,5,0,0,0,4,6,0,2,4,0,0,0,4,7,0,
    ];
    for op in 0..=255usize {
        if table[op] == 0 {
            continue;
        }
        let mut ram = Ram::new();
        ram.0[0x0400] = op as u8;
        ram.0[0x0401] = 0x10; // operands chosen so nothing crosses a page
        ram.0[0x0402] = 0x30;
        ram.0[0x10] = 0x00;
        ram.0[0x11] = 0x30;
        let mut c = Cpu::new();
        c.pc = 0x0400;
        c.p = cpu::U | cpu::Z | cpu::C | cpu::N | cpu::V; // branches below are not taken
        if OPS[op].1 == Mode::Rel {
            c.p = if matches!(op, 0x10 | 0x50 | 0x90 | 0xD0) { 0xFF } else { cpu::U };
        }
        c.step(&mut ram);
        assert_eq!(c.cycles, table[op] as u64, "opcode {op:02x} {:?}", OPS[op]);
    }
}

#[test]
fn page_cross_and_branch_penalties() {
    let cyc = |src: &str, x: u8, y: u8| {
        let img = assemble(src).unwrap();
        let mut ram = Ram::new();
        ram.0.copy_from_slice(&img.mem);
        let mut c = Cpu::new();
        c.pc = img.ranges[0].0;
        c.x = x;
        c.y = y;
        c.step(&mut ram);
        c.cycles
    };
    assert_eq!(cyc(".org $200\n lda $20f0,x", 0x0f, 0), 4);
    assert_eq!(cyc(".org $200\n lda $20f0,x", 0x10, 0), 5);
    assert_eq!(cyc(".org $200\n sta $20f0,x", 0x00, 0), 5);
    assert_eq!(cyc(".org $200\n ldx #0\n", 0, 0), 2);
    assert_eq!(cyc(".org $200\n beq *+$10", 0, 0), 2); // not taken (Z clear after Cpu::new)
    assert_eq!(cyc(".org $2f0\n bne *+$20", 0, 0), 4); // taken, crosses page
    assert_eq!(cyc(".org $200\n bne *+$20", 0, 0), 3); // taken, same page
}

#[test]
fn ram_bus_round_trip() {
    let mut r = Ram::new();
    r.write(0xBEEF, 0x42);
    assert_eq!(r.read(0xBEEF), 0x42);
}
