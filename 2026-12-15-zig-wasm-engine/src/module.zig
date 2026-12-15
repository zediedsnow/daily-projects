//! WebAssembly 2.0 module representation and binary decoder.
//!
//! The decoder is strict: everything the spec calls *malformed* is rejected
//! here with error.Malformed (and a message in `Decoder.msg`), while semantic
//! checks (types, indices, alignment ...) are left to the validator.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const ValType = enum(u8) {
    i32 = 0x7f,
    i64 = 0x7e,
    f32 = 0x7d,
    f64 = 0x7c,
    v128 = 0x7b,
    funcref = 0x70,
    externref = 0x6f,

    pub fn isRef(t: ValType) bool {
        return t == .funcref or t == .externref;
    }
    pub fn isNum(t: ValType) bool {
        return !t.isRef();
    }
};

pub const FuncType = struct {
    params: []const ValType,
    results: []const ValType,

    pub fn eql(a: FuncType, b: FuncType) bool {
        return std.mem.eql(ValType, a.params, b.params) and std.mem.eql(ValType, a.results, b.results);
    }
};

pub const Limits = struct {
    min: u32,
    max: ?u32,
};

pub const TableType = struct { elem: ValType, limits: Limits };
pub const GlobalType = struct { t: ValType, mutable: bool };

pub const ExternKind = enum(u8) { func = 0, table = 1, memory = 2, global = 3 };

pub const ImportDesc = union(ExternKind) {
    func: u32, // type index
    table: TableType,
    memory: Limits,
    global: GlobalType,
};

pub const Import = struct {
    module: []const u8,
    name: []const u8,
    desc: ImportDesc,
};

pub const Export = struct {
    name: []const u8,
    kind: ExternKind,
    index: u32,
};

/// Constant expressions in Wasm 2.0 are a single instruction followed by `end`.
pub const ConstExpr = union(enum) {
    i32: u32,
    i64: u64,
    f32: u32,
    f64: u64,
    ref_null: ValType,
    ref_func: u32,
    global_get: u32,
};

pub const Global = struct { type: GlobalType, init: ConstExpr };

pub const ElemMode = union(enum) {
    passive,
    declarative,
    active: struct { table: u32, offset: ConstExpr },
};

pub const Elem = struct {
    type: ValType,
    mode: ElemMode,
    inits: []const ConstExpr,
};

pub const DataMode = union(enum) {
    passive,
    active: struct { memory: u32, offset: ConstExpr },
};

pub const Data = struct {
    mode: DataMode,
    bytes: []const u8,
};

pub const Code = struct {
    locals: []const ValType, // declared locals (params excluded), expanded
    body: []const u8, // instruction bytes, including the final `end`
    body_offset: usize,
};

pub const Module = struct {
    arena: std.heap.ArenaAllocator,
    types: []const FuncType = &.{},
    imports: []const Import = &.{},
    funcs: []const u32 = &.{}, // type index of each *defined* function
    tables: []const TableType = &.{},
    memories: []const Limits = &.{},
    globals: []const Global = &.{},
    exports: []const Export = &.{},
    start: ?u32 = null,
    elems: []const Elem = &.{},
    datas: []const Data = &.{},
    data_count: ?u32 = null,
    codes: []const Code = &.{},

    // Index spaces including imports (filled in by the decoder).
    num_imported_funcs: u32 = 0,
    num_imported_tables: u32 = 0,
    num_imported_memories: u32 = 0,
    num_imported_globals: u32 = 0,

    // Filled in by the validator/compiler.
    compiled: []const @import("compile.zig").Func = &.{},

    pub fn deinit(self: *Module) void {
        const child = self.arena.child_allocator;
        self.arena.deinit();
        child.destroy(self);
    }

    pub fn funcTypeIdx(self: *const Module, idx: u32) u32 {
        if (idx < self.num_imported_funcs) {
            var n: u32 = 0;
            for (self.imports) |imp| switch (imp.desc) {
                .func => |t| {
                    if (n == idx) return t;
                    n += 1;
                },
                else => {},
            };
            unreachable;
        }
        return self.funcs[idx - self.num_imported_funcs];
    }

    pub fn totalFuncs(self: *const Module) u32 {
        return self.num_imported_funcs + @as(u32, @intCast(self.funcs.len));
    }
    pub fn totalTables(self: *const Module) u32 {
        return self.num_imported_tables + @as(u32, @intCast(self.tables.len));
    }
    pub fn totalMemories(self: *const Module) u32 {
        return self.num_imported_memories + @as(u32, @intCast(self.memories.len));
    }
    pub fn totalGlobals(self: *const Module) u32 {
        return self.num_imported_globals + @as(u32, @intCast(self.globals.len));
    }

    pub fn tableType(self: *const Module, idx: u32) TableType {
        if (idx < self.num_imported_tables) {
            var n: u32 = 0;
            for (self.imports) |imp| switch (imp.desc) {
                .table => |t| {
                    if (n == idx) return t;
                    n += 1;
                },
                else => {},
            };
            unreachable;
        }
        return self.tables[idx - self.num_imported_tables];
    }

    pub fn globalType(self: *const Module, idx: u32) GlobalType {
        if (idx < self.num_imported_globals) {
            var n: u32 = 0;
            for (self.imports) |imp| switch (imp.desc) {
                .global => |g| {
                    if (n == idx) return g;
                    n += 1;
                },
                else => {},
            };
            unreachable;
        }
        return self.globals[idx - self.num_imported_globals].type;
    }
};

pub const Error = error{ Malformed, OutOfMemory };

/// Byte reader with LEB128 helpers.
pub const Reader = struct {
    bytes: []const u8,
    pos: usize = 0,
    msg: *[]const u8,

    pub fn fail(self: *Reader, m: []const u8) Error {
        self.msg.* = m;
        return error.Malformed;
    }

    pub fn eof(self: *const Reader) bool {
        return self.pos >= self.bytes.len;
    }

    pub fn byte(self: *Reader) Error!u8 {
        if (self.pos >= self.bytes.len) return self.fail("unexpected end");
        const b = self.bytes[self.pos];
        self.pos += 1;
        return b;
    }

    pub fn take(self: *Reader, n: usize) Error![]const u8 {
        if (n > self.bytes.len - self.pos) return self.fail("unexpected end");
        const s = self.bytes[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }

    /// Unsigned LEB128 of at most `bits` bits.
    pub fn uleb(self: *Reader, comptime bits: u7) Error!std.meta.Int(.unsigned, bits) {
        const T = std.meta.Int(.unsigned, bits);
        const max_bytes = (bits + 6) / 7;
        var result: u64 = 0;
        var shift: u7 = 0;
        var i: usize = 0;
        while (true) : (i += 1) {
            const b = try self.byte();
            if (i == max_bytes - 1) {
                // last permitted byte: no continuation, unused bits must be zero
                if (b & 0x80 != 0) return self.fail("integer representation too long");
                const used: u7 = bits - shift;
                if (used < 7 and (b >> @intCast(used)) != 0) return self.fail("integer too large");
            }
            result |= @as(u64, b & 0x7f) << @intCast(shift);
            if (b & 0x80 == 0) break;
            shift += 7;
        }
        return @intCast(result & std.math.maxInt(T));
    }

    /// Signed LEB128 of at most `bits` bits.
    pub fn sleb(self: *Reader, comptime bits: u7) Error!std.meta.Int(.signed, bits) {
        const T = std.meta.Int(.signed, bits);
        const max_bytes = (bits + 6) / 7;
        var result: u64 = 0;
        var shift: u32 = 0;
        var i: usize = 0;
        while (true) : (i += 1) {
            const b = try self.byte();
            if (i == max_bytes - 1) {
                if (b & 0x80 != 0) return self.fail("integer representation too long");
                const used: u32 = bits - shift; // payload bits that fit in this byte
                if (used < 7) {
                    // bits used-1 .. 6 must all equal the sign bit
                    const top: u8 = (b & 0x7f) >> @intCast(used - 1);
                    const ones: u8 = (@as(u8, 1) << @intCast(8 - used)) - 1;
                    if (top != 0 and top != ones) return self.fail("integer too large");
                }
            }
            result |= @as(u64, b & 0x7f) << @intCast(shift);
            shift += 7;
            if (b & 0x80 == 0) {
                if (shift < 64 and (b & 0x40) != 0) result |= ~@as(u64, 0) << @intCast(shift);
                break;
            }
        }
        return @as(T, @truncate(@as(i64, @bitCast(result))));
    }

    pub fn u32le(self: *Reader) Error!u32 {
        const s = try self.take(4);
        return std.mem.readInt(u32, s[0..4], .little);
    }
    pub fn u64le(self: *Reader) Error!u64 {
        const s = try self.take(8);
        return std.mem.readInt(u64, s[0..8], .little);
    }

    pub fn name(self: *Reader) Error![]const u8 {
        const len = try self.uleb(32);
        const s = try self.take(len);
        if (!std.unicode.utf8ValidateSlice(s)) return self.fail("malformed UTF-8 encoding");
        return s;
    }

    pub fn valType(self: *Reader) Error!ValType {
        const b = try self.byte();
        return switch (b) {
            0x7f, 0x7e, 0x7d, 0x7c, 0x70, 0x6f => @enumFromInt(b),
            else => self.fail("malformed value type"),
        };
    }

    pub fn refType(self: *Reader) Error!ValType {
        const b = try self.byte();
        return switch (b) {
            0x70, 0x6f => @enumFromInt(b),
            else => self.fail("malformed reference type"),
        };
    }

    pub fn limits(self: *Reader) Error!Limits {
        const flag = try self.byte();
        return switch (flag) {
            0 => .{ .min = try self.uleb(32), .max = null },
            1 => .{ .min = try self.uleb(32), .max = try self.uleb(32) },
            else => self.fail("integer too large"),
        };
    }

    pub fn globalType(self: *Reader) Error!GlobalType {
        const t = try self.valType();
        const m = try self.byte();
        if (m > 1) return self.fail("malformed mutability");
        return .{ .t = t, .mutable = m == 1 };
    }

    pub fn constExpr(self: *Reader) Error!ConstExpr {
        const op = try self.byte();
        const e: ConstExpr = switch (op) {
            0x41 => .{ .i32 = @bitCast(try self.sleb(32)) },
            0x42 => .{ .i64 = @bitCast(try self.sleb(64)) },
            0x43 => .{ .f32 = try self.u32le() },
            0x44 => .{ .f64 = try self.u64le() },
            0xd0 => .{ .ref_null = try self.refType() },
            0xd2 => .{ .ref_func = try self.uleb(32) },
            0x23 => .{ .global_get = try self.uleb(32) },
            0x0b => {
                self.msg.* = "type mismatch";
                return error.Malformed; // reported as invalid by the caller
            },
            else => {
                // any other well-formed opcode is a validation error ("constant expression required")
                self.msg.* = "constant expression required";
                return error.Malformed;
            },
        };
        const end = try self.byte();
        if (end != 0x0b) {
            self.msg.* = "constant expression required";
            return error.Malformed;
        }
        return e;
    }
};

pub const DecodeResult = struct {
    module: *Module,
};

/// Errors that the spec classifies as validation errors but are most naturally
/// detected while decoding (non-constant initializer expressions). The decoder
/// records them and keeps going so that malformedness elsewhere still wins.
pub const Decoded = struct {
    module: *Module,
    invalid: ?[]const u8,
};

pub fn decode(gpa: Allocator, bytes: []const u8, msg: *[]const u8) Error!Decoded {
    const m = try gpa.create(Module);
    m.* = .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    errdefer m.deinit();
    const a = m.arena.allocator();
    var invalid: ?[]const u8 = null;

    var r = Reader{ .bytes = bytes, .msg = msg };
    const magic = r.take(4) catch return r.fail("unexpected end");
    if (!std.mem.eql(u8, magic, "\x00asm")) return r.fail("magic header not detected");
    const ver = r.take(4) catch return r.fail("unexpected end");
    if (!std.mem.eql(u8, ver, "\x01\x00\x00\x00")) return r.fail("unknown binary version");

    // Canonical section order (data count sits between element and code).
    const order = [_]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 10, 11 };
    var last_rank: usize = 0;
    var func_count: ?u32 = null;
    var saw_code = false;

    while (!r.eof()) {
        const id = try r.byte();
        const size = try r.uleb(32);
        const start = r.pos;
        if (size > bytes.len - start) return r.fail("unexpected end of section or function");
        var s = Reader{ .bytes = bytes[0 .. start + size], .pos = start, .msg = msg };

        if (id != 0) {
            const rank = std.mem.indexOfScalar(u8, &order, id) orelse return r.fail("malformed section id");
            if (rank <= last_rank) return r.fail("unexpected content after last section");
            last_rank = rank;
        }

        switch (id) {
            0 => {
                _ = try s.name();
                s.pos = start + size;
            },
            1 => {
                const n = try s.uleb(32);
                const types = try a.alloc(FuncType, n);
                for (types) |*t| {
                    const form = try s.byte();
                    if (form != 0x60) return s.fail("integer representation too long");
                    const np = try s.uleb(32);
                    const ps = try a.alloc(ValType, np);
                    for (ps) |*p| p.* = try s.valType();
                    const nr = try s.uleb(32);
                    const rs = try a.alloc(ValType, nr);
                    for (rs) |*p| p.* = try s.valType();
                    t.* = .{ .params = ps, .results = rs };
                }
                m.types = types;
            },
            2 => {
                const n = try s.uleb(32);
                const imps = try a.alloc(Import, n);
                for (imps) |*imp| {
                    const modname = try s.name();
                    const nm = try s.name();
                    const kind = try s.byte();
                    const desc: ImportDesc = switch (kind) {
                        0 => blk: {
                            m.num_imported_funcs += 1;
                            break :blk .{ .func = try s.uleb(32) };
                        },
                        1 => blk: {
                            m.num_imported_tables += 1;
                            const et = try s.refType();
                            break :blk .{ .table = .{ .elem = et, .limits = try s.limits() } };
                        },
                        2 => blk: {
                            m.num_imported_memories += 1;
                            break :blk .{ .memory = try s.limits() };
                        },
                        3 => blk: {
                            m.num_imported_globals += 1;
                            break :blk .{ .global = try s.globalType() };
                        },
                        else => return s.fail("malformed import kind"),
                    };
                    imp.* = .{ .module = modname, .name = nm, .desc = desc };
                }
                m.imports = imps;
            },
            3 => {
                const n = try s.uleb(32);
                const fs = try a.alloc(u32, n);
                for (fs) |*f| f.* = try s.uleb(32);
                m.funcs = fs;
                func_count = n;
            },
            4 => {
                const n = try s.uleb(32);
                const ts = try a.alloc(TableType, n);
                for (ts) |*t| {
                    const et = try s.refType();
                    t.* = .{ .elem = et, .limits = try s.limits() };
                }
                m.tables = ts;
            },
            5 => {
                const n = try s.uleb(32);
                const ms = try a.alloc(Limits, n);
                for (ms) |*l| l.* = try s.limits();
                m.memories = ms;
            },
            6 => {
                const n = try s.uleb(32);
                const gs = try a.alloc(Global, n);
                for (gs) |*g| {
                    const gt = try s.globalType();
                    const init = constExprOrInvalid(&s, &invalid) catch |e| return e;
                    g.* = .{ .type = gt, .init = init };
                }
                m.globals = gs;
            },
            7 => {
                const n = try s.uleb(32);
                const es = try a.alloc(Export, n);
                for (es) |*e| {
                    const nm = try s.name();
                    const kind = try s.byte();
                    if (kind > 3) return s.fail("malformed export kind");
                    e.* = .{ .name = nm, .kind = @enumFromInt(kind), .index = try s.uleb(32) };
                }
                m.exports = es;
            },
            8 => m.start = try s.uleb(32),
            9 => {
                const n = try s.uleb(32);
                const es = try a.alloc(Elem, n);
                for (es) |*e| e.* = try decodeElem(a, &s, &invalid);
                m.elems = es;
            },
            12 => m.data_count = try s.uleb(32),
            10 => {
                saw_code = true;
                const n = try s.uleb(32);
                if (n != (func_count orelse 0)) return s.fail("function and code section have inconsistent lengths");
                const cs = try a.alloc(Code, n);
                for (cs) |*c| {
                    const fsize = try s.uleb(32);
                    const fstart = s.pos;
                    if (fsize > s.bytes.len - fstart) return s.fail("unexpected end of section or function");
                    var f = Reader{ .bytes = s.bytes[0 .. fstart + fsize], .pos = fstart, .msg = msg };
                    const ngroups = try f.uleb(32);
                    var total: u64 = 0;
                    const save = f.pos;
                    var g: u32 = 0;
                    while (g < ngroups) : (g += 1) {
                        total += try f.uleb(32);
                        _ = try f.valType();
                    }
                    if (total > std.math.maxInt(u32)) return f.fail("too many locals");
                    f.pos = save;
                    const locals = try a.alloc(ValType, @intCast(total));
                    var k: usize = 0;
                    g = 0;
                    while (g < ngroups) : (g += 1) {
                        const cnt = try f.uleb(32);
                        const t = try f.valType();
                        @memset(locals[k .. k + cnt], t);
                        k += cnt;
                    }
                    const body = f.bytes[f.pos .. fstart + fsize];
                    if (body.len == 0 or body[body.len - 1] != 0x0b) return f.fail("END opcode expected");
                    c.* = .{ .locals = locals, .body = body, .body_offset = f.pos };
                    s.pos = fstart + fsize;
                }
                m.codes = cs;
            },
            11 => {
                const n = try s.uleb(32);
                if (m.data_count) |dc| if (dc != n) return s.fail("data count and data section have inconsistent lengths");
                const ds = try a.alloc(Data, n);
                for (ds) |*d| {
                    const flag = try s.uleb(32);
                    const mode: DataMode = switch (flag) {
                        0 => .{ .active = .{ .memory = 0, .offset = try constExprOrInvalid(&s, &invalid) } },
                        1 => .passive,
                        2 => blk: {
                            const mi = try s.uleb(32);
                            break :blk .{ .active = .{ .memory = mi, .offset = try constExprOrInvalid(&s, &invalid) } };
                        },
                        else => return s.fail("malformed data segment kind"),
                    };
                    const len = try s.uleb(32);
                    d.* = .{ .mode = mode, .bytes = try s.take(len) };
                }
                m.datas = ds;
            },
            else => return r.fail("malformed section id"),
        }
        if (s.pos != start + size) return r.fail("section size mismatch");
        r.pos = start + size;
    }

    if (!saw_code and (func_count orelse 0) != 0) return r.fail("function and code section have inconsistent lengths");
    if (m.data_count) |dc| if (dc != m.datas.len) return r.fail("data count and data section have inconsistent lengths");
    return .{ .module = m, .invalid = invalid };
}

fn constExprOrInvalid(s: *Reader, invalid: *?[]const u8) Error!ConstExpr {
    const save = s.pos;
    return s.constExpr() catch |e| {
        if (e == error.OutOfMemory) return e;
        const m = s.msg.*;
        if (std.mem.eql(u8, m, "constant expression required") or std.mem.eql(u8, m, "type mismatch")) {
            // Skip over the non-constant expression so decoding can continue:
            // scan opcodes until the matching end.
            s.pos = save;
            try skipExpr(s);
            if (invalid.* == null) invalid.* = m;
            return .{ .i32 = 0 };
        }
        return e;
    };
}

/// Skip a (possibly non-constant) instruction sequence up to its `end`.
fn skipExpr(s: *Reader) Error!void {
    var depth: u32 = 0;
    while (true) {
        const op = try s.byte();
        switch (op) {
            0x0b => {
                if (depth == 0) return;
                depth -= 1;
            },
            0x02, 0x03, 0x04 => {
                depth += 1;
                _ = try s.sleb(33);
            },
            0x41 => _ = try s.sleb(32),
            0x42 => _ = try s.sleb(64),
            0x43 => _ = try s.take(4),
            0x44 => _ = try s.take(8),
            0x20, 0x21, 0x22, 0x23, 0x24, 0x0c, 0x0d, 0x10, 0xd2, 0x25, 0x26 => _ = try s.uleb(32),
            0xd0 => _ = try s.byte(),
            0x28...0x3e => {
                _ = try s.uleb(32);
                _ = try s.uleb(32);
            },
            0x3f, 0x40 => _ = try s.byte(),
            0x11 => {
                _ = try s.uleb(32);
                _ = try s.uleb(32);
            },
            0x00, 0x01, 0x05, 0x0f, 0x1a, 0x1b, 0x45...0xc4, 0xd1 => {},
            else => return s.fail("illegal opcode"),
        }
    }
}

fn decodeElem(a: Allocator, s: *Reader, invalid: *?[]const u8) Error!Elem {
    const flag = try s.uleb(32);
    if (flag > 7) return s.fail("malformed elements segment kind");
    const passive_or_decl = flag & 1 != 0;
    const explicit_table = flag & 2 != 0;
    const uses_exprs = flag & 4 != 0;

    var mode: ElemMode = undefined;
    if (!passive_or_decl) {
        const table: u32 = if (explicit_table) try s.uleb(32) else 0;
        mode = .{ .active = .{ .table = table, .offset = try constExprOrInvalid(s, invalid) } };
    } else {
        mode = if (explicit_table) .declarative else .passive;
    }

    var et: ValType = .funcref;
    // flags 1,2,3 (and 5,6,7) carry an elemkind / reftype
    if (passive_or_decl or explicit_table) {
        if (uses_exprs) {
            et = try s.refType();
        } else {
            const k = try s.byte();
            if (k != 0x00) return s.fail("malformed element kind");
        }
    }

    const n = try s.uleb(32);
    const inits = try a.alloc(ConstExpr, n);
    for (inits) |*e| {
        if (uses_exprs) {
            e.* = try constExprOrInvalid(s, invalid);
        } else {
            e.* = .{ .ref_func = try s.uleb(32) };
        }
    }
    return .{ .type = et, .mode = mode, .inits = inits };
}
