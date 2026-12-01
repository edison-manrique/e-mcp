const std = @import("std");
const constants = @import("constants.zig");
pub const addsub = @import("addsub.zig");
pub const mul_mod = @import("mul.zig");
pub const reduce_mod = @import("reduce.zig");
pub const inverse_mod = @import("inverse.zig");
pub const raw = @import("raw.zig");
pub const convert = @import("convert.zig");

// BigInt de 256 bits en 4 limbs u64 (palabra baja primero).
// Rapido en x86-64 (ASM BMI2/adc) con fallback generico portable.
// Dos usos: (a) aritmetica cruda 256-bit con carry/borrow,
// (b) aritmetica de campo mod P secp256k1 (addMod/subMod/mulMod/...).
pub const BigInt256 = struct {
    limbs: [4]u64,

    /// Primo P = 2^256 - 2^32 - 977.
    pub const P = BigInt256{ .limbs = constants.P_LIMBS };
    pub const P_MINUS_2 = BigInt256{ .limbs = constants.P_MINUS_2_LIMBS };
    pub const zero = BigInt256{ .limbs = .{ 0, 0, 0, 0 } };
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

    pub fn fromU64(val: u64) BigInt256 {
        return BigInt256{ .limbs = convert.fromU64(val) };
    }
    /// Hex ("0x..." opcional, <= 64 digitos) o decimal si es solo digitos:
    /// usa fromHex/fromDec de convert.zig para control de errores fino.
    pub fn fromHex(s: []const u8) ![4]u64 {
        return convert.fromHex(s);
    }
    pub fn fromDec(s: []const u8) ![4]u64 {
        return convert.fromDec(s);
    }
    pub fn fromBytes(bytes: *const [32]u8) BigInt256 {
        var limbs: [4]u64 = undefined;
        limbs[3] = std.mem.readInt(u64, bytes[0..8], .big);
        limbs[2] = std.mem.readInt(u64, bytes[8..16], .big);
        limbs[1] = std.mem.readInt(u64, bytes[16..24], .big);
        limbs[0] = std.mem.readInt(u64, bytes[24..32], .big);
        return BigInt256{ .limbs = limbs };
    }
    pub fn toBytes(self: BigInt256, out: *[32]u8) void {
        std.mem.writeInt(u64, out[0..8], self.limbs[3], .big);
        std.mem.writeInt(u64, out[8..16], self.limbs[2], .big);
        std.mem.writeInt(u64, out[16..24], self.limbs[1], .big);
        std.mem.writeInt(u64, out[24..32], self.limbs[0], .big);
    }
    pub fn toHex(self: BigInt256, buf: *[64]u8) []u8 {
        return convert.toHex(self.limbs, buf);
    }
    pub fn toDec(self: BigInt256, buf: *[78]u8) []u8 {
        return convert.toDec(self.limbs, buf);
    }

    pub inline fn isOdd(self: BigInt256) bool {
        return (self.limbs[0] & 1) == 1;
    }

    /// Raiz cuadrada mod P (curva y^2 = x^3 + 7). P = 3 mod 4:
    /// sqrt(a) = a^((P+1)/4). Error si no es residuo cuadratico.
    pub fn liftX(self: BigInt256) !BigInt256 {
        const x2_m = self.mul(self);
        const x2 = BigInt256.reduce(x2_m.low, x2_m.high);
        const x3_m = x2.mul(self);
        const x3 = BigInt256.reduce(x3_m.low, x3_m.high);

        const y2_add = x3.add(BigInt256.fromU64(7));
        var y2 = y2_add.result;
        if (y2_add.carry == 1 or y2.isGreaterOrEqual(P)) {
            y2 = y2.sub(P).result;
        }

        const y = y2.pow(BigInt256{ .limbs = constants.P_PLUS1_DIV4_LIMBS });

        const check_m = y.mul(y);
        const check_y2 = BigInt256.reduce(check_m.low, check_m.high);
        if (!std.mem.eql(u64, &check_y2.limbs, &y2.limbs)) {
            return error.InvalidPoint;
        }
        return y;
    }

    // ----- Cruda (sin modulo): despacho ASM/generico -----
    pub inline fn add(self: BigInt256, other: BigInt256) AddResult {
        const res = addsub.add(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .carry = res.carry };
    }
    pub inline fn sub(self: BigInt256, other: BigInt256) SubResult {
        const res = addsub.sub(self.limbs, other.limbs);
        return .{ .result = BigInt256{ .limbs = res.limbs }, .borrow = res.borrow };
    }
    pub inline fn mul(self: BigInt256, other: BigInt256) MulResult {
        const res = mul_mod.mul(self.limbs, other.limbs);
        return .{ .low = BigInt256{ .limbs = res.low }, .high = BigInt256{ .limbs = res.high } };
    }
    pub inline fn sqr(self: BigInt256) MulResult {
        const res = mul_mod.sqr(self.limbs);
        return .{ .low = BigInt256{ .limbs = res.low }, .high = BigInt256{ .limbs = res.high } };
    }

    // ----- Campo mod P -----
    pub fn reduce(low: BigInt256, high: BigInt256) BigInt256 {
        return BigInt256{ .limbs = reduce_mod.reduce(low.limbs, high.limbs) };
    }
    /// (a + b) mod P.
    pub fn addMod(a: BigInt256, b: BigInt256) BigInt256 {
        const s = a.add(b);
        var r = s.result;
        // 2^256 mod P = 2^32 + 977 = 0x1000003D1 (cabe en un limb).
        if (s.carry == 1) {
            const fix = addsub.add(r.limbs, .{ 0x1000003D1, 0, 0, 0 });
            r = BigInt256{ .limbs = fix.limbs };
            if (fix.carry == 1) { // casi imposible, pero correcto
                const fix2 = addsub.add(r.limbs, .{ 0x1000003D1, 0, 0, 0 });
                r = BigInt256{ .limbs = fix2.limbs };
            }
        }
        if (r.isGreaterOrEqual(P)) r = r.sub(P).result;
        return r;
    }
    /// (a - b) mod P.
    pub fn subMod(a: BigInt256, b: BigInt256) BigInt256 {
        const s = a.sub(b);
        if (s.borrow == 0) {
            var r = s.result;
            if (r.isGreaterOrEqual(P)) r = r.sub(P).result;
            return r;
        }
        return s.result.add(P).result; // a-b+ P (sin carry posible: a-b<0, +P < 2P)
    }
    /// (a * b) mod P.
    pub fn mulMod(a: BigInt256, b: BigInt256) BigInt256 {
        const m = a.mul(b);
        return BigInt256.reduce(m.low, m.high);
    }
    pub fn pow(self: BigInt256, exp: BigInt256) BigInt256 {
        return BigInt256{ .limbs = inverse_mod.pow(self.limbs, exp.limbs) };
    }
    pub fn invert(self: BigInt256) BigInt256 {
        return BigInt256{ .limbs = inverse_mod.invert(self.limbs) };
    }

    pub fn shiftRight1(self: BigInt256) BigInt256 {
        return BigInt256{ .limbs = raw.shiftRight1(self.limbs) };
    }
    pub fn isOne(self: BigInt256) bool {
        return raw.isOne(self.limbs);
    }
    pub fn isZero(self: BigInt256) bool {
        return raw.isZero(self.limbs);
    }
    pub fn isGreaterOrEqual(self: BigInt256, other: BigInt256) bool {
        return raw.isGreaterOrEqual(self.limbs, other.limbs);
    }
    pub fn isLessThan(self: BigInt256, other: BigInt256) bool {
        return raw.isLessThan(self.limbs, other.limbs);
    }
    pub fn shiftLeft(self: BigInt256, bits: u9) BigInt256 {
        return BigInt256{ .limbs = raw.shiftLeft(self.limbs, bits) };
    }
    pub fn isEqual(self: BigInt256, other: BigInt256) bool {
        return std.mem.eql(u64, &self.limbs, &other.limbs);
    }
};

test "bigint: add/sub crudos" {
    const a = BigInt256.fromU64(123456789);
    const b = BigInt256.fromU64(987654321);
    const s = a.add(b);
    try std.testing.expect(s.result.limbs[0] == 1111111110 and s.carry == 0);
    const d = b.sub(a);
    try std.testing.expect(d.result.limbs[0] == 864197532 and d.borrow == 0);
    // Carry: max + 1.
    const mx = BigInt256{ .limbs = .{ 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF } };
    const c = mx.add(BigInt256.one);
    try std.testing.expect(c.result.isZero() and c.carry == 1);
}

test "bigint: mul crudo" {
    const a = BigInt256.fromU64(123456789);
    const b = BigInt256.fromU64(987654321);
    const m = a.mul(b);
    // 123456789 * 987654321 = 121932631112635269.
    var exp: u128 = 123456789;
    exp *= 987654321;
    try std.testing.expect(m.low.limbs[0] == @as(u64, @truncate(exp)));
    try std.testing.expect(m.low.limbs[1] == @as(u64, @truncate(exp >> 64)));
    try std.testing.expect(m.high.isZero());
}

test "bigint: hex y numeros" {
    // Hex con 0x y sin 0x, mayusculas.
    const h1 = try convert.fromHex("0xFF");
    try std.testing.expect(h1[0] == 255);
    const h2 = try convert.fromHex("fffffffefffffc2f");
    try std.testing.expect(h2[0] == 0xFFFFFFFEFFFFFC2F);
    // P en hex = limbs constantes.
    const p = try convert.fromHex("FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F");
    try std.testing.expectEqualSlices(u64, &p, &constants.P_LIMBS);
    // Decimal grande: 2^256-1 (maximo).
    const d = try convert.fromDec("115792089237316195423570985008687907853269984665640564039457584007913129639935");
    var dbuf: [78]u8 = undefined;
    try std.testing.expectEqualStrings("115792089237316195423570985008687907853269984665640564039457584007913129639935", convert.toDec(d, &dbuf));
}

test "bigint: campo mod P" {
    // (P-1) + 1 = 0 mod P.
    const pm1 = BigInt256{ .limbs = .{ 0xFFFFFFFEFFFFFC2E, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF } };
    try std.testing.expect(BigInt256.addMod(pm1, BigInt256.one).isZero());
    // (P-1) + 2 = 1.
    try std.testing.expect(BigInt256.addMod(pm1, BigInt256.fromU64(2)).isOne());
    // 0 - 1 = P-1.
    try std.testing.expect(BigInt256.subMod(BigInt256.zero, BigInt256.one).isEqual(pm1));
    // 7 * 8 = 56 mod P.
    try std.testing.expect(BigInt256.mulMod(BigInt256.fromU64(7), BigInt256.fromU64(8)).limbs[0] == 56);
    // a * a^-1 = 1 (a != 0).
    const a = BigInt256.fromU64(123456789);
    try std.testing.expect(BigInt256.mulMod(a, a.invert()).isOne());
    // 2^256 mod P = 2^32 + 977.
    const t = BigInt256.fromU64(1).shiftLeft(255).addMod(BigInt256.fromU64(1).shiftLeft(255));
    try std.testing.expect(t.limbs[0] == (977 +% (@as(u64, 1) << 32)) and t.limbs[1] == 0);
}
