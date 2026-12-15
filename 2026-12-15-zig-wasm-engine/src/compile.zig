//! Validation (WebAssembly 2.0, spec appendix algorithm) fused with
//! compilation of each function body into flat IR.
//!
//! The validator tracks the exact operand-stack height at every reachable
//! instruction, so each branch can be compiled with the precise number of
//! values to keep and the slot they must be moved to. At run time a branch is
//! a single memmove plus a jump: there is no control stack at all.

const std = @import("std");
const Allocator = std.mem.Allocator;
const mod = @import("module.zig");
const ir = @import("ir.zig");
const Module = mod.Module;
const ValType = mod.ValType;
const Op = ir.Op;
const Instr = ir.Instr;

pub const Func = struct {
    type_idx: u32,
    code: []const Instr,
    br_targets: []const ir.BrTarget,
    nparams: u32,
    nlocals: u32, // params + declared locals
    nresults: u32,
    max_stack: u32, // max operand slots beyond locals
};

pub const Error = error{ Invalid, Malformed, OutOfMemory };

// ---------------------------------------------------------------------------
// Pass 1: syntax-only scan of every body (everything the spec calls malformed)
// ---------------------------------------------------------------------------

fn scanBody(m: *const Module, body: []const u8, msg: *[]const u8) Error!void {
    var r = mod.Reader{ .bytes = body, .msg = msg };
    var depth: u32 = 1;
    // bit stack: 1 = inside `if` that has not seen `else` yet
    var kinds = std.BoundedArray(u8, 4096){};
    var big_depth: u32 = 0; // nesting beyond the bounded array (just counted)
    while (true) {
        if (r.eof()) return r.fail("END opcode expected");
        const op = try r.byte();
        switch (op) {
            0x00, 0x01, 0x0f, 0x1a, 0x1b, 0x45...0xc4, 0xd1 => {},
            0x02, 0x03, 0x04 => {
                try blockType(&r);
                depth += 1;
                if (kinds.len < kinds.buffer.len) kinds.appendAssumeCapacity(if (op == 0x04) 1 else 0) else big_depth += 1;
            },
            0x05 => {
                if (depth == 1) return r.fail("illegal opcode");
                if (big_depth == 0) {
                    if (kinds.len == 0 or kinds.buffer[kinds.len - 1] != 1) return r.fail("illegal opcode");
                    kinds.buffer[kinds.len - 1] = 2;
                }
            },
            0x0b => {
                depth -= 1;
                if (depth == 0) {
                    if (!r.eof()) return r.fail("section size mismatch");
                    return;
                }
                if (big_depth > 0) big_depth -= 1 else _ = kinds.pop();
            },
            0x0c, 0x0d, 0x10, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0xd2 => _ = try r.uleb(32),
            0x0e => {
                const n = try r.uleb(32);
                var i: u64 = 0;
                while (i <= n) : (i += 1) _ = try r.uleb(32);
            },
            0x11 => {
                _ = try r.uleb(32);
                _ = try r.uleb(32);
            },
            0x1c => {
                const n = try r.uleb(32);
                var i: u32 = 0;
                while (i < n) : (i += 1) _ = try r.valType();
            },
            0x28...0x3e => {
                if (try r.uleb(32) >= 32) return r.fail("malformed memop flags");
                _ = try r.uleb(32);
            },
            0x3f, 0x40 => if (try r.byte() != 0) return r.fail("zero byte expected"),
            0x41 => _ = try r.sleb(32),
            0x42 => _ = try r.sleb(64),
            0x43 => _ = try r.take(4),
            0x44 => _ = try r.take(8),
            0xd0 => _ = try r.refType(),
            0xfc => {
                const sub = try r.uleb(32);
                switch (sub) {
                    0...7 => {},
                    8 => {
                        _ = try r.uleb(32);
                        if (try r.byte() != 0) return r.fail("zero byte expected");
                        if (m.data_count == null) return r.fail("data count section required");
                    },
                    9 => {
                        _ = try r.uleb(32);
                        if (m.data_count == null) return r.fail("data count section required");
                    },
                    10 => {
                        if (try r.byte() != 0) return r.fail("zero byte expected");
                        if (try r.byte() != 0) return r.fail("zero byte expected");
                    },
                    11 => if (try r.byte() != 0) return r.fail("zero byte expected"),
                    12, 14 => {
                        _ = try r.uleb(32);
                        _ = try r.uleb(32);
                    },
                    13, 15, 16, 17 => _ = try r.uleb(32),
                    else => return r.fail("illegal opcode"),
                }
            },
            else => return r.fail("illegal opcode"),
        }
    }
}

fn blockType(r: *mod.Reader) Error!void {
    if (r.eof()) return r.fail("unexpected end");
    const b = r.bytes[r.pos];
    switch (b) {
        0x40, 0x7f, 0x7e, 0x7d, 0x7c, 0x7b, 0x70, 0x6f => r.pos += 1,
        else => {
            const v = try r.sleb(33);
            if (v < 0) return r.fail("malformed block type");
        },
    }
}

// ---------------------------------------------------------------------------
// Pass 2: type checking + code generation
// ---------------------------------------------------------------------------

const CtrlKind = enum { block, loop, if_, else_, func };

const Ctrl = struct {
    kind: CtrlKind,
    params: []const ValType,
    results: []const ValType,
    height: u32,
    unreachable_: bool = false,
    start_pc: u32 = 0,
    fixups: std.ArrayListUnmanaged(u32) = .{},
    else_fixup: ?u32 = null,

    fn labelTypes(c: *const Ctrl) []const ValType {
        return if (c.kind == .loop) c.params else c.results;
    }
};

const FIX_TABLE: u32 = 1 << 31;

const Validator = struct {
    m: *const Module,
    gpa: Allocator,
    msg: *[]const u8,
    vals: std.ArrayListUnmanaged(?ValType) = .{},
    ctrls: std.ArrayListUnmanaged(Ctrl) = .{},
    code: std.ArrayListUnmanaged(Instr) = .{},
    targets: std.ArrayListUnmanaged(ir.BrTarget) = .{},
    locals: []const ValType = &.{},
    max: u32 = 0,
    refs: []const bool,
    /// pc that some branch may target; instructions must not be fused across it
    barrier: u32 = std.math.maxInt(u32),
    fuse: bool = true,

    fn fail(v: *Validator, m: []const u8) Error {
        v.msg.* = m;
        return error.Invalid;
    }

    fn push(v: *Validator, t: ?ValType) Error!void {
        try v.vals.append(v.gpa, t);
        if (v.vals.items.len > v.max) v.max = @intCast(v.vals.items.len);
    }

    fn pushAll(v: *Validator, ts: []const ValType) Error!void {
        for (ts) |t| try v.push(t);
    }

    fn pop(v: *Validator) Error!?ValType {
        const c = &v.ctrls.items[v.ctrls.items.len - 1];
        if (v.vals.items.len == c.height) {
            if (c.unreachable_) return null;
            return v.fail("type mismatch");
        }
        return v.vals.pop().?;
    }

    fn popExpect(v: *Validator, expect: ?ValType) Error!?ValType {
        const actual = try v.pop();
        if (actual == null or expect == null) return actual;
        if (actual.? != expect.?) return v.fail("type mismatch");
        return actual;
    }

    fn popAll(v: *Validator, ts: []const ValType) Error!void {
        var i = ts.len;
        while (i > 0) {
            i -= 1;
            _ = try v.popExpect(ts[i]);
        }
    }

    /// Check the label's types are on the stack without changing it.
    fn peekLabel(v: *Validator, ts: []const ValType) Error!void {
        // pop then push back what was popped (unknowns become the expected type)
        var tmp: [64]?ValType = undefined;
        if (ts.len > tmp.len) {
            try v.popAll(ts);
            try v.pushAll(ts);
            return;
        }
        var i = ts.len;
        while (i > 0) {
            i -= 1;
            tmp[i] = try v.popExpect(ts[i]);
        }
        for (tmp[0..ts.len]) |t| try v.push(t);
    }

    fn pushCtrl(v: *Validator, kind: CtrlKind, params: []const ValType, results: []const ValType) Error!void {
        try v.ctrls.append(v.gpa, .{
            .kind = kind,
            .params = params,
            .results = results,
            .height = @intCast(v.vals.items.len),
            .start_pc = @intCast(v.code.items.len),
        });
        try v.pushAll(params);
    }

    fn popCtrl(v: *Validator) Error!Ctrl {
        if (v.ctrls.items.len == 0) return v.fail("type mismatch");
        const c = &v.ctrls.items[v.ctrls.items.len - 1];
        try v.popAll(c.results);
        if (v.vals.items.len != c.height) return v.fail("type mismatch");
        return v.ctrls.pop().?;
    }

    fn setUnreachable(v: *Validator) void {
        const c = &v.ctrls.items[v.ctrls.items.len - 1];
        v.vals.shrinkRetainingCapacity(c.height);
        c.unreachable_ = true;
    }

    fn emit(v: *Validator, i: Instr) Error!void {
        try v.code.append(v.gpa, i);
    }

    /// The instruction just emitted, if it can be folded into the next one.
    fn foldable(v: *Validator) ?*Instr {
        if (!v.fuse or v.code.items.len == 0 or v.pc() == v.barrier) return null;
        return &v.code.items[v.code.items.len - 1];
    }

    fn markTarget(v: *Validator) void {
        v.barrier = v.pc();
    }

    fn emitNumeric(v: *Validator, op: Op) Error!void {
        if (v.foldable()) |prev| {
            if (prev.op == .local_get) if (ir.fused(op, .local)) |f| {
                prev.op = f;
                return;
            };
            if (prev.op == .const_) if (ir.fused(op, .constant)) |f| {
                prev.op = f;
                return;
            };
        }
        try v.emit(.{ .op = op });
    }

    fn emitLoad(v: *Validator, op: Op, offset: u64) Error!void {
        if (v.foldable()) |prev| if (prev.op == .local_get) {
            prev.* = .{ .op = ir.fused(op, .load).?, .a = prev.a, .b = offset };
            return;
        };
        try v.emit(.{ .op = op, .b = offset });
    }

    fn pc(v: *Validator) u32 {
        return @intCast(v.code.items.len);
    }

    fn label(v: *Validator, depth: u32) Error!*Ctrl {
        if (depth >= v.ctrls.items.len) return v.fail("unknown label");
        return &v.ctrls.items[v.ctrls.items.len - 1 - depth];
    }

    fn slotHeight(v: *Validator, c: *const Ctrl) u32 {
        return @as(u32, @intCast(v.locals.len)) + c.height;
    }

    /// Emit a branch (br / br_if) to `depth`.
    fn emitBranch(v: *Validator, op: Op, depth: u32) Error!void {
        const c = try v.label(depth);
        const keep: u32 = @intCast(c.labelTypes().len);
        if (c.kind == .func and op == .br) {
            try v.emit(.{ .op = .@"return" });
            return;
        }
        const ins = Instr{ .op = op, .a = c.start_pc, .b = ir.packBr(keep, v.slotHeight(c)) };
        var idx = v.pc();
        if (op == .br_if) if (v.foldable()) |prev| if (ir.fused(prev.op, .brif)) |f| {
            prev.* = ins;
            prev.op = f;
            idx -= 1;
        };
        if (idx == v.pc()) try v.emit(ins);
        if (c.kind != .loop) try c.fixups.append(v.gpa, idx);
    }

    fn blockSig(v: *Validator, r: *mod.Reader) Error!mod.FuncType {
        const b = r.bytes[r.pos];
        switch (b) {
            0x40 => {
                r.pos += 1;
                return .{ .params = &.{}, .results = &.{} };
            },
            0x7f, 0x7e, 0x7d, 0x7c, 0x70, 0x6f => {
                r.pos += 1;
                const one = singleton(@enumFromInt(b));
                return .{ .params = &.{}, .results = one };
            },
            0x7b => {
                r.pos += 1;
                return v.fail("SIMD not supported");
            },
            else => {
                const idx: i33 = try r.sleb(33);
                if (idx >= v.m.types.len) return v.fail("unknown type");
                return v.m.types[@intCast(idx)];
            },
        }
    }

    fn memarg(v: *Validator, r: *mod.Reader, natural: u32) Error!u32 {
        const align_ = try r.uleb(32);
        const offset = try r.uleb(32);
        if (v.m.totalMemories() == 0) return v.fail("unknown memory 0");
        if (align_ >= 32 or (@as(u64, 1) << @intCast(align_)) > natural) return v.fail("alignment must not be larger than natural");
        return offset;
    }

    fn checkTable(v: *Validator, idx: u32) Error!mod.TableType {
        if (idx >= v.m.totalTables()) return v.fail("unknown table");
        return v.m.tableType(idx);
    }

    fn checkMem(v: *Validator) Error!void {
        if (v.m.totalMemories() == 0) return v.fail("unknown memory 0");
    }
};

const singles = [_]ValType{ .i32, .i64, .f32, .f64, .v128, .funcref, .externref };
fn singleton(t: ValType) []const ValType {
    for (&singles, 0..) |*s, i| if (s.* == t) return singles[i .. i + 1];
    unreachable;
}

const Sig = struct { a: ?ValType, b: ?ValType, out: ValType };

fn numericSig(op: u8) Sig {
    const I = ValType.i32;
    const L = ValType.i64;
    const F = ValType.f32;
    const D = ValType.f64;
    return switch (op) {
        0x45 => .{ .a = I, .b = null, .out = I },
        0x46...0x4f => .{ .a = I, .b = I, .out = I },
        0x50 => .{ .a = L, .b = null, .out = I },
        0x51...0x5a => .{ .a = L, .b = L, .out = I },
        0x5b...0x60 => .{ .a = F, .b = F, .out = I },
        0x61...0x66 => .{ .a = D, .b = D, .out = I },
        0x67...0x69 => .{ .a = I, .b = null, .out = I },
        0x6a...0x78 => .{ .a = I, .b = I, .out = I },
        0x79...0x7b => .{ .a = L, .b = null, .out = L },
        0x7c...0x8a => .{ .a = L, .b = L, .out = L },
        0x8b...0x91 => .{ .a = F, .b = null, .out = F },
        0x92...0x98 => .{ .a = F, .b = F, .out = F },
        0x99...0x9f => .{ .a = D, .b = null, .out = D },
        0xa0...0xa6 => .{ .a = D, .b = D, .out = D },
        0xa7 => .{ .a = L, .b = null, .out = I },
        0xa8, 0xa9 => .{ .a = F, .b = null, .out = I },
        0xaa, 0xab => .{ .a = D, .b = null, .out = I },
        0xac, 0xad => .{ .a = I, .b = null, .out = L },
        0xae, 0xaf => .{ .a = F, .b = null, .out = L },
        0xb0, 0xb1 => .{ .a = D, .b = null, .out = L },
        0xb2, 0xb3 => .{ .a = I, .b = null, .out = F },
        0xb4, 0xb5 => .{ .a = L, .b = null, .out = F },
        0xb6 => .{ .a = D, .b = null, .out = F },
        0xb7, 0xb8 => .{ .a = I, .b = null, .out = D },
        0xb9, 0xba => .{ .a = L, .b = null, .out = D },
        0xbb => .{ .a = F, .b = null, .out = D },
        0xbc => .{ .a = F, .b = null, .out = I },
        0xbd => .{ .a = D, .b = null, .out = L },
        0xbe => .{ .a = I, .b = null, .out = F },
        0xbf => .{ .a = L, .b = null, .out = D },
        0xc0, 0xc1 => .{ .a = I, .b = null, .out = I },
        0xc2...0xc4 => .{ .a = L, .b = null, .out = L },
        else => unreachable,
    };
}

const load_info = [_]struct { t: ValType, n: u32 }{
    .{ .t = .i32, .n = 4 }, .{ .t = .i64, .n = 8 }, .{ .t = .f32, .n = 4 }, .{ .t = .f64, .n = 8 },
    .{ .t = .i32, .n = 1 }, .{ .t = .i32, .n = 1 }, .{ .t = .i32, .n = 2 }, .{ .t = .i32, .n = 2 },
    .{ .t = .i64, .n = 1 }, .{ .t = .i64, .n = 1 }, .{ .t = .i64, .n = 2 }, .{ .t = .i64, .n = 2 },
    .{ .t = .i64, .n = 4 }, .{ .t = .i64, .n = 4 },
    // stores 0x36..0x3e
    .{ .t = .i32, .n = 4 }, .{ .t = .i64, .n = 8 },
    .{ .t = .f32, .n = 4 }, .{ .t = .f64, .n = 8 }, .{ .t = .i32, .n = 1 }, .{ .t = .i32, .n = 2 },
    .{ .t = .i64, .n = 1 }, .{ .t = .i64, .n = 2 }, .{ .t = .i64, .n = 4 },
};

fn compileFunc(v: *Validator, type_idx: u32, code: mod.Code) Error!Func {
    const m = v.m;
    const ft = m.types[type_idx];
    const locals = try v.gpa.alloc(ValType, ft.params.len + code.locals.len);
    defer v.gpa.free(locals);
    @memcpy(locals[0..ft.params.len], ft.params);
    @memcpy(locals[ft.params.len..], code.locals);
    v.locals = locals;
    v.vals.clearRetainingCapacity();
    v.ctrls.clearRetainingCapacity();
    v.code.clearRetainingCapacity();
    v.targets.clearRetainingCapacity();
    v.max = 0;

    try v.ctrls.append(v.gpa, .{ .kind = .func, .params = &.{}, .results = ft.results, .height = 0 });

    var r = mod.Reader{ .bytes = code.body, .msg = v.msg };
    while (v.ctrls.items.len > 0) {
        const op = try r.byte();
        switch (op) {
            0x00 => {
                try v.emit(.{ .op = .unreachable_ });
                v.setUnreachable();
            },
            0x01 => {},
            0x02, 0x03 => {
                const sig = try v.blockSig(&r);
                try v.popAll(sig.params);
                try v.pushCtrl(if (op == 0x02) .block else .loop, sig.params, sig.results);
                if (op == 0x03) v.markTarget();
            },
            0x04 => {
                const sig = try v.blockSig(&r);
                _ = try v.popExpect(.i32);
                try v.popAll(sig.params);
                try v.pushCtrl(.if_, sig.params, sig.results);
                const c = &v.ctrls.items[v.ctrls.items.len - 1];
                c.else_fixup = v.pc();
                try v.emit(.{ .op = .br_unless });
            },
            0x05 => {
                const top = &v.ctrls.items[v.ctrls.items.len - 1];
                if (top.kind != .if_) return v.fail("else without if");
                var c = try v.popCtrl();
                // jump from end of then-branch to the end of the if
                try c.fixups.append(v.gpa, v.pc());
                try v.emit(.{ .op = .jump }); // stack is already exact here
                v.code.items[c.else_fixup.?].a = v.pc();
                c.else_fixup = null;
                v.markTarget();
                c.kind = .else_;
                c.unreachable_ = false;
                try v.ctrls.append(v.gpa, c);
                try v.pushAll(c.params);
            },
            0x0b => {
                var c = try v.popCtrl();
                if (c.kind == .if_) {
                    // implicit empty else: params must equal results
                    if (!std.mem.eql(ValType, c.params, c.results)) return v.fail("type mismatch");
                    v.code.items[c.else_fixup.?].a = v.pc();
                }
                if (c.kind == .func) {
                    try v.emit(.{ .op = .@"return" });
                } else {
                    v.markTarget();
                    const end_pc = v.pc();
                    for (c.fixups.items) |f| {
                        if (f & FIX_TABLE != 0) v.targets.items[f & ~FIX_TABLE].pc = end_pc else v.code.items[f].a = end_pc;
                    }
                    try v.pushAll(c.results);
                }
                c.fixups.deinit(v.gpa);
            },
            0x0c => {
                const d = try r.uleb(32);
                const c = try v.label(d);
                try v.popAll(c.labelTypes());
                try v.emitBranch(.br, d);
                v.setUnreachable();
            },
            0x0d => {
                const d = try r.uleb(32);
                _ = try v.popExpect(.i32);
                const c = try v.label(d);
                // br_if re-pushes the label's types (not the popped ones)
                try v.popAll(c.labelTypes());
                try v.pushAll(c.labelTypes());
                if (c.kind == .func) {
                    // conditional return: br_if to a synthesized return
                    const idx = v.pc();
                    try v.emit(.{ .op = .br_unless, .a = 0 }); // skip over the return when zero
                    try v.emit(.{ .op = .@"return" });
                    v.code.items[idx].a = v.pc();
                    v.markTarget();
                } else try v.emitBranch(.br_if, d);
            },
            0x0e => {
                const n = try r.uleb(32);
                _ = try v.popExpect(.i32);
                const first: u32 = @intCast(v.targets.items.len);
                var i: u64 = 0;
                var arity: ?usize = null;
                while (i <= n) : (i += 1) {
                    const d = try r.uleb(32);
                    const c = try v.label(d);
                    const lt = c.labelTypes();
                    if (arity) |ar| {
                        if (ar != lt.len) return v.fail("type mismatch");
                    } else arity = lt.len;
                    try v.peekLabel(lt);
                    const tidx: u32 = @intCast(v.targets.items.len);
                    if (c.kind == .func) {
                        // branch to the function's final `return`, patched at the end
                        try v.targets.append(v.gpa, .{ .pc = std.math.maxInt(u32), .keep = @intCast(lt.len), .height = v.slotHeight(c) });
                    } else {
                        try v.targets.append(v.gpa, .{ .pc = c.start_pc, .keep = @intCast(lt.len), .height = v.slotHeight(c) });
                        if (c.kind != .loop) try c.fixups.append(v.gpa, tidx | FIX_TABLE);
                    }
                }
                // the default label's types must be popped
                try v.emit(.{ .op = .br_table, .a = first, .b = n });
                v.setUnreachable();
            },
            0x0f => {
                try v.popAll(ft.results);
                try v.emit(.{ .op = .@"return" });
                v.setUnreachable();
            },
            0x10 => {
                const fi = try r.uleb(32);
                if (fi >= m.totalFuncs()) return v.fail("unknown function");
                const t = m.types[m.funcTypeIdx(fi)];
                try v.popAll(t.params);
                try v.pushAll(t.results);
                try v.emit(.{ .op = .call, .a = fi });
            },
            0x11 => {
                const ti = try r.uleb(32);
                const tab = try r.uleb(32);
                const tt = try v.checkTable(tab);
                if (tt.elem != .funcref) return v.fail("type mismatch");
                if (ti >= m.types.len) return v.fail("unknown type");
                _ = try v.popExpect(.i32);
                try v.popAll(m.types[ti].params);
                try v.pushAll(m.types[ti].results);
                try v.emit(.{ .op = .call_indirect, .a = ti, .b = tab });
            },
            0x1a => {
                _ = try v.pop();
                try v.emit(.{ .op = .drop });
            },
            0x1b => {
                _ = try v.popExpect(.i32);
                const t1 = try v.pop();
                const t2 = try v.pop();
                if (t1) |x| if (x.isRef()) return v.fail("type mismatch");
                if (t2) |x| if (x.isRef()) return v.fail("type mismatch");
                if (t1 != null and t2 != null and t1.? != t2.?) return v.fail("type mismatch");
                try v.push(if (t1 == null) t2 else t1);
                try v.emit(.{ .op = .select });
            },
            0x1c => {
                const n = try r.uleb(32);
                if (n != 1) return v.fail("invalid result arity");
                const t = try r.valType();
                _ = try v.popExpect(.i32);
                _ = try v.popExpect(t);
                _ = try v.popExpect(t);
                try v.push(t);
                try v.emit(.{ .op = .select });
            },
            0x20, 0x21, 0x22 => {
                const li = try r.uleb(32);
                if (li >= locals.len) return v.fail("unknown local");
                const t = locals[li];
                switch (op) {
                    0x20 => {
                        try v.push(t);
                        try v.emit(.{ .op = .local_get, .a = li });
                    },
                    0x21 => {
                        _ = try v.popExpect(t);
                        try v.emit(.{ .op = .local_set, .a = li });
                    },
                    else => {
                        _ = try v.popExpect(t);
                        try v.push(t);
                        try v.emit(.{ .op = .local_tee, .a = li });
                    },
                }
            },
            0x23, 0x24 => {
                const gi = try r.uleb(32);
                if (gi >= m.totalGlobals()) return v.fail("unknown global");
                const gt = m.globalType(gi);
                if (op == 0x23) {
                    try v.push(gt.t);
                    try v.emit(.{ .op = .global_get, .a = gi });
                } else {
                    if (!gt.mutable) return v.fail("global is immutable");
                    _ = try v.popExpect(gt.t);
                    try v.emit(.{ .op = .global_set, .a = gi });
                }
            },
            0x25, 0x26 => {
                const ti = try r.uleb(32);
                const tt = try v.checkTable(ti);
                if (op == 0x25) {
                    _ = try v.popExpect(.i32);
                    try v.push(tt.elem);
                    try v.emit(.{ .op = .table_get, .a = ti });
                } else {
                    _ = try v.popExpect(tt.elem);
                    _ = try v.popExpect(.i32);
                    try v.emit(.{ .op = .table_set, .a = ti });
                }
            },
            0x28...0x35 => {
                const info = load_info[op - 0x28];
                const off = try v.memarg(&r, info.n);
                _ = try v.popExpect(.i32);
                try v.push(info.t);
                try v.emitLoad(ir.fromWasm(op), off);
            },
            0x36...0x3e => {
                const info = load_info[op - 0x28];
                const off = try v.memarg(&r, info.n);
                _ = try v.popExpect(info.t);
                _ = try v.popExpect(.i32);
                try v.emit(.{ .op = ir.fromWasm(op), .b = off });
            },
            0x3f => {
                _ = try r.byte();
                try v.checkMem();
                try v.push(.i32);
                try v.emit(.{ .op = .memory_size });
            },
            0x40 => {
                _ = try r.byte();
                try v.checkMem();
                _ = try v.popExpect(.i32);
                try v.push(.i32);
                try v.emit(.{ .op = .memory_grow });
            },
            0x41 => {
                const x: i32 = try r.sleb(32);
                try v.push(.i32);
                try v.emit(.{ .op = .const_, .b = @as(u32, @bitCast(x)) });
            },
            0x42 => {
                const x: i64 = try r.sleb(64);
                try v.push(.i64);
                try v.emit(.{ .op = .const_, .b = @bitCast(x) });
            },
            0x43 => {
                const x = try r.u32le();
                try v.push(.f32);
                try v.emit(.{ .op = .const_, .b = x });
            },
            0x44 => {
                const x = try r.u64le();
                try v.push(.f64);
                try v.emit(.{ .op = .const_, .b = x });
            },
            0x45...0xc4 => {
                const sig = numericSig(op);
                if (sig.b) |bt| _ = try v.popExpect(bt);
                _ = try v.popExpect(sig.a);
                try v.push(sig.out);
                try v.emitNumeric(ir.fromWasm(op));
            },
            0xd0 => {
                const t = try r.refType();
                try v.push(t);
                try v.emit(.{ .op = .ref_null });
            },
            0xd1 => {
                const t = try v.pop();
                if (t) |x| if (!x.isRef()) return v.fail("type mismatch");
                try v.push(.i32);
                try v.emit(.{ .op = .ref_is_null });
            },
            0xd2 => {
                const fi = try r.uleb(32);
                if (fi >= m.totalFuncs()) return v.fail("unknown function");
                if (!v.refs[fi]) return v.fail("undeclared function reference");
                try v.push(.funcref);
                try v.emit(.{ .op = .ref_func, .a = fi });
            },
            0xfc => {
                const sub = try r.uleb(32);
                switch (sub) {
                    0...7 => {
                        const ins: ValType = if (sub & 2 == 0) .f32 else .f64;
                        const out: ValType = if (sub < 4) .i32 else .i64;
                        _ = try v.popExpect(ins);
                        try v.push(out);
                        try v.emit(.{ .op = ir.fromWasm(@intCast(0x100 + sub)) });
                    },
                    8 => {
                        const di = try r.uleb(32);
                        _ = try r.byte();
                        try v.checkMem();
                        if (di >= (m.data_count orelse 0)) return v.fail("unknown data segment");
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        try v.emit(.{ .op = .memory_init, .a = di });
                    },
                    9 => {
                        const di = try r.uleb(32);
                        if (di >= (m.data_count orelse 0)) return v.fail("unknown data segment");
                        try v.emit(.{ .op = .data_drop, .a = di });
                    },
                    10 => {
                        _ = try r.byte();
                        _ = try r.byte();
                        try v.checkMem();
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        try v.emit(.{ .op = .memory_copy });
                    },
                    11 => {
                        _ = try r.byte();
                        try v.checkMem();
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        try v.emit(.{ .op = .memory_fill });
                    },
                    12 => {
                        const ei = try r.uleb(32);
                        const ti = try r.uleb(32);
                        const tt = try v.checkTable(ti);
                        if (ei >= m.elems.len) return v.fail("unknown elem segment");
                        if (m.elems[ei].type != tt.elem) return v.fail("type mismatch");
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        try v.emit(.{ .op = .table_init, .a = ti, .b = ei });
                    },
                    13 => {
                        const ei = try r.uleb(32);
                        if (ei >= m.elems.len) return v.fail("unknown elem segment");
                        try v.emit(.{ .op = .elem_drop, .a = ei });
                    },
                    14 => {
                        const dst = try r.uleb(32);
                        const src = try r.uleb(32);
                        const dt = try v.checkTable(dst);
                        const st = try v.checkTable(src);
                        if (dt.elem != st.elem) return v.fail("type mismatch");
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(.i32);
                        try v.emit(.{ .op = .table_copy, .a = dst, .b = src });
                    },
                    15 => {
                        const ti = try r.uleb(32);
                        const tt = try v.checkTable(ti);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(tt.elem);
                        try v.push(.i32);
                        try v.emit(.{ .op = .table_grow, .a = ti });
                    },
                    16 => {
                        const ti = try r.uleb(32);
                        _ = try v.checkTable(ti);
                        try v.push(.i32);
                        try v.emit(.{ .op = .table_size, .a = ti });
                    },
                    17 => {
                        const ti = try r.uleb(32);
                        const tt = try v.checkTable(ti);
                        _ = try v.popExpect(.i32);
                        _ = try v.popExpect(tt.elem);
                        _ = try v.popExpect(.i32);
                        try v.emit(.{ .op = .table_fill, .a = ti });
                    },
                    else => return v.fail("illegal opcode"),
                }
            },
            else => return v.fail("illegal opcode"),
        }
    }

    // patch br_table entries that target the function label: point at the final return
    const ret_pc: u32 = v.pc() - 1;
    for (v.targets.items) |*t| if (t.pc == std.math.maxInt(u32)) {
        t.pc = ret_pc;
    };

    return .{
        .type_idx = type_idx,
        .code = try v.code.toOwnedSlice(v.gpa),
        .br_targets = try v.targets.toOwnedSlice(v.gpa),
        .nparams = @intCast(ft.params.len),
        .nlocals = @intCast(locals.len),
        .nresults = @intCast(ft.results.len),
        .max_stack = v.max + 8,
    };
}

// ---------------------------------------------------------------------------
// Module-level validation
// ---------------------------------------------------------------------------

fn constType(m: *const Module, e: mod.ConstExpr, refs: ?[]bool, msg: *[]const u8) Error!ValType {
    return switch (e) {
        .i32 => .i32,
        .i64 => .i64,
        .f32 => .f32,
        .f64 => .f64,
        .ref_null => |t| t,
        .ref_func => |fi| blk: {
            if (fi >= m.totalFuncs()) {
                msg.* = "unknown function";
                return error.Invalid;
            }
            if (refs) |rs| rs[fi] = true;
            break :blk .funcref;
        },
        .global_get => |gi| blk: {
            if (gi >= m.num_imported_globals) {
                msg.* = "unknown global";
                return error.Invalid;
            }
            const gt = m.globalType(gi);
            if (gt.mutable) {
                msg.* = "constant expression required";
                return error.Invalid;
            }
            break :blk gt.t;
        },
    };
}

fn checkLimits(l: mod.Limits, bound: u64, msg: *[]const u8, what: []const u8) Error!void {
    if (l.min > bound) {
        msg.* = what;
        return error.Invalid;
    }
    if (l.max) |mx| {
        if (mx > bound) {
            msg.* = what;
            return error.Invalid;
        }
        if (l.min > mx) {
            msg.* = "size minimum must not be greater than maximum";
            return error.Invalid;
        }
    }
}

/// Validate a decoded module and compile all function bodies.
/// `decode_invalid` carries a validation error noticed by the decoder.
pub fn validate(gpa: Allocator, m: *Module, decode_invalid: ?[]const u8, msg: *[]const u8) Error!void {
    // malformedness inside bodies takes precedence over any validation error
    for (m.codes) |c| try scanBody(m, c.body, msg);
    if (decode_invalid) |e| {
        msg.* = e;
        return error.Invalid;
    }
    const inv = struct {
        fn f(msgp: *[]const u8, s: []const u8) Error {
            msgp.* = s;
            return error.Invalid;
        }
    }.f;

    for (m.imports) |imp| switch (imp.desc) {
        .func => |t| if (t >= m.types.len) return inv(msg, "unknown type"),
        .table => |t| try checkLimits(t.limits, std.math.maxInt(u32), msg, "table size"),
        .memory => |l| try checkLimits(l, 65536, msg, "memory size must be at most 65536 pages (4GiB)"),
        .global => {},
    };
    for (m.funcs) |t| if (t >= m.types.len) return inv(msg, "unknown type");
    for (m.tables) |t| try checkLimits(t.limits, std.math.maxInt(u32), msg, "table size");
    for (m.memories) |l| try checkLimits(l, 65536, msg, "memory size must be at most 65536 pages (4GiB)");
    if (m.totalMemories() > 1) return inv(msg, "multiple memories");

    const refs = try gpa.alloc(bool, m.totalFuncs());
    defer gpa.free(refs);
    @memset(refs, false);

    for (m.globals) |g| {
        const t = try constType(m, g.init, refs, msg);
        if (t != g.type.t) return inv(msg, "type mismatch");
    }
    for (m.elems) |e| {
        for (e.inits) |ie| {
            const t = try constType(m, ie, refs, msg);
            if (t != e.type) return inv(msg, "type mismatch");
        }
        switch (e.mode) {
            .active => |act| {
                if (act.table >= m.totalTables()) return inv(msg, "unknown table");
                if (m.tableType(act.table).elem != e.type) return inv(msg, "type mismatch");
                if (try constType(m, act.offset, null, msg) != .i32) return inv(msg, "type mismatch");
            },
            else => {},
        }
    }
    for (m.datas) |d| switch (d.mode) {
        .active => |act| {
            if (act.memory >= m.totalMemories()) return inv(msg, "unknown memory");
            if (try constType(m, act.offset, null, msg) != .i32) return inv(msg, "type mismatch");
        },
        .passive => {},
    };
    for (m.exports, 0..) |e, i| {
        const ok = switch (e.kind) {
            .func => e.index < m.totalFuncs(),
            .table => e.index < m.totalTables(),
            .memory => e.index < m.totalMemories(),
            .global => e.index < m.totalGlobals(),
        };
        if (!ok) return inv(msg, switch (e.kind) {
            .func => "unknown function",
            .table => "unknown table",
            .memory => "unknown memory",
            .global => "unknown global",
        });
        if (e.kind == .func) refs[e.index] = true;
        for (m.exports[0..i]) |prev| if (std.mem.eql(u8, prev.name, e.name)) return inv(msg, "duplicate export name");
    }
    if (m.start) |s| {
        if (s >= m.totalFuncs()) return inv(msg, "unknown function");
        const t = m.types[m.funcTypeIdx(s)];
        if (t.params.len != 0 or t.results.len != 0) return inv(msg, "start function");
    }

    const a = m.arena.allocator();
    var v = Validator{ .m = m, .gpa = a, .msg = msg, .refs = refs };
    const out = try a.alloc(Func, m.funcs.len);
    for (m.funcs, m.codes, 0..) |ti, c, i| out[i] = try compileFunc(&v, ti, c);
    m.compiled = out;
}
