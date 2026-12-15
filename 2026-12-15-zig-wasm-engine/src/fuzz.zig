//! `tide fuzz a.wasm b.wasm ...` — deterministic execution report used by
//! tools/fuzz.py to diff tide against wasmtime on wasm-smith modules.
//!
//! For each module it prints: validation verdict, instantiation outcome, the
//! result (or trap) of calling every exported function with fixed arguments,
//! then exported globals and an FNV-1a hash of every exported memory.

const std = @import("std");
const mod = @import("module.zig");
const compile = @import("compile.zig");
const rt = @import("runtime.zig");

fn argFor(t: mod.ValType, j: usize) u64 {
    const k: u64 = j + 1;
    return switch (t) {
        .i32 => @as(u32, @truncate(k *% 0x9e3779b1)),
        .i64 => k *% 0x9e3779b97f4a7c15,
        .f32 => @as(u32, @bitCast(@as(f32, @floatFromInt(k)) * 1.5)),
        .f64 => @bitCast(@as(f64, @floatFromInt(k)) * -2.25),
        else => 0,
    };
}

fn printVal(w: anytype, t: mod.ValType, v: u64) !void {
    switch (t) {
        .i32 => try w.print(" i32:{d}", .{@as(u32, @truncate(v))}),
        .i64 => try w.print(" i64:{d}", .{v}),
        .f32 => {
            const b: u32 = @truncate(v);
            if (b & 0x7f80_0000 == 0x7f80_0000 and b & 0x007f_ffff != 0) try w.writeAll(" f32:nan") else try w.print(" f32:{d}", .{b});
        },
        .f64 => {
            if (v & 0x7ff0_0000_0000_0000 == 0x7ff0_0000_0000_0000 and v & 0x000f_ffff_ffff_ffff != 0) try w.writeAll(" f64:nan") else try w.print(" f64:{d}", .{v});
        },
        else => try w.writeAll(if (v == 0) " ref:null" else " ref:nonnull"),
    }
}

fn trapName(msg: []const u8) []const u8 {
    // wasmtime folds "undefined element" into its table-out-of-bounds code
    if (std.mem.eql(u8, msg, "undefined element")) return "out of bounds table access";
    return msg;
}

fn fnv(data: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (data) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

pub fn report(gpa: std.mem.Allocator, path: []const u8, w: anytype, validate_only: bool) !void {
    try w.print("== {s}\n", .{std.fs.path.basename(path)});
    const bytes = try std.fs.cwd().readFileAlloc(gpa, path, 1 << 28);
    defer gpa.free(bytes);
    var msg: []const u8 = "";
    const dec = mod.decode(gpa, bytes, &msg) catch {
        try w.writeAll("validate: invalid\n");
        return;
    };
    const m = dec.module;
    defer m.deinit();
    compile.validate(gpa, m, dec.invalid, &msg) catch {
        try w.writeAll("validate: invalid\n");
        return;
    };
    try w.writeAll("validate: ok\n");
    if (validate_only) return;
    if (m.imports.len != 0) {
        try w.writeAll("inst: has-imports\n");
        return;
    }

    var store = rt.Store.init(gpa);
    defer store.arena.deinit();
    var machine = try rt.Machine.init(gpa, 1 << 20, 20_000);
    defer machine.deinit(gpa);
    const inst = rt.instantiate(&store, &machine, m, &.{}, &msg) catch |e| {
        if (e == error.Trap) {
            if (std.mem.eql(u8, msg, "call stack exhausted")) {
                try w.writeAll("exhausted\n");
            } else try w.print("inst: trap {s}\n", .{trapName(msg)});
        } else try w.print("inst: error {s}\n", .{@errorName(e)});
        return;
    };
    try w.writeAll("inst: ok\n");

    for (m.exports) |e| {
        if (e.kind != .func) continue;
        const f = inst.funcs[e.index];
        try w.print("call {s}:", .{std.fmt.fmtSliceHexLower(e.name)});
        const args = try gpa.alloc(u64, f.type.params.len);
        defer gpa.free(args);
        for (f.type.params, args, 0..) |t, *a, j| a.* = argFor(t, j);
        const res = try gpa.alloc(u64, f.type.results.len);
        defer gpa.free(res);
        machine.invoke(f, args, res) catch |err| {
            if (err != error.Trap) return err;
            if (std.mem.eql(u8, machine.trap_msg, "call stack exhausted")) {
                try w.writeAll("\nexhausted\n");
                return;
            }
            try w.print(" trap {s}\n", .{trapName(machine.trap_msg)});
            continue;
        };
        for (f.type.results, res) |t, v| try printVal(w, t, v);
        try w.writeAll("\n");
    }
    for (m.exports) |e| switch (e.kind) {
        .global => {
            const g = inst.globals[e.index];
            try w.print("global {s}:", .{std.fmt.fmtSliceHexLower(e.name)});
            try printVal(w, g.t, g.value);
            try w.writeAll("\n");
        },
        .memory => {
            const mm = inst.mems[e.index];
            try w.print("memory {s}: pages={d} fnv={x}\n", .{ std.fmt.fmtSliceHexLower(e.name), mm.pages(), fnv(mm.data) });
        },
        .table => {
            const t = inst.tables[e.index];
            var nonnull: usize = 0;
            for (t.items.items) |x| nonnull += @intFromBool(x != 0);
            try w.print("table {s}: size={d} nonnull={d}\n", .{ std.fmt.fmtSliceHexLower(e.name), t.items.items.len, nonnull });
        },
        .func => {},
    };
}
