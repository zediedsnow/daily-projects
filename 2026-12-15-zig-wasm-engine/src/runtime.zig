//! Store, instantiation (Wasm 2.0 semantics) and the interpreter.

const std = @import("std");
const Allocator = std.mem.Allocator;
const mod = @import("module.zig");
const ir = @import("ir.zig");
const num = @import("num.zig");
const Func = @import("compile.zig").Func;
const Module = mod.Module;
const ValType = mod.ValType;

pub const PAGE = 65536;
pub const MAX_PAGES = 65536;
pub const MAX_TABLE = 10_000_000;

pub const HostFn = *const fn (ctx: ?*anyopaque, m: *Machine, args: []const u64, results: []u64) anyerror!void;

pub const FuncInst = struct {
    type: mod.FuncType,
    kind: union(enum) {
        wasm: struct { inst: *Instance, func: *const Func },
        host: struct { f: HostFn, ctx: ?*anyopaque },
    },
};

pub const Table = struct {
    elem: ValType,
    items: std.ArrayListUnmanaged(u64) = .{},
    max: ?u32,
};

pub const Memory = struct {
    data: []align(std.heap.page_size_min) u8 = &.{},
    max: ?u32,

    pub fn pages(self: *const Memory) u32 {
        return @intCast(self.data.len / PAGE);
    }

    /// Returns the old size in pages, or null on failure.
    pub fn grow(self: *Memory, delta: u32) ?u32 {
        const old = self.pages();
        const new = @as(u64, old) + delta;
        if (new > (self.max orelse MAX_PAGES) or new > MAX_PAGES) return null;
        if (delta == 0) return old;
        const new_len: usize = @intCast(new * PAGE);
        // Fresh anonymous mappings are zero-filled lazily by the kernel, so
        // growing never touches pages the program does not use. (Going through
        // std.mem.Allocator would fill new bytes with 0xAA in safe builds.)
        const fresh = std.posix.mmap(null, new_len, std.posix.PROT.READ | std.posix.PROT.WRITE, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0) catch return null;
        if (self.data.len != 0) {
            @memcpy(fresh[0..self.data.len], self.data);
            std.posix.munmap(@alignCast(self.data));
        }
        self.data = fresh;
        return old;
    }
};

pub const Global = struct {
    t: ValType,
    mutable: bool,
    value: u64,
};

pub const Extern = union(mod.ExternKind) {
    func: *FuncInst,
    table: *Table,
    memory: *Memory,
    global: *Global,
};

pub const Instance = struct {
    module: *Module,
    funcs: []*FuncInst,
    tables: []*Table,
    mems: []*Memory,
    globals: []*Global,
    elems: [][]const u64,
    datas: [][]const u8,

    pub fn getExport(self: *const Instance, name: []const u8) ?Extern {
        for (self.module.exports) |e| {
            if (std.mem.eql(u8, e.name, name)) return switch (e.kind) {
                .func => .{ .func = self.funcs[e.index] },
                .table => .{ .table = self.tables[e.index] },
                .memory => .{ .memory = self.mems[e.index] },
                .global => .{ .global = self.globals[e.index] },
            };
        }
        return null;
    }
};

pub const Error = error{ Trap, OutOfMemory, Unlinkable, Exit };

pub const Store = struct {
    arena: std.heap.ArenaAllocator,

    pub fn init(gpa: Allocator) Store {
        return .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    }

    pub fn alloc(self: *Store) Allocator {
        return self.arena.allocator();
    }

    pub fn hostFunc(self: *Store, t: mod.FuncType, f: HostFn, ctx: ?*anyopaque) !*FuncInst {
        const fi = try self.alloc().create(FuncInst);
        fi.* = .{ .type = t, .kind = .{ .host = .{ .f = f, .ctx = ctx } } };
        return fi;
    }
    pub fn newTable(self: *Store, elem: ValType, min: u32, max: ?u32) !*Table {
        const t = try self.alloc().create(Table);
        t.* = .{ .elem = elem, .max = max };
        try t.items.appendNTimes(std.heap.smp_allocator, 0, min);
        return t;
    }
    pub fn newMemory(self: *Store, min: u32, max: ?u32) !*Memory {
        const m = try self.alloc().create(Memory);
        m.* = .{ .max = max };
        if (m.grow(min) == null) return error.OutOfMemory;
        return m;
    }
    pub fn newGlobal(self: *Store, t: ValType, mutable: bool, value: u64) !*Global {
        const g = try self.alloc().create(Global);
        g.* = .{ .t = t, .mutable = mutable, .value = value };
        return g;
    }
};

fn limitsMatch(cur_min: u64, cur_max: ?u32, want: mod.Limits) bool {
    if (cur_min < want.min) return false;
    if (want.max) |wm| {
        const cm = cur_max orelse return false;
        if (cm > wm) return false;
    }
    return true;
}

fn evalConst(inst: *const Instance, e: mod.ConstExpr) u64 {
    return switch (e) {
        .i32 => |x| x,
        .i64 => |x| x,
        .f32 => |x| x,
        .f64 => |x| x,
        .ref_null => 0,
        .ref_func => |fi| @intFromPtr(inst.funcs[fi]),
        .global_get => |gi| inst.globals[gi].value,
    };
}

/// Instantiate `m` with already-resolved imports (in import order).
/// On a trap the partially initialised instance is still returned via `out`
/// so that side effects on shared tables/memories remain observable.
pub fn instantiate(store: *Store, machine: *Machine, m: *Module, imports: []const Extern, msg: *[]const u8) Error!*Instance {
    const a = store.alloc();
    if (imports.len != m.imports.len) {
        msg.* = "unknown import";
        return error.Unlinkable;
    }
    const inst = try a.create(Instance);
    inst.* = .{
        .module = m,
        .funcs = try a.alloc(*FuncInst, m.totalFuncs()),
        .tables = try a.alloc(*Table, m.totalTables()),
        .mems = try a.alloc(*Memory, m.totalMemories()),
        .globals = try a.alloc(*Global, m.totalGlobals()),
        .elems = try a.alloc([]const u64, m.elems.len),
        .datas = try a.alloc([]const u8, m.datas.len),
    };

    var nf: usize = 0;
    var nt: usize = 0;
    var nm: usize = 0;
    var ng: usize = 0;
    for (m.imports, imports) |imp, ext| {
        const bad = "incompatible import type";
        switch (imp.desc) {
            .func => |ti| {
                if (ext != .func or !ext.func.type.eql(m.types[ti])) {
                    msg.* = bad;
                    return error.Unlinkable;
                }
                inst.funcs[nf] = ext.func;
                nf += 1;
            },
            .table => |tt| {
                if (ext != .table or ext.table.elem != tt.elem or !limitsMatch(ext.table.items.items.len, ext.table.max, tt.limits)) {
                    msg.* = bad;
                    return error.Unlinkable;
                }
                inst.tables[nt] = ext.table;
                nt += 1;
            },
            .memory => |l| {
                if (ext != .memory or !limitsMatch(ext.memory.pages(), ext.memory.max, l)) {
                    msg.* = bad;
                    return error.Unlinkable;
                }
                inst.mems[nm] = ext.memory;
                nm += 1;
            },
            .global => |gt| {
                if (ext != .global or ext.global.t != gt.t or ext.global.mutable != gt.mutable) {
                    msg.* = bad;
                    return error.Unlinkable;
                }
                inst.globals[ng] = ext.global;
                ng += 1;
            },
        }
    }
    for (m.funcs, 0..) |ti, i| {
        const fi = try a.create(FuncInst);
        fi.* = .{ .type = m.types[ti], .kind = .{ .wasm = .{ .inst = inst, .func = &m.compiled[i] } } };
        inst.funcs[nf + i] = fi;
    }
    for (m.tables, 0..) |t, i| inst.tables[nt + i] = try store.newTable(t.elem, t.limits.min, t.limits.max);
    for (m.memories, 0..) |l, i| inst.mems[nm + i] = try store.newMemory(l.min, l.max);
    for (m.globals, 0..) |g, i| inst.globals[ng + i] = try store.newGlobal(g.type.t, g.type.mutable, evalConst(inst, g.init));
    for (m.elems, 0..) |e, i| {
        const refs = try a.alloc(u64, e.inits.len);
        for (e.inits, refs) |ie, *r| r.* = evalConst(inst, ie);
        inst.elems[i] = refs;
    }
    for (m.datas, 0..) |d, i| inst.datas[i] = d.bytes;

    // active / declarative element segments, in order
    for (m.elems, 0..) |e, i| switch (e.mode) {
        .active => |act| {
            const off: u32 = @truncate(evalConst(inst, act.offset));
            const tab = inst.tables[act.table];
            const src = inst.elems[i];
            if (@as(u64, off) + src.len > tab.items.items.len) {
                msg.* = "out of bounds table access";
                return error.Trap;
            }
            @memcpy(tab.items.items[off..][0..src.len], src);
            inst.elems[i] = &.{};
        },
        .declarative => inst.elems[i] = &.{},
        .passive => {},
    };
    for (m.datas, 0..) |d, i| switch (d.mode) {
        .active => |act| {
            const off: u32 = @truncate(evalConst(inst, act.offset));
            const mem = inst.mems[act.memory];
            if (@as(u64, off) + d.bytes.len > mem.data.len) {
                msg.* = "out of bounds memory access";
                return error.Trap;
            }
            @memcpy(mem.data[off..][0..d.bytes.len], d.bytes);
            inst.datas[i] = &.{};
        },
        .passive => {},
    };
    if (m.start) |s| {
        machine.invoke(inst.funcs[s], &.{}, &.{}) catch |err| {
            msg.* = machine.trap_msg;
            return err;
        };
    }
    return inst;
}

// ---------------------------------------------------------------------------
// Interpreter
// ---------------------------------------------------------------------------

const Frame = struct {
    inst: *Instance,
    func: *const Func,
    pc: u32,
    fp: u32,
};

pub const Machine = struct {
    stack: []u64,
    frames: []Frame,
    nframes: usize = 0,
    sp: usize = 0,
    trap_msg: []const u8 = "",
    exit_code: u32 = 0,
    instr_count: u64 = 0,

    pub fn init(gpa: Allocator, stack_slots: usize, max_frames: usize) !Machine {
        return .{
            .stack = try gpa.alloc(u64, stack_slots),
            .frames = try gpa.alloc(Frame, max_frames),
        };
    }

    pub fn deinit(self: *Machine, gpa: Allocator) void {
        gpa.free(self.stack);
        gpa.free(self.frames);
    }

    fn trap(self: *Machine, m: []const u8) Error {
        self.trap_msg = m;
        return error.Trap;
    }

    /// Call any function from the host.
    pub fn invoke(self: *Machine, f: *FuncInst, args: []const u64, results: []u64) Error!void {
        const base = self.sp;
        const saved_frames = self.nframes;
        defer {
            self.sp = base;
            self.nframes = saved_frames;
        }
        if (base + args.len + 16 > self.stack.len) return self.trap("call stack exhausted");
        @memcpy(self.stack[base..][0..args.len], args);
        switch (f.kind) {
            .host => |h| {
                self.sp = base + args.len;
                h.f(h.ctx, self, args, results) catch |e| return self.hostError(e);
            },
            .wasm => |w| {
                try self.run(w.inst, w.func, base);
                @memcpy(results, self.stack[base..][0..results.len]);
            },
        }
    }

    fn hostError(self: *Machine, e: anyerror) Error {
        return switch (e) {
            error.Exit => error.Exit,
            error.OutOfMemory => error.OutOfMemory,
            error.Trap => error.Trap,
            else => self.trap("host function failed"),
        };
    }

    fn run(self: *Machine, inst0: *Instance, func0: *const Func, base: usize) Error!void {
        @setEvalBranchQuota(100000);
        const entry_depth = self.nframes;
        var inst = inst0;
        var func = func0;
        var code = func.code.ptr;
        var pc: usize = 0;
        var fp: usize = base;
        const st = self.stack.ptr;
        const stack_len = self.stack.len;
        var mem: *Memory = if (inst.mems.len > 0) inst.mems[0] else undefined;
        // cached base/length of memory 0; refreshed on frame switches and memory.grow
        var mem_ptr: [*]u8 = if (inst.mems.len > 0) mem.data.ptr else undefined;
        var mem_len: u64 = if (inst.mems.len > 0) mem.data.len else 0;

        if (fp + func.nlocals + func.max_stack > stack_len) return self.trap("call stack exhausted");
        @memset(st[fp + func.nparams .. fp + func.nlocals], 0);
        var sp: usize = fp + func.nlocals;

        var ins = code[pc];
        pc += 1;
        while (true) {
            dispatch: switch (ins.op) {
                .unreachable_ => return self.trap("unreachable"),
                .jump => {
                    pc = ins.a;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .br => {
                    const keep: usize = @as(u32, @truncate(ins.b));
                    const dst = fp + @as(usize, @intCast(ins.b >> 32));
                    if (keep != 0 and dst != sp - keep) std.mem.copyForwards(u64, st[dst .. dst + keep], st[sp - keep .. sp]);
                    sp = dst + keep;
                    pc = ins.a;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .br_if => {
                    sp -= 1;
                    if (@as(u32, @truncate(st[sp])) != 0) {
                        const keep: usize = @as(u32, @truncate(ins.b));
                        const dst = fp + @as(usize, @intCast(ins.b >> 32));
                        if (keep != 0 and dst != sp - keep) std.mem.copyForwards(u64, st[dst .. dst + keep], st[sp - keep .. sp]);
                        sp = dst + keep;
                        pc = ins.a;
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .br_unless => {
                    sp -= 1;
                    if (@as(u32, @truncate(st[sp])) == 0) pc = ins.a;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .br_table => {
                    sp -= 1;
                    const i: u32 = @truncate(st[sp]);
                    const n: u32 = @intCast(ins.b);
                    const t = func.br_targets[ins.a + @min(i, n)];
                    const keep: usize = t.keep;
                    const dst = fp + t.height;
                    if (keep != 0 and dst != sp - keep) std.mem.copyForwards(u64, st[dst .. dst + keep], st[sp - keep .. sp]);
                    sp = dst + keep;
                    pc = t.pc;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .@"return" => {
                    const n: usize = func.nresults;
                    if (n != 0 and fp != sp - n) std.mem.copyForwards(u64, st[fp .. fp + n], st[sp - n .. sp]);
                    sp = fp + n;
                    if (self.nframes == entry_depth) return;
                    self.nframes -= 1;
                    const fr = self.frames[self.nframes];
                    inst = fr.inst;
                    func = fr.func;
                    code = func.code.ptr;
                    pc = fr.pc;
                    fp = fr.fp;
                    if (inst.mems.len > 0) {
                        mem = inst.mems[0];
                        mem_ptr = mem.data.ptr;
                        mem_len = mem.data.len;
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .call, .call_indirect => {
                    var callee: *FuncInst = undefined;
                    if (ins.op == .call) {
                        callee = inst.funcs[ins.a];
                    } else {
                        sp -= 1;
                        const idx: u32 = @truncate(st[sp]);
                        const tab = inst.tables[@intCast(ins.b)];
                        if (idx >= tab.items.items.len) return self.trap("undefined element");
                        const ref = tab.items.items[idx];
                        if (ref == 0) return self.trap("uninitialized element");
                        callee = @ptrFromInt(ref);
                        if (!callee.type.eql(inst.module.types[ins.a])) return self.trap("indirect call type mismatch");
                    }
                    const np = callee.type.params.len;
                    const new_fp = sp - np;
                    switch (callee.kind) {
                        .host => |h| {
                            var tmp: [16]u64 = undefined;
                            const nr = callee.type.results.len;
                            self.sp = sp;
                            h.f(h.ctx, self, st[new_fp..sp], tmp[0..nr]) catch |e| return self.hostError(e);
                            @memcpy(st[new_fp..][0..nr], tmp[0..nr]);
                            sp = new_fp + nr;
                            if (inst.mems.len > 0) {
                                mem_ptr = mem.data.ptr;
                                mem_len = mem.data.len;
                            }
                        },
                        .wasm => |w| {
                            if (self.nframes >= self.frames.len) return self.trap("call stack exhausted");
                            const nf = w.func;
                            if (new_fp + nf.nlocals + nf.max_stack > stack_len) return self.trap("call stack exhausted");
                            self.frames[self.nframes] = .{ .inst = inst, .func = func, .pc = @intCast(pc), .fp = @intCast(fp) };
                            self.nframes += 1;
                            inst = w.inst;
                            func = nf;
                            code = nf.code.ptr;
                            pc = 0;
                            fp = new_fp;
                            @memset(st[fp + nf.nparams .. fp + nf.nlocals], 0);
                            sp = fp + nf.nlocals;
                            if (inst.mems.len > 0) {
                                mem = inst.mems[0];
                                mem_ptr = mem.data.ptr;
                                mem_len = mem.data.len;
                            }
                        },
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .drop => {
                    sp -= 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .select => {
                    sp -= 2;
                    if (@as(u32, @truncate(st[sp + 1])) == 0) st[sp - 1] = st[sp];
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .local_get => {
                    st[sp] = st[fp + ins.a];
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .local_set => {
                    sp -= 1;
                    st[fp + ins.a] = st[sp];
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .local_tee => {
                    st[fp + ins.a] = st[sp - 1];
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .global_get => {
                    st[sp] = inst.globals[ins.a].value;
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .global_set => {
                    sp -= 1;
                    inst.globals[ins.a].value = st[sp];
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .const_ => {
                    st[sp] = ins.b;
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .ref_null => {
                    st[sp] = 0;
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .ref_is_null => {
                    st[sp - 1] = @intFromBool(st[sp - 1] == 0);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .ref_func => {
                    st[sp] = @intFromPtr(inst.funcs[ins.a]);
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },

                // ---------------- tables ----------------
                .table_get => {
                    const tab = inst.tables[ins.a];
                    const i: u32 = @truncate(st[sp - 1]);
                    if (i >= tab.items.items.len) return self.trap("out of bounds table access");
                    st[sp - 1] = tab.items.items[i];
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .table_set => {
                    sp -= 2;
                    const tab = inst.tables[ins.a];
                    const i: u32 = @truncate(st[sp]);
                    if (i >= tab.items.items.len) return self.trap("out of bounds table access");
                    tab.items.items[i] = st[sp + 1];
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .table_size => {
                    st[sp] = inst.tables[ins.a].items.items.len;
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .table_grow => {
                    sp -= 1;
                    const tab = inst.tables[ins.a];
                    const n: u32 = @truncate(st[sp]);
                    const fill = st[sp - 1];
                    const old = tab.items.items.len;
                    const new = @as(u64, old) + n;
                    const limit: u64 = @min(@as(u64, tab.max orelse std.math.maxInt(u32)), MAX_TABLE);
                    if (new > limit) {
                        st[sp - 1] = 0xffff_ffff;
                    } else {
                        tab.items.appendNTimes(std.heap.smp_allocator, fill, n) catch {
                            st[sp - 1] = 0xffff_ffff;
                            continue;
                        };
                        st[sp - 1] = old;
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .table_fill => {
                    sp -= 3;
                    const tab = inst.tables[ins.a];
                    const i: u32 = @truncate(st[sp]);
                    const val = st[sp + 1];
                    const n: u32 = @truncate(st[sp + 2]);
                    if (@as(u64, i) + n > tab.items.items.len) return self.trap("out of bounds table access");
                    @memset(tab.items.items[i..][0..n], val);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .table_copy => {
                    sp -= 3;
                    const dt = inst.tables[ins.a];
                    const stb = inst.tables[@intCast(ins.b)];
                    const d: u32 = @truncate(st[sp]);
                    const s: u32 = @truncate(st[sp + 1]);
                    const n: u32 = @truncate(st[sp + 2]);
                    if (@as(u64, s) + n > stb.items.items.len or @as(u64, d) + n > dt.items.items.len)
                        return self.trap("out of bounds table access");
                    if (d <= s) {
                        std.mem.copyForwards(u64, dt.items.items[d..][0..n], stb.items.items[s..][0..n]);
                    } else {
                        std.mem.copyBackwards(u64, dt.items.items[d..][0..n], stb.items.items[s..][0..n]);
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .table_init => {
                    sp -= 3;
                    const tab = inst.tables[ins.a];
                    const seg = inst.elems[@intCast(ins.b)];
                    const d: u32 = @truncate(st[sp]);
                    const s: u32 = @truncate(st[sp + 1]);
                    const n: u32 = @truncate(st[sp + 2]);
                    if (@as(u64, s) + n > seg.len or @as(u64, d) + n > tab.items.items.len)
                        return self.trap("out of bounds table access");
                    @memcpy(tab.items.items[d..][0..n], seg[s..][0..n]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .elem_drop => {
                    inst.elems[ins.a] = &.{};
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },

                // ---------------- memory ----------------
                .memory_size => {
                    st[sp] = mem.pages();
                    sp += 1;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .memory_grow => {
                    const delta: u32 = @truncate(st[sp - 1]);
                    st[sp - 1] = if (mem.grow(delta)) |old| old else 0xffff_ffff;
                    mem_ptr = mem.data.ptr;
                    mem_len = mem.data.len;
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .memory_fill => {
                    sp -= 3;
                    const d: u32 = @truncate(st[sp]);
                    const val: u8 = @truncate(st[sp + 1]);
                    const n: u32 = @truncate(st[sp + 2]);
                    if (@as(u64, d) + n > mem.data.len) return self.trap("out of bounds memory access");
                    @memset(mem.data[d..][0..n], val);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .memory_copy => {
                    sp -= 3;
                    const d: u32 = @truncate(st[sp]);
                    const s: u32 = @truncate(st[sp + 1]);
                    const n: u32 = @truncate(st[sp + 2]);
                    if (@as(u64, s) + n > mem.data.len or @as(u64, d) + n > mem.data.len)
                        return self.trap("out of bounds memory access");
                    if (d <= s) {
                        std.mem.copyForwards(u8, mem.data[d..][0..n], mem.data[s..][0..n]);
                    } else {
                        std.mem.copyBackwards(u8, mem.data[d..][0..n], mem.data[s..][0..n]);
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .memory_init => {
                    sp -= 3;
                    const seg = inst.datas[ins.a];
                    const d: u32 = @truncate(st[sp]);
                    const s: u32 = @truncate(st[sp + 1]);
                    const n: u32 = @truncate(st[sp + 2]);
                    if (@as(u64, s) + n > seg.len or @as(u64, d) + n > mem.data.len)
                        return self.trap("out of bounds memory access");
                    @memcpy(mem.data[d..][0..n], seg[s..][0..n]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .data_drop => {
                    inst.datas[ins.a] = &.{};
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },

                inline .i32_load, .i64_load, .f32_load, .f64_load, .i32_load8_s, .i32_load8_u, .i32_load16_s, .i32_load16_u, .i64_load8_s, .i64_load8_u, .i64_load16_s, .i64_load16_u, .i64_load32_s, .i64_load32_u => |op| {
                    const L = comptime loadType(op);
                    const ea = @as(u64, @as(u32, @truncate(st[sp - 1]))) + ins.b;
                    if (ea + @sizeOf(L.T) > mem_len) return self.trap("out of bounds memory access");
                    const p: *align(1) const L.T = @ptrCast(mem_ptr + @as(usize, @intCast(ea)));
                    const v = p.*;
                    st[sp - 1] = extendLoad(L, v);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i32_store, .i64_store, .f32_store, .f64_store, .i32_store8, .i32_store16, .i64_store8, .i64_store16, .i64_store32 => |op| {
                    const T = comptime storeType(op);
                    sp -= 2;
                    const ea = @as(u64, @as(u32, @truncate(st[sp]))) + ins.b;
                    if (ea + @sizeOf(T) > mem_len) return self.trap("out of bounds memory access");
                    const p: *align(1) T = @ptrCast(mem_ptr + @as(usize, @intCast(ea)));
                    p.* = @truncate(st[sp + 1]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },

                // ---------------- numeric ----------------
                .i32_eqz => {
                    st[sp - 1] = @intFromBool(@as(u32, @truncate(st[sp - 1])) == 0);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_eqz => {
                    st[sp - 1] = @intFromBool(st[sp - 1] == 0);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i32_eq, .i32_ne, .i32_lt_s, .i32_lt_u, .i32_gt_s, .i32_gt_u, .i32_le_s, .i32_le_u, .i32_ge_s, .i32_ge_u => |op| {
                    sp -= 1;
                    const b: u32 = @truncate(st[sp]);
                    const a: u32 = @truncate(st[sp - 1]);
                    st[sp - 1] = @intFromBool(cmpInt(u32, op, a, b));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i64_eq, .i64_ne, .i64_lt_s, .i64_lt_u, .i64_gt_s, .i64_gt_u, .i64_le_s, .i64_le_u, .i64_ge_s, .i64_ge_u => |op| {
                    sp -= 1;
                    st[sp - 1] = @intFromBool(cmpInt(u64, op, st[sp - 1], st[sp]));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .f32_eq, .f32_ne, .f32_lt, .f32_gt, .f32_le, .f32_ge => |op| {
                    sp -= 1;
                    const b: f32 = @bitCast(@as(u32, @truncate(st[sp])));
                    const a: f32 = @bitCast(@as(u32, @truncate(st[sp - 1])));
                    st[sp - 1] = @intFromBool(cmpFloat(op, a, b));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .f64_eq, .f64_ne, .f64_lt, .f64_gt, .f64_le, .f64_ge => |op| {
                    sp -= 1;
                    const b: f64 = @bitCast(st[sp]);
                    const a: f64 = @bitCast(st[sp - 1]);
                    st[sp - 1] = @intFromBool(cmpFloat(op, a, b));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_clz => {
                    st[sp - 1] = @clz(@as(u32, @truncate(st[sp - 1])));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_ctz => {
                    st[sp - 1] = @ctz(@as(u32, @truncate(st[sp - 1])));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_popcnt => {
                    st[sp - 1] = @popCount(@as(u32, @truncate(st[sp - 1])));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_clz => {
                    st[sp - 1] = @clz(st[sp - 1]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_ctz => {
                    st[sp - 1] = @ctz(st[sp - 1]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_popcnt => {
                    st[sp - 1] = @popCount(st[sp - 1]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i32_add, .i32_sub, .i32_mul, .i32_and, .i32_or, .i32_xor, .i32_shl, .i32_shr_s, .i32_shr_u, .i32_rotl, .i32_rotr => |op| {
                    sp -= 1;
                    const b: u32 = @truncate(st[sp]);
                    const a: u32 = @truncate(st[sp - 1]);
                    st[sp - 1] = intBin(u32, op, a, b);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i64_add, .i64_sub, .i64_mul, .i64_and, .i64_or, .i64_xor, .i64_shl, .i64_shr_s, .i64_shr_u, .i64_rotl, .i64_rotr => |op| {
                    sp -= 1;
                    st[sp - 1] = intBin(u64, op, st[sp - 1], st[sp]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i32_div_s, .i32_div_u, .i32_rem_s, .i32_rem_u => |op| {
                    sp -= 1;
                    const b: u32 = @truncate(st[sp]);
                    const a: u32 = @truncate(st[sp - 1]);
                    st[sp - 1] = try self.intDiv(u32, op, a, b);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i64_div_s, .i64_div_u, .i64_rem_s, .i64_rem_u => |op| {
                    sp -= 1;
                    st[sp - 1] = try self.intDiv(u64, op, st[sp - 1], st[sp]);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .f32_abs, .f32_neg, .f32_ceil, .f32_floor, .f32_trunc, .f32_nearest, .f32_sqrt => |op| {
                    const a: f32 = @bitCast(@as(u32, @truncate(st[sp - 1])));
                    st[sp - 1] = @as(u32, @bitCast(floatUn(op, a)));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .f64_abs, .f64_neg, .f64_ceil, .f64_floor, .f64_trunc, .f64_nearest, .f64_sqrt => |op| {
                    const a: f64 = @bitCast(st[sp - 1]);
                    st[sp - 1] = @bitCast(floatUn(op, a));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .f32_add, .f32_sub, .f32_mul, .f32_div, .f32_min, .f32_max, .f32_copysign => |op| {
                    sp -= 1;
                    const b: f32 = @bitCast(@as(u32, @truncate(st[sp])));
                    const a: f32 = @bitCast(@as(u32, @truncate(st[sp - 1])));
                    st[sp - 1] = @as(u32, @bitCast(floatBin(op, a, b)));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .f64_add, .f64_sub, .f64_mul, .f64_div, .f64_min, .f64_max, .f64_copysign => |op| {
                    sp -= 1;
                    const b: f64 = @bitCast(st[sp]);
                    const a: f64 = @bitCast(st[sp - 1]);
                    st[sp - 1] = @bitCast(floatBin(op, a, b));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_wrap_i64 => {
                    st[sp - 1] = @as(u32, @truncate(st[sp - 1]));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_extend_i32_s => {
                    st[sp - 1] = @bitCast(@as(i64, @as(i32, @bitCast(@as(u32, @truncate(st[sp - 1]))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_extend_i32_u => {
                    st[sp - 1] = @as(u32, @truncate(st[sp - 1]));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_extend8_s => {
                    st[sp - 1] = @as(u32, @bitCast(@as(i32, @as(i8, @bitCast(@as(u8, @truncate(st[sp - 1])))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_extend16_s => {
                    st[sp - 1] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(@as(u16, @truncate(st[sp - 1])))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_extend8_s => {
                    st[sp - 1] = @bitCast(@as(i64, @as(i8, @bitCast(@as(u8, @truncate(st[sp - 1]))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_extend16_s => {
                    st[sp - 1] = @bitCast(@as(i64, @as(i16, @bitCast(@as(u16, @truncate(st[sp - 1]))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_extend32_s => {
                    st[sp - 1] = @bitCast(@as(i64, @as(i32, @bitCast(@as(u32, @truncate(st[sp - 1]))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i32_trunc_f32_s, .i32_trunc_f32_u, .i32_trunc_f64_s, .i32_trunc_f64_u, .i64_trunc_f32_s, .i64_trunc_f32_u, .i64_trunc_f64_s, .i64_trunc_f64_u => |op| {
                    const C = comptime convType(op);
                    const x = readF(C.F, st[sp - 1]);
                    const r = num.truncChecked(C.I, x) catch |e| return self.trap(switch (e) {
                        error.InvalidConversion => "invalid conversion to integer",
                        error.IntegerOverflow => "integer overflow",
                    });
                    st[sp - 1] = widen(r);
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                inline .i32_trunc_sat_f32_s, .i32_trunc_sat_f32_u, .i32_trunc_sat_f64_s, .i32_trunc_sat_f64_u, .i64_trunc_sat_f32_s, .i64_trunc_sat_f32_u, .i64_trunc_sat_f64_s, .i64_trunc_sat_f64_u => |op| {
                    const C = comptime convType(op);
                    st[sp - 1] = widen(num.truncSat(C.I, readF(C.F, st[sp - 1])));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f32_convert_i32_s => {
                    st[sp - 1] = f32bits(@floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(st[sp - 1]))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f32_convert_i32_u => {
                    st[sp - 1] = f32bits(@floatFromInt(@as(u32, @truncate(st[sp - 1]))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f32_convert_i64_s => {
                    st[sp - 1] = f32bits(@floatFromInt(@as(i64, @bitCast(st[sp - 1]))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f32_convert_i64_u => {
                    st[sp - 1] = f32bits(@floatFromInt(st[sp - 1]));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f64_convert_i32_s => {
                    st[sp - 1] = @bitCast(@as(f64, @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(st[sp - 1])))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f64_convert_i32_u => {
                    st[sp - 1] = @bitCast(@as(f64, @floatFromInt(@as(u32, @truncate(st[sp - 1])))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f64_convert_i64_s => {
                    st[sp - 1] = @bitCast(@as(f64, @floatFromInt(@as(i64, @bitCast(st[sp - 1])))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f64_convert_i64_u => {
                    st[sp - 1] = @bitCast(@as(f64, @floatFromInt(st[sp - 1])));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f32_demote_f64 => {
                    st[sp - 1] = f32bits(@floatCast(@as(f64, @bitCast(st[sp - 1]))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .f64_promote_f32 => {
                    st[sp - 1] = @bitCast(@as(f64, @floatCast(@as(f32, @bitCast(@as(u32, @truncate(st[sp - 1])))))));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i32_reinterpret_f32, .f32_reinterpret_i32 => {
                    st[sp - 1] = @as(u32, @truncate(st[sp - 1]));
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
                .i64_reinterpret_f64, .f64_reinterpret_i64 => {
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },

                // ---------------- fused super-instructions ----------------
                inline else => |op| {
                    const parts = comptime ir.fusedParts(op).?;
                    const bop = parts.base;
                    switch (parts.kind) {
                        .local => st[sp - 1] = try self.evalBin(bop, st[sp - 1], st[fp + ins.a]),
                        .constant => st[sp - 1] = try self.evalBin(bop, st[sp - 1], ins.b),
                        .brif => {
                            sp -= 2;
                            if (try self.evalBin(bop, st[sp], st[sp + 1]) != 0) {
                                const keep: usize = @as(u32, @truncate(ins.b));
                                const dst = fp + @as(usize, @intCast(ins.b >> 32));
                                if (keep != 0 and dst != sp - keep) std.mem.copyForwards(u64, st[dst .. dst + keep], st[sp - keep .. sp]);
                                sp = dst + keep;
                                pc = ins.a;
                            }
                        },
                        .load => {
                            const L = comptime loadType(bop);
                            const ea = @as(u64, @as(u32, @truncate(st[fp + ins.a]))) + ins.b;
                            if (ea + @sizeOf(L.T) > mem_len) return self.trap("out of bounds memory access");
                            const p: *align(1) const L.T = @ptrCast(mem_ptr + @as(usize, @intCast(ea)));
                            st[sp] = extendLoad(L, p.*);
                            sp += 1;
                        },
                    }
                    ins = code[pc];
                    pc += 1;
                    continue :dispatch ins.op;
                },
            }
            ins = code[pc];
            pc += 1;
        }
    }

    /// Evaluate any binary numeric op or compare on raw slots (used by fused ops).
    inline fn evalBin(self: *Machine, comptime op: ir.Op, x: u64, y: u64) Error!u64 {
        @setEvalBranchQuota(100000);
        const n = comptime @tagName(op);
        const t = comptime n[0..3];
        const rest = comptime n[4..];
        const is_cmp = comptime for ([_][]const u8{ "eq", "ne", "lt", "gt", "le", "ge" }) |c| {
            if (std.mem.startsWith(u8, rest, c)) break true;
        } else false;
        if (comptime std.mem.eql(u8, t, "i32")) {
            const a: u32 = @truncate(x);
            const b: u32 = @truncate(y);
            if (is_cmp) return @intFromBool(cmpInt(u32, op, a, b));
            if (comptime std.mem.startsWith(u8, rest, "div") or std.mem.startsWith(u8, rest, "rem")) return try self.intDiv(u32, op, a, b);
            return intBin(u32, op, a, b);
        } else if (comptime std.mem.eql(u8, t, "i64")) {
            if (is_cmp) return @intFromBool(cmpInt(u64, op, x, y));
            if (comptime std.mem.startsWith(u8, rest, "div") or std.mem.startsWith(u8, rest, "rem")) return try self.intDiv(u64, op, x, y);
            return intBin(u64, op, x, y);
        } else if (comptime std.mem.eql(u8, t, "f32")) {
            const a: f32 = @bitCast(@as(u32, @truncate(x)));
            const b: f32 = @bitCast(@as(u32, @truncate(y)));
            if (is_cmp) return @intFromBool(cmpFloat(op, a, b));
            return @as(u32, @bitCast(floatBin(op, a, b)));
        } else {
            const a: f64 = @bitCast(x);
            const b: f64 = @bitCast(y);
            if (is_cmp) return @intFromBool(cmpFloat(op, a, b));
            return @bitCast(floatBin(op, a, b));
        }
    }

    inline fn intDiv(self: *Machine, comptime U: type, comptime op: ir.Op, a: U, b: U) Error!U {
        const S = std.meta.Int(.signed, @bitSizeOf(U));
        if (b == 0) return self.trap("integer divide by zero");
        const sa: S = @bitCast(a);
        const sb: S = @bitCast(b);
        return switch (op) {
            .i32_div_s, .i64_div_s => blk: {
                if (sa == std.math.minInt(S) and sb == -1) return self.trap("integer overflow");
                break :blk @bitCast(@divTrunc(sa, sb));
            },
            .i32_div_u, .i64_div_u => a / b,
            .i32_rem_s, .i64_rem_s => if (sb == -1) 0 else @bitCast(@rem(sa, sb)),
            .i32_rem_u, .i64_rem_u => a % b,
            else => unreachable,
        };
    }
};

inline fn extendLoad(comptime L: anytype, v: L.T) u64 {
    if (L.signed64) return @bitCast(@as(i64, v));
    if (L.signed32) return @as(u32, @bitCast(@as(i32, v)));
    return @as(std.meta.Int(.unsigned, @bitSizeOf(L.T)), @bitCast(v));
}

inline fn f32bits(x: f32) u64 {
    return @as(u32, @bitCast(x));
}

inline fn readF(comptime F: type, v: u64) F {
    return if (F == f32) @bitCast(@as(u32, @truncate(v))) else @bitCast(v);
}

inline fn widen(r: anytype) u64 {
    return switch (@TypeOf(r)) {
        i32 => @as(u32, @bitCast(r)),
        u32 => r,
        i64 => @bitCast(r),
        u64 => r,
        else => unreachable,
    };
}

fn convType(comptime op: ir.Op) struct { I: type, F: type } {
    @setEvalBranchQuota(100000);
    const n = @tagName(op);
    const I = if (std.mem.startsWith(u8, n, "i32"))
        (if (std.mem.endsWith(u8, n, "_s")) i32 else u32)
    else
        (if (std.mem.endsWith(u8, n, "_s")) i64 else u64);
    const F = if (std.mem.indexOf(u8, n, "f32") != null) f32 else f64;
    return .{ .I = I, .F = F };
}

fn loadType(comptime op: ir.Op) struct { T: type, signed32: bool, signed64: bool } {
    @setEvalBranchQuota(100000);
    return switch (op) {
        .i32_load, .f32_load => .{ .T = u32, .signed32 = false, .signed64 = false },
        .i64_load, .f64_load => .{ .T = u64, .signed32 = false, .signed64 = false },
        .i32_load8_s => .{ .T = i8, .signed32 = true, .signed64 = false },
        .i32_load8_u, .i64_load8_u => .{ .T = u8, .signed32 = false, .signed64 = false },
        .i32_load16_s => .{ .T = i16, .signed32 = true, .signed64 = false },
        .i32_load16_u, .i64_load16_u => .{ .T = u16, .signed32 = false, .signed64 = false },
        .i64_load8_s => .{ .T = i8, .signed32 = false, .signed64 = true },
        .i64_load16_s => .{ .T = i16, .signed32 = false, .signed64 = true },
        .i64_load32_s => .{ .T = i32, .signed32 = false, .signed64 = true },
        .i64_load32_u => .{ .T = u32, .signed32 = false, .signed64 = false },
        else => unreachable,
    };
}

fn storeType(comptime op: ir.Op) type {
    @setEvalBranchQuota(100000);
    return switch (op) {
        .i32_store, .f32_store, .i64_store32 => u32,
        .i64_store, .f64_store => u64,
        .i32_store8, .i64_store8 => u8,
        .i32_store16, .i64_store16 => u16,
        else => unreachable,
    };
}

inline fn cmpInt(comptime U: type, comptime op: ir.Op, a: U, b: U) bool {
    @setEvalBranchQuota(100000);
    const S = std.meta.Int(.signed, @bitSizeOf(U));
    const sa: S = @bitCast(a);
    const sb: S = @bitCast(b);
    const n = @tagName(op)[4..];
    if (comptime std.mem.eql(u8, n, "eq")) return a == b;
    if (comptime std.mem.eql(u8, n, "ne")) return a != b;
    if (comptime std.mem.eql(u8, n, "lt_s")) return sa < sb;
    if (comptime std.mem.eql(u8, n, "lt_u")) return a < b;
    if (comptime std.mem.eql(u8, n, "gt_s")) return sa > sb;
    if (comptime std.mem.eql(u8, n, "gt_u")) return a > b;
    if (comptime std.mem.eql(u8, n, "le_s")) return sa <= sb;
    if (comptime std.mem.eql(u8, n, "le_u")) return a <= b;
    if (comptime std.mem.eql(u8, n, "ge_s")) return sa >= sb;
    if (comptime std.mem.eql(u8, n, "ge_u")) return a >= b;
    unreachable;
}

inline fn cmpFloat(comptime op: ir.Op, a: anytype, b: @TypeOf(a)) bool {
    @setEvalBranchQuota(100000);
    const n = @tagName(op)[4..];
    if (comptime std.mem.eql(u8, n, "eq")) return a == b;
    if (comptime std.mem.eql(u8, n, "ne")) return a != b;
    if (comptime std.mem.eql(u8, n, "lt")) return a < b;
    if (comptime std.mem.eql(u8, n, "gt")) return a > b;
    if (comptime std.mem.eql(u8, n, "le")) return a <= b;
    if (comptime std.mem.eql(u8, n, "ge")) return a >= b;
    unreachable;
}

inline fn intBin(comptime U: type, comptime op: ir.Op, a: U, b: U) U {
    @setEvalBranchQuota(100000);
    const S = std.meta.Int(.signed, @bitSizeOf(U));
    const Sh = std.math.Log2Int(U);
    const sh: Sh = @truncate(b);
    const n = @tagName(op)[4..];
    if (comptime std.mem.eql(u8, n, "add")) return a +% b;
    if (comptime std.mem.eql(u8, n, "sub")) return a -% b;
    if (comptime std.mem.eql(u8, n, "mul")) return a *% b;
    if (comptime std.mem.eql(u8, n, "and")) return a & b;
    if (comptime std.mem.eql(u8, n, "or")) return a | b;
    if (comptime std.mem.eql(u8, n, "xor")) return a ^ b;
    if (comptime std.mem.eql(u8, n, "shl")) return a << sh;
    if (comptime std.mem.eql(u8, n, "shr_s")) return @bitCast(@as(S, @bitCast(a)) >> sh);
    if (comptime std.mem.eql(u8, n, "shr_u")) return a >> sh;
    if (comptime std.mem.eql(u8, n, "rotl")) return std.math.rotl(U, a, sh);
    if (comptime std.mem.eql(u8, n, "rotr")) return std.math.rotr(U, a, sh);
    unreachable;
}

inline fn floatUn(comptime op: ir.Op, a: anytype) @TypeOf(a) {
    @setEvalBranchQuota(100000);
    const n = @tagName(op)[4..];
    if (comptime std.mem.eql(u8, n, "abs")) return num.fabs(a);
    if (comptime std.mem.eql(u8, n, "neg")) return num.fneg(a);
    if (comptime std.mem.eql(u8, n, "ceil")) return num.ceil(a);
    if (comptime std.mem.eql(u8, n, "floor")) return num.floor(a);
    if (comptime std.mem.eql(u8, n, "trunc")) return num.trunc(a);
    if (comptime std.mem.eql(u8, n, "nearest")) return num.nearest(a);
    if (comptime std.mem.eql(u8, n, "sqrt")) return num.sqrt(a);
    unreachable;
}

inline fn floatBin(comptime op: ir.Op, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    @setEvalBranchQuota(100000);
    const n = @tagName(op)[4..];
    if (comptime std.mem.eql(u8, n, "add")) return a + b;
    if (comptime std.mem.eql(u8, n, "sub")) return a - b;
    if (comptime std.mem.eql(u8, n, "mul")) return a * b;
    if (comptime std.mem.eql(u8, n, "div")) return a / b;
    if (comptime std.mem.eql(u8, n, "min")) return num.fmin(a, b);
    if (comptime std.mem.eql(u8, n, "max")) return num.fmax(a, b);
    if (comptime std.mem.eql(u8, n, "copysign")) return num.fcopysign(a, b);
    unreachable;
}
