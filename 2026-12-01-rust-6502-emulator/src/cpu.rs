//! A bus-cycle-exact NMOS 6502 core.
//!
//! Every clock cycle of a real 6502 performs exactly one bus access (a read
//! or a write), including the "useless" dummy reads and dummy writes the chip
//! does while it is busy computing an address. This core reproduces that
//! stream access for access: `Cpu::cycles` is incremented once per bus call,
//! so instruction timing (page-crossing penalties, taken branches, RMW double
//! writes) falls out of the bus traffic instead of a lookup table.

use crate::ops::{Mn, Mode, OPS};

pub trait Bus {
    fn read(&mut self, addr: u16) -> u8;
    fn write(&mut self, addr: u16, val: u8);
}

/// Flag bits of the P register.
pub const C: u8 = 0x01;
pub const Z: u8 = 0x02;
pub const I: u8 = 0x04;
pub const D: u8 = 0x08;
pub const B: u8 = 0x10;
pub const U: u8 = 0x20;
pub const V: u8 = 0x40;
pub const N: u8 = 0x80;

/// Magic constant of the unstable ANE ($8B) and LXA ($AB) opcodes. On real
/// silicon it varies with chip, temperature and the phase of the moon; $EE is
/// the value most NMOS parts show and the one the SingleStepTests data uses.
pub const MAGIC: u8 = 0xEE;

#[derive(Clone, Debug, Default)]
pub struct Cpu {
    pub a: u8,
    pub x: u8,
    pub y: u8,
    pub s: u8,
    pub p: u8,
    pub pc: u16,
    /// Total bus cycles executed.
    pub cycles: u64,
    /// Set after a JAM opcode; the real chip stops fetching instructions.
    pub jammed: bool,
    /// Level-triggered IRQ input (true = asserted).
    pub irq_line: bool,
    pub nmi_pending: bool,
}

impl Cpu {
    pub fn new() -> Self {
        Cpu { s: 0xFD, p: U | I, ..Default::default() }
    }

    /// RESET sequence: 7 cycles, ends with PC loaded from $FFFC.
    pub fn reset<Bs: Bus>(&mut self, bus: &mut Bs) {
        self.rd(bus, self.pc);
        self.rd(bus, self.pc);
        // three suppressed pushes: the stack pointer still decrements
        for _ in 0..3 {
            self.rd(bus, 0x100 | self.s as u16);
            self.s = self.s.wrapping_sub(1);
        }
        self.p |= I | U;
        let lo = self.rd(bus, 0xFFFC);
        let hi = self.rd(bus, 0xFFFD);
        self.pc = u16::from_le_bytes([lo, hi]);
        self.jammed = false;
    }

    /// Edge-triggered NMI request; serviced before the next instruction.
    pub fn nmi(&mut self) {
        self.nmi_pending = true;
    }

    #[inline(always)]
    fn rd<Bs: Bus>(&mut self, bus: &mut Bs, addr: u16) -> u8 {
        self.cycles += 1;
        bus.read(addr)
    }
    #[inline(always)]
    fn wr<Bs: Bus>(&mut self, bus: &mut Bs, addr: u16, v: u8) {
        self.cycles += 1;
        bus.write(addr, v)
    }
    #[inline(always)]
    fn fetch<Bs: Bus>(&mut self, bus: &mut Bs) -> u8 {
        let v = self.rd(bus, self.pc);
        self.pc = self.pc.wrapping_add(1);
        v
    }
    #[inline(always)]
    fn push<Bs: Bus>(&mut self, bus: &mut Bs, v: u8) {
        self.wr(bus, 0x100 | self.s as u16, v);
        self.s = self.s.wrapping_sub(1);
    }
    #[inline(always)]
    fn pull<Bs: Bus>(&mut self, bus: &mut Bs) -> u8 {
        self.s = self.s.wrapping_add(1);
        self.rd(bus, 0x100 | self.s as u16)
    }
    #[inline(always)]
    fn nz(&mut self, v: u8) {
        self.p = (self.p & !(N | Z)) | (v & N) | if v == 0 { Z } else { 0 };
    }
    #[inline(always)]
    fn set(&mut self, flag: u8, on: bool) {
        if on {
            self.p |= flag
        } else {
            self.p &= !flag
        }
    }

    /// Effective address for an instruction that only *reads* its operand:
    /// indexed modes pay the extra (dummy-read) cycle only on a page cross.
    fn ea_read<Bs: Bus>(&mut self, bus: &mut Bs, mode: Mode) -> u16 {
        self.ea(bus, mode, false)
    }
    /// Effective address for stores and read-modify-write: indexed modes
    /// always spend the fix-up cycle, reading from the not-yet-carried address.
    fn ea_write<Bs: Bus>(&mut self, bus: &mut Bs, mode: Mode) -> u16 {
        self.ea(bus, mode, true)
    }

    #[inline(always)]
    fn ea<Bs: Bus>(&mut self, bus: &mut Bs, mode: Mode, always_fix: bool) -> u16 {
        match mode {
            Mode::Zp => self.fetch(bus) as u16,
            Mode::Zpx | Mode::Zpy => {
                let base = self.fetch(bus);
                self.rd(bus, base as u16); // dummy read while adding the index
                let idx = if mode == Mode::Zpx { self.x } else { self.y };
                base.wrapping_add(idx) as u16
            }
            Mode::Abs => {
                let lo = self.fetch(bus);
                let hi = self.fetch(bus);
                u16::from_le_bytes([lo, hi])
            }
            Mode::Abx | Mode::Aby => {
                let lo = self.fetch(bus);
                let hi = self.fetch(bus);
                let idx = if mode == Mode::Abx { self.x } else { self.y };
                self.indexed(bus, lo, hi, idx, always_fix)
            }
            Mode::Izx => {
                let ptr = self.fetch(bus);
                self.rd(bus, ptr as u16);
                let p = ptr.wrapping_add(self.x);
                let lo = self.rd(bus, p as u16);
                let hi = self.rd(bus, p.wrapping_add(1) as u16);
                u16::from_le_bytes([lo, hi])
            }
            Mode::Izy => {
                let ptr = self.fetch(bus);
                let lo = self.rd(bus, ptr as u16);
                let hi = self.rd(bus, ptr.wrapping_add(1) as u16);
                self.indexed(bus, lo, hi, self.y, always_fix)
            }
            _ => unreachable!("no effective address for {:?}", mode),
        }
    }

    #[inline(always)]
    fn indexed<Bs: Bus>(&mut self, bus: &mut Bs, lo: u8, hi: u8, idx: u8, always_fix: bool) -> u16 {
        let (l, carry) = lo.overflowing_add(idx);
        let wrong = u16::from_le_bytes([l, hi]);
        if carry || always_fix {
            self.rd(bus, wrong); // the CPU reads before it has fixed the high byte
        }
        wrong.wrapping_add(if carry { 0x100 } else { 0 })
    }

    fn adc(&mut self, m: u8) {
        let a = self.a;
        let c = (self.p & C) as u16;
        let bin = a as u16 + m as u16 + c;
        if self.p & D == 0 {
            self.set(C, bin > 0xFF);
            self.set(V, (!(a ^ m) & (a ^ bin as u8) & 0x80) != 0);
            self.a = bin as u8;
            self.nz(self.a);
        } else {
            // NMOS decimal mode: Z from the binary sum, N and V from the
            // half-adjusted intermediate, C and the result from full BCD.
            let mut al = (a & 0x0F) as u16 + (m & 0x0F) as u16 + c;
            if al >= 0x0A {
                al = ((al + 6) & 0x0F) + 0x10;
            }
            let mut r = (a & 0xF0) as u16 + (m & 0xF0) as u16 + al;
            self.set(Z, bin as u8 == 0);
            self.set(N, r & 0x80 != 0);
            self.set(V, (!(a ^ m) & (a ^ r as u8) & 0x80) != 0);
            if r >= 0xA0 {
                r += 0x60;
            }
            self.set(C, r >= 0x100);
            self.a = r as u8;
        }
    }

    fn sbc(&mut self, m: u8) {
        let a = self.a;
        let borrow = 1 - (self.p & C) as i16;
        let bin = a as i16 - m as i16 - borrow;
        // all flags come from the binary subtraction, even in decimal mode
        self.set(C, bin >= 0);
        self.set(V, ((a ^ m) & (a ^ bin as u8) & 0x80) != 0);
        self.nz(bin as u8);
        if self.p & D == 0 {
            self.a = bin as u8;
        } else {
            let mut al = (a & 0x0F) as i16 - (m & 0x0F) as i16 - borrow;
            if al < 0 {
                al = ((al - 6) & 0x0F) - 0x10;
            }
            let mut r = (a & 0xF0) as i16 - (m & 0xF0) as i16 + al;
            if r < 0 {
                r -= 0x60;
            }
            self.a = r as u8;
        }
    }

    fn cmp(&mut self, reg: u8, m: u8) {
        let r = reg.wrapping_sub(m);
        self.set(C, reg >= m);
        self.nz(r);
    }

    fn asl(&mut self, v: u8) -> u8 {
        self.set(C, v & 0x80 != 0);
        let r = v << 1;
        self.nz(r);
        r
    }
    fn lsr(&mut self, v: u8) -> u8 {
        self.set(C, v & 1 != 0);
        let r = v >> 1;
        self.nz(r);
        r
    }
    fn rol(&mut self, v: u8) -> u8 {
        let r = (v << 1) | (self.p & C);
        self.set(C, v & 0x80 != 0);
        self.nz(r);
        r
    }
    fn ror(&mut self, v: u8) -> u8 {
        let r = (v >> 1) | ((self.p & C) << 7);
        self.set(C, v & 1 != 0);
        self.nz(r);
        r
    }

    /// Apply the read-modify-write part of an RMW opcode (documented or not).
    fn rmw_op(&mut self, mn: Mn, v: u8) -> u8 {
        match mn {
            Mn::ASL => self.asl(v),
            Mn::LSR => self.lsr(v),
            Mn::ROL => self.rol(v),
            Mn::ROR => self.ror(v),
            Mn::INC => {
                let r = v.wrapping_add(1);
                self.nz(r);
                r
            }
            Mn::DEC => {
                let r = v.wrapping_sub(1);
                self.nz(r);
                r
            }
            Mn::SLO => {
                let r = self.asl(v);
                self.a |= r;
                self.nz(self.a);
                r
            }
            Mn::RLA => {
                let r = self.rol(v);
                self.a &= r;
                self.nz(self.a);
                r
            }
            Mn::SRE => {
                let r = self.lsr(v);
                self.a ^= r;
                self.nz(self.a);
                r
            }
            Mn::RRA => {
                let r = self.ror(v);
                self.adc(r);
                r
            }
            Mn::DCP => {
                let r = v.wrapping_sub(1);
                self.cmp(self.a, r);
                r
            }
            Mn::ISC => {
                let r = v.wrapping_add(1);
                self.sbc(r);
                r
            }
            _ => unreachable!(),
        }
    }

    /// Instructions whose only use of the operand is reading one byte.
    fn read_op(&mut self, mn: Mn, m: u8) {
        match mn {
            Mn::LDA => {
                self.a = m;
                self.nz(m)
            }
            Mn::LDX => {
                self.x = m;
                self.nz(m)
            }
            Mn::LDY => {
                self.y = m;
                self.nz(m)
            }
            Mn::LAX => {
                self.a = m;
                self.x = m;
                self.nz(m)
            }
            Mn::ORA => {
                self.a |= m;
                self.nz(self.a)
            }
            Mn::AND => {
                self.a &= m;
                self.nz(self.a)
            }
            Mn::EOR => {
                self.a ^= m;
                self.nz(self.a)
            }
            Mn::ADC => self.adc(m),
            Mn::SBC => self.sbc(m),
            Mn::CMP => self.cmp(self.a, m),
            Mn::CPX => self.cmp(self.x, m),
            Mn::CPY => self.cmp(self.y, m),
            Mn::BIT => {
                self.p = (self.p & !(N | V)) | (m & (N | V));
                self.set(Z, self.a & m == 0);
            }
            Mn::NOP => {}
            Mn::ANC => {
                self.a &= m;
                self.nz(self.a);
                self.set(C, self.a & 0x80 != 0);
            }
            Mn::ALR => {
                self.a &= m;
                self.a = self.lsr(self.a);
            }
            Mn::ARR => self.arr(m),
            Mn::ANE => {
                self.a = (self.a | MAGIC) & self.x & m;
                self.nz(self.a);
            }
            Mn::LXA => {
                self.a = (self.a | MAGIC) & m;
                self.x = self.a;
                self.nz(self.a);
            }
            Mn::SBX => {
                let ax = self.a & self.x;
                self.set(C, ax >= m);
                self.x = ax.wrapping_sub(m);
                self.nz(self.x);
            }
            Mn::LAS => {
                let v = m & self.s;
                self.a = v;
                self.x = v;
                self.s = v;
                self.nz(v);
            }
            _ => unreachable!("{:?} is not a read op", mn),
        }
    }

    /// ARR: AND #imm then ROR A, with the adder's flag side effects.
    fn arr(&mut self, m: u8) {
        let t = self.a & m;
        let cin = self.p & C;
        let r = (t >> 1) | (cin << 7);
        if self.p & D == 0 {
            self.a = r;
            self.nz(r);
            self.set(C, r & 0x40 != 0);
            self.set(V, ((r >> 6) ^ (r >> 5)) & 1 != 0);
        } else {
            let (ah, al) = (t >> 4, t & 0x0F);
            self.set(N, cin != 0);
            self.set(Z, r == 0);
            self.set(V, (t ^ r) & 0x40 != 0);
            let mut r = r;
            if al + (al & 1) > 5 {
                r = (r & 0xF0) | (r.wrapping_add(6) & 0x0F);
            }
            let carry = ah + (ah & 1) > 5;
            self.set(C, carry);
            if carry {
                r = r.wrapping_add(0x60);
            }
            self.a = r;
        }
    }

    /// The SHA/SHX/SHY/TAS family: store `val & (H+1)`, where H is the high
    /// byte of the *base* address. If indexing crossed a page, the chip's
    /// internal bus conflict replaces the high address byte with the value.
    fn sh_store<Bs: Bus>(&mut self, bus: &mut Bs, mode: Mode, val: u8, idx: u8) {
        let (lo, hi) = match mode {
            Mode::Abx | Mode::Aby => {
                let lo = self.fetch(bus);
                let hi = self.fetch(bus);
                (lo, hi)
            }
            Mode::Izy => {
                let ptr = self.fetch(bus);
                let lo = self.rd(bus, ptr as u16);
                let hi = self.rd(bus, ptr.wrapping_add(1) as u16);
                (lo, hi)
            }
            _ => unreachable!(),
        };
        let (l, carry) = lo.overflowing_add(idx);
        self.rd(bus, u16::from_le_bytes([l, hi]));
        let v = val & hi.wrapping_add(1);
        let h = if carry { v } else { hi };
        self.wr(bus, u16::from_le_bytes([l, h]), v);
    }

    fn interrupt<Bs: Bus>(&mut self, bus: &mut Bs, vector: u16) {
        self.rd(bus, self.pc);
        self.rd(bus, self.pc);
        self.push(bus, (self.pc >> 8) as u8);
        self.push(bus, self.pc as u8);
        self.push(bus, (self.p & !B) | U);
        self.p |= I;
        let lo = self.rd(bus, vector);
        let hi = self.rd(bus, vector + 1);
        self.pc = u16::from_le_bytes([lo, hi]);
    }

    /// Execute one instruction (or service one pending interrupt).
    pub fn step<Bs: Bus>(&mut self, bus: &mut Bs) {
        if self.jammed {
            self.rd(bus, 0xFFFF);
            return;
        }
        if self.nmi_pending {
            self.nmi_pending = false;
            self.interrupt(bus, 0xFFFA);
            return;
        }
        if self.irq_line && self.p & I == 0 {
            self.interrupt(bus, 0xFFFE);
            return;
        }

        let op = self.fetch(bus);
        let (mn, mode) = OPS[op as usize];
        use Mn::*;
        match mn {
            // ---- loads, ALU and other pure reads -------------------------
            LDA | LDX | LDY | LAX | ORA | AND | EOR | ADC | SBC | CMP | CPX | CPY | BIT | NOP
            | ANC | ALR | ARR | ANE | LXA | SBX | LAS => {
                let m = match mode {
                    Mode::Imp => {
                        self.rd(bus, self.pc); // single-byte NOPs still read the next byte
                        return;
                    }
                    Mode::Imm => self.fetch(bus),
                    _ => {
                        let a = self.ea_read(bus, mode);
                        self.rd(bus, a)
                    }
                };
                self.read_op(mn, m);
            }

            // ---- stores --------------------------------------------------
            STA | STX | STY | SAX => {
                let a = self.ea_write(bus, mode);
                let v = match mn {
                    STA => self.a,
                    STX => self.x,
                    STY => self.y,
                    _ => self.a & self.x,
                };
                self.wr(bus, a, v);
            }
            SHA => self.sh_store(bus, mode, self.a & self.x, self.y),
            SHX => self.sh_store(bus, mode, self.x, self.y),
            SHY => self.sh_store(bus, mode, self.y, self.x),
            TAS => {
                self.s = self.a & self.x;
                self.sh_store(bus, mode, self.s, self.y)
            }

            // ---- read-modify-write ---------------------------------------
            ASL | LSR | ROL | ROR | INC | DEC | SLO | RLA | SRE | RRA | DCP | ISC => {
                if mode == Mode::Acc {
                    self.rd(bus, self.pc);
                    self.a = self.rmw_op(mn, self.a);
                } else {
                    let a = self.ea_write(bus, mode);
                    let v = self.rd(bus, a);
                    self.wr(bus, a, v); // the famous double write
                    let r = self.rmw_op(mn, v);
                    self.wr(bus, a, r);
                }
            }

            // ---- branches ------------------------------------------------
            BPL | BMI | BVC | BVS | BCC | BCS | BNE | BEQ => {
                let off = self.fetch(bus) as i8;
                let take = match mn {
                    BPL => self.p & N == 0,
                    BMI => self.p & N != 0,
                    BVC => self.p & V == 0,
                    BVS => self.p & V != 0,
                    BCC => self.p & C == 0,
                    BCS => self.p & C != 0,
                    BNE => self.p & Z == 0,
                    _ => self.p & Z != 0,
                };
                if take {
                    self.rd(bus, self.pc);
                    let target = self.pc.wrapping_add(off as u16);
                    if target & 0xFF00 != self.pc & 0xFF00 {
                        self.rd(bus, (self.pc & 0xFF00) | (target & 0x00FF));
                    }
                    self.pc = target;
                }
            }

            // ---- flags and register transfers ----------------------------
            CLC | SEC | CLI | SEI | CLV | CLD | SED | TAX | TAY | TXA | TYA | TSX | TXS | INX
            | INY | DEX | DEY => {
                self.rd(bus, self.pc);
                match mn {
                    CLC => self.p &= !C,
                    SEC => self.p |= C,
                    CLI => self.p &= !I,
                    SEI => self.p |= I,
                    CLV => self.p &= !V,
                    CLD => self.p &= !D,
                    SED => self.p |= D,
                    TAX => {
                        self.x = self.a;
                        self.nz(self.x)
                    }
                    TAY => {
                        self.y = self.a;
                        self.nz(self.y)
                    }
                    TXA => {
                        self.a = self.x;
                        self.nz(self.a)
                    }
                    TYA => {
                        self.a = self.y;
                        self.nz(self.a)
                    }
                    TSX => {
                        self.x = self.s;
                        self.nz(self.x)
                    }
                    TXS => self.s = self.x,
                    INX => {
                        self.x = self.x.wrapping_add(1);
                        self.nz(self.x)
                    }
                    INY => {
                        self.y = self.y.wrapping_add(1);
                        self.nz(self.y)
                    }
                    DEX => {
                        self.x = self.x.wrapping_sub(1);
                        self.nz(self.x)
                    }
                    _ => {
                        self.y = self.y.wrapping_sub(1);
                        self.nz(self.y)
                    }
                }
            }

            // ---- stack ---------------------------------------------------
            PHA => {
                self.rd(bus, self.pc);
                self.push(bus, self.a);
            }
            PHP => {
                self.rd(bus, self.pc);
                self.push(bus, self.p | B | U);
            }
            PLA => {
                self.rd(bus, self.pc);
                self.rd(bus, 0x100 | self.s as u16);
                self.a = self.pull(bus);
                self.nz(self.a);
            }
            PLP => {
                self.rd(bus, self.pc);
                self.rd(bus, 0x100 | self.s as u16);
                let v = self.pull(bus);
                self.p = (v & !B) | U;
            }

            // ---- control flow --------------------------------------------
            JMP => {
                let lo = self.fetch(bus);
                let hi = self.fetch(bus);
                if mode == Mode::Abs {
                    self.pc = u16::from_le_bytes([lo, hi]);
                } else {
                    // JMP ($xxFF) famously fetches the high byte from $xx00
                    let plo = self.rd(bus, u16::from_le_bytes([lo, hi]));
                    let phi = self.rd(bus, u16::from_le_bytes([lo.wrapping_add(1), hi]));
                    self.pc = u16::from_le_bytes([plo, phi]);
                }
            }
            JSR => {
                let lo = self.fetch(bus);
                self.rd(bus, 0x100 | self.s as u16);
                self.push(bus, (self.pc >> 8) as u8);
                self.push(bus, self.pc as u8);
                // the high byte is fetched last, after the pushes
                let hi = self.rd(bus, self.pc);
                self.pc = u16::from_le_bytes([lo, hi]);
            }
            RTS => {
                self.rd(bus, self.pc);
                self.rd(bus, 0x100 | self.s as u16);
                let lo = self.pull(bus);
                let hi = self.pull(bus);
                self.pc = u16::from_le_bytes([lo, hi]);
                self.rd(bus, self.pc);
                self.pc = self.pc.wrapping_add(1);
            }
            RTI => {
                self.rd(bus, self.pc);
                self.rd(bus, 0x100 | self.s as u16);
                let p = self.pull(bus);
                self.p = (p & !B) | U;
                let lo = self.pull(bus);
                let hi = self.pull(bus);
                self.pc = u16::from_le_bytes([lo, hi]);
            }
            BRK => {
                self.fetch(bus); // signature byte, skipped
                self.push(bus, (self.pc >> 8) as u8);
                self.push(bus, self.pc as u8);
                self.push(bus, self.p | B | U);
                self.p |= I;
                let lo = self.rd(bus, 0xFFFE);
                let hi = self.rd(bus, 0xFFFF);
                self.pc = u16::from_le_bytes([lo, hi]);
            }
            JAM => {
                // The chip locks up with its address bus parked on $FFFF/$FFFE.
                // This is the bus pattern of the first 11 cycles after a JAM.
                self.rd(bus, self.pc); // PC is not advanced past the next byte
                for a in [0xFFFF, 0xFFFE, 0xFFFE, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF] {
                    self.rd(bus, a);
                }
                self.jammed = true;
            }
        }
    }
}

/// Plain 64 KiB of RAM: the simplest possible bus.
pub struct Ram(pub Box<[u8; 65536]>);

impl Ram {
    pub fn new() -> Self {
        Ram(vec![0u8; 65536].into_boxed_slice().try_into().unwrap())
    }
}
impl Default for Ram {
    fn default() -> Self {
        Self::new()
    }
}
impl Bus for Ram {
    #[inline(always)]
    fn read(&mut self, addr: u16) -> u8 {
        self.0[addr as usize]
    }
    #[inline(always)]
    fn write(&mut self, addr: u16, val: u8) {
        self.0[addr as usize] = val
    }
}
