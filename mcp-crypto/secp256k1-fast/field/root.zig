const std = @import("std");
const constants = @import("../constants.zig");
pub const addsub = @import("addsub.zig");
pub const mul_mod = @import("mul.zig");
pub const reduce_mod = @import("reduce.zig");
pub const inverse_mod = @import("inverse.zig");
pub const raw = @import("raw.zig");
pub const convert = @import("convert.zig");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/field/root.zig — BigInt256 Struct & Field API
/// ═══════════════════════════════════════════════════════════════════════════
/// Optimized 256-bit BigInt for secp256k1 field elements mod P
/// Uses 4x64-bit limbs for maximum performance.
pub const BigInt256 = struct {
    limbs: [4]u64,

    /// Prime P = 2^256 - 2^32 - 977
    pub const P = BigInt256{ .limbs = constants.P_LIMBS };
    pub const P_MINUS_2 = BigInt256{ .limbs = constants.P_MINUS_2_LIMBS };

    /// Zero value
    pub const zero = BigInt256{ .limbs = .{ 0, 0, 0, 0 } };

    /// One value
    pub const one = BigInt256{ .limbs = .{ 1, 0, 0, 0 } };

    pub const AddResult = struct {
        result: BigInt256,
        carry: u1,
    };

    pub const SubResult = struct {
        result: BigInt256,
        borrow: u1,
    };

    pub const MulResult = struct {
        low: BigInt256,
        high: BigInt256,
    };

    /// Initialize from u64
    pub fn fromU64(val: u64) BigInt256 {
        return BigInt256{ .limbs = convert.fromU64(val) };
    }

    /// Parse from 32 big-endian bytes
    pub fn fromBytes(bytes: *const [32]u8) BigInt256 {
        var limbs: [4]u64 = undefined;
        limbs[3] = std.mem.readInt(u64, bytes[0..8], .big);
        limbs[2] = std.mem.readInt(u64, bytes[8..16], .big);
        limbs[1] = std.mem.readInt(u64, bytes[16..24], .big);
        limbs[0] = std.mem.readInt(u64, bytes[24..32], .big);
        return BigInt256{ .limbs = limbs };
    }

    /// Export to 32 big-endian bytes
    pub fn toBytes(self: BigInt256, out: *[32]u8) void {
        std.mem.writeInt(u64, out[0..8], self.limbs[3], .big);
        std.mem.writeInt(u64, out[8..16], self.limbs[2], .big);
        std.mem.writeInt(u64, out[16..24], self.limbs[1], .big);
        std.mem.writeInt(u64, out[24..32], self.limbs[0], .big);
    }

    /// Check if number is odd
    pub inline fn isOdd(self: BigInt256) bool {
        return (self.limbs[0] & 1) == 1;
    }

    /// Square root mod P (for secp256k1 curve y^2 = x^3 + 7 mod P)
    /// P = 3 mod 4, so sqrt(a) = a^((P+1)/4) mod P
    pub fn liftX(self: BigInt256) !BigInt256 {
        // x^3 + 7 mod P
        const x2_m = self.mul(self);
        const x2 = BigInt256.reduce(x2_m.low, x2_m.high);
        const x3_m = x2.mul(self);
        const x3 = BigInt256.reduce(x3_m.low, x3_m.high);

        const y2_add = x3.add(BigInt256.fromU64(7));
        var y2 = y2_add.result;
        if (y2_add.carry == 1 or y2.isGreaterOrEqual(P)) {
            y2 = y2.sub(P).result;
        }

        // (P + 1) / 4 exponent for sqrt mod P
        // P+1 = ...FFFFFFFEFFFFFC30, divide by 4 = shift right 2
        const exp = BigInt256{ .limbs = .{
            0xFFFFFFFFBFFFFF0C,
            0xFFFFFFFFFFFFFFFF,
            0xFFFFFFFFFFFFFFFF,
            0x3FFFFFFFFFFFFFFF,
        } };

        const y = y2.pow(exp);

        // Verify y^2 == y2
        const check_m = y.mul(y);
        const check_y2 = BigInt256.reduce(check_m.low, check_m.high);
        if (!std.mem.eql(u64, &check_y2.limbs, &y2.limbs)) {
            return error.InvalidPoint;
        }

        return y;
    }

    /// Addition with carry
    pub inline fn add(self: BigInt256, other: BigInt256) AddResult {
        const res = addsub.add(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .carry = res.carry };
    }

    pub inline fn addGeneric(self: BigInt256, other: BigInt256) AddResult {
        const res = addsub.addGeneric(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .carry = res.carry };
    }

    pub inline fn addAsm(self: BigInt256, other: BigInt256) AddResult {
        const res = addsub.addAsm(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .carry = res.carry };
    }

    /// Subtraction with borrow
    pub inline fn sub(self: BigInt256, other: BigInt256) SubResult {
        const res = addsub.sub(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .borrow = res.borrow };
    }

    pub inline fn subGeneric(self: BigInt256, other: BigInt256) SubResult {
        const res = addsub.subGeneric(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .borrow = res.borrow };
    }

    pub inline fn subAsm(self: BigInt256, other: BigInt256) SubResult {
        const res = addsub.subAsm(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .borrow = res.borrow };
    }

    /// Full 256x256 -> 512 bit multiplication
    pub inline fn mul(self: BigInt256, other: BigInt256) MulResult {
        const res = mul_mod.mul(self.limbs, other.limbs);
        return .{
            .low = BigInt256{ .limbs = res.low },
            .high = BigInt256{ .limbs = res.high },
        };
    }

    pub inline fn mulGeneric(self: BigInt256, other: BigInt256) MulResult {
        const res = mul_mod.mulGeneric(self.limbs, other.limbs);
        return .{
            .low = BigInt256{ .limbs = res.low },
            .high = BigInt256{ .limbs = res.high },
        };
    }

    /// Squaring
    pub inline fn sqr(self: BigInt256) MulResult {
        const res = mul_mod.sqr(self.limbs);
        return .{
            .low = BigInt256{ .limbs = res.low },
            .high = BigInt256{ .limbs = res.high },
        };
    }

    pub inline fn sqrGeneric(self: BigInt256) MulResult {
        const res = mul_mod.sqrGeneric(self.limbs);
        return .{
            .low = BigInt256{ .limbs = res.low },
            .high = BigInt256{ .limbs = res.high },
        };
    }

    /// Modular reduction modulo P
    pub fn reduce(low: BigInt256, high: BigInt256) BigInt256 {
        return BigInt256{ .limbs = reduce_mod.reduce(low.limbs, high.limbs) };
    }

    pub fn reduceGeneric(low: BigInt256, high: BigInt256) BigInt256 {
        return BigInt256{ .limbs = reduce_mod.reduceGeneric(low.limbs, high.limbs) };
    }

    pub fn reduceAsm(low: BigInt256, high: BigInt256) BigInt256 {
        return BigInt256{ .limbs = reduce_mod.reduceAsm(low.limbs, high.limbs) };
    }

    /// Fast Power mod P
    pub fn pow(self: BigInt256, exp: BigInt256) BigInt256 {
        return BigInt256{ .limbs = inverse_mod.pow(self.limbs, exp.limbs) };
    }

    /// Modular Inversion mod P
    pub fn invert(self: BigInt256) BigInt256 {
        return BigInt256{ .limbs = inverse_mod.invert(self.limbs) };
    }

    /// Shift Right by 1 bit
    pub fn shiftRight1(self: BigInt256) BigInt256 {
        return BigInt256{ .limbs = raw.shiftRight1(self.limbs) };
    }

    /// Check if self == 1
    pub fn isOne(self: BigInt256) bool {
        return raw.isOne(self.limbs);
    }

    /// Check if self == 0
    pub fn isZero(self: BigInt256) bool {
        return raw.isZero(self.limbs);
    }

    /// Compare >=
    pub fn isGreaterOrEqual(self: BigInt256, other: BigInt256) bool {
        return raw.isGreaterOrEqual(self.limbs, other.limbs);
    }

    /// Compare <
    pub fn isLessThan(self: BigInt256, other: BigInt256) bool {
        return raw.isLessThan(self.limbs, other.limbs);
    }

    /// Shift Left by bits
    pub fn shiftLeft(self: BigInt256, bits: u9) BigInt256 {
        return BigInt256{ .limbs = raw.shiftLeft(self.limbs, bits) };
    }

    /// Compare equality: self == other
    pub fn isEqual(self: BigInt256, other: BigInt256) bool {
        return std.mem.eql(u64, &self.limbs, &other.limbs);
    }
};
