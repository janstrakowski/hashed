const std = @import("std");
const bc = @import("bytecode.zig");
const types_mod = @import("types.zig");
const sandbox = @import("sandbox.zig");
const lexer = @import("lexer.zig");
const parser_mod = @import("parser.zig");
const sema_mod = @import("sema.zig");

pub const TypeId = types_mod.TypeId;

pub const VmError = error{
    Panic,
    UnhandledFailure,
    ConstWriteTrap,
    OutOfBoundsMemory,
    InvalidOpcode,
    InvalidProc,
    SandboxEscape,
    CapabilityDenied,
    NotInGitRepo,
    OutOfMemory,
};

pub const RegVal = union(enum) {
    unit,
    bool_val: bool,
    int_val: i64,
    wide_int: []const u64,
    float_val: f64,
    f128_words: [4]u32,
    string_val: []const u8,
    ref: struct {
        addr: u32,
        read_only: bool,
    },
    type_val: TypeId,
    proc_val: u32,

    pub fn asI64(self: RegVal) i64 {
        return switch (self) {
            .int_val => |v| v,
            .bool_val => |b| @intFromBool(b),
            .ref => |r| @intCast(r.addr),
            .proc_val => |p| @intCast(p),
            .type_val => |t| @intCast(t),
            .float_val => |f| @intFromFloat(f),
            .wide_int => |w| if (w.len > 0) @bitCast(w[0]) else 0,
            else => 0,
        };
    }

    pub fn asF64(self: RegVal) f64 {
        return switch (self) {
            .float_val => |f| f,
            .f128_words => |w| f128ToF64(w),
            .int_val => |v| @floatFromInt(v),
            else => 0.0,
        };
    }

    pub fn asF128Unpacked(self: RegVal) f128 {
        return switch (self) {
            .f128_words => |w| f128Unpack(w),
            .float_val => |f| @floatCast(f),
            .int_val => |v| @floatFromInt(v),
            else => 0.0,
        };
    }

    pub fn asBool(self: RegVal) bool {
        return switch (self) {
            .bool_val => |b| b,
            .int_val => |v| v != 0,
            else => false,
        };
    }
};

/// Masks an unsigned integer to `bits` width (1..64).
pub fn maskUInt(val: u64, bits: u32) u64 {
    if (bits == 0 or bits >= 64) return val;
    const mask = (@as(u64, 1) << @intCast(bits)) - 1;
    return val & mask;
}

/// Sign-extends bit `bits - 1` across upper bits of an `i64` (1..64).
pub fn sextSInt(val: i64, bits: u32) i64 {
    if (bits == 0 or bits >= 64) return val;
    const shift: u6 = @intCast(64 - bits);
    return (val << shift) >> shift;
}

/// IEEE-754 binary128 helpers operating on packed `[4]u32` words.
pub fn f128Pack(v: f128) [4]u32 {
    const bits: u128 = @bitCast(v);
    return .{
        @truncate(bits),
        @truncate(bits >> 32),
        @truncate(bits >> 64),
        @truncate(bits >> 96),
    };
}

pub fn f128Unpack(w: [4]u32) f128 {
    const bits: u128 = @as(u128, w[0]) |
        (@as(u128, w[1]) << 32) |
        (@as(u128, w[2]) << 64) |
        (@as(u128, w[3]) << 96);
    return @bitCast(bits);
}

pub fn f128ToF64(w: [4]u32) f64 {
    return @floatCast(f128Unpack(w));
}

pub fn f128Add(a: [4]u32, b: [4]u32) [4]u32 {
    return f128Pack(f128Unpack(a) + f128Unpack(b));
}

pub fn f128Sub(a: [4]u32, b: [4]u32) [4]u32 {
    return f128Pack(f128Unpack(a) - f128Unpack(b));
}

pub fn f128Mul(a: [4]u32, b: [4]u32) [4]u32 {
    return f128Pack(f128Unpack(a) * f128Unpack(b));
}

pub fn f128Div(a: [4]u32, b: [4]u32) [4]u32 {
    return f128Pack(f128Unpack(a) / f128Unpack(b));
}

pub fn f128Neg(a: [4]u32) [4]u32 {
    return f128Pack(-f128Unpack(a));
}

pub fn f128CmpEq(a: [4]u32, b: [4]u32) bool {
    return f128Unpack(a) == f128Unpack(b);
}

pub fn f128CmpNe(a: [4]u32, b: [4]u32) bool {
    return f128Unpack(a) != f128Unpack(b);
}

pub fn f128CmpLt(a: [4]u32, b: [4]u32) bool {
    return f128Unpack(a) < f128Unpack(b);
}

pub fn f128CmpLe(a: [4]u32, b: [4]u32) bool {
    return f128Unpack(a) <= f128Unpack(b);
}

pub fn f128CmpGt(a: [4]u32, b: [4]u32) bool {
    return f128Unpack(a) > f128Unpack(b);
}

pub fn f128CmpGe(a: [4]u32, b: [4]u32) bool {
    return f128Unpack(a) >= f128Unpack(b);
}

/// IEEE-754 binary16 rounding/conversion helpers using Zig's native `f16`.
pub fn f16Round(v: f64) f64 {
    const h: f16 = @floatCast(v);
    return @floatCast(h);
}

pub fn f16ToF32(h: f16) f32 {
    return @floatCast(h);
}

pub fn f32ToF16(v: f32) f16 {
    return @floatCast(v);
}

pub fn f16ToF64(h: f16) f64 {
    return @floatCast(h);
}

pub fn f64ToF16(v: f64) f16 {
    return @floatCast(v);
}

pub fn f16ToF128(h: f16) [4]u32 {
    return f128Pack(@floatCast(h));
}

pub fn f128ToF16(w: [4]u32) f16 {
    return @floatCast(f128Unpack(w));
}

/// Computes the minimum number of 64-bit limbs needed for `bits` width.
pub fn wideLimbCount(bits: u32) usize {
    if (bits == 0) return 1;
    return (@as(usize, bits) + 63) / 64;
}

/// Masks upper bits above `bits` to zero in place (no-op when `bits == 0`).
pub fn wideMaskInPlace(limbs: []u64, bits: u32) void {
    if (bits == 0) return;
    const full_limbs: usize = @as(usize, bits) / 64;
    const rem_bits: u6 = @intCast(bits % 64);
    if (rem_bits != 0) {
        if (full_limbs < limbs.len) {
            limbs[full_limbs] &= (@as(u64, 1) << rem_bits) - 1;
            if (full_limbs + 1 < limbs.len) {
                @memset(limbs[full_limbs + 1 ..], 0);
            }
        }
    } else if (full_limbs < limbs.len) {
        @memset(limbs[full_limbs..], 0);
    }
}

/// Returns a copy of `a` masked to `bits` width (zero-extending if wider).
pub fn wideMask(allocator: std.mem.Allocator, a: []const u64, bits: u32) ![]u64 {
    const n = if (bits == 0) a.len else @max(a.len, wideLimbCount(bits));
    const out = try allocator.alloc(u64, n);
    @memset(out, 0);
    const copy_n = @min(a.len, n);
    @memcpy(out[0..copy_n], a[0..copy_n]);
    wideMaskInPlace(out, bits);
    return out;
}

/// Sign-extends bit `bits - 1` across all upper bits in place (no-op when `bits == 0`).
pub fn wideSextInPlace(limbs: []u64, bits: u32) void {
    if (bits == 0 or limbs.len == 0) return;
    const sign_bit_idx: usize = @as(usize, bits) - 1;
    const sign_limb: usize = sign_bit_idx / 64;
    const sign_pos: u6 = @intCast(sign_bit_idx % 64);
    if (sign_limb >= limbs.len) return;
    const is_neg = ((limbs[sign_limb] >> sign_pos) & 1) != 0;
    if (sign_pos < 63) {
        const low_mask = (@as(u64, 1) << (sign_pos + 1)) - 1;
        if (is_neg) {
            limbs[sign_limb] |= ~low_mask;
        } else {
            limbs[sign_limb] &= low_mask;
        }
    }
    if (sign_limb + 1 < limbs.len) {
        @memset(limbs[sign_limb + 1 ..], if (is_neg) std.math.maxInt(u64) else 0);
    }
}

/// Returns a copy of `a` sign-extended from bit `bits - 1`.
pub fn wideSext(allocator: std.mem.Allocator, a: []const u64, bits: u32) ![]u64 {
    const n = if (bits == 0) a.len else @max(a.len, wideLimbCount(bits));
    const out = try allocator.alloc(u64, n);
    @memset(out, 0);
    const copy_n = @min(a.len, n);
    @memcpy(out[0..copy_n], a[0..copy_n]);
    wideSextInPlace(out, bits);
    return out;
}

pub fn wideIsZero(a: []const u64) bool {
    for (a) |limb| {
        if (limb != 0) return false;
    }
    return true;
}

pub fn wideIsNegative(a: []const u64, bits: u32) bool {
    if (a.len == 0) return false;
    const eff_bits: usize = if (bits == 0) a.len * 64 else @as(usize, bits);
    const sign_limb = (eff_bits - 1) / 64;
    const sign_pos: u6 = @intCast((eff_bits - 1) % 64);
    if (sign_limb >= a.len) return false;
    return ((a[sign_limb] >> sign_pos) & 1) != 0;
}

/// Unsigned multi-limb comparison (missing upper limbs treated as 0).
pub fn wideCmpU(a: []const u64, b: []const u64) std.math.Order {
    const n = @max(a.len, b.len);
    var i = n;
    while (i > 0) {
        i -= 1;
        const av = if (i < a.len) a[i] else 0;
        const bv = if (i < b.len) b[i] else 0;
        if (av < bv) return .lt;
        if (av > bv) return .gt;
    }
    return .eq;
}

/// Signed two's-complement multi-limb comparison at `bits` width (`0` means full limb width).
pub fn wideCmpS(a: []const u64, b: []const u64, bits: u32) std.math.Order {
    const eff_n = if (bits == 0) @max(a.len, b.len) else wideLimbCount(bits);
    if (eff_n == 0) return .eq;
    const eff_bits: u32 = if (bits == 0) @intCast(eff_n * 64) else bits;
    const neg_a = wideIsNegative(a, eff_bits);
    const neg_b = wideIsNegative(b, eff_bits);
    if (neg_a and !neg_b) return .lt;
    if (!neg_a and neg_b) return .gt;
    const top_rem: u6 = @intCast(eff_bits % 64);
    const top_mask: u64 = if (top_rem == 0) std.math.maxInt(u64) else (@as(u64, 1) << top_rem) - 1;
    var i = eff_n;
    while (i > 0) {
        i -= 1;
        var av = if (i < a.len) a[i] else 0;
        var bv = if (i < b.len) b[i] else 0;
        if (i == eff_n - 1) {
            av &= top_mask;
            bv &= top_mask;
        }
        if (av < bv) return .lt;
        if (av > bv) return .gt;
    }
    return .eq;
}

/// Multi-limb unsigned integer addition (arbitrary N > 64).
pub fn wideAdd(allocator: std.mem.Allocator, a: []const u64, b: []const u64) ![]u64 {
    const n = @max(a.len, b.len);
    const out = try allocator.alloc(u64, n);
    var carry: u1 = 0;
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        const bv = if (i < b.len) b[i] else 0;
        const r1 = @addWithOverflow(av, bv);
        const r2 = @addWithOverflow(r1[0], carry);
        out[i] = r2[0];
        carry = r1[1] | r2[1];
    }
    return out;
}

pub fn wideSub(allocator: std.mem.Allocator, a: []const u64, b: []const u64) ![]u64 {
    const n = @max(a.len, b.len);
    const out = try allocator.alloc(u64, n);
    var borrow: u1 = 0;
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        const bv = if (i < b.len) b[i] else 0;
        const r1 = @subWithOverflow(av, bv);
        const r2 = @subWithOverflow(r1[0], borrow);
        out[i] = r2[0];
        borrow = r1[1] | r2[1];
    }
    return out;
}

fn wideNegInPlace(limbs: []u64) void {
    var carry: u1 = 1;
    for (limbs) |*limb| {
        const r = @addWithOverflow(~limb.*, carry);
        limb.* = r[0];
        carry = r[1];
    }
}

/// Two's-complement negation for wide integers, masked to `bits` (if `bits > 0`).
pub fn wideNeg(allocator: std.mem.Allocator, a: []const u64, bits: u32) ![]u64 {
    const n = if (bits == 0) a.len else @max(a.len, wideLimbCount(bits));
    const out = try allocator.alloc(u64, n);
    var carry: u1 = 1;
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        const r = @addWithOverflow(~av, carry);
        out[i] = r[0];
        carry = r[1];
    }
    wideMaskInPlace(out, bits);
    return out;
}

/// Schoolbook multi-limb multiplication, masked to `bits` (if `bits > 0`).
pub fn wideMul(allocator: std.mem.Allocator, a: []const u64, b: []const u64, bits: u32) ![]u64 {
    const base_n = @max(a.len, b.len);
    const n = if (bits == 0) base_n else @max(base_n, wideLimbCount(bits));
    const out = try allocator.alloc(u64, n);
    @memset(out, 0);
    for (a, 0..) |av, i| {
        if (i >= n) break;
        if (av == 0) continue;
        var carry: u128 = 0;
        for (b, 0..) |bv, j| {
            if (i + j >= n) break;
            const prod: u128 = @as(u128, av) * @as(u128, bv) + @as(u128, out[i + j]) + carry;
            out[i + j] = @truncate(prod);
            carry = prod >> 64;
        }
        var k = i + b.len;
        while (carry != 0 and k < n) : (k += 1) {
            const sum: u128 = @as(u128, out[k]) + carry;
            out[k] = @truncate(sum);
            carry = sum >> 64;
        }
    }
    wideMaskInPlace(out, bits);
    return out;
}

pub const WideDivMod = struct {
    quot: []u64,
    rem: []u64,
};

fn wideSubInPlace(dst: []u64, b: []const u64) void {
    var borrow: u1 = 0;
    for (0..dst.len) |i| {
        const bv = if (i < b.len) b[i] else 0;
        const r1 = @subWithOverflow(dst[i], bv);
        const r2 = @subWithOverflow(r1[0], borrow);
        dst[i] = r2[0];
        borrow = r1[1] | r2[1];
    }
}

/// Unsigned multi-limb binary long division. Caller must ensure `b` is non-zero.
pub fn wideDivModU(allocator: std.mem.Allocator, a: []const u64, b: []const u64, bits: u32) !WideDivMod {
    const a_eff = try wideMask(allocator, a, bits);
    defer allocator.free(a_eff);
    const b_eff = try wideMask(allocator, b, bits);
    defer allocator.free(b_eff);
    const n = @max(a_eff.len, b_eff.len);
    const quot = try allocator.alloc(u64, n);
    errdefer allocator.free(quot);
    @memset(quot, 0);
    const rem = try allocator.alloc(u64, n);
    errdefer allocator.free(rem);
    @memset(rem, 0);

    var bit_i: usize = n * 64;
    while (bit_i > 0) {
        bit_i -= 1;
        // Shift rem left by 1 bit.
        var carry: u64 = 0;
        for (rem) |*limb| {
            const next_carry = limb.* >> 63;
            limb.* = (limb.* << 1) | carry;
            carry = next_carry;
        }
        // Bring down current bit of a_eff.
        const limb_idx = bit_i / 64;
        const bit_pos: u6 = @intCast(bit_i % 64);
        if (limb_idx < a_eff.len) {
            rem[0] |= (a_eff[limb_idx] >> bit_pos) & 1;
        }
        if (wideCmpU(rem, b_eff) != .lt) {
            wideSubInPlace(rem, b_eff);
            quot[limb_idx] |= @as(u64, 1) << bit_pos;
        }
    }
    wideMaskInPlace(quot, bits);
    wideMaskInPlace(rem, bits);
    return .{ .quot = quot, .rem = rem };
}

/// Signed multi-limb division/remainder with truncation toward zero. Caller must ensure `b` is non-zero.
pub fn wideDivModS(allocator: std.mem.Allocator, a: []const u64, b: []const u64, bits: u32) !WideDivMod {
    const base_n = @max(a.len, b.len);
    const eff_bits: u32 = if (bits == 0) @intCast(base_n * 64) else bits;
    const neg_a = wideIsNegative(a, eff_bits);
    const neg_b = wideIsNegative(b, eff_bits);
    const abs_a = if (neg_a) try wideNeg(allocator, a, eff_bits) else try wideMask(allocator, a, eff_bits);
    defer allocator.free(abs_a);
    const abs_b = if (neg_b) try wideNeg(allocator, b, eff_bits) else try wideMask(allocator, b, eff_bits);
    defer allocator.free(abs_b);

    const dm = try wideDivModU(allocator, abs_a, abs_b, eff_bits);
    if (neg_a != neg_b) {
        wideNegInPlace(dm.quot);
    }
    wideSextInPlace(dm.quot, eff_bits);
    if (neg_a) {
        wideNegInPlace(dm.rem);
    }
    wideSextInPlace(dm.rem, eff_bits);
    return dm;
}

pub fn wideAnd(allocator: std.mem.Allocator, a: []const u64, b: []const u64) ![]u64 {
    const n = @max(a.len, b.len);
    const out = try allocator.alloc(u64, n);
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        const bv = if (i < b.len) b[i] else 0;
        out[i] = av & bv;
    }
    return out;
}

pub fn wideOr(allocator: std.mem.Allocator, a: []const u64, b: []const u64) ![]u64 {
    const n = @max(a.len, b.len);
    const out = try allocator.alloc(u64, n);
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        const bv = if (i < b.len) b[i] else 0;
        out[i] = av | bv;
    }
    return out;
}

pub fn wideXor(allocator: std.mem.Allocator, a: []const u64, b: []const u64) ![]u64 {
    const n = @max(a.len, b.len);
    const out = try allocator.alloc(u64, n);
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        const bv = if (i < b.len) b[i] else 0;
        out[i] = av ^ bv;
    }
    return out;
}

pub fn wideNot(allocator: std.mem.Allocator, a: []const u64, bits: u32) ![]u64 {
    const n = if (bits == 0) a.len else @max(a.len, wideLimbCount(bits));
    const out = try allocator.alloc(u64, n);
    for (0..n) |i| {
        const av = if (i < a.len) a[i] else 0;
        out[i] = ~av;
    }
    wideMaskInPlace(out, bits);
    return out;
}

pub fn wideShl(allocator: std.mem.Allocator, a: []const u64, shift: u64, bits: u32) ![]u64 {
    const n = if (bits == 0) a.len else @max(a.len, wideLimbCount(bits));
    const out = try allocator.alloc(u64, n);
    @memset(out, 0);
    const limb_shift_u64 = shift / 64;
    if (limb_shift_u64 < n) {
        const limb_shift: usize = @intCast(limb_shift_u64);
        const bit_shift: u6 = @intCast(shift % 64);
        for (limb_shift..n) |i| {
            const src_idx = i - limb_shift;
            const lo = if (src_idx < a.len) a[src_idx] else 0;
            var val = lo << bit_shift;
            if (bit_shift != 0 and src_idx > 0 and (src_idx - 1) < a.len) {
                val |= a[src_idx - 1] >> @intCast(@as(u7, 64) - bit_shift);
            }
            out[i] = val;
        }
    }
    wideMaskInPlace(out, bits);
    return out;
}

pub fn wideShr(allocator: std.mem.Allocator, a: []const u64, shift: u64, bits: u32, signed: bool) ![]u64 {
    const n = if (bits == 0) a.len else @max(a.len, wideLimbCount(bits));
    const src = if (signed) try wideSext(allocator, a, bits) else try wideMask(allocator, a, bits);
    defer allocator.free(src);
    const eff_bits: u32 = if (bits == 0) @intCast(src.len * 64) else bits;
    const is_neg = signed and wideIsNegative(src, eff_bits);
    const fill: u64 = if (is_neg) std.math.maxInt(u64) else 0;
    const out = try allocator.alloc(u64, n);
    const limb_shift_u64 = shift / 64;
    const bit_shift: u6 = @intCast(shift % 64);
    for (0..n) |i| {
        const src_idx_u64 = @as(u64, i) + limb_shift_u64;
        const lo = if (src_idx_u64 < src.len) src[@intCast(src_idx_u64)] else fill;
        var val = lo >> bit_shift;
        if (bit_shift != 0) {
            const hi_idx_u64 = src_idx_u64 + 1;
            const hi = if (hi_idx_u64 < src.len) src[@intCast(hi_idx_u64)] else fill;
            val |= hi << @intCast(@as(u7, 64) - bit_shift);
        }
        out[i] = val;
    }
    if (bits > 0) {
        if (signed) {
            wideSextInPlace(out, bits);
        } else {
            wideMaskInPlace(out, bits);
        }
    }
    return out;
}

fn wideRegSlice(val: RegVal, buf: *[1]u64) []const u64 {
    if (val == .wide_int) return val.wide_int;
    buf[0] = @bitCast(val.asI64());
    return buf[0..];
}

fn wideRegOperand(allocator: std.mem.Allocator, val: RegVal, target_limbs: usize, signed: bool) !struct { limbs: []const u64, owned: ?[]u64 } {
    if (val == .wide_int) return .{ .limbs = val.wide_int, .owned = null };
    const n = @max(target_limbs, 1);
    const buf = try allocator.alloc(u64, n);
    const iv = val.asI64();
    buf[0] = @bitCast(iv);
    if (n > 1) {
        const fill: u64 = if (signed and iv < 0) std.math.maxInt(u64) else 0;
        @memset(buf[1..], fill);
    }
    return .{ .limbs = buf, .owned = buf };
}

const SlotEntry = struct {
    val: RegVal = .unit,
    size: u32 = 8,
    read_only: bool = false,
};

pub const RegisteredModule = struct {
    name: []const u8,
    resolved_path: []const u8,
};

pub const Vm = struct {
    allocator: std.mem.Allocator,
    types: *types_mod.TypeStore,
    policy: sandbox.CapabilityPolicy = .path_mode,
    io: ?std.Io = null,
    stdout: ?*std.Io.Writer = null,
    stderr: ?*std.Io.Writer = null,

    /// Memory slots with per-slot READ_ONLY protection bitmap for const traps.
    slots: std.ArrayListUnmanaged(SlotEntry) = .empty,
    /// Module-level global variable slots.
    globals: std.ArrayListUnmanaged(RegVal) = .empty,
    /// Dedicated 1-bit failure flag (`FF`).
    ff: bool = false,
    panic_msg: ?[]const u8 = null,
    registered_modules: std.ArrayListUnmanaged(RegisteredModule) = .empty,

    pub fn init(allocator: std.mem.Allocator, types: *types_mod.TypeStore, policy: sandbox.CapabilityPolicy) Vm {
        return .{
            .allocator = allocator,
            .types = types,
            .policy = policy,
        };
    }

    pub fn deinit(self: *Vm) void {
        self.slots.deinit(self.allocator);
        self.globals.deinit(self.allocator);
        self.registered_modules.deinit(self.allocator);
    }

    fn allocSlot(self: *Vm, size: u32, read_only: bool) !u32 {
        const addr: u32 = @intCast(self.slots.items.len);
        try self.slots.append(self.allocator, .{
            .val = .unit,
            .size = size,
            .read_only = read_only,
        });
        return addr;
    }

    pub fn runEntry(self: *Vm, mod: bc.BcModule) VmError!RegVal {
        if (self.globals.items.len < mod.global_count) {
            const old_len = self.globals.items.len;
            try self.globals.resize(self.allocator, mod.global_count);
            for (old_len..mod.global_count) |i| self.globals.items[i] = .unit;
        }
        return self.execProc(mod, mod.entry_proc_id, &.{});
    }

    pub fn execProc(self: *Vm, mod: bc.BcModule, proc_id: u32, args: []const RegVal) VmError!RegVal {
        if (proc_id >= mod.procs.len) return error.InvalidProc;
        const proc = mod.procs[proc_id];
        const regs = try self.allocator.alloc(RegVal, @max(proc.reg_count, 1));
        defer self.allocator.free(regs);
        @memset(regs, .unit);
        for (args, 0..) |a, i| {
            if (i < regs.len) regs[i] = a;
        }

        var pc: usize = 0;
        while (pc < proc.code.len) {
            const inst = proc.code[pc];
            pc += 1;
            switch (inst.op) {
                .load_zero => regs[inst.dst] = .unit,
                .load_const => {
                    const c = mod.consts[inst.imm];
                    regs[inst.dst] = switch (c) {
                        .unit => .unit,
                        .bool_val => |v| .{ .bool_val = v },
                        .int_val => |v| .{ .int_val = @truncate(v) },
                        .float_val => |v| .{ .float_val = v },
                        .string_val => |v| .{ .string_val = v },
                        .type_val => |v| .{ .type_val = v },
                        .proc_val => |v| .{ .proc_val = v },
                        .f128_words => |w| .{ .f128_words = w },
                    };
                },
                .mov => regs[inst.dst] = regs[inst.a],
                .cast_implicit => {
                    const bits = inst.aux;
                    if ((inst.flags & bc.FlagFloat) != 0) {
                        if (bits == 128) {
                            regs[inst.dst] = .{ .f128_words = f128Pack(regs[inst.a].asF128Unpacked()) };
                        } else if (bits == 16) {
                            const h: f16 = @floatCast(regs[inst.a].asF128Unpacked());
                            regs[inst.dst] = .{ .float_val = @floatCast(h) };
                        } else if (bits == 32) {
                            const f: f32 = @floatCast(regs[inst.a].asF128Unpacked());
                            regs[inst.dst] = .{ .float_val = @floatCast(f) };
                        } else {
                            regs[inst.dst] = .{ .float_val = regs[inst.a].asF64() };
                        }
                    } else if (bits > 64 or regs[inst.a] == .wide_int) {
                        var abuf: [1]u64 = undefined;
                        const al = wideRegSlice(regs[inst.a], &abuf);
                        if ((inst.flags & bc.FlagSigned) != 0) {
                            regs[inst.dst] = .{ .wide_int = try wideSext(self.allocator, al, bits) };
                        } else {
                            regs[inst.dst] = .{ .wide_int = try wideMask(self.allocator, al, bits) };
                        }
                    } else if ((inst.flags & bc.FlagSigned) != 0) {
                        regs[inst.dst] = .{ .int_val = sextSInt(regs[inst.a].asI64(), bits) };
                    } else {
                        regs[inst.dst] = .{ .int_val = @bitCast(maskUInt(@bitCast(regs[inst.a].asI64()), bits)) };
                    }
                },
                .imask => {
                    if (inst.aux > 64 or regs[inst.a] == .wide_int) {
                        var abuf: [1]u64 = undefined;
                        const al = wideRegSlice(regs[inst.a], &abuf);
                        regs[inst.dst] = .{ .wide_int = try wideMask(self.allocator, al, inst.aux) };
                    } else {
                        const u: u64 = @bitCast(regs[inst.a].asI64());
                        regs[inst.dst] = .{ .int_val = @bitCast(maskUInt(u, inst.aux)) };
                    }
                },
                .isext => {
                    if (inst.aux > 64 or regs[inst.a] == .wide_int) {
                        var abuf: [1]u64 = undefined;
                        const al = wideRegSlice(regs[inst.a], &abuf);
                        regs[inst.dst] = .{ .wide_int = try wideSext(self.allocator, al, inst.aux) };
                    } else {
                        regs[inst.dst] = .{ .int_val = sextSInt(regs[inst.a].asI64(), inst.aux) };
                    }
                },
                .iadd => {
                    if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int or inst.aux > 64) {
                        const is_signed = (inst.flags & bc.FlagSigned) != 0;
                        const target_n = @max(wideLimbCount(inst.aux), @max(if (regs[inst.a] == .wide_int) regs[inst.a].wide_int.len else 1, if (regs[inst.b] == .wide_int) regs[inst.b].wide_int.len else 1));
                        const ao = try wideRegOperand(self.allocator, regs[inst.a], target_n, is_signed);
                        defer if (ao.owned) |p| self.allocator.free(p);
                        const bo = try wideRegOperand(self.allocator, regs[inst.b], target_n, is_signed);
                        defer if (bo.owned) |p| self.allocator.free(p);
                        const res = try wideAdd(self.allocator, ao.limbs, bo.limbs);
                        if (inst.aux > 0) {
                            if (is_signed) wideSextInPlace(res, inst.aux) else wideMaskInPlace(res, inst.aux);
                        }
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        const r = regs[inst.a].asI64() +% regs[inst.b].asI64();
                        regs[inst.dst] = .{ .int_val = if ((inst.flags & bc.FlagSigned) != 0) sextSInt(r, inst.aux) else @bitCast(maskUInt(@bitCast(r), inst.aux)) };
                    }
                },
                .isub => {
                    if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int or inst.aux > 64) {
                        const is_signed = (inst.flags & bc.FlagSigned) != 0;
                        const target_n = @max(wideLimbCount(inst.aux), @max(if (regs[inst.a] == .wide_int) regs[inst.a].wide_int.len else 1, if (regs[inst.b] == .wide_int) regs[inst.b].wide_int.len else 1));
                        const ao = try wideRegOperand(self.allocator, regs[inst.a], target_n, is_signed);
                        defer if (ao.owned) |p| self.allocator.free(p);
                        const bo = try wideRegOperand(self.allocator, regs[inst.b], target_n, is_signed);
                        defer if (bo.owned) |p| self.allocator.free(p);
                        const res = try wideSub(self.allocator, ao.limbs, bo.limbs);
                        if (inst.aux > 0) {
                            if (is_signed) wideSextInPlace(res, inst.aux) else wideMaskInPlace(res, inst.aux);
                        }
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        const r = regs[inst.a].asI64() -% regs[inst.b].asI64();
                        regs[inst.dst] = .{ .int_val = if ((inst.flags & bc.FlagSigned) != 0) sextSInt(r, inst.aux) else @bitCast(maskUInt(@bitCast(r), inst.aux)) };
                    }
                },
                .imul => {
                    if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int or inst.aux > 64) {
                        const is_signed = (inst.flags & bc.FlagSigned) != 0;
                        const target_n = @max(wideLimbCount(inst.aux), @max(if (regs[inst.a] == .wide_int) regs[inst.a].wide_int.len else 1, if (regs[inst.b] == .wide_int) regs[inst.b].wide_int.len else 1));
                        const ao = try wideRegOperand(self.allocator, regs[inst.a], target_n, is_signed);
                        defer if (ao.owned) |p| self.allocator.free(p);
                        const bo = try wideRegOperand(self.allocator, regs[inst.b], target_n, is_signed);
                        defer if (bo.owned) |p| self.allocator.free(p);
                        const res = try wideMul(self.allocator, ao.limbs, bo.limbs, inst.aux);
                        if (is_signed and inst.aux > 0) wideSextInPlace(res, inst.aux);
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        const r = regs[inst.a].asI64() *% regs[inst.b].asI64();
                        regs[inst.dst] = .{ .int_val = if ((inst.flags & bc.FlagSigned) != 0) sextSInt(r, inst.aux) else @bitCast(maskUInt(@bitCast(r), inst.aux)) };
                    }
                },
                .idiv => {
                    if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int or inst.aux > 64) {
                        const is_signed = (inst.flags & bc.FlagSigned) != 0;
                        const target_n = @max(wideLimbCount(inst.aux), @max(if (regs[inst.a] == .wide_int) regs[inst.a].wide_int.len else 1, if (regs[inst.b] == .wide_int) regs[inst.b].wide_int.len else 1));
                        const ao = try wideRegOperand(self.allocator, regs[inst.a], target_n, is_signed);
                        defer if (ao.owned) |p| self.allocator.free(p);
                        const bo = try wideRegOperand(self.allocator, regs[inst.b], target_n, is_signed);
                        defer if (bo.owned) |p| self.allocator.free(p);
                        const b_check = try wideMask(self.allocator, bo.limbs, inst.aux);
                        defer self.allocator.free(b_check);
                        if (wideIsZero(b_check)) {
                            self.ff = true;
                            regs[inst.dst] = .unit;
                        } else {
                            const dm = if (is_signed)
                                try wideDivModS(self.allocator, ao.limbs, bo.limbs, inst.aux)
                            else
                                try wideDivModU(self.allocator, ao.limbs, bo.limbs, inst.aux);
                            self.allocator.free(dm.rem);
                            regs[inst.dst] = .{ .wide_int = dm.quot };
                        }
                    } else {
                        const b = regs[inst.b].asI64();
                        if (b == 0) {
                            // Spec §8.2 rule 10: division by zero yields Fail!
                            self.ff = true;
                            regs[inst.dst] = .unit;
                        } else if ((inst.flags & bc.FlagSigned) != 0) {
                            regs[inst.dst] = .{ .int_val = @divTrunc(regs[inst.a].asI64(), b) };
                        } else {
                            const au: u64 = @bitCast(regs[inst.a].asI64());
                            const bu: u64 = @bitCast(b);
                            regs[inst.dst] = .{ .int_val = @bitCast(au / bu) };
                        }
                    }
                },
                .irem => {
                    if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int or inst.aux > 64) {
                        const is_signed = (inst.flags & bc.FlagSigned) != 0;
                        const target_n = @max(wideLimbCount(inst.aux), @max(if (regs[inst.a] == .wide_int) regs[inst.a].wide_int.len else 1, if (regs[inst.b] == .wide_int) regs[inst.b].wide_int.len else 1));
                        const ao = try wideRegOperand(self.allocator, regs[inst.a], target_n, is_signed);
                        defer if (ao.owned) |p| self.allocator.free(p);
                        const bo = try wideRegOperand(self.allocator, regs[inst.b], target_n, is_signed);
                        defer if (bo.owned) |p| self.allocator.free(p);
                        const b_check = try wideMask(self.allocator, bo.limbs, inst.aux);
                        defer self.allocator.free(b_check);
                        if (wideIsZero(b_check)) {
                            self.ff = true;
                            regs[inst.dst] = .unit;
                        } else {
                            const dm = if (is_signed)
                                try wideDivModS(self.allocator, ao.limbs, bo.limbs, inst.aux)
                            else
                                try wideDivModU(self.allocator, ao.limbs, bo.limbs, inst.aux);
                            self.allocator.free(dm.quot);
                            regs[inst.dst] = .{ .wide_int = dm.rem };
                        }
                    } else {
                        const b = regs[inst.b].asI64();
                        if (b == 0) {
                            self.ff = true;
                            regs[inst.dst] = .unit;
                        } else if ((inst.flags & bc.FlagSigned) != 0) {
                            // Truncation toward zero: (a / b) * b + (a % b) == a
                            regs[inst.dst] = .{ .int_val = @rem(regs[inst.a].asI64(), b) };
                        } else {
                            const au: u64 = @bitCast(regs[inst.a].asI64());
                            const bu: u64 = @bitCast(b);
                            regs[inst.dst] = .{ .int_val = @bitCast(au % bu) };
                        }
                    }
                },
                .ineg => {
                    if (regs[inst.a] == .wide_int or inst.aux > 64) {
                        var abuf: [1]u64 = undefined;
                        const al = wideRegSlice(regs[inst.a], &abuf);
                        const res = try wideNeg(self.allocator, al, inst.aux);
                        if ((inst.flags & bc.FlagSigned) != 0 and inst.aux > 0) wideSextInPlace(res, inst.aux);
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        const r = -%regs[inst.a].asI64();
                        regs[inst.dst] = .{ .int_val = sextSInt(r, inst.aux) };
                    }
                },
                .fadd => {
                    if (inst.aux == 128 or regs[inst.a] == .f128_words or regs[inst.b] == .f128_words) {
                        regs[inst.dst] = .{ .f128_words = f128Pack(regs[inst.a].asF128Unpacked() + regs[inst.b].asF128Unpacked()) };
                    } else if (inst.aux == 16) {
                        regs[inst.dst] = .{ .float_val = f16Round(regs[inst.a].asF64() + regs[inst.b].asF64()) };
                    } else {
                        regs[inst.dst] = .{ .float_val = regs[inst.a].asF64() + regs[inst.b].asF64() };
                    }
                },
                .fsub => {
                    if (inst.aux == 128 or regs[inst.a] == .f128_words or regs[inst.b] == .f128_words) {
                        regs[inst.dst] = .{ .f128_words = f128Pack(regs[inst.a].asF128Unpacked() - regs[inst.b].asF128Unpacked()) };
                    } else if (inst.aux == 16) {
                        regs[inst.dst] = .{ .float_val = f16Round(regs[inst.a].asF64() - regs[inst.b].asF64()) };
                    } else {
                        regs[inst.dst] = .{ .float_val = regs[inst.a].asF64() - regs[inst.b].asF64() };
                    }
                },
                .fmul => {
                    if (inst.aux == 128 or regs[inst.a] == .f128_words or regs[inst.b] == .f128_words) {
                        regs[inst.dst] = .{ .f128_words = f128Pack(regs[inst.a].asF128Unpacked() * regs[inst.b].asF128Unpacked()) };
                    } else if (inst.aux == 16) {
                        regs[inst.dst] = .{ .float_val = f16Round(regs[inst.a].asF64() * regs[inst.b].asF64()) };
                    } else {
                        regs[inst.dst] = .{ .float_val = regs[inst.a].asF64() * regs[inst.b].asF64() };
                    }
                },
                .fdiv => {
                    if (inst.aux == 128 or regs[inst.a] == .f128_words or regs[inst.b] == .f128_words) {
                        regs[inst.dst] = .{ .f128_words = f128Pack(regs[inst.a].asF128Unpacked() / regs[inst.b].asF128Unpacked()) };
                    } else if (inst.aux == 16) {
                        regs[inst.dst] = .{ .float_val = f16Round(regs[inst.a].asF64() / regs[inst.b].asF64()) };
                    } else {
                        regs[inst.dst] = .{ .float_val = regs[inst.a].asF64() / regs[inst.b].asF64() };
                    }
                },
                .fneg => {
                    if (inst.aux == 128 or regs[inst.a] == .f128_words) {
                        regs[inst.dst] = .{ .f128_words = f128Pack(-regs[inst.a].asF128Unpacked()) };
                    } else if (inst.aux == 16) {
                        regs[inst.dst] = .{ .float_val = f16Round(-regs[inst.a].asF64()) };
                    } else {
                        regs[inst.dst] = .{ .float_val = -regs[inst.a].asF64() };
                    }
                },
                .fcvt => {
                    if (inst.aux == 128) {
                        regs[inst.dst] = .{ .f128_words = f128Pack(regs[inst.a].asF128Unpacked()) };
                    } else if (inst.aux == 16) {
                        const h: f16 = @floatCast(regs[inst.a].asF128Unpacked());
                        regs[inst.dst] = .{ .float_val = @floatCast(h) };
                    } else if (inst.aux == 32) {
                        const f: f32 = @floatCast(regs[inst.a].asF128Unpacked());
                        regs[inst.dst] = .{ .float_val = @floatCast(f) };
                    } else {
                        regs[inst.dst] = .{ .float_val = @floatCast(regs[inst.a].asF128Unpacked()) };
                    }
                },
                .band => {
                    if (regs[inst.a] == .bool_val and regs[inst.b] == .bool_val) {
                        regs[inst.dst] = .{ .bool_val = regs[inst.a].bool_val and regs[inst.b].bool_val };
                    } else if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int) {
                        var abuf: [1]u64 = undefined;
                        var bbuf: [1]u64 = undefined;
                        const res = try wideAnd(self.allocator, wideRegSlice(regs[inst.a], &abuf), wideRegSlice(regs[inst.b], &bbuf));
                        wideMaskInPlace(res, inst.aux);
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        regs[inst.dst] = .{ .int_val = regs[inst.a].asI64() & regs[inst.b].asI64() };
                    }
                },
                .bor => {
                    if (regs[inst.a] == .bool_val and regs[inst.b] == .bool_val) {
                        regs[inst.dst] = .{ .bool_val = regs[inst.a].bool_val or regs[inst.b].bool_val };
                    } else if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int) {
                        var abuf: [1]u64 = undefined;
                        var bbuf: [1]u64 = undefined;
                        const res = try wideOr(self.allocator, wideRegSlice(regs[inst.a], &abuf), wideRegSlice(regs[inst.b], &bbuf));
                        wideMaskInPlace(res, inst.aux);
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        regs[inst.dst] = .{ .int_val = regs[inst.a].asI64() | regs[inst.b].asI64() };
                    }
                },
                .bxor => {
                    if (regs[inst.a] == .bool_val and regs[inst.b] == .bool_val) {
                        regs[inst.dst] = .{ .bool_val = regs[inst.a].bool_val != regs[inst.b].bool_val };
                    } else if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int) {
                        var abuf: [1]u64 = undefined;
                        var bbuf: [1]u64 = undefined;
                        const res = try wideXor(self.allocator, wideRegSlice(regs[inst.a], &abuf), wideRegSlice(regs[inst.b], &bbuf));
                        wideMaskInPlace(res, inst.aux);
                        regs[inst.dst] = .{ .wide_int = res };
                    } else {
                        regs[inst.dst] = .{ .int_val = regs[inst.a].asI64() ^ regs[inst.b].asI64() };
                    }
                },
                .bnot => {
                    if (regs[inst.a] == .bool_val) {
                        regs[inst.dst] = .{ .bool_val = !regs[inst.a].bool_val };
                    } else if (regs[inst.a] == .wide_int or inst.aux > 64) {
                        var abuf: [1]u64 = undefined;
                        regs[inst.dst] = .{ .wide_int = try wideNot(self.allocator, wideRegSlice(regs[inst.a], &abuf), inst.aux) };
                    } else {
                        regs[inst.dst] = .{ .int_val = ~regs[inst.a].asI64() };
                    }
                },
                .shl => {
                    if (regs[inst.a] == .wide_int or inst.aux > 64) {
                        var abuf: [1]u64 = undefined;
                        const shift: u64 = @bitCast(regs[inst.b].asI64());
                        regs[inst.dst] = .{ .wide_int = try wideShl(self.allocator, wideRegSlice(regs[inst.a], &abuf), shift, inst.aux) };
                    } else {
                        regs[inst.dst] = .{ .int_val = regs[inst.a].asI64() << @intCast(@as(u6, @truncate(@as(u64, @bitCast(regs[inst.b].asI64()))))) };
                    }
                },
                .shr => {
                    if (regs[inst.a] == .wide_int or inst.aux > 64) {
                        var abuf: [1]u64 = undefined;
                        const shift: u64 = @bitCast(regs[inst.b].asI64());
                        const is_signed = (inst.flags & bc.FlagSigned) != 0;
                        regs[inst.dst] = .{ .wide_int = try wideShr(self.allocator, wideRegSlice(regs[inst.a], &abuf), shift, inst.aux, is_signed) };
                    } else {
                        regs[inst.dst] = .{ .int_val = regs[inst.a].asI64() >> @intCast(@as(u6, @truncate(@as(u64, @bitCast(regs[inst.b].asI64()))))) };
                    }
                },
                .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                    const order: ?std.math.Order = blk: {
                        if ((inst.flags & bc.FlagFloat) != 0) {
                            if (inst.aux == 128 or regs[inst.a] == .f128_words or regs[inst.b] == .f128_words) {
                                const fa = regs[inst.a].asF128Unpacked();
                                const fb = regs[inst.b].asF128Unpacked();
                                if (std.math.isNan(fa) or std.math.isNan(fb)) break :blk null;
                                if (fa < fb) break :blk .lt;
                                if (fa > fb) break :blk .gt;
                                break :blk .eq;
                            }
                            const fa = if (inst.aux == 16) f16Round(regs[inst.a].asF64()) else regs[inst.a].asF64();
                            const fb = if (inst.aux == 16) f16Round(regs[inst.b].asF64()) else regs[inst.b].asF64();
                            if (std.math.isNan(fa) or std.math.isNan(fb)) break :blk null;
                            if (fa < fb) break :blk .lt;
                            if (fa > fb) break :blk .gt;
                            break :blk .eq;
                        }
                        if (regs[inst.a] == .wide_int or regs[inst.b] == .wide_int) {
                            const is_signed = (inst.flags & bc.FlagSigned) != 0;
                            const target_n = @max(wideLimbCount(inst.aux), @max(if (regs[inst.a] == .wide_int) regs[inst.a].wide_int.len else 1, if (regs[inst.b] == .wide_int) regs[inst.b].wide_int.len else 1));
                            const ao = try wideRegOperand(self.allocator, regs[inst.a], target_n, is_signed);
                            defer if (ao.owned) |p| self.allocator.free(p);
                            const bo = try wideRegOperand(self.allocator, regs[inst.b], target_n, is_signed);
                            defer if (bo.owned) |p| self.allocator.free(p);
                            break :blk if (is_signed) wideCmpS(ao.limbs, bo.limbs, inst.aux) else wideCmpU(ao.limbs, bo.limbs);
                        }
                        const ia = regs[inst.a].asI64();
                        const ib = regs[inst.b].asI64();
                        if (ia < ib) break :blk .lt;
                        if (ia > ib) break :blk .gt;
                        break :blk .eq;
                    };
                    const res: bool = if (order) |ord| switch (inst.op) {
                        .cmp_eq => ord == .eq,
                        .cmp_ne => ord != .eq,
                        .cmp_lt => ord == .lt,
                        .cmp_le => ord == .lt or ord == .eq,
                        .cmp_gt => ord == .gt,
                        .cmp_ge => ord == .gt or ord == .eq,
                        else => unreachable,
                    } else inst.op == .cmp_ne;
                    regs[inst.dst] = .{ .bool_val = res };
                },
                .alloc_stack, .alloc_heap => {
                    const count: u32 = if (inst.aux == 0) 1 else inst.aux;
                    const base = try self.allocSlot(count, (inst.flags & bc.FlagReadOnly) != 0);
                    var extra: u32 = 1;
                    while (extra < count) : (extra += 1) {
                        _ = try self.allocSlot(1, (inst.flags & bc.FlagReadOnly) != 0);
                    }
                    regs[inst.dst] = .{ .ref = .{ .addr = base, .read_only = (inst.flags & bc.FlagReadOnly) != 0 } };
                },
                .ref => {
                    const base = regs[inst.a];
                    const addr: u32 = if (base == .ref) base.ref.addr else 0;
                    const ro = ((inst.flags & bc.FlagReadOnly) != 0) or (base == .ref and base.ref.read_only) or (addr < self.slots.items.len and self.slots.items[addr].read_only);
                    regs[inst.dst] = .{ .ref = .{ .addr = addr, .read_only = ro } };
                },
                .set_ro => {
                    if (regs[inst.dst] == .ref and regs[inst.dst].ref.addr < self.slots.items.len) {
                        self.slots.items[regs[inst.dst].ref.addr].read_only = true;
                        regs[inst.dst].ref.read_only = true;
                    }
                },
                .set_rw => {
                    if (regs[inst.dst] == .ref and regs[inst.dst].ref.addr < self.slots.items.len) {
                        self.slots.items[regs[inst.dst].ref.addr].read_only = false;
                        regs[inst.dst].ref.read_only = false;
                    }
                },
                .load => {
                    const r = regs[inst.a];
                    const addr: usize = if (r == .ref) @as(usize, r.ref.addr) + inst.aux else return error.OutOfBoundsMemory;
                    if (addr >= self.slots.items.len) return error.OutOfBoundsMemory;
                    regs[inst.dst] = self.slots.items[addr].val;
                },
                .store => {
                    const r = regs[inst.a];
                    const addr: usize = if (r == .ref) @as(usize, r.ref.addr) + inst.aux else return error.OutOfBoundsMemory;
                    if (addr >= self.slots.items.len) return error.OutOfBoundsMemory;
                    // Spec §7.4 rule 2: Indirect write to READ_ONLY `const` memory traps immediately!
                    if (r.ref.read_only or self.slots.items[addr].read_only) {
                        self.panic_msg = "write to const memory";
                        return error.ConstWriteTrap;
                    }
                    self.slots.items[addr].val = regs[inst.b];
                },
                .call_panic, .call_prop => {
                    const callee_pid: u32 = switch (regs[inst.a]) {
                        .proc_val => |pid| pid,
                        else => return error.InvalidProc,
                    };
                    const arg_count = inst.aux;
                    const call_args = try self.allocator.alloc(RegVal, arg_count);
                    defer self.allocator.free(call_args);
                    for (0..arg_count) |i| {
                        call_args[i] = regs[inst.b + i];
                    }
                    const prev_ff = self.ff;
                    self.ff = false;
                    const ret_val = try self.execProc(mod, callee_pid, call_args);
                    const callee_failed = self.ff;
                    if (inst.op == .call_panic) {
                        self.ff = prev_ff;
                        if (callee_failed) {
                            self.panic_msg = "unhandled failure";
                            return error.UnhandledFailure;
                        }
                    } else {
                        self.ff = callee_failed;
                    }
                    regs[inst.dst] = ret_val;
                },
                .assoc_load => {
                    regs[inst.dst] = .unit;
                },
                .ret => return regs[inst.a],
                .jmp => pc = inst.imm,
                .jmp_if => {
                    const cond = regs[inst.a].asBool();
                    const invert = inst.aux != 0;
                    if ((invert and !cond) or (!invert and cond)) {
                        pc = inst.imm;
                    }
                },
                .jmp_fail => {
                    if (self.ff) pc = inst.imm;
                },
                .set_fail => self.ff = true,
                .clear_fail => self.ff = false,
                .panic => {
                    if (inst.imm < mod.consts.len and mod.consts[inst.imm] == .string_val) {
                        self.panic_msg = mod.consts[inst.imm].string_val;
                    } else {
                        self.panic_msg = "panic";
                    }
                    if (self.stderr) |se| {
                        se.print("panic: {s}\n", .{self.panic_msg.?}) catch {};
                        se.flush() catch {};
                    }
                    return error.Panic;
                },
                .type_op => {
                    const op_kind: bc.TypeOpKind = @enumFromInt(inst.aux);
                    regs[inst.dst] = try self.execTypeOp(op_kind, regs[inst.a], regs[inst.b]);
                },
                .mod_add => {
                    const name = if (regs[inst.a] == .string_val) regs[inst.a].string_val else "";
                    const req_path = if (regs[inst.b] == .string_val) regs[inst.b].string_val else "";
                    const resolved = try sandbox.resolvePath(self.io, self.allocator, self.policy, req_path);
                    try self.registered_modules.append(self.allocator, .{
                        .name = name,
                        .resolved_path = resolved,
                    });
                    regs[inst.dst] = .{ .bool_val = true };
                },
                .load_global => {
                    if (inst.aux < self.globals.items.len) {
                        regs[inst.dst] = self.globals.items[inst.aux];
                    } else {
                        regs[inst.dst] = .unit;
                    }
                },
                .store_global => {
                    if (inst.aux >= self.globals.items.len) {
                        const old_len = self.globals.items.len;
                        try self.globals.resize(self.allocator, inst.aux + 1);
                        for (old_len..inst.aux + 1) |gi| self.globals.items[gi] = .unit;
                    }
                    self.globals.items[inst.aux] = regs[inst.a];
                },
                .host_call => {
                    const hk: bc.HostCallKind = @enumFromInt(inst.aux);
                    regs[inst.dst] = try self.execHostCall(hk, regs[inst.a], regs[inst.b]);
                },
            }
        }
        return .unit;
    }

    pub fn execTypeOp(self: *Vm, op: bc.TypeOpKind, a: RegVal, b: RegVal) VmError!RegVal {
        return switch (op) {
            .name => if (a == .type_val) .{ .string_val = self.types.typeName(a.type_val) } else .{ .string_val = "" },
            .size_of => if (a == .type_val) .{ .int_val = @intCast(self.types.sizeOf(a.type_val)) } else .{ .int_val = 0 },
            .align_of => if (a == .type_val) .{ .int_val = @intCast(self.types.alignOf(a.type_val)) } else .{ .int_val = 1 },
            .inherits => if (a == .type_val and b == .type_val) .{ .bool_val = self.types.isSubtype(a.type_val, b.type_val) } else .{ .bool_val = false },
            .is_abstract => if (a == .type_val) .{ .bool_val = self.types.isAbstract(a.type_val) } else .{ .bool_val = false },
            .is_int => if (a == .type_val) .{ .bool_val = self.types.isInt(a.type_val) } else .{ .bool_val = false },
            .is_uint => if (a == .type_val) .{ .bool_val = self.types.isUInt(a.type_val) } else .{ .bool_val = false },
            .is_sint => if (a == .type_val) .{ .bool_val = self.types.isSInt(a.type_val) } else .{ .bool_val = false },
            .is_float => if (a == .type_val) .{ .bool_val = self.types.isFloat(a.type_val) } else .{ .bool_val = false },
            .bit_width => if (a == .type_val) blk: {
                if (self.types.bitWidth(a.type_val)) |bw| break :blk .{ .int_val = @intCast(bw) };
                self.ff = true;
                break :blk .unit;
            } else .unit,
            .make_uint => blk: {
                const bits: u32 = @intCast(a.asI64());
                const tid = self.types.getUInt(bits) catch {
                    self.ff = true;
                    break :blk .unit;
                };
                break :blk .{ .type_val = tid };
            },
            .make_sint => blk: {
                const bits: u32 = @intCast(a.asI64());
                const tid = self.types.getSInt(bits) catch {
                    self.ff = true;
                    break :blk .unit;
                };
                break :blk .{ .type_val = tid };
            },
            .make_abstract => blk: {
                const nm = if (a == .string_val) a.string_val else "anon_abstract";
                const tid = self.types.createAbstract(nm, &.{}) catch {
                    self.ff = true;
                    break :blk .unit;
                };
                break :blk .{ .type_val = tid };
            },
            .has_implicit_cast => if (a == .type_val and b == .type_val) blk: {
                const chain = self.types.findImplicitCastChain(self.allocator, a.type_val, b.type_val) catch break :blk .{ .bool_val = false };
                if (chain) |c| {
                    self.allocator.free(c);
                    break :blk .{ .bool_val = true };
                }
                break :blk .{ .bool_val = false };
            } else .{ .bool_val = false },
            .supertypes => if (a == .type_val) .{ .int_val = @intCast(self.types.get(a.type_val).supers.items.len) } else .{ .int_val = 0 },
            .fields => if (a == .type_val) blk: {
                const info = self.types.get(a.type_val);
                break :blk .{ .int_val = if (info.kind == .struct_t) @intCast(info.kind.struct_t.fields.len) else 0 };
            } else .{ .int_val = 0 },
            .assoc_consts => if (a == .type_val) .{ .int_val = @intCast(self.types.get(a.type_val).assocs.items.len) } else .{ .int_val = 0 },
            .proc_params => if (a == .type_val) blk: {
                const info = self.types.get(a.type_val);
                break :blk .{ .int_val = if (info.kind == .proc_t) @intCast(info.kind.proc_t.params.len) else 0 };
            } else .{ .int_val = 0 },
            .proc_returns => if (a == .type_val) blk: {
                const info = self.types.get(a.type_val);
                break :blk .{ .int_val = if (info.kind == .proc_t) @intCast(info.kind.proc_t.returns.len) else 0 };
            } else .{ .int_val = 0 },
            .make_struct => blk: {
                const nm = if (a == .string_val) a.string_val else null;
                const tid = self.types.createStruct(nm, &.{}, &.{}) catch {
                    self.ff = true;
                    break :blk .unit;
                };
                break :blk .{ .type_val = tid };
            },
            .attach_const => if (a == .type_val) blk: {
                const nm = if (b == .string_val) b.string_val else "const";
                self.types.addAssocConst(a.type_val, .{ .name = nm, .val_type = self.types.t_any }) catch {
                    self.ff = true;
                    break :blk .unit;
                };
                break :blk .{ .bool_val = true };
            } else .unit,
            .specialize => a,
            .of => if (a == .type_val) a else .{ .type_val = self.types.t_any },
        };
    }

    fn execHostCall(self: *Vm, hk: bc.HostCallKind, a: RegVal, b: RegVal) VmError!RegVal {
        return switch (hk) {
            .print => {
                if (self.stdout) |so| {
                    if (a == .string_val) so.writeAll(a.string_val) catch {} else so.print("{d}", .{a.asI64()}) catch {};
                    so.flush() catch {};
                }
                return .unit;
            },
            .println => {
                if (self.stdout) |so| {
                    if (a == .string_val) so.writeAll(a.string_val) catch {} else so.print("{d}", .{a.asI64()}) catch {};
                    so.writeByte('\n') catch {};
                    so.flush() catch {};
                }
                return .unit;
            },
            .eprint => {
                if (self.stderr) |se| {
                    if (a == .string_val) se.writeAll(a.string_val) catch {} else se.print("{d}", .{a.asI64()}) catch {};
                    se.flush() catch {};
                }
                return .unit;
            },
            .eprintln => {
                if (self.stderr) |se| {
                    if (a == .string_val) se.writeAll(a.string_val) catch {} else se.print("{d}", .{a.asI64()}) catch {};
                    se.writeByte('\n') catch {};
                    se.flush() catch {};
                }
                return .unit;
            },
            .str_concat => {
                const sa = if (a == .string_val) a.string_val else try std.fmt.allocPrint(self.allocator, "{d}", .{a.asI64()});
                const sb = if (b == .string_val) b.string_val else try std.fmt.allocPrint(self.allocator, "{d}", .{b.asI64()});
                return .{ .string_val = try std.mem.concat(self.allocator, u8, &.{ sa, sb }) };
            },
            .str_len => {
                return .{ .int_val = if (a == .string_val) @intCast(a.string_val.len) else 0 };
            },
            .fs_exists => {
                const req = if (a == .string_val) a.string_val else return .{ .bool_val = false };
                const resolved = try sandbox.resolvePath(self.io, self.allocator, self.policy, req);
                defer self.allocator.free(resolved);
                if (self.io) |live_io| {
                    if (std.Io.Dir.cwd().statFile(live_io, resolved, .{})) |_| return .{ .bool_val = true } else |_| return .{ .bool_val = false };
                }
                return .{ .bool_val = false };
            },
            .fs_read_all => {
                const req = if (a == .string_val) a.string_val else {
                    self.ff = true;
                    return .unit;
                };
                const resolved = try sandbox.resolvePath(self.io, self.allocator, self.policy, req);
                defer self.allocator.free(resolved);
                if (self.io) |live_io| {
                    const data = std.Io.Dir.cwd().readFileAlloc(live_io, resolved, self.allocator, .unlimited) catch {
                        self.ff = true;
                        return .unit;
                    };
                    return .{ .string_val = data };
                }
                self.ff = true;
                return .unit;
            },
            .fs_write_all => {
                const req = if (a == .string_val) a.string_val else {
                    self.ff = true;
                    return .unit;
                };
                const data = if (b == .string_val) b.string_val else "";
                const resolved = try sandbox.resolvePath(self.io, self.allocator, self.policy, req);
                defer self.allocator.free(resolved);
                if (self.io) |live_io| {
                    var f = std.Io.Dir.cwd().createFile(live_io, resolved, .{}) catch {
                        self.ff = true;
                        return .unit;
                    };
                    defer f.close(live_io);
                    f.writeStreamingAll(live_io, data) catch {
                        self.ff = true;
                        return .unit;
                    };
                    return .{ .bool_val = true };
                }
                self.ff = true;
                return .unit;
            },
            .monotonic_ns => {
                if (self.io) |live_io| {
                    const now = std.Io.Timestamp.now(live_io, .awake);
                    return .{ .int_val = @truncate(now.toNanoseconds()) };
                }
                return .{ .int_val = 0 };
            },
            .realtime_ns => {
                if (self.io) |live_io| {
                    const now = std.Io.Timestamp.now(live_io, .real);
                    return .{ .int_val = @truncate(now.toNanoseconds()) };
                }
                return .{ .int_val = 0 };
            },
            .rand_u64 => {
                var seed: u64 = 0x9E3779B97F4A7C15;
                if (self.io) |live_io| {
                    const now = std.Io.Timestamp.now(live_io, .awake);
                    seed ^= @bitCast(@as(i64, @truncate(now.toNanoseconds())));
                }
                var prng = std.Random.DefaultPrng.init(seed);
                return .{ .int_val = @bitCast(prng.random().int(u64)) };
            },
            .sext32 => {
                const v: i32 = @truncate(a.asI64());
                return .{ .int_val = v };
            },
            .i64_to_f64 => return .{ .float_val = @floatFromInt(a.asI64()) },
            .f64_to_i64 => return .{ .int_val = @intFromFloat(a.asF64()) },
            .f32_to_bits => {
                const f: f32 = @floatCast(a.asF64());
                return .{ .int_val = @as(u32, @bitCast(f)) };
            },
            .bits_to_f32 => {
                const bits: u32 = @truncate(@as(u64, @bitCast(a.asI64())));
                const f: f32 = @bitCast(bits);
                return .{ .float_val = @floatCast(f) };
            },
            .f64_to_bits => return .{ .int_val = @bitCast(@as(u64, @bitCast(a.asF64()))) },
            .bits_to_f64 => {
                const bits: u64 = @bitCast(a.asI64());
                return .{ .float_val = @bitCast(bits) };
            },
            .dynlib_open,
            .dynlib_sym,
            .dynlib_close,
            .dynlib_call,
            .dynlib_call_f64,
            .alloc_buf,
            .read_u8,
            .read_u16,
            .read_i16,
            .read_u32,
            .read_i32,
            .read_u64,
            .read_i64,
            .read_f32,
            .read_f64,
            .write_u8,
            .write_u16,
            .write_i16,
            .write_u32,
            .write_i32,
            .write_u64,
            .write_i64,
            .write_f32,
            .write_f64,
            .mem_copy,
            .mem_zero,
            .str_ptr,
            .proc_ptr,
            .syscall,
            .read_stdin,
            .write_hex,
            => {
                self.ff = true;
                return .unit;
            },
        };
    }
};

fn compileAndRun(alloc: std.mem.Allocator, src: []const u8) !struct { val: RegVal, vm: Vm, types: types_mod.TypeStore } {
    var ts = try types_mod.TypeStore.init(alloc);
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();
    const typed = try sema.analyzeProgram(prog);
    const bc_mod = try bc.lowerToBytecode(alloc, &ts, typed);
    var vm = Vm.init(alloc, &ts, .path_mode);
    const val = try vm.runEntry(bc_mod);
    return .{ .val = val, .vm = vm, .types = ts };
}

test "vm: arithmetic, truncation %, div-by-zero fail, logic, and CALL_PANIC vs CALL_PROP" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Truncated remainder: (-7) % 3 == -1, (-7) / 3 == -2
    const r1 = try compileAndRun(alloc, "(-7) % 3;");
    try std.testing.expectEqual(@as(i64, -1), r1.val.asI64());

    const r2 = try compileAndRun(alloc, "(-7) / 3;");
    try std.testing.expectEqual(@as(i64, -2), r2.val.asI64());

    // Division by zero caught by `logic` => false
    const r3 = try compileAndRun(alloc, "logic (10 / 0);");
    try std.testing.expectEqual(false, r3.val.bool_val);

    // CALL_PANIC panics on callee failure, CALL_PROP propagates to `logic`
    const src_prop =
        \\proc bad() -> i32 { fail; return 0; }
        \\logic bad[];
    ;
    const r4 = try compileAndRun(alloc, src_prop);
    try std.testing.expectEqual(false, r4.val.bool_val);

    const src_panic =
        \\proc bad() -> i32 { fail; return 0; }
        \\bad();
    ;
    try std.testing.expectError(error.UnhandledFailure, compileAndRun(alloc, src_panic));
}

test "vm: arbitrary-width u1/u7/i24/u256, f128, and const write trap" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // u7 mask: 127 + 1 == 0
    const u7r = try compileAndRun(alloc, "const a: u7 = 127; const b: u7 = 1; a + b;");
    try std.testing.expectEqual(@as(i64, 0), u7r.val.asI64());

    // f128 arithmetic
    const w_a = f128Pack(1.5);
    const w_b = f128Pack(2.25);
    const w_sum = f128Add(w_a, w_b);
    try std.testing.expectApproxEqAbs(@as(f64, 3.75), f128ToF64(w_sum), 1e-12);

    // u256 multi-limb add
    const a_limbs = [_]u64{ std.math.maxInt(u64), 0, 0, 0 };
    const b_limbs = [_]u64{ 1, 0, 0, 0 };
    const sum_limbs = try wideAdd(alloc, &a_limbs, &b_limbs);
    try std.testing.expectEqual(@as(u64, 0), sum_limbs[0]);
    try std.testing.expectEqual(@as(u64, 1), sum_limbs[1]);

    // Indirect const write trap!
    var ts = try types_mod.TypeStore.init(alloc);
    var vm = Vm.init(alloc, &ts, .path_mode);
    const code = [_]bc.Inst{
        .{ .op = .alloc_stack, .flags = bc.FlagReadOnly, .dst = 0, .aux = 8 },
        .{ .op = .load_const, .dst = 1, .imm = 0 },
        .{ .op = .store, .a = 0, .b = 1 }, // MUST TRAP!
        .{ .op = .ret, .a = 1 },
    };
    const consts = [_]bc.ConstEntry{.{ .int_val = 42 }};
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "trap", .param_count = 0, .reg_count = 2, .code = &code }};
    try std.testing.expectError(error.ConstWriteTrap, vm.runEntry(.{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 }));
}

test "vm: TYPE_OP reflection and construction" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var ts = try types_mod.TypeStore.init(alloc);
    var vm = Vm.init(alloc, &ts, .path_mode);
    const t_u24 = try vm.execTypeOp(.make_uint, .{ .int_val = 24 }, .unit);
    const bw = try vm.execTypeOp(.bit_width, t_u24, .unit);
    const sz = try vm.execTypeOp(.size_of, t_u24, .unit);
    const is_u = try vm.execTypeOp(.is_uint, t_u24, .unit);
    try std.testing.expectEqual(@as(i64, 24), bw.asI64());
    try std.testing.expectEqual(@as(i64, 4), sz.asI64());
    try std.testing.expect(is_u.asBool());
}

fn runWideBinary(
    alloc: std.mem.Allocator,
    op: bc.Opcode,
    flags: u8,
    aux: u32,
    a: RegVal,
    b: RegVal,
) !struct { val: RegVal, ff: bool } {
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var vm = Vm.init(alloc, &ts, .path_mode);
    defer vm.deinit();
    const code = [_]bc.Inst{
        .{ .op = op, .flags = flags, .dst = 2, .a = 0, .b = 1, .aux = aux },
        .{ .op = .ret, .a = 2 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "w", .param_count = 2, .reg_count = 3, .code = &code }};
    const args = [_]RegVal{ a, b };
    const val = try vm.execProc(.{ .procs = &procs, .consts = &.{}, .entry_proc_id = 0 }, 0, &args);
    return .{ .val = val, .ff = vm.ff };
}

fn runWideUnary(
    alloc: std.mem.Allocator,
    op: bc.Opcode,
    flags: u8,
    aux: u32,
    a: RegVal,
) !struct { val: RegVal, ff: bool } {
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var vm = Vm.init(alloc, &ts, .path_mode);
    defer vm.deinit();
    const code = [_]bc.Inst{
        .{ .op = op, .flags = flags, .dst = 1, .a = 0, .aux = aux },
        .{ .op = .ret, .a = 1 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "wu", .param_count = 1, .reg_count = 2, .code = &code }};
    const args = [_]RegVal{a};
    const val = try vm.execProc(.{ .procs = &procs, .consts = &.{}, .entry_proc_id = 0 }, 0, &args);
    return .{ .val = val, .ff = vm.ff };
}

fn limbsU128(v: u128) [2]u64 {
    return .{ @truncate(v), @truncate(v >> 64) };
}

fn toU128(limbs: []const u64) u128 {
    const lo: u128 = if (limbs.len > 0) limbs[0] else 0;
    const hi: u128 = if (limbs.len > 1) limbs[1] else 0;
    return lo | (hi << 64);
}

fn limbsI128(v: i128) [2]u64 {
    return limbsU128(@bitCast(v));
}

fn toI128(limbs: []const u64) i128 {
    return @bitCast(toU128(limbs));
}

test "vm: wide_int u128/u256/i128 arithmetic and div-by-zero" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // u128 mul with cross-limb carry
    const a_u128: u128 = 0x12345678_9abcdef0_fedcba98_76543210;
    const b_u128: u128 = 0x00000001_00000002_00000003_00000004;
    const al = limbsU128(a_u128);
    const bl = limbsU128(b_u128);
    const mul_r = try runWideBinary(alloc, .imul, 0, 128, .{ .wide_int = &al }, .{ .wide_int = &bl });
    try std.testing.expectEqual(a_u128 *% b_u128, toU128(mul_r.val.wide_int));

    // u256 mul masked to 256 bits
    const x256 = [_]u64{ 0xffffffffffffffff, 0xffffffffffffffff, 0, 0 };
    const y256 = [_]u64{ 2, 0, 0, 0 };
    const mul256 = try runWideBinary(alloc, .imul, 0, 256, .{ .wide_int = &x256 }, .{ .wide_int = &y256 });
    try std.testing.expectEqualSlices(u64, &[_]u64{ 0xfffffffffffffffe, 0xffffffffffffffff, 1, 0 }, mul256.val.wide_int);

    // u128 mul masked to non-multiple-of-64 width (130 bits)
    const m130_a = [_]u64{ 0, 0, 1 };
    const m130_b = [_]u64{ 5, 0, 0 };
    const mul130 = try runWideBinary(alloc, .imul, 0, 130, .{ .wide_int = &m130_a }, .{ .wide_int = &m130_b });
    try std.testing.expectEqual(@as(u64, 1), mul130.val.wide_int[2]); // 5 & 0b11 == 1

    // u128 unsigned div/rem
    const du_a: u128 = (@as(u128, 0x123456789abcdef0) << 64) | 0xdeadbeefcafebabe;
    const du_b: u128 = (@as(u128, 0x0000000000000017) << 64) | 0x13579bdf;
    const dual = limbsU128(du_a);
    const dubl = limbsU128(du_b);
    const q_u = try runWideBinary(alloc, .idiv, 0, 128, .{ .wide_int = &dual }, .{ .wide_int = &dubl });
    const r_u = try runWideBinary(alloc, .irem, 0, 128, .{ .wide_int = &dual }, .{ .wide_int = &dubl });
    try std.testing.expect(!q_u.ff);
    try std.testing.expect(!r_u.ff);
    try std.testing.expectEqual(du_a / du_b, toU128(q_u.val.wide_int));
    try std.testing.expectEqual(du_a % du_b, toU128(r_u.val.wide_int));

    // i128 signed div/rem truncation toward zero across all sign combinations
    const pairs = [_]struct { a: i128, b: i128 }{
        .{ .a = -(@as(i128, 1) << 100) - 7, .b = 3 },
        .{ .a = -(@as(i128, 1) << 100) - 7, .b = -3 },
        .{ .a = (@as(i128, 1) << 100) + 7, .b = -3 },
        .{ .a = (@as(i128, 1) << 100) + 7, .b = 3 },
    };
    for (pairs) |p| {
        const pa = limbsI128(p.a);
        const pb = limbsI128(p.b);
        const q_s = try runWideBinary(alloc, .idiv, bc.FlagSigned, 128, .{ .wide_int = &pa }, .{ .wide_int = &pb });
        const r_s = try runWideBinary(alloc, .irem, bc.FlagSigned, 128, .{ .wide_int = &pa }, .{ .wide_int = &pb });
        try std.testing.expectEqual(@divTrunc(p.a, p.b), toI128(q_s.val.wide_int));
        try std.testing.expectEqual(@rem(p.a, p.b), toI128(r_s.val.wide_int));
    }

    // Division and remainder by zero set ff = true
    const zero128 = [_]u64{ 0, 0 };
    const div0 = try runWideBinary(alloc, .idiv, 0, 128, .{ .wide_int = &dual }, .{ .wide_int = &zero128 });
    try std.testing.expect(div0.ff);
    try std.testing.expect(div0.val == .unit);
    const rem0 = try runWideBinary(alloc, .irem, bc.FlagSigned, 128, .{ .wide_int = &dual }, .{ .wide_int = &zero128 });
    try std.testing.expect(rem0.ff);
    try std.testing.expect(rem0.val == .unit);

    // ineg for i128 and u128
    const pos_v: i128 = (@as(i128, 0x0123456789abcdef) << 64) | 1;
    const posl = limbsI128(pos_v);
    const neg_r = try runWideUnary(alloc, .ineg, bc.FlagSigned, 128, .{ .wide_int = &posl });
    try std.testing.expectEqual(-pos_v, toI128(neg_r.val.wide_int));

    // imask and isext at non-multiple-of-64 bit width (130 bits)
    const raw256 = [_]u64{ 0x1111111111111111, 0x2222222222222222, 0b1110, 0xffffffffffffffff };
    const masked = try runWideUnary(alloc, .imask, 0, 130, .{ .wide_int = &raw256 });
    try std.testing.expectEqualSlices(u64, &[_]u64{ 0x1111111111111111, 0x2222222222222222, 0b10, 0 }, masked.val.wide_int);
    const sexted = try runWideUnary(alloc, .isext, bc.FlagSigned, 130, .{ .wide_int = &raw256 });
    try std.testing.expectEqualSlices(u64, &[_]u64{ 0x1111111111111111, 0x2222222222222222, 0xfffffffffffffffe, 0xffffffffffffffff }, sexted.val.wide_int);
}

test "vm: wide_int bitwise, shifts, and comparisons" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const a = [_]u64{ 0xf0f0f0f00f0f0f0f, 0xaaaaaaaaaaaaaaaa };
    const b = [_]u64{ 0xff00ff0000ff00ff, 0x5555555555555555 };

    const r_and = try runWideBinary(alloc, .band, 0, 128, .{ .wide_int = &a }, .{ .wide_int = &b });
    try std.testing.expectEqualSlices(u64, &[_]u64{ a[0] & b[0], a[1] & b[1] }, r_and.val.wide_int);

    const r_or = try runWideBinary(alloc, .bor, 0, 128, .{ .wide_int = &a }, .{ .wide_int = &b });
    try std.testing.expectEqualSlices(u64, &[_]u64{ a[0] | b[0], a[1] | b[1] }, r_or.val.wide_int);

    const r_xor = try runWideBinary(alloc, .bxor, 0, 128, .{ .wide_int = &a }, .{ .wide_int = &b });
    try std.testing.expectEqualSlices(u64, &[_]u64{ a[0] ^ b[0], a[1] ^ b[1] }, r_xor.val.wide_int);

    const r_not = try runWideUnary(alloc, .bnot, 0, 128, .{ .wide_int = &a });
    try std.testing.expectEqualSlices(u64, &[_]u64{ ~a[0], ~a[1] }, r_not.val.wide_int);

    // Shifts: cross-limb shl, exact 64-bit shl, logical shr, arithmetic shr
    const sh_val = [_]u64{ 0x0123456789abcdef, 0x8000000000000000 };
    const r_shl68 = try runWideBinary(alloc, .shl, 0, 128, .{ .wide_int = &sh_val }, .{ .int_val = 68 });
    try std.testing.expectEqual(toU128(&sh_val) << 68, toU128(r_shl68.val.wide_int));

    const r_shl64 = try runWideBinary(alloc, .shl, 0, 128, .{ .wide_int = &sh_val }, .{ .int_val = 64 });
    try std.testing.expectEqualSlices(u64, &[_]u64{ 0, sh_val[0] }, r_shl64.val.wide_int);

    const r_lshr68 = try runWideBinary(alloc, .shr, 0, 128, .{ .wide_int = &sh_val }, .{ .int_val = 68 });
    try std.testing.expectEqual(toU128(&sh_val) >> 68, toU128(r_lshr68.val.wide_int));

    const r_ashr68 = try runWideBinary(alloc, .shr, bc.FlagSigned, 128, .{ .wide_int = &sh_val }, .{ .int_val = 68 });
    const expected_ashr: i128 = @as(i128, @bitCast(toU128(&sh_val))) >> 68;
    try std.testing.expectEqual(expected_ashr, toI128(r_ashr68.val.wide_int));

    // Wide shift beyond bit width
    const r_shl200 = try runWideBinary(alloc, .shl, 0, 128, .{ .wide_int = &sh_val }, .{ .int_val = 200 });
    try std.testing.expectEqual(@as(u128, 0), toU128(r_shl200.val.wide_int));
    const r_ashr200 = try runWideBinary(alloc, .shr, bc.FlagSigned, 128, .{ .wide_int = &sh_val }, .{ .int_val = 200 });
    try std.testing.expectEqual(@as(i128, -1), toI128(r_ashr200.val.wide_int));

    // Comparisons: unsigned vs signed
    const neg_one = limbsI128(-1);
    const one = limbsI128(1);
    // Unsigned: max_u128 > 1
    try std.testing.expect((try runWideBinary(alloc, .cmp_gt, 0, 128, .{ .wide_int = &neg_one }, .{ .wide_int = &one })).val.bool_val);
    try std.testing.expect(!(try runWideBinary(alloc, .cmp_lt, 0, 128, .{ .wide_int = &neg_one }, .{ .wide_int = &one })).val.bool_val);
    // Signed: -1 < 1
    try std.testing.expect((try runWideBinary(alloc, .cmp_lt, bc.FlagSigned, 128, .{ .wide_int = &neg_one }, .{ .wide_int = &one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_le, bc.FlagSigned, 128, .{ .wide_int = &neg_one }, .{ .wide_int = &neg_one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_ge, bc.FlagSigned, 128, .{ .wide_int = &one }, .{ .wide_int = &neg_one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_eq, bc.FlagSigned, 128, .{ .wide_int = &neg_one }, .{ .wide_int = &neg_one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_ne, bc.FlagSigned, 128, .{ .wide_int = &neg_one }, .{ .wide_int = &one })).val.bool_val);
}

test "vm: f16 rounding/conversions and f128 arithmetic + comparisons" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // f16 <-> f32 / f64 / f128 helpers
    const h: f16 = 1.5;
    try std.testing.expectEqual(h, f32ToF16(f16ToF32(h)));
    try std.testing.expectEqual(h, f64ToF16(f16ToF64(h)));
    try std.testing.expectEqual(h, f128ToF16(f16ToF128(h)));

    // f16 rounding via opcode fcvt and fadd
    const r_f16 = try runWideUnary(alloc, .fcvt, bc.FlagFloat, 16, .{ .float_val = 1.00048828125 });
    const expected_h: f16 = @floatCast(@as(f64, 1.00048828125));
    try std.testing.expectEqual(@as(f64, expected_h), r_f16.val.float_val);

    // f16 -> f128 via fcvt
    const r_h_to_128 = try runWideUnary(alloc, .fcvt, bc.FlagFloat, 128, .{ .float_val = 3.5 });
    try std.testing.expectEqual(@as(f128, 3.5), f128Unpack(r_h_to_128.val.f128_words));

    // f128 precision beyond f64 (53-bit mantissa)
    const one_128: f128 = 1.0;
    const tiny_128: f128 = 1.0 + @as(f128, 1.0) / @as(f128, 1 << 70);
    const w_one = f128Pack(one_128);
    const w_tiny = f128Pack(tiny_128);
    try std.testing.expect(f128CmpEq(w_one, w_one));
    try std.testing.expect(f128CmpNe(w_one, w_tiny));
    try std.testing.expect(f128CmpLt(w_one, w_tiny));
    try std.testing.expect(f128CmpLe(w_one, w_tiny));
    try std.testing.expect(f128CmpGt(w_tiny, w_one));
    try std.testing.expect(f128CmpGe(w_tiny, w_one));

    // f128 comparisons through VM opcodes
    try std.testing.expect((try runWideBinary(alloc, .cmp_lt, bc.FlagFloat, 128, .{ .f128_words = w_one }, .{ .f128_words = w_tiny })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_le, bc.FlagFloat, 128, .{ .f128_words = w_one }, .{ .f128_words = w_one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_gt, bc.FlagFloat, 128, .{ .f128_words = w_tiny }, .{ .f128_words = w_one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_ge, bc.FlagFloat, 128, .{ .f128_words = w_tiny }, .{ .f128_words = w_tiny })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_eq, bc.FlagFloat, 128, .{ .f128_words = w_one }, .{ .f128_words = w_one })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_ne, bc.FlagFloat, 128, .{ .f128_words = w_one }, .{ .f128_words = w_tiny })).val.bool_val);

    // f128 NaN comparison semantics
    const w_nan = f128Pack(std.math.nan(f128));
    try std.testing.expect(!(try runWideBinary(alloc, .cmp_eq, bc.FlagFloat, 128, .{ .f128_words = w_nan }, .{ .f128_words = w_nan })).val.bool_val);
    try std.testing.expect((try runWideBinary(alloc, .cmp_ne, bc.FlagFloat, 128, .{ .f128_words = w_nan }, .{ .f128_words = w_nan })).val.bool_val);
    try std.testing.expect(!(try runWideBinary(alloc, .cmp_lt, bc.FlagFloat, 128, .{ .f128_words = w_nan }, .{ .f128_words = w_one })).val.bool_val);

    // f128 arithmetic through VM opcodes
    const w_a = f128Pack(2.5);
    const w_b = f128Pack(4.0);
    const r_add = try runWideBinary(alloc, .fadd, bc.FlagFloat, 128, .{ .f128_words = w_a }, .{ .f128_words = w_b });
    const r_sub = try runWideBinary(alloc, .fsub, bc.FlagFloat, 128, .{ .f128_words = w_b }, .{ .f128_words = w_a });
    const r_mul = try runWideBinary(alloc, .fmul, bc.FlagFloat, 128, .{ .f128_words = w_a }, .{ .f128_words = w_b });
    const r_div = try runWideBinary(alloc, .fdiv, bc.FlagFloat, 128, .{ .f128_words = w_b }, .{ .f128_words = w_a });
    const r_neg = try runWideUnary(alloc, .fneg, bc.FlagFloat, 128, .{ .f128_words = w_a });
    try std.testing.expectEqual(@as(f128, 6.5), f128Unpack(r_add.val.f128_words));
    try std.testing.expectEqual(@as(f128, 1.5), f128Unpack(r_sub.val.f128_words));
    try std.testing.expectEqual(@as(f128, 10.0), f128Unpack(r_mul.val.f128_words));
    try std.testing.expectEqual(@as(f128, 1.6), f128Unpack(r_div.val.f128_words));
    try std.testing.expectEqual(@as(f128, -2.5), f128Unpack(r_neg.val.f128_words));
}
