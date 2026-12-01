//! A two-pass 6502 assembler and a disassembler that share the opcode matrix.
//!
//! Syntax (ca65/64tass flavoured):
//!   label:        global label          @loop:   local label (scoped to the last global)
//!   NAME = expr   constant              .org / .byte / .word / .text / .fill / .align
//!   lda #<table   immediate low byte    lda #>table  immediate high byte
//!   lda (ptr),y   lda (ptr,x)  jmp (vec)  asl / asl a  rol zp,x  ...
//!   expressions:  $ff %1010 255 'c'  *  + - * / % & | ^ << >> ~  unary -  [ ] or ( )
//! Undocumented opcodes (lax, sax, dcp, isc, slo, ...) assemble too.

use crate::ops::{encode, Mn, Mode, OPS};
use std::collections::HashMap;

#[derive(Debug)]
pub struct Image {
    pub mem: Vec<u8>,
    /// (start, end-exclusive) ranges that were emitted, in source order
    pub ranges: Vec<(u16, u32)>,
    pub symbols: HashMap<String, i64>,
}

impl Image {
    pub fn bytes(&self, start: u16, end: u32) -> &[u8] {
        &self.mem[start as usize..end as usize]
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct AsmError {
    pub line: usize,
    pub msg: String,
}

impl std::fmt::Display for AsmError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "line {}: {}", self.line, self.msg)
    }
}

type R<T> = Result<T, String>;

// ---------------------------------------------------------------- expressions

#[derive(Clone, Debug, PartialEq)]
enum Tok {
    Num(i64),
    Id(String),
    Op(&'static str),
    Star, // either multiplication or the current PC, decided by the parser
}

fn tokenize(s: &str) -> R<Vec<Tok>> {
    let b = s.as_bytes();
    let mut i = 0;
    let mut out = Vec::new();
    while i < b.len() {
        let c = b[i];
        match c {
            b' ' | b'\t' => i += 1,
            b'$' => {
                let st = i + 1;
                i += 1;
                while i < b.len() && b[i].is_ascii_hexdigit() {
                    i += 1;
                }
                let t = &s[st..i];
                out.push(Tok::Num(i64::from_str_radix(t, 16).map_err(|_| format!("bad hex number '${t}'"))?));
            }
            b'%' if i + 1 < b.len() && (b[i + 1] == b'0' || b[i + 1] == b'1') && !matches!(out.last(), Some(Tok::Num(_)) | Some(Tok::Id(_))) => {
                let st = i + 1;
                i += 1;
                while i < b.len() && (b[i] == b'0' || b[i] == b'1') {
                    i += 1;
                }
                out.push(Tok::Num(i64::from_str_radix(&s[st..i], 2).unwrap()));
            }
            b'0'..=b'9' => {
                let st = i;
                while i < b.len() && b[i].is_ascii_digit() {
                    i += 1;
                }
                out.push(Tok::Num(s[st..i].parse().map_err(|_| "bad number")?));
            }
            b'\'' => {
                if i + 2 < b.len() && b[i + 2] == b'\'' {
                    out.push(Tok::Num(b[i + 1] as i64));
                    i += 3;
                } else {
                    return Err("bad character literal".into());
                }
            }
            b'@' | b'_' | b'a'..=b'z' | b'A'..=b'Z' | b'.' => {
                let st = i;
                i += 1;
                while i < b.len() && (b[i].is_ascii_alphanumeric() || b[i] == b'_' || b[i] == b'.' || b[i] == b'@') {
                    i += 1;
                }
                out.push(Tok::Id(s[st..i].to_string()));
            }
            b'*' => {
                out.push(Tok::Star);
                i += 1
            }
            _ => {
                let two = if i + 1 < b.len() { &s[i..i + 2] } else { "" };
                let op: &'static str = match two {
                    "<<" => "<<",
                    ">>" => ">>",
                    _ => match c {
                        b'+' => "+",
                        b'-' => "-",
                        b'/' => "/",
                        b'%' => "%",
                        b'&' => "&",
                        b'|' => "|",
                        b'^' => "^",
                        b'~' => "~",
                        b'<' => "<",
                        b'>' => ">",
                        b'(' => "(",
                        b')' => ")",
                        b'[' => "[",
                        b']' => "]",
                        _ => return Err(format!("unexpected character '{}'", c as char)),
                    },
                };
                i += op.len();
                out.push(Tok::Op(op));
            }
        }
    }
    Ok(out)
}

/// Evaluation context. `None` from eval means "contains an undefined symbol"
/// (allowed in pass 1).
struct Ctx<'a> {
    syms: &'a HashMap<String, i64>,
    scope: &'a str,
    pc: i64,
}

impl Ctx<'_> {
    fn resolve(&self, name: &str) -> String {
        if name.starts_with('@') {
            format!("{}{}", self.scope, name)
        } else {
            name.to_string()
        }
    }
}

struct ExprP<'a, 'b> {
    t: &'a [Tok],
    i: usize,
    cx: &'a Ctx<'b>,
}

impl ExprP<'_, '_> {
    fn peek(&self) -> Option<&Tok> {
        self.t.get(self.i)
    }
    fn bin(&mut self, level: usize) -> R<Option<i64>> {
        const LEVELS: [&[&str]; 6] = [&["|"], &["^"], &["&"], &["<<", ">>"], &["+", "-"], &["*", "/", "%"]];
        if level == LEVELS.len() {
            return self.unary();
        }
        let mut l = self.bin(level + 1)?;
        loop {
            let op = match self.peek() {
                Some(Tok::Op(o)) if LEVELS[level].contains(o) => *o,
                Some(Tok::Star) if level == 5 => "*",
                _ => return Ok(l),
            };
            self.i += 1;
            let r = self.bin(level + 1)?;
            l = match (l, r) {
                (Some(a), Some(b)) => Some(match op {
                    "|" => a | b,
                    "^" => a ^ b,
                    "&" => a & b,
                    "<<" => a << b,
                    ">>" => a >> b,
                    "+" => a + b,
                    "-" => a - b,
                    "*" => a * b,
                    "/" => {
                        if b == 0 {
                            return Err("division by zero".into());
                        }
                        a / b
                    }
                    _ => {
                        if b == 0 {
                            return Err("division by zero".into());
                        }
                        a % b
                    }
                }),
                _ => None,
            };
        }
    }
    fn unary(&mut self) -> R<Option<i64>> {
        match self.peek().cloned() {
            Some(Tok::Op("-")) => {
                self.i += 1;
                Ok(self.unary()?.map(|v| -v))
            }
            Some(Tok::Op("~")) => {
                self.i += 1;
                Ok(self.unary()?.map(|v| !v & 0xFFFF))
            }
            Some(Tok::Op("<")) => {
                self.i += 1;
                Ok(self.unary()?.map(|v| v & 0xFF))
            }
            Some(Tok::Op(">")) => {
                self.i += 1;
                Ok(self.unary()?.map(|v| (v >> 8) & 0xFF))
            }
            _ => self.atom(),
        }
    }
    fn atom(&mut self) -> R<Option<i64>> {
        let t = self.peek().cloned().ok_or("expression expected")?;
        self.i += 1;
        match t {
            Tok::Num(n) => Ok(Some(n)),
            Tok::Star => Ok(Some(self.cx.pc)),
            Tok::Id(name) => Ok(self.cx.syms.get(&self.cx.resolve(&name)).copied()),
            Tok::Op(o @ ("(" | "[")) => {
                let v = self.bin(0)?;
                let close = if o == "(" { ")" } else { "]" };
                if self.peek() != Some(&Tok::Op(close)) {
                    return Err(format!("missing '{close}'"));
                }
                self.i += 1;
                Ok(v)
            }
            t => Err(format!("unexpected {:?} in expression", t)),
        }
    }
}

fn eval(s: &str, cx: &Ctx) -> R<Option<i64>> {
    let t = tokenize(s)?;
    if t.is_empty() {
        return Err("empty expression".into());
    }
    let mut p = ExprP { t: &t, i: 0, cx };
    let v = p.bin(0)?;
    if p.i != t.len() {
        return Err(format!("junk after expression: '{}'", s.trim()));
    }
    Ok(v)
}

// ------------------------------------------------------------------ operands

#[derive(Debug, Clone, Copy, PartialEq)]
enum Shape {
    None,  // implied / accumulator
    Imm,   // #e
    Plain, // e        -> zp/abs/rel
    X,     // e,x
    Y,     // e,y
    Ind,   // (e)
    IndX,  // (e,x)
    IndY,  // (e),y
}

/// Index of the ')' matching the '(' at position 0, if any.
fn matching_paren(s: &str) -> Option<usize> {
    let mut depth = 0;
    for (i, c) in s.char_indices() {
        match c {
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if depth == 0 {
                    return Some(i);
                }
            }
            _ => {}
        }
    }
    None
}

fn split_operand(op: &str) -> (Shape, String) {
    let o = op.trim();
    if o.is_empty() || o.eq_ignore_ascii_case("a") {
        return (Shape::None, String::new());
    }
    if let Some(rest) = o.strip_prefix('#') {
        return (Shape::Imm, rest.trim().to_string());
    }
    let lower = o.to_ascii_lowercase();
    if o.starts_with('(') {
        if let Some(close) = matching_paren(o) {
            let inner = &o[1..close];
            let after = lower[close + 1..].replace(' ', "");
            let inner_l = inner.to_ascii_lowercase().replace(' ', "");
            if after.is_empty() && inner_l.ends_with(",x") {
                let e = inner.trim_end();
                return (Shape::IndX, e[..e.len() - 2].trim().to_string());
            }
            if after == ",y" {
                return (Shape::IndY, inner.trim().to_string());
            }
            if after.is_empty() {
                return (Shape::Ind, inner.trim().to_string());
            }
        }
    }
    let compact = lower.replace(' ', "");
    if compact.ends_with(",x") {
        let i = lower.rfind(',').unwrap();
        return (Shape::X, o[..i].trim().to_string());
    }
    if compact.ends_with(",y") {
        let i = lower.rfind(',').unwrap();
        return (Shape::Y, o[..i].trim().to_string());
    }
    (Shape::Plain, o.to_string())
}

fn has(mn: Mn, mode: Mode) -> bool {
    encode(mn, mode).is_some()
}

// ---------------------------------------------------------------- assembler

/// Remove a trailing ';' comment, ignoring semicolons inside quotes.
fn strip_comment(line: &str) -> &str {
    let mut in_str = false;
    let mut prev = ' ';
    for (i, c) in line.char_indices() {
        match c {
            '"' => in_str = !in_str,
            ';' if !in_str && !(prev == '\'' && line[i + 1..].starts_with('\'')) => return &line[..i],
            _ => {}
        }
        prev = c;
    }
    line
}

fn split_args(s: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut in_str = false;
    let mut depth = 0;
    let chars: Vec<char> = s.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        if c == '\'' && !in_str && i + 2 < chars.len() && chars[i + 2] == '\'' {
            cur.push_str(&chars[i..i + 3].iter().collect::<String>());
            i += 3;
            continue;
        }
        match c {
            '"' => {
                in_str = !in_str;
                cur.push(c)
            }
            '(' | '[' if !in_str => {
                depth += 1;
                cur.push(c)
            }
            ')' | ']' if !in_str => {
                depth -= 1;
                cur.push(c)
            }
            ',' if !in_str && depth == 0 => {
                out.push(cur.trim().to_string());
                cur.clear();
            }
            _ => cur.push(c),
        }
        i += 1;
    }
    if !cur.trim().is_empty() {
        out.push(cur.trim().to_string());
    }
    out
}

pub fn assemble(src: &str) -> Result<Image, AsmError> {
    let mut syms: HashMap<String, i64> = HashMap::new();
    // per-line addressing decision from pass 1, so pass 2 keeps sizes stable
    let mut decided: HashMap<usize, Mode> = HashMap::new();
    let mut img = Image { mem: vec![0; 65536], ranges: Vec::new(), symbols: HashMap::new() };
    for pass in 1..=2 {
        let mut pc: i64 = 0;
        let mut scope = String::new();
        let mut range_start: Option<i64> = None;
        let mut ranges: Vec<(u16, u32)> = Vec::new();
        for (ln, raw) in src.lines().enumerate() {
            let line_no = ln + 1;
            let fail = |m: String| AsmError { line: line_no, msg: m };
            let mut line = strip_comment(raw).trim();
            if line.is_empty() {
                continue;
            }
            // constant:  NAME = expr
            if let Some(eq) = line.find('=') {
                let name = line[..eq].trim();
                if !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '@') {
                    let full = if name.starts_with('@') { format!("{scope}{name}") } else { name.to_string() };
                    let cx = Ctx { syms: &syms, scope: &scope, pc };
                    match eval(&line[eq + 1..], &cx).map_err(&fail)? {
                        Some(v) => {
                            if pass == 2 && syms.get(&full).is_some_and(|&old| old != v) {
                                return Err(fail(format!("'{name}' redefined")));
                            }
                            syms.insert(full, v);
                        }
                        None if pass == 2 => return Err(fail(format!("undefined symbol in '{}'", line))),
                        None => {}
                    }
                    continue;
                }
            }
            // labels (possibly several, possibly followed by an instruction)
            while let Some(colon) = line.find(':') {
                let name = line[..colon].trim();
                if name.is_empty() || !name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '@') {
                    break;
                }
                let full = if name.starts_with('@') {
                    format!("{scope}{name}")
                } else {
                    scope = name.to_string();
                    name.to_string()
                };
                if pass == 1 && syms.contains_key(&full) {
                    return Err(fail(format!("label '{name}' defined twice")));
                }
                syms.insert(full, pc);
                line = line[colon + 1..].trim();
            }
            if line.is_empty() {
                continue;
            }
            let (word, rest) = match line.find(char::is_whitespace) {
                Some(i) => (&line[..i], line[i..].trim()),
                None => (line, ""),
            };
            let cx = Ctx { syms: &syms, scope: &scope, pc };
            let need = |e: &str| -> Result<i64, AsmError> {
                match eval(e, &cx).map_err(|m| AsmError { line: line_no, msg: m })? {
                    Some(v) => Ok(v),
                    None if pass == 1 => Ok(0),
                    None => Err(AsmError { line: line_no, msg: format!("undefined symbol in '{e}'") }),
                }
            };
            let mut out: Vec<u8> = Vec::new();
            let lw = word.to_ascii_lowercase();
            if lw.starts_with('.') {
                match lw.as_str() {
                    ".org" => {
                        let v = eval(rest, &cx).map_err(&fail)?.ok_or_else(|| fail(".org needs a known value".into()))?;
                        if let Some(st) = range_start.take() {
                            if pc > st {
                                ranges.push((st as u16, pc as u32));
                            }
                        }
                        pc = v;
                        range_start = Some(pc);
                        continue;
                    }
                    ".byte" | ".db" => {
                        for a in split_args(rest) {
                            if a.starts_with('"') {
                                out.extend(a.trim_matches('"').bytes());
                            } else {
                                let v = need(&a)?;
                                if pass == 2 && !(-128..=255).contains(&v) {
                                    return Err(fail(format!("byte value {v} out of range")));
                                }
                                out.push(v as u8);
                            }
                        }
                    }
                    ".word" | ".dw" => {
                        for a in split_args(rest) {
                            let v = need(&a)?;
                            out.extend_from_slice(&(v as u16).to_le_bytes());
                        }
                    }
                    ".text" | ".asciiz" => {
                        let s = rest.trim();
                        if !(s.starts_with('"') && s.ends_with('"') && s.len() >= 2) {
                            return Err(fail("string expected".into()));
                        }
                        let s = &s[1..s.len() - 1];
                        let mut chars = s.chars();
                        while let Some(c) = chars.next() {
                            if c == '\\' {
                                match chars.next() {
                                    Some('n') => out.push(b'\n'),
                                    Some('0') => out.push(0),
                                    Some('\\') => out.push(b'\\'),
                                    Some('"') => out.push(b'"'),
                                    o => return Err(fail(format!("bad escape \\{:?}", o))),
                                }
                            } else {
                                out.push(c as u8);
                            }
                        }
                        if lw == ".asciiz" {
                            out.push(0);
                        }
                    }
                    ".fill" | ".res" => {
                        let a = split_args(rest);
                        let n = need(&a[0])?;
                        let v = if a.len() > 1 { need(&a[1])? } else { 0 };
                        out.resize(n as usize, v as u8);
                    }
                    ".align" => {
                        let n = need(rest)?;
                        while (pc + out.len() as i64) % n != 0 {
                            out.push(0);
                        }
                    }
                    _ => return Err(fail(format!("unknown directive {word}"))),
                }
            } else {
                let mn = Mn::from_name(word).ok_or_else(|| fail(format!("unknown instruction '{word}'")))?;
                let (shape, e) = split_operand(rest);
                let val = if shape == Shape::None { None } else { eval(&e, &cx).map_err(&fail)? };
                if pass == 2 && shape != Shape::None && val.is_none() {
                    return Err(fail(format!("undefined symbol in '{e}'")));
                }
                let v = val.unwrap_or(0);
                let mode = if let Some(&m) = decided.get(&ln) {
                    m
                } else {
                    // "$0012" (3+ hex digits) forces absolute addressing, like ACME/64tass
                    let et = e.trim();
                    let force_abs = et.len() >= 4
                        && et.starts_with('$')
                        && et[1..].chars().all(|c| c.is_ascii_hexdigit());
                    let small = !force_abs && val.is_some_and(|v| (0..256).contains(&v));
                    let pick = |zp: Mode, abs: Mode| -> Option<Mode> {
                        if small && has(mn, zp) {
                            Some(zp)
                        } else if has(mn, abs) {
                            Some(abs)
                        } else if has(mn, zp) {
                            Some(zp) // e.g. stx $nn,y has no absolute form; must fit
                        } else {
                            None
                        }
                    };
                    let m = match shape {
                        Shape::None => {
                            if has(mn, Mode::Acc) {
                                Some(Mode::Acc)
                            } else if has(mn, Mode::Imp) {
                                Some(Mode::Imp)
                            } else {
                                None
                            }
                        }
                        Shape::Imm => has(mn, Mode::Imm).then_some(Mode::Imm),
                        Shape::Plain if mn.is_branch() => Some(Mode::Rel),
                        Shape::Plain => pick(Mode::Zp, Mode::Abs),
                        Shape::X => pick(Mode::Zpx, Mode::Abx),
                        Shape::Y => pick(Mode::Zpy, Mode::Aby),
                        Shape::Ind => has(mn, Mode::Ind).then_some(Mode::Ind),
                        Shape::IndX => has(mn, Mode::Izx).then_some(Mode::Izx),
                        Shape::IndY => has(mn, Mode::Izy).then_some(Mode::Izy),
                    };
                    let m = m.ok_or_else(|| fail(format!("{} does not support that addressing mode", mn.name())))?;
                    decided.insert(ln, m);
                    m
                };
                out.push(encode(mn, mode).unwrap());
                match mode {
                    Mode::Imp | Mode::Acc => {}
                    Mode::Rel => {
                        let off = v - (pc + 2);
                        if pass == 2 && !(-128..=127).contains(&off) {
                            return Err(fail(format!("branch out of range ({off} bytes)")));
                        }
                        out.push(off as u8);
                    }
                    Mode::Imm | Mode::Zp | Mode::Zpx | Mode::Zpy | Mode::Izx | Mode::Izy => {
                        if pass == 2 && !(-128..=255).contains(&v) {
                            return Err(fail(format!("operand {v} does not fit in a byte")));
                        }
                        if pass == 2 && mode != Mode::Imm && !(0..=255).contains(&v) {
                            return Err(fail(format!("zero-page operand {v} out of range")));
                        }
                        out.push(v as u8);
                    }
                    _ => {
                        if pass == 2 && !(0..=0xFFFF).contains(&v) {
                            return Err(fail(format!("address {v} out of range")));
                        }
                        out.extend_from_slice(&(v as u16).to_le_bytes());
                    }
                }
            }
            if range_start.is_none() {
                range_start = Some(pc);
            }
            if pc + out.len() as i64 > 0x10000 {
                return Err(fail("assembled past $FFFF".into()));
            }
            if pass == 2 {
                img.mem[pc as usize..pc as usize + out.len()].copy_from_slice(&out);
            }
            pc += out.len() as i64;
        }
        if let Some(st) = range_start {
            if pc > st {
                ranges.push((st as u16, pc as u32));
            }
        }
        if pass == 2 {
            img.ranges = ranges;
        }
    }
    img.symbols = syms;
    Ok(img)
}

// -------------------------------------------------------------- disassembler

/// Disassemble the instruction at `pc`. Returns (text, length in bytes).
pub fn disasm(read: impl Fn(u16) -> u8, pc: u16) -> (String, u16) {
    let op = read(pc);
    let (mn, mode) = OPS[op as usize];
    let b1 = read(pc.wrapping_add(1));
    let w = u16::from_le_bytes([b1, read(pc.wrapping_add(2))]);
    let name = mn.name().to_ascii_lowercase();
    let operand = match mode {
        Mode::Imp => String::new(),
        Mode::Acc => "a".into(),
        Mode::Imm => format!("#${b1:02x}"),
        Mode::Zp => format!("${b1:02x}"),
        Mode::Zpx => format!("${b1:02x},x"),
        Mode::Zpy => format!("${b1:02x},y"),
        Mode::Abs => format!("${w:04x}"),
        Mode::Abx => format!("${w:04x},x"),
        Mode::Aby => format!("${w:04x},y"),
        Mode::Ind => format!("(${w:04x})"),
        Mode::Izx => format!("(${b1:02x},x)"),
        Mode::Izy => format!("(${b1:02x}),y"),
        Mode::Rel => format!("${:04x}", pc.wrapping_add(2).wrapping_add(b1 as i8 as u16)),
    };
    let text = if operand.is_empty() { name } else { format!("{name} {operand}") };
    (text, 1 + mode.operand_len())
}
