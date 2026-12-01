//! The full 256-entry NMOS 6502 opcode matrix, shared by the CPU core,
//! the assembler and the disassembler.

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Mode {
    Imp, // implied
    Acc, // accumulator  (ASL A)
    Imm, // #$nn
    Zp,  // $nn
    Zpx, // $nn,X
    Zpy, // $nn,Y
    Abs, // $nnnn
    Abx, // $nnnn,X
    Aby, // $nnnn,Y
    Ind, // ($nnnn)        JMP only
    Izx, // ($nn,X)
    Izy, // ($nn),Y
    Rel, // branch offset
}

impl Mode {
    /// Number of operand bytes following the opcode.
    pub fn operand_len(self) -> u16 {
        use Mode::*;
        match self {
            Imp | Acc => 0,
            Imm | Zp | Zpx | Zpy | Izx | Izy | Rel => 1,
            Abs | Abx | Aby | Ind => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[rustfmt::skip]
pub enum Mn {
    // documented
    ADC, AND, ASL, BCC, BCS, BEQ, BIT, BMI, BNE, BPL, BRK, BVC, BVS, CLC,
    CLD, CLI, CLV, CMP, CPX, CPY, DEC, DEX, DEY, EOR, INC, INX, INY, JMP,
    JSR, LDA, LDX, LDY, LSR, NOP, ORA, PHA, PHP, PLA, PLP, ROL, ROR, RTI,
    RTS, SBC, SEC, SED, SEI, STA, STX, STY, TAX, TAY, TSX, TXA, TXS, TYA,
    // undocumented ("illegal") NMOS opcodes
    SLO, RLA, SRE, RRA, SAX, LAX, DCP, ISC, ANC, ALR, ARR, ANE, LXA, SBX,
    LAS, SHA, SHX, SHY, TAS, JAM,
}

impl Mn {
    pub fn name(self) -> &'static str {
        // Debug formatting of a fieldless enum is its identifier.
        NAMES[self as usize]
    }
    pub fn from_name(s: &str) -> Option<Mn> {
        let up = s.to_ascii_uppercase();
        // common aliases used by other assemblers
        let up = match up.as_str() {
            "ISB" | "INS" => "ISC",
            "ASR" => "ALR",
            "XAA" => "ANE",
            "AXS" => "SBX",
            "LAR" => "LAS",
            "AHX" | "AXA" => "SHA",
            "SXA" | "XAS" => "SHX",
            "SYA" | "SAY" => "SHY",
            "XAS_" | "SHS" => "TAS",
            "KIL" | "HLT" => "JAM",
            "AXR" => "ARR",
            "AAX" => "SAX",
            "DCM" => "DCP",
            other => other,
        };
        ALL_MN.iter().copied().find(|m| m.name() == up)
    }
    pub fn is_branch(self) -> bool {
        matches!(self, Mn::BCC | Mn::BCS | Mn::BEQ | Mn::BMI | Mn::BNE | Mn::BPL | Mn::BVC | Mn::BVS)
    }
    /// True for opcodes outside the documented MOS instruction set.
    pub fn is_illegal(self) -> bool {
        (self as usize) >= (Mn::SLO as usize)
    }
}

#[rustfmt::skip]
const NAMES: [&str; 76] = [
    "ADC","AND","ASL","BCC","BCS","BEQ","BIT","BMI","BNE","BPL","BRK","BVC","BVS","CLC",
    "CLD","CLI","CLV","CMP","CPX","CPY","DEC","DEX","DEY","EOR","INC","INX","INY","JMP",
    "JSR","LDA","LDX","LDY","LSR","NOP","ORA","PHA","PHP","PLA","PLP","ROL","ROR","RTI",
    "RTS","SBC","SEC","SED","SEI","STA","STX","STY","TAX","TAY","TSX","TXA","TXS","TYA",
    "SLO","RLA","SRE","RRA","SAX","LAX","DCP","ISC","ANC","ALR","ARR","ANE","LXA","SBX",
    "LAS","SHA","SHX","SHY","TAS","JAM",
];

#[rustfmt::skip]
pub const ALL_MN: [Mn; 76] = {
    use Mn::*;
    [ADC, AND, ASL, BCC, BCS, BEQ, BIT, BMI, BNE, BPL, BRK, BVC, BVS, CLC,
     CLD, CLI, CLV, CMP, CPX, CPY, DEC, DEX, DEY, EOR, INC, INX, INY, JMP,
     JSR, LDA, LDX, LDY, LSR, NOP, ORA, PHA, PHP, PLA, PLP, ROL, ROR, RTI,
     RTS, SBC, SEC, SED, SEI, STA, STX, STY, TAX, TAY, TSX, TXA, TXS, TYA,
     SLO, RLA, SRE, RRA, SAX, LAX, DCP, ISC, ANC, ALR, ARR, ANE, LXA, SBX,
     LAS, SHA, SHX, SHY, TAS, JAM]
};

#[rustfmt::skip]
pub const OPS: [(Mn, Mode); 256] = {
    use Mn::*; use Mode::*;
    [
    // 0x00
    (BRK,Imp),(ORA,Izx),(JAM,Imp),(SLO,Izx),(NOP,Zp ),(ORA,Zp ),(ASL,Zp ),(SLO,Zp ),
    (PHP,Imp),(ORA,Imm),(ASL,Acc),(ANC,Imm),(NOP,Abs),(ORA,Abs),(ASL,Abs),(SLO,Abs),
    // 0x10
    (BPL,Rel),(ORA,Izy),(JAM,Imp),(SLO,Izy),(NOP,Zpx),(ORA,Zpx),(ASL,Zpx),(SLO,Zpx),
    (CLC,Imp),(ORA,Aby),(NOP,Imp),(SLO,Aby),(NOP,Abx),(ORA,Abx),(ASL,Abx),(SLO,Abx),
    // 0x20
    (JSR,Abs),(AND,Izx),(JAM,Imp),(RLA,Izx),(BIT,Zp ),(AND,Zp ),(ROL,Zp ),(RLA,Zp ),
    (PLP,Imp),(AND,Imm),(ROL,Acc),(ANC,Imm),(BIT,Abs),(AND,Abs),(ROL,Abs),(RLA,Abs),
    // 0x30
    (BMI,Rel),(AND,Izy),(JAM,Imp),(RLA,Izy),(NOP,Zpx),(AND,Zpx),(ROL,Zpx),(RLA,Zpx),
    (SEC,Imp),(AND,Aby),(NOP,Imp),(RLA,Aby),(NOP,Abx),(AND,Abx),(ROL,Abx),(RLA,Abx),
    // 0x40
    (RTI,Imp),(EOR,Izx),(JAM,Imp),(SRE,Izx),(NOP,Zp ),(EOR,Zp ),(LSR,Zp ),(SRE,Zp ),
    (PHA,Imp),(EOR,Imm),(LSR,Acc),(ALR,Imm),(JMP,Abs),(EOR,Abs),(LSR,Abs),(SRE,Abs),
    // 0x50
    (BVC,Rel),(EOR,Izy),(JAM,Imp),(SRE,Izy),(NOP,Zpx),(EOR,Zpx),(LSR,Zpx),(SRE,Zpx),
    (CLI,Imp),(EOR,Aby),(NOP,Imp),(SRE,Aby),(NOP,Abx),(EOR,Abx),(LSR,Abx),(SRE,Abx),
    // 0x60
    (RTS,Imp),(ADC,Izx),(JAM,Imp),(RRA,Izx),(NOP,Zp ),(ADC,Zp ),(ROR,Zp ),(RRA,Zp ),
    (PLA,Imp),(ADC,Imm),(ROR,Acc),(ARR,Imm),(JMP,Ind),(ADC,Abs),(ROR,Abs),(RRA,Abs),
    // 0x70
    (BVS,Rel),(ADC,Izy),(JAM,Imp),(RRA,Izy),(NOP,Zpx),(ADC,Zpx),(ROR,Zpx),(RRA,Zpx),
    (SEI,Imp),(ADC,Aby),(NOP,Imp),(RRA,Aby),(NOP,Abx),(ADC,Abx),(ROR,Abx),(RRA,Abx),
    // 0x80
    (NOP,Imm),(STA,Izx),(NOP,Imm),(SAX,Izx),(STY,Zp ),(STA,Zp ),(STX,Zp ),(SAX,Zp ),
    (DEY,Imp),(NOP,Imm),(TXA,Imp),(ANE,Imm),(STY,Abs),(STA,Abs),(STX,Abs),(SAX,Abs),
    // 0x90
    (BCC,Rel),(STA,Izy),(JAM,Imp),(SHA,Izy),(STY,Zpx),(STA,Zpx),(STX,Zpy),(SAX,Zpy),
    (TYA,Imp),(STA,Aby),(TXS,Imp),(TAS,Aby),(SHY,Abx),(STA,Abx),(SHX,Aby),(SHA,Aby),
    // 0xA0
    (LDY,Imm),(LDA,Izx),(LDX,Imm),(LAX,Izx),(LDY,Zp ),(LDA,Zp ),(LDX,Zp ),(LAX,Zp ),
    (TAY,Imp),(LDA,Imm),(TAX,Imp),(LXA,Imm),(LDY,Abs),(LDA,Abs),(LDX,Abs),(LAX,Abs),
    // 0xB0
    (BCS,Rel),(LDA,Izy),(JAM,Imp),(LAX,Izy),(LDY,Zpx),(LDA,Zpx),(LDX,Zpy),(LAX,Zpy),
    (CLV,Imp),(LDA,Aby),(TSX,Imp),(LAS,Aby),(LDY,Abx),(LDA,Abx),(LDX,Aby),(LAX,Aby),
    // 0xC0
    (CPY,Imm),(CMP,Izx),(NOP,Imm),(DCP,Izx),(CPY,Zp ),(CMP,Zp ),(DEC,Zp ),(DCP,Zp ),
    (INY,Imp),(CMP,Imm),(DEX,Imp),(SBX,Imm),(CPY,Abs),(CMP,Abs),(DEC,Abs),(DCP,Abs),
    // 0xD0
    (BNE,Rel),(CMP,Izy),(JAM,Imp),(DCP,Izy),(NOP,Zpx),(CMP,Zpx),(DEC,Zpx),(DCP,Zpx),
    (CLD,Imp),(CMP,Aby),(NOP,Imp),(DCP,Aby),(NOP,Abx),(CMP,Abx),(DEC,Abx),(DCP,Abx),
    // 0xE0
    (CPX,Imm),(SBC,Izx),(NOP,Imm),(ISC,Izx),(CPX,Zp ),(SBC,Zp ),(INC,Zp ),(ISC,Zp ),
    (INX,Imp),(SBC,Imm),(NOP,Imp),(SBC,Imm),(CPX,Abs),(SBC,Abs),(INC,Abs),(ISC,Abs),
    // 0xF0
    (BEQ,Rel),(SBC,Izy),(JAM,Imp),(ISC,Izy),(NOP,Zpx),(SBC,Zpx),(INC,Zpx),(ISC,Zpx),
    (SED,Imp),(SBC,Aby),(NOP,Imp),(ISC,Aby),(NOP,Abx),(SBC,Abx),(INC,Abx),(ISC,Abx),
    ]
};

/// Preferred opcode for assembling `(mn, mode)`: documented encodings win over
/// the duplicate undocumented ones (e.g. SBC #imm is $E9, not $EB).
pub fn encode(mn: Mn, mode: Mode) -> Option<u8> {
    let mut found = None;
    for (i, &(m, md)) in OPS.iter().enumerate() {
        if m == mn && md == mode {
            // first match in table order, but prefer the canonical NOP $EA
            if mn == Mn::NOP && mode == Mode::Imp {
                return Some(0xEA);
            }
            if mn == Mn::SBC && mode == Mode::Imm {
                return Some(0xE9);
            }
            if found.is_none() {
                found = Some(i as u8);
            }
        }
    }
    found
}
