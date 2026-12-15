//! Numeric semantics that need care to match the WebAssembly spec exactly:
//! NaN propagation, signed zeros, ties-to-even rounding and checked
//! float-to-int conversions.

const std = @import("std");

pub fn Bits(comptime T: type) type {
    return if (T == f32) u32 else u64;
}

pub inline fn toBits(x: anytype) Bits(@TypeOf(x)) {
    return @bitCast(x);
}

pub inline fn isNan(x: anytype) bool {
    return x != x;
}

/// Unary rounding ops: NaN inputs must come out as quiet NaNs.
pub inline fn ceil(x: anytype) @TypeOf(x) {
    if (isNan(x)) return x + x;
    return @ceil(x);
}
pub inline fn floor(x: anytype) @TypeOf(x) {
    if (isNan(x)) return x + x;
    return @floor(x);
}
pub inline fn trunc(x: anytype) @TypeOf(x) {
    if (isNan(x)) return x + x;
    return @trunc(x);
}
pub inline fn sqrt(x: anytype) @TypeOf(x) {
    return @sqrt(x);
}

/// Round to nearest, ties to even (IEEE roundeven).
pub fn nearest(x: anytype) @TypeOf(x) {
    const T = @TypeOf(x);
    if (isNan(x)) return x + x;
    const big: T = if (T == f32) 8388608.0 else 4503599627370496.0; // 2^mantissa
    if (@abs(x) >= big) return x;
    var r = @trunc(x);
    const d = @abs(x - r);
    const one: T = if (x < 0) -1.0 else 1.0;
    if (d > 0.5) {
        r += one;
    } else if (d == 0.5) {
        // tie: pick the even neighbour
        const half = r / 2.0;
        if (@trunc(half) != half) r += one;
    }
    return std.math.copysign(r, x);
}

pub fn fmin(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const T = @TypeOf(a);
    if (isNan(a) or isNan(b)) return a + b;
    if (a == b) return @bitCast(toBits(a) | toBits(b)); // -0 beats +0
    _ = T;
    return if (a < b) a else b;
}

pub fn fmax(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    if (isNan(a) or isNan(b)) return a + b;
    if (a == b) return @bitCast(toBits(a) & toBits(b)); // +0 beats -0
    return if (a > b) a else b;
}

pub inline fn fabs(x: anytype) @TypeOf(x) {
    const B = Bits(@TypeOf(x));
    const sign: B = @as(B, 1) << (@bitSizeOf(B) - 1);
    return @bitCast(toBits(x) & ~sign);
}
pub inline fn fneg(x: anytype) @TypeOf(x) {
    const B = Bits(@TypeOf(x));
    const sign: B = @as(B, 1) << (@bitSizeOf(B) - 1);
    return @bitCast(toBits(x) ^ sign);
}
pub inline fn fcopysign(a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const B = Bits(@TypeOf(a));
    const sign: B = @as(B, 1) << (@bitSizeOf(B) - 1);
    return @bitCast((toBits(a) & ~sign) | (toBits(b) & sign));
}

pub const ConvError = error{ InvalidConversion, IntegerOverflow };

/// Checked truncation (trapping). `I` is the target integer type.
pub fn truncChecked(comptime I: type, x: anytype) ConvError!I {
    if (isNan(x)) return error.InvalidConversion;
    const d: f64 = @floatCast(x);
    const ok = switch (I) {
        i32 => d > -2147483649.0 and d < 2147483648.0,
        u32 => d > -1.0 and d < 4294967296.0,
        i64 => d >= -9223372036854775808.0 and d < 9223372036854775808.0,
        u64 => d > -1.0 and d < 18446744073709551616.0,
        else => unreachable,
    };
    if (!ok) return error.IntegerOverflow;
    const t = @trunc(x);
    if (t == 0) return 0;
    return @intFromFloat(t);
}

/// Saturating truncation (non-trapping).
pub fn truncSat(comptime I: type, x: anytype) I {
    if (isNan(x)) return 0;
    return truncChecked(I, x) catch {
        return if (x < 0) std.math.minInt(I) else std.math.maxInt(I);
    };
}
