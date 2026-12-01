const std = @import("std");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/field/raw.zig — Bitwise and comparison operations for BigInt256
/// ═══════════════════════════════════════════════════════════════════════════
/// Checks if a BigInt256 value is zero
pub fn isZero(limbs: [4]u64) bool {
    return limbs[0] == 0 and limbs[1] == 0 and limbs[2] == 0 and limbs[3] == 0;
}

/// Checks if a BigInt256 value is one
pub fn isOne(limbs: [4]u64) bool {
    return limbs[0] == 1 and limbs[1] == 0 and limbs[2] == 0 and limbs[3] == 0;
}

/// Compare if self >= other
pub fn isGreaterOrEqual(a: [4]u64, b: [4]u64) bool {
    if (a[3] > b[3]) return true;
    if (a[3] < b[3]) return false;

    if (a[2] > b[2]) return true;
    if (a[2] < b[2]) return false;

    if (a[1] > b[1]) return true;
    if (a[1] < b[1]) return false;

    return a[0] >= b[0];
}

/// Compare if self < other
pub fn isLessThan(a: [4]u64, b: [4]u64) bool {
    return !isGreaterOrEqual(a, b);
}

/// Shift right by 1 bit
pub fn shiftRight1(limbs: [4]u64) [4]u64 {
    var res: [4]u64 = undefined;
    res[0] = (limbs[0] >> 1) | (limbs[1] << 63);
    res[1] = (limbs[1] >> 1) | (limbs[2] << 63);
    res[2] = (limbs[2] >> 1) | (limbs[3] << 63);
    res[3] = (limbs[3] >> 1);
    return res;
}

/// Shift left by `bits`
pub fn shiftLeft(limbs: [4]u64, bits: u9) [4]u64 {
    if (bits == 0) return limbs;
    if (bits >= 256) return .{ 0, 0, 0, 0 };

    var res = [4]u64{ 0, 0, 0, 0 };
    const full_limbs = bits / 64;
    const bit_shift = @as(u6, @intCast(bits % 64));

    if (bit_shift == 0) {
        var i: usize = 0;
        while (i < 4 - full_limbs) : (i += 1) {
            res[i + full_limbs] = limbs[i];
        }
    } else {
        const carry_shift = @as(u6, @truncate(@as(u7, 64) - @as(u7, bit_shift)));
        var i: usize = 0;
        while (i < 4 - full_limbs) : (i += 1) {
            res[i + full_limbs] = limbs[i] << bit_shift;
            if (i > 0) {
                res[i + full_limbs] |= limbs[i - 1] >> carry_shift;
            }
        }
    }

    return res;
}
