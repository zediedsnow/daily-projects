//! Runs WebAssembly spec-test scripts that tools/wast.py has lowered into
//! JSON lines (one command per line, modules as .wasm files).

const std = @import("std");
const Allocator = std.mem.Allocator;
const mod = @import("module.zig");
const compile = @import("compile.zig");
const rt = @import("runtime.zig");

const Action = struct {
    kind: []const u8, // "invoke" | "get"
    module: ?[]const u8 = null,
    field: []const u8,
    args: []const []const u8 = &.{},
};

const Command = struct {
    line: u32 = 0,
    cmd: []const u8,
    name: ?[]const u8 = null,
    file: ?[]const u8 = null,
    as: ?[]const u8 = null,
    action: ?Action = null,
    expected: []const []const u8 = &.{},
    text: ?[]const u8 = null,
};

const ExportMap = std.StringHashMapUnmanaged(rt.Extern);

pub const Stats = struct {
    passed: u32 = 0,
    failed: u32 = 0,
    skipped: u32 = 0,
};

const Runner = struct {
    gpa: Allocator,
    arena: Allocator,
    store: *rt.Store,
    machine: *rt.Machine,
    dir: []const u8,
    registry: std.StringHashMapUnmanaged(*ExportMap) = .{},
    named: std.StringHashMapUnmanaged(*rt.Instance) = .{},
    current: ?*rt.Instance = null,
    stats: Stats = .{},
    out: std.io.AnyWriter,
    file_label: []const u8,
    modules: std.ArrayListUnmanaged(*mod.Module) = .{},

    fn fail(self: *Runner, line: u32, comptime fmt: []const u8, args: anytype) void {
        self.stats.failed += 1;
        self.out.print("FAIL {s}:{d}: ", .{ self.file_label, line }) catch {};
        self.out.print(fmt ++ "\n", args) catch {};
    }

    const LoadResult = union(enum) {
        ok: *rt.Instance,
        malformed: []const u8,
        invalid: []const u8,
        unlinkable: []const u8,
        trap: []const u8,
    };

    fn load(self: *Runner, file: []const u8) !LoadResult {
        const path = try std.fs.path.join(self.arena, &.{ self.dir, file });
        const bytes = try std.fs.cwd().readFileAlloc(self.arena, path, 1 << 28);
        var msg: []const u8 = "";
        const dec = mod.decode(self.gpa, bytes, &msg) catch |e| switch (e) {
            error.Malformed => return .{ .malformed = msg },
            else => return e,
        };
        const m = dec.module;
        try self.modules.append(self.gpa, m);
        compile.validate(self.gpa, m, dec.invalid, &msg) catch |e| switch (e) {
            error.Malformed => return .{ .malformed = msg },
            error.Invalid => return .{ .invalid = msg },
            else => return e,
        };
        // resolve imports
        const imports = try self.arena.alloc(rt.Extern, m.imports.len);
        for (m.imports, imports) |imp, *ext| {
            const map = self.registry.get(imp.module) orelse return .{ .unlinkable = "unknown import" };
            ext.* = map.get(imp.name) orelse return .{ .unlinkable = "unknown import" };
            if (@intFromEnum(std.meta.activeTag(ext.*)) != @intFromEnum(std.meta.activeTag(imp.desc)))
                return .{ .unlinkable = "incompatible import type" };
        }
        const inst = rt.instantiate(self.store, self.machine, m, imports, &msg) catch |e| switch (e) {
            error.Unlinkable => return .{ .unlinkable = msg },
            error.Trap => return .{ .trap = msg },
            else => return e,
        };
        return .{ .ok = inst };
    }

    fn exportsOf(self: *Runner, inst: *rt.Instance) !*ExportMap {
        const map = try self.arena.create(ExportMap);
        map.* = .{};
        for (inst.module.exports) |e| try map.put(self.arena, e.name, inst.getExport(e.name).?);
        return map;
    }

    fn instFor(self: *Runner, name: ?[]const u8) ?*rt.Instance {
        if (name) |n| return self.named.get(n);
        return self.current;
    }

    const Outcome = union(enum) {
        values: []const u64,
        trap: []const u8,
        exhausted,
    };

    fn doAction(self: *Runner, a: Action, line: u32) !?Outcome {
        const inst = self.instFor(a.module) orelse {
            self.fail(line, "no module for action", .{});
            return null;
        };
        const ext = inst.getExport(a.field) orelse {
            self.fail(line, "unknown export \"{s}\"", .{a.field});
            return null;
        };
        if (std.mem.eql(u8, a.kind, "get")) {
            if (ext != .global) {
                self.fail(line, "export is not a global", .{});
                return null;
            }
            const v = try self.arena.alloc(u64, 1);
            v[0] = ext.global.value;
            return .{ .values = v };
        }
        if (ext != .func) {
            self.fail(line, "export is not a function", .{});
            return null;
        }
        const f = ext.func;
        if (a.args.len != f.type.params.len) {
            self.fail(line, "argument count mismatch", .{});
            return null;
        }
        const args = try self.arena.alloc(u64, a.args.len);
        for (a.args, args) |s, *v| v.* = parseValue(s) orelse {
            self.fail(line, "bad argument {s}", .{s});
            return null;
        };
        const results = try self.arena.alloc(u64, f.type.results.len);
        self.machine.invoke(f, args, results) catch |e| switch (e) {
            error.Trap => {
                if (std.mem.eql(u8, self.machine.trap_msg, "call stack exhausted")) return .exhausted;
                return .{ .trap = self.machine.trap_msg };
            },
            else => return e,
        };
        return .{ .values = results };
    }

    fn run(self: *Runner, c: Command) !void {
        const cmd = c.cmd;
        if (std.mem.eql(u8, cmd, "module")) {
            switch (try self.load(c.file.?)) {
                .ok => |inst| {
                    self.current = inst;
                    if (c.name) |n| try self.named.put(self.arena, n, inst);
                    self.stats.passed += 1;
                },
                .malformed => |m| self.fail(c.line, "module failed to decode: {s}", .{m}),
                .invalid => |m| self.fail(c.line, "module failed to validate: {s}", .{m}),
                .unlinkable => |m| self.fail(c.line, "module failed to link: {s}", .{m}),
                .trap => |m| self.fail(c.line, "module trapped during instantiation: {s}", .{m}),
            }
        } else if (std.mem.eql(u8, cmd, "register")) {
            const inst = self.instFor(c.name) orelse {
                self.fail(c.line, "register: no module", .{});
                return;
            };
            try self.registry.put(self.arena, c.as.?, try self.exportsOf(inst));
        } else if (std.mem.eql(u8, cmd, "action")) {
            const o = (try self.doAction(c.action.?, c.line)) orelse return;
            switch (o) {
                .values => self.stats.passed += 1,
                .trap => |m| self.fail(c.line, "unexpected trap: {s}", .{m}),
                .exhausted => self.fail(c.line, "unexpected stack exhaustion", .{}),
            }
        } else if (std.mem.eql(u8, cmd, "assert_return")) {
            const o = (try self.doAction(c.action.?, c.line)) orelse return;
            switch (o) {
                .values => |vals| {
                    if (vals.len != c.expected.len) {
                        self.fail(c.line, "result count {d} != {d}", .{ vals.len, c.expected.len });
                        return;
                    }
                    for (vals, c.expected) |v, e| {
                        if (!matches(v, e)) {
                            self.fail(c.line, "{s}: got 0x{x}, expected {s}", .{ c.action.?.field, v, e });
                            return;
                        }
                    }
                    self.stats.passed += 1;
                },
                .trap => |m| self.fail(c.line, "unexpected trap: {s}", .{m}),
                .exhausted => self.fail(c.line, "unexpected stack exhaustion", .{}),
            }
        } else if (std.mem.eql(u8, cmd, "assert_trap") or std.mem.eql(u8, cmd, "assert_exhaustion")) {
            const want = c.text orelse "";
            if (c.file) |file| {
                // instantiation must trap
                switch (try self.load(file)) {
                    .trap => |m| if (msgMatch(m, want)) {
                        self.stats.passed += 1;
                    } else self.fail(c.line, "trap message \"{s}\", expected \"{s}\"", .{ m, want }),
                    .ok => self.fail(c.line, "module instantiated, expected trap \"{s}\"", .{want}),
                    else => self.fail(c.line, "module failed before instantiation, expected trap", .{}),
                }
                return;
            }
            const o = (try self.doAction(c.action.?, c.line)) orelse return;
            switch (o) {
                .values => self.fail(c.line, "{s}: returned, expected trap \"{s}\"", .{ c.action.?.field, want }),
                .trap => |m| if (msgMatch(m, want)) {
                    self.stats.passed += 1;
                } else self.fail(c.line, "trap message \"{s}\", expected \"{s}\"", .{ m, want }),
                .exhausted => if (msgMatch("call stack exhausted", want)) {
                    self.stats.passed += 1;
                } else self.fail(c.line, "stack exhausted, expected \"{s}\"", .{want}),
            }
        } else if (std.mem.eql(u8, cmd, "assert_malformed") or std.mem.eql(u8, cmd, "assert_invalid") or
            std.mem.eql(u8, cmd, "assert_unlinkable") or std.mem.eql(u8, cmd, "assert_uninstantiable"))
        {
            const r = try self.load(c.file.?);
            const tag = std.meta.activeTag(r);
            const want: @TypeOf(tag) = if (cmd[7] == 'm') .malformed else if (cmd[7] == 'i') .invalid else if (cmd[9] == 'l') .unlinkable else .trap;
            if (tag == want) {
                self.stats.passed += 1;
            } else {
                const got: []const u8 = switch (r) {
                    .ok => "ok",
                    .malformed => |m| m,
                    .invalid => |m| m,
                    .unlinkable => |m| m,
                    .trap => |m| m,
                };
                self.fail(c.line, "{s}: expected {s} (\"{s}\"), got {s}: {s}", .{ cmd, @tagName(want), c.text orelse "", @tagName(tag), got });
            }
        } else if (std.mem.eql(u8, cmd, "skip")) {
            self.stats.skipped += 1;
        } else {
            self.fail(c.line, "unknown command {s}", .{cmd});
        }
    }
};

fn msgMatch(got: []const u8, want: []const u8) bool {
    return std.mem.startsWith(u8, want, got) or std.mem.startsWith(u8, got, want);
}

/// Values are "<type>:<payload>", payload being the raw bits in decimal.
fn parseValue(s: []const u8) ?u64 {
    const colon = std.mem.indexOfScalar(u8, s, ':') orelse return null;
    const t = s[0..colon];
    const p = s[colon + 1 ..];
    if (std.mem.eql(u8, p, "null")) return 0;
    const v = std.fmt.parseInt(u64, p, 10) catch return null;
    if (std.mem.eql(u8, t, "externref")) return v + 1;
    return v;
}

fn matches(v: u64, e: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, e, ':') orelse return false;
    const t = e[0..colon];
    const p = e[colon + 1 ..];
    if (std.mem.eql(u8, p, "nan:canonical") or std.mem.eql(u8, p, "nan:arithmetic")) {
        const canon = std.mem.eql(u8, p, "nan:canonical");
        if (std.mem.eql(u8, t, "f32")) {
            const b: u32 = @truncate(v);
            return if (canon) (b & 0x7fff_ffff) == 0x7fc0_0000 else (b & 0x7fc0_0000) == 0x7fc0_0000;
        } else {
            return if (canon) (v & 0x7fff_ffff_ffff_ffff) == 0x7ff8_0000_0000_0000 else (v & 0x7ff8_0000_0000_0000) == 0x7ff8_0000_0000_0000;
        }
    }
    if (std.mem.eql(u8, p, "nonnull")) return v != 0;
    const want = parseValue(e) orelse return false;
    if (std.mem.eql(u8, t, "i32") or std.mem.eql(u8, t, "f32")) return @as(u32, @truncate(v)) == @as(u32, @truncate(want));
    return v == want;
}

// --- the "spectest" host module ------------------------------------------------

fn hostNop(_: ?*anyopaque, _: *rt.Machine, _: []const u64, _: []u64) anyerror!void {}

fn spectest(arena: Allocator, store: *rt.Store) !*ExportMap {
    const map = try arena.create(ExportMap);
    map.* = .{};
    const V = mod.ValType;
    const sigs = [_]struct { n: []const u8, p: []const V }{
        .{ .n = "print", .p = &.{} },
        .{ .n = "print_i32", .p = &.{.i32} },
        .{ .n = "print_i64", .p = &.{.i64} },
        .{ .n = "print_f32", .p = &.{.f32} },
        .{ .n = "print_f64", .p = &.{.f64} },
        .{ .n = "print_i32_f32", .p = &.{ .i32, .f32 } },
        .{ .n = "print_f64_f64", .p = &.{ .f64, .f64 } },
    };
    for (sigs) |s| try map.put(arena, s.n, .{ .func = try store.hostFunc(.{ .params = s.p, .results = &.{} }, hostNop, null) });
    try map.put(arena, "global_i32", .{ .global = try store.newGlobal(.i32, false, 666) });
    try map.put(arena, "global_i64", .{ .global = try store.newGlobal(.i64, false, 666) });
    try map.put(arena, "global_f32", .{ .global = try store.newGlobal(.f32, false, @as(u32, @bitCast(@as(f32, 666.6)))) });
    try map.put(arena, "global_f64", .{ .global = try store.newGlobal(.f64, false, @bitCast(@as(f64, 666.6))) });
    try map.put(arena, "table", .{ .table = try store.newTable(.funcref, 10, 20) });
    try map.put(arena, "memory", .{ .memory = try store.newMemory(1, 2) });
    return map;
}

pub fn runScript(gpa: Allocator, path: []const u8, out: std.io.AnyWriter, verbose: bool) !Stats {
    _ = verbose;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var store = rt.Store.init(gpa);
    defer store.arena.deinit();
    var machine = try rt.Machine.init(gpa, 1 << 20, 50_000);
    defer machine.deinit(gpa);

    var runner = Runner{
        .gpa = gpa,
        .arena = arena,
        .store = &store,
        .machine = &machine,
        .dir = std.fs.path.dirname(path) orelse ".",
        .out = out,
        .file_label = std.fs.path.basename(path),
    };
    defer for (runner.modules.items) |m| m.deinit();
    try runner.registry.put(arena, "spectest", try spectest(arena, &store));

    const text = try std.fs.cwd().readFileAlloc(arena, path, 1 << 30);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const parsed = try std.json.parseFromSlice(Command, arena, line, .{ .ignore_unknown_fields = true });
        try runner.run(parsed.value);
    }
    return runner.stats;
}
