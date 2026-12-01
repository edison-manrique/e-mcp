const std = @import("std");
const constants = @import("constants.zig");
const mul_mod = @import("mul.zig");
const reduce_mod = @import("reduce.zig");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/field/inverse.zig — Exponentiation and Inversion mod P
/// ═══════════════════════════════════════════════════════════════════════════
/// Fast modular exponentiation: self^exp mod P
pub fn pow(base_limbs: [4]u64, exp_limbs: [4]u64) [4]u64 {
    var res: [4]u64 = .{ 1, 0, 0, 0 };
    var base = base_limbs;

    inline for (0..4) |i| {
        var limb = exp_limbs[i];
        for (0..64) |_| {
            if ((limb & 1) == 1) {
                const prod = mul_mod.mul(res, base);
                res = reduce_mod.reduce(prod.low, prod.high);
            }
            const sq = mul_mod.sqr(base);
            base = reduce_mod.reduce(sq.low, sq.high);
            limb >>= 1;
        }
    }
    return res;
}

/// Modular inverse using Fermat's Little Theorem: a^(P-2) mod P
pub fn invert(limbs: [4]u64) [4]u64 {
    return pow(limbs, constants.P_MINUS_2_LIMBS);
}
