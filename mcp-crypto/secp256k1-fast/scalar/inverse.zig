const std = @import("std");
const constants = @import("../constants.zig");
const mulmod = @import("mulmod.zig");
const reduce_mod = @import("reduce.zig");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/scalar/inverse.zig — Exponentiation & Inversion mod N
/// ═══════════════════════════════════════════════════════════════════════════
/// Modular Exponentiation: self^exp mod N
pub fn pow(base_limbs: [4]u64, exp_limbs: [4]u64) [4]u64 {
    var res: [4]u64 = .{ 1, 0, 0, 0 };
    var base = base_limbs;

    inline for (0..4) |i| {
        var limb = exp_limbs[i];
        for (0..64) |_| {
            if ((limb & 1) == 1) {
                const wide = mulmod.mulWide(res, base);
                res = reduce_mod.reduce(wide.low, wide.high);
            }
            const wide_sq = mulmod.mulWide(base, base);
            base = reduce_mod.reduce(wide_sq.low, wide_sq.high);
            limb >>= 1;
        }
    }
    return res;
}

/// Modular Inverse mod N using Fermat's Little Theorem: a^(N-2) mod N
pub fn invert(limbs: [4]u64) [4]u64 {
    return pow(limbs, constants.N_MINUS_2_LIMBS);
}
