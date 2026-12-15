//! A small WASI preview1 subset: enough for freestanding C programs and
//! wasi-libc style startup (args, clocks, stdio, random, exit).

const std = @import("std");
const mod = @import("module.zig");
const rt = @import("runtime.zig");

const ESUCCESS: u64 = 0;
const EBADF: u64 = 8;
const ENOSYS: u64 = 52;

pub const Wasi = struct {
    args: []const []const u8,
    inst: ?*rt.Instance = null,
    out_buf: std.ArrayListUnmanaged(u8) = .{},

    pub fn flush(self: *Wasi) void {
        std.io.getStdOut().writeAll(self.out_buf.items) catch {};
        self.out_buf.clearRetainingCapacity();
    }

    fn mem(self: *Wasi) ![]u8 {
        const inst = self.inst orelse return error.Trap;
        if (inst.mems.len == 0) return error.Trap;
        return inst.mems[0].data;
    }
};

fn rd32(m: []u8, addr: u64) !u32 {
    if (addr + 4 > m.len) return error.Trap;
    return std.mem.readInt(u32, m[@intCast(addr)..][0..4], .little);
}
fn wr32(m: []u8, addr: u64, v: u32) !void {
    if (addr + 4 > m.len) return error.Trap;
    std.mem.writeInt(u32, m[@intCast(addr)..][0..4], v, .little);
}
fn wr64(m: []u8, addr: u64, v: u64) !void {
    if (addr + 8 > m.len) return error.Trap;
    std.mem.writeInt(u64, m[@intCast(addr)..][0..8], v, .little);
}
fn slice(m: []u8, addr: u64, len: u64) ![]u8 {
    if (addr + len > m.len) return error.Trap;
    return m[@intCast(addr)..][0..@intCast(len)];
}

fn ctxOf(p: ?*anyopaque) *Wasi {
    return @ptrCast(@alignCast(p.?));
}

fn fdWrite(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const w = ctxOf(p);
    const m = try w.mem();
    const fd: u32 = @truncate(a[0]);
    const iovs: u32 = @truncate(a[1]);
    const n: u32 = @truncate(a[2]);
    var total: u32 = 0;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const base = try rd32(m, @as(u64, iovs) + i * 8);
        const len = try rd32(m, @as(u64, iovs) + i * 8 + 4);
        const s = try slice(m, base, len);
        switch (fd) {
            1 => {
                try w.out_buf.appendSlice(std.heap.page_allocator, s);
                if (w.out_buf.items.len > 1 << 16) w.flush();
            },
            2 => {
                w.flush();
                std.io.getStdErr().writeAll(s) catch {};
            },
            else => {
                r[0] = EBADF;
                return;
            },
        }
        total += len;
    }
    try wr32(m, a[3], total);
    r[0] = ESUCCESS;
}

fn fdRead(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const w = ctxOf(p);
    const m = try w.mem();
    if (@as(u32, @truncate(a[0])) != 0) {
        r[0] = EBADF;
        return;
    }
    w.flush();
    const iovs: u32 = @truncate(a[1]);
    const n: u32 = @truncate(a[2]);
    var total: u32 = 0;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const base = try rd32(m, @as(u64, iovs) + i * 8);
        const len = try rd32(m, @as(u64, iovs) + i * 8 + 4);
        const s = try slice(m, base, len);
        const got = std.io.getStdIn().read(s) catch 0;
        total += @intCast(got);
        if (got < s.len) break;
    }
    try wr32(m, a[3], total);
    r[0] = ESUCCESS;
}

fn procExit(_: ?*anyopaque, machine: *rt.Machine, a: []const u64, _: []u64) anyerror!void {
    machine.exit_code = @truncate(a[0]);
    return error.Exit;
}

fn argsSizesGet(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const w = ctxOf(p);
    const m = try w.mem();
    var size: u32 = 0;
    for (w.args) |s| size += @intCast(s.len + 1);
    try wr32(m, a[0], @intCast(w.args.len));
    try wr32(m, a[1], size);
    r[0] = ESUCCESS;
}

fn argsGet(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const w = ctxOf(p);
    const m = try w.mem();
    var ptrs: u64 = a[0];
    var buf: u64 = a[1];
    for (w.args) |s| {
        try wr32(m, ptrs, @intCast(buf));
        ptrs += 4;
        const dst = try slice(m, buf, s.len + 1);
        @memcpy(dst[0..s.len], s);
        dst[s.len] = 0;
        buf += s.len + 1;
    }
    r[0] = ESUCCESS;
}

fn environSizesGet(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const m = try ctxOf(p).mem();
    try wr32(m, a[0], 0);
    try wr32(m, a[1], 0);
    r[0] = ESUCCESS;
}

fn environGet(_: ?*anyopaque, _: *rt.Machine, _: []const u64, r: []u64) anyerror!void {
    r[0] = ESUCCESS;
}

fn clockTimeGet(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const m = try ctxOf(p).mem();
    const id: u32 = @truncate(a[0]);
    const ns: i128 = if (id == 0) std.time.nanoTimestamp() else blk: {
        const ts = std.posix.clock_gettime(.MONOTONIC) catch break :blk 0;
        break :blk @as(i128, ts.sec) * 1_000_000_000 + ts.nsec;
    };
    try wr64(m, a[2], @intCast(ns));
    r[0] = ESUCCESS;
}

fn randomGet(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const m = try ctxOf(p).mem();
    std.crypto.random.bytes(try slice(m, a[0], a[1]));
    r[0] = ESUCCESS;
}

fn fdFdstatGet(p: ?*anyopaque, _: *rt.Machine, a: []const u64, r: []u64) anyerror!void {
    const m = try ctxOf(p).mem();
    const fd: u32 = @truncate(a[0]);
    if (fd > 2) {
        r[0] = EBADF;
        return;
    }
    const s = try slice(m, a[1], 24);
    @memset(s, 0);
    s[0] = 2; // character device
    r[0] = ESUCCESS;
}

fn badf(_: ?*anyopaque, _: *rt.Machine, _: []const u64, r: []u64) anyerror!void {
    if (r.len > 0) r[0] = EBADF;
}

fn nosys(_: ?*anyopaque, _: *rt.Machine, _: []const u64, r: []u64) anyerror!void {
    if (r.len > 0) r[0] = ENOSYS;
}

const table = [_]struct { name: []const u8, f: rt.HostFn }{
    .{ .name = "fd_write", .f = fdWrite },
    .{ .name = "fd_read", .f = fdRead },
    .{ .name = "proc_exit", .f = procExit },
    .{ .name = "args_sizes_get", .f = argsSizesGet },
    .{ .name = "args_get", .f = argsGet },
    .{ .name = "environ_sizes_get", .f = environSizesGet },
    .{ .name = "environ_get", .f = environGet },
    .{ .name = "clock_time_get", .f = clockTimeGet },
    .{ .name = "random_get", .f = randomGet },
    .{ .name = "fd_fdstat_get", .f = fdFdstatGet },
    .{ .name = "fd_prestat_get", .f = badf },
    .{ .name = "fd_prestat_dir_name", .f = badf },
    .{ .name = "fd_close", .f = badf },
    .{ .name = "fd_seek", .f = badf },
};

pub fn resolve(store: *rt.Store, ctx: *Wasi, m: *const mod.Module, imp: mod.Import) !rt.Extern {
    if (!std.mem.eql(u8, imp.module, "wasi_snapshot_preview1")) return error.UnknownImport;
    const ti = switch (imp.desc) {
        .func => |t| t,
        else => return error.UnknownImport,
    };
    const t = m.types[ti];
    for (table) |e| if (std.mem.eql(u8, e.name, imp.name))
        return .{ .func = try store.hostFunc(t, e.f, ctx) };
    // anything else exists but reports "not supported"
    return .{ .func = try store.hostFunc(t, nosys, ctx) };
}
