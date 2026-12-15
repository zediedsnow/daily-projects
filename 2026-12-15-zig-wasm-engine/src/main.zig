//! tide — a WebAssembly 2.0 engine.
//!
//!   tide run <file.wasm> [args...]        run a WASI command (_start)
//!   tide invoke <file.wasm> <export> [args...]   call an export, print results
//!   tide validate <file.wasm>             decode + validate only
//!   tide spec <script.jsonl>...           run lowered spec-test scripts

const std = @import("std");
const mod = @import("module.zig");
const compile = @import("compile.zig");
const rt = @import("runtime.zig");
const spec = @import("spec.zig");
const wasi = @import("wasi.zig");
const fuzz = @import("fuzz.zig");

fn usage() noreturn {
    std.debug.print(
        \\usage:
        \\  tide run <file.wasm> [args...]
        \\  tide invoke <file.wasm> <export> [args...]
        \\  tide validate <file.wasm>
        \\  tide spec <script.jsonl>...
        \\  tide fuzz <file.wasm>...
        \\
    , .{});
    std.process.exit(2);
}

fn loadModule(gpa: std.mem.Allocator, path: []const u8) !*mod.Module {
    const bytes = std.fs.cwd().readFileAlloc(gpa, path, 1 << 30) catch |e| {
        std.debug.print("tide: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        std.process.exit(1);
    };
    var msg: []const u8 = "";
    const dec = mod.decode(gpa, bytes, &msg) catch {
        std.debug.print("tide: malformed module: {s}\n", .{msg});
        std.process.exit(1);
    };
    compile.validate(gpa, dec.module, dec.invalid, &msg) catch |e| {
        std.debug.print("tide: {s} module: {s}\n", .{ if (e == error.Malformed) "malformed" else "invalid", msg });
        std.process.exit(1);
    };
    return dec.module;
}

pub fn main() !void {
    var gpa_state = std.heap.GeneralPurposeAllocator(.{}){};
    const gpa = if (@import("builtin").mode == .Debug) gpa_state.allocator() else std.heap.smp_allocator;
    const args = try std.process.argsAlloc(gpa);
    if (args.len < 3) usage();
    const cmd = args[1];

    if (std.mem.eql(u8, cmd, "spec")) {
        const stdout = std.io.getStdOut().writer();
        var bw = std.io.bufferedWriter(stdout);
        var total = spec.Stats{};
        for (args[2..]) |p| {
            const s = try spec.runScript(gpa, p, bw.writer().any(), false);
            try bw.writer().print("{s}: {d} passed, {d} failed, {d} skipped\n", .{ std.fs.path.basename(p), s.passed, s.failed, s.skipped });
            total.passed += s.passed;
            total.failed += s.failed;
            total.skipped += s.skipped;
        }
        try bw.writer().print("TOTAL: {d} passed, {d} failed, {d} skipped\n", .{ total.passed, total.failed, total.skipped });
        try bw.flush();
        std.process.exit(if (total.failed == 0) 0 else 1);
    }

    if (std.mem.eql(u8, cmd, "fuzz")) {
        var bw = std.io.bufferedWriter(std.io.getStdOut().writer());
        const vo = std.mem.eql(u8, args[2], "--validate-only");
        for (args[@as(usize, 2) + @intFromBool(vo) ..]) |p| {
            try fuzz.report(gpa, p, bw.writer(), vo);
            try bw.flush();
        }
        return;
    }

    const m = try loadModule(gpa, args[2]);
    if (std.mem.eql(u8, cmd, "validate")) {
        std.debug.print("ok: {d} functions, {d} imports, {d} exports\n", .{ m.funcs.len, m.imports.len, m.exports.len });
        return;
    }

    var store = rt.Store.init(gpa);
    var machine = try rt.Machine.init(gpa, 1 << 22, 100_000);
    var ctx = wasi.Wasi{ .args = args[2..] };
    if (std.mem.eql(u8, cmd, "invoke")) {
        if (args.len < 4) usage();
        ctx.args = args[2..3];
    } else if (!std.mem.eql(u8, cmd, "run")) usage();

    const imports = try gpa.alloc(rt.Extern, m.imports.len);
    for (m.imports, imports) |imp, *ext| {
        ext.* = wasi.resolve(&store, &ctx, m, imp) catch {
            std.debug.print("tide: unknown import {s}.{s}\n", .{ imp.module, imp.name });
            std.process.exit(1);
        };
    }
    var msg: []const u8 = "";
    const inst = rt.instantiate(&store, &machine, m, imports, &msg) catch |e| {
        if (e == error.Exit) {
            ctx.flush();
            std.process.exit(@truncate(machine.exit_code));
        }
        std.debug.print("tide: instantiation failed: {s}\n", .{msg});
        std.process.exit(1);
    };
    ctx.inst = inst;

    if (std.mem.eql(u8, cmd, "run")) {
        const start = inst.getExport("_start") orelse {
            std.debug.print("tide: module has no _start export\n", .{});
            std.process.exit(1);
        };
        machine.invoke(start.func, &.{}, &.{}) catch |e| {
            ctx.flush();
            if (e == error.Exit) std.process.exit(@truncate(machine.exit_code));
            std.debug.print("tide: trap: {s}\n", .{machine.trap_msg});
            std.process.exit(134);
        };
        ctx.flush();
        return;
    }

    // invoke
    const ext = inst.getExport(args[3]) orelse {
        std.debug.print("tide: no export named {s}\n", .{args[3]});
        std.process.exit(1);
    };
    if (ext != .func) {
        std.debug.print("tide: {s} is not a function\n", .{args[3]});
        std.process.exit(1);
    }
    const f = ext.func;
    const fargs = args[4..];
    if (fargs.len != f.type.params.len) {
        std.debug.print("tide: {s} takes {d} arguments\n", .{ args[3], f.type.params.len });
        std.process.exit(1);
    }
    const vals = try gpa.alloc(u64, fargs.len);
    for (fargs, f.type.params, vals) |s, t, *v| v.* = switch (t) {
        .i32 => @as(u32, @bitCast(try std.fmt.parseInt(i32, s, 0))),
        .i64 => @bitCast(try std.fmt.parseInt(i64, s, 0)),
        .f32 => @as(u32, @bitCast(try std.fmt.parseFloat(f32, s))),
        .f64 => @bitCast(try std.fmt.parseFloat(f64, s)),
        else => 0,
    };
    const results = try gpa.alloc(u64, f.type.results.len);
    var timer = try std.time.Timer.start();
    machine.invoke(f, vals, results) catch |e| {
        ctx.flush();
        if (e == error.Exit) std.process.exit(@truncate(machine.exit_code));
        std.debug.print("tide: trap: {s}\n", .{machine.trap_msg});
        std.process.exit(134);
    };
    const ns = timer.read();
    ctx.flush();
    const out = std.io.getStdOut().writer();
    for (results, f.type.results) |r, t| switch (t) {
        .i32 => try out.print("{d}\n", .{@as(i32, @bitCast(@as(u32, @truncate(r))))}),
        .i64 => try out.print("{d}\n", .{@as(i64, @bitCast(r))}),
        .f32 => try out.print("{d}\n", .{@as(f32, @bitCast(@as(u32, @truncate(r))))}),
        .f64 => try out.print("{d}\n", .{@as(f64, @bitCast(r))}),
        else => try out.print("ref 0x{x}\n", .{r}),
    };
    std.debug.print("({d:.3} ms)\n", .{@as(f64, @floatFromInt(ns)) / 1e6});
}
