//! Internal instruction set the validator compiles function bodies into.
//!
//! Numeric opcodes keep their Wasm byte value; 0xFC-prefixed ones become
//! 0x100 + subopcode; structured control flow is lowered into a few flat ops
//! with pre-resolved targets so the interpreter never searches for an `end`.

const std = @import("std");

pub const BaseOp = enum(u16) {
    // --- lowered control flow (0x200+) ---
    unreachable_ = 0x200,
    br, // a = target pc, b = keep | height << 32
    br_if, // same, pops i32 condition
    br_unless, // a = target pc; pops i32 condition, jumps when zero (no stack adjust)
    br_table, // a = first BrTarget index, b = number of non-default targets
    @"return",
    call, // a = function index
    call_indirect, // a = type index, b = table index
    drop,
    select,
    local_get, // a = slot
    local_set,
    local_tee,
    global_get, // a = global index
    global_set,
    table_get, // a = table
    table_set,
    table_init, // a = table, b = elem
    elem_drop, // a = elem
    table_copy, // a = dst table, b = src table
    table_grow,
    table_size,
    table_fill,
    memory_size,
    memory_grow,
    memory_init, // a = data
    data_drop,
    memory_copy,
    memory_fill,
    const_, // b = raw bits
    ref_null,
    ref_is_null,
    ref_func, // a = function index
    jump, // a = target pc, no stack adjustment

    // --- memory (same as wasm bytes; b = static offset) ---
    i32_load = 0x28,
    i64_load,
    f32_load,
    f64_load,
    i32_load8_s,
    i32_load8_u,
    i32_load16_s,
    i32_load16_u,
    i64_load8_s,
    i64_load8_u,
    i64_load16_s,
    i64_load16_u,
    i64_load32_s,
    i64_load32_u,
    i32_store,
    i64_store,
    f32_store,
    f64_store,
    i32_store8,
    i32_store16,
    i64_store8,
    i64_store16,
    i64_store32,

    // --- numeric (same as wasm bytes) ---
    i32_eqz = 0x45,
    i32_eq,
    i32_ne,
    i32_lt_s,
    i32_lt_u,
    i32_gt_s,
    i32_gt_u,
    i32_le_s,
    i32_le_u,
    i32_ge_s,
    i32_ge_u,
    i64_eqz,
    i64_eq,
    i64_ne,
    i64_lt_s,
    i64_lt_u,
    i64_gt_s,
    i64_gt_u,
    i64_le_s,
    i64_le_u,
    i64_ge_s,
    i64_ge_u,
    f32_eq,
    f32_ne,
    f32_lt,
    f32_gt,
    f32_le,
    f32_ge,
    f64_eq,
    f64_ne,
    f64_lt,
    f64_gt,
    f64_le,
    f64_ge,
    i32_clz,
    i32_ctz,
    i32_popcnt,
    i32_add,
    i32_sub,
    i32_mul,
    i32_div_s,
    i32_div_u,
    i32_rem_s,
    i32_rem_u,
    i32_and,
    i32_or,
    i32_xor,
    i32_shl,
    i32_shr_s,
    i32_shr_u,
    i32_rotl,
    i32_rotr,
    i64_clz,
    i64_ctz,
    i64_popcnt,
    i64_add,
    i64_sub,
    i64_mul,
    i64_div_s,
    i64_div_u,
    i64_rem_s,
    i64_rem_u,
    i64_and,
    i64_or,
    i64_xor,
    i64_shl,
    i64_shr_s,
    i64_shr_u,
    i64_rotl,
    i64_rotr,
    f32_abs,
    f32_neg,
    f32_ceil,
    f32_floor,
    f32_trunc,
    f32_nearest,
    f32_sqrt,
    f32_add,
    f32_sub,
    f32_mul,
    f32_div,
    f32_min,
    f32_max,
    f32_copysign,
    f64_abs,
    f64_neg,
    f64_ceil,
    f64_floor,
    f64_trunc,
    f64_nearest,
    f64_sqrt,
    f64_add,
    f64_sub,
    f64_mul,
    f64_div,
    f64_min,
    f64_max,
    f64_copysign,
    i32_wrap_i64,
    i32_trunc_f32_s,
    i32_trunc_f32_u,
    i32_trunc_f64_s,
    i32_trunc_f64_u,
    i64_extend_i32_s,
    i64_extend_i32_u,
    i64_trunc_f32_s,
    i64_trunc_f32_u,
    i64_trunc_f64_s,
    i64_trunc_f64_u,
    f32_convert_i32_s,
    f32_convert_i32_u,
    f32_convert_i64_s,
    f32_convert_i64_u,
    f32_demote_f64,
    f64_convert_i32_s,
    f64_convert_i32_u,
    f64_convert_i64_s,
    f64_convert_i64_u,
    f64_promote_f32,
    i32_reinterpret_f32,
    i64_reinterpret_f64,
    f32_reinterpret_i32,
    f64_reinterpret_i64,
    i32_extend8_s,
    i32_extend16_s,
    i64_extend8_s,
    i64_extend16_s,
    i64_extend32_s,

    // --- 0xFC prefix: 0x100 + sub ---
    i32_trunc_sat_f32_s = 0x100,
    i32_trunc_sat_f32_u,
    i32_trunc_sat_f64_s,
    i32_trunc_sat_f64_u,
    i64_trunc_sat_f32_s,
    i64_trunc_sat_f32_u,
    i64_trunc_sat_f64_s,
    i64_trunc_sat_f64_u,
};

// ---------------------------------------------------------------------------
// Fused super-instructions, generated at compile time from BaseOp:
//   <op>__l  : binary op whose right operand is local `a`   (local.get a; op)
//   <op>__k  : binary op whose right operand is constant `b` (t.const b; op)
//   <cmp>__br: compare fused with br_if (target/keep/height as in br_if)
//   <load>__la: load whose address is local `a`, offset `b`  (local.get a; load)
// ---------------------------------------------------------------------------

pub fn isBinary(v: u16) bool {
    return (v >= 0x46 and v <= 0x4f) or (v >= 0x51 and v <= 0x66) or (v >= 0x6a and v <= 0x78) or
        (v >= 0x7c and v <= 0x8a) or (v >= 0x92 and v <= 0x98) or (v >= 0xa0 and v <= 0xa6);
}
pub fn isIntCompare(v: u16) bool {
    return (v >= 0x46 and v <= 0x4f) or (v >= 0x51 and v <= 0x5a);
}

pub const Fuse = enum { local, constant, brif, load };
const suffix = [_][]const u8{ "__l", "__k", "__br", "__la" };

/// The IR opcode enum: every BaseOp plus the fused variants, numbered densely
/// so each dispatch site compiles to a compact jump table.
pub const Op = blk: {
    @setEvalBranchQuota(100000);
    const base = @typeInfo(BaseOp).@"enum".fields;
    var n = base.len;
    for (base) |f| {
        if (isBinary(f.value)) n += 2;
        if (isIntCompare(f.value)) n += 1;
        if (f.value >= 0x28 and f.value <= 0x35) n += 1;
    }
    var fields: [n]std.builtin.Type.EnumField = undefined;
    var i = 0;
    for (base) |f| {
        fields[i] = .{ .name = f.name, .value = i };
        i += 1;
    }
    for (base) |f| {
        if (isBinary(f.value)) {
            fields[i] = .{ .name = f.name ++ suffix[0], .value = i };
            fields[i + 1] = .{ .name = f.name ++ suffix[1], .value = i + 1 };
            i += 2;
        }
        if (isIntCompare(f.value)) {
            fields[i] = .{ .name = f.name ++ suffix[2], .value = i };
            i += 1;
        }
        if (f.value >= 0x28 and f.value <= 0x35) {
            fields[i] = .{ .name = f.name ++ suffix[3], .value = i };
            i += 1;
        }
    }
    break :blk @Type(.{ .@"enum" = .{ .tag_type = u16, .fields = &fields, .decls = &.{}, .is_exhaustive = true } });
};

/// Map a Wasm opcode (0xFC sub-opcodes as 0x100 + sub) to its IR op.
pub fn fromWasm(v: u16) Op {
    const b: BaseOp = @enumFromInt(v);
    return switch (b) {
        inline else => |t| @field(Op, @tagName(t)),
    };
}

/// Wasm opcode value of a non-fused op, or null.
pub fn wasmValue(op: Op) ?u16 {
    return switch (op) {
        inline else => |t| if (@hasField(BaseOp, @tagName(t))) @intFromEnum(@field(BaseOp, @tagName(t))) else null,
    };
}

pub fn fused(op: Op, comptime kind: Fuse) ?Op {
    return switch (op) {
        inline else => |t| if (@hasField(Op, @tagName(t) ++ suffix[@intFromEnum(kind)])) @field(Op, @tagName(t) ++ suffix[@intFromEnum(kind)]) else null,
    };
}

/// For a fused op (comptime), its kind and base op.
pub fn fusedParts(comptime op: Op) ?struct { kind: Fuse, base: Op } {
    const n = @tagName(op);
    for (suffix, 0..) |sfx, k| {
        if (std.mem.endsWith(u8, n, sfx)) return .{ .kind = @enumFromInt(k), .base = @field(Op, n[0 .. n.len - sfx.len]) };
    }
    return null;
}

pub const Instr = struct {
    op: Op,
    a: u32 = 0,
    b: u64 = 0,
};

pub const BrTarget = struct {
    pc: u32,
    keep: u32,
    height: u32,
};

pub fn packBr(keep: u32, height: u32) u64 {
    return @as(u64, keep) | (@as(u64, height) << 32);
}
