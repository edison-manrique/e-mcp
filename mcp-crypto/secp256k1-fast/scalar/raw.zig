const std = @import("std");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/scalar/raw.zig — Bitwise and comparison operations for Scalar256
/// ═══════════════════════════════════════════════════════════════════════════
pub fn isZero(limbs: [4]u64) bool {
    return limbs[0] == 0 and limbs[1] == 0 and limbs[2] == 0 and limbs[3] == 0;
}

pub fn isOne(limbs: [4]u64) bool {
    return limbs[0] == 1 and limbs[1] == 0 and limbs[2] == 0 and limbs[3] == 0;
}

pub fn isOdd(limbs: [4]u64) bool {
    return (limbs[0] & 1) == 1;
}

pub fn isGreaterOrEqual(a: [4]u64, b: [4]u64) bool {
    if (a[3] > b[3]) return true;
    if (a[3] < b[3]) return false;

    if (a[2] > b[2]) return true;
    if (a[2] < b[2]) return false;

    if (a[1] > b[1]) return true;
    if (a[1] < b[1]) return false;

    return a[0] >= b[0];
}

pub fn isLessThan(a: [4]u64, b: [4]u64) bool {
    var i: usize = 4;
    while (i > 0) {
        i -= 1;
        if (a[i] < b[i]) return true;
        if (a[i] > b[i]) return false;
    }
    return false;
}

pub fn bitwiseAndU64(limbs: [4]u64, mask: u64) u64 {
    return limbs[0] & mask;
}

pub fn shiftRight(limbs: [4]u64, bits: u6) [4]u64 {
    if (bits == 0) return limbs;
    var res = [4]u64{ 0, 0, 0, 0 };
    const low_mask = (@as(u64, 1) << bits) - 1;
    const shift_up = @as(u6, @intCast(64 - @as(u7, bits)));

    res[0] = limbs[0] >> bits;
    res[0] |= (limbs[1] & low_mask) << shift_up;

    res[1] = limbs[1] >> bits;
    res[1] |= (limbs[2] & low_mask) << shift_up;

    res[2] = limbs[2] >> bits;
    res[2] |= (limbs[3] & low_mask) << shift_up;

    res[3] = limbs[3] >> bits;

    return res;
}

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

pub fn subU64(limbs: [4]u64, val: u64) [4]u64 {
    var res = limbs;
    const ov = @subWithOverflow(res[0], val);
    res[0] = ov[0];
    var borrow = ov[1];

    if (borrow == 1) {
        const ov1 = @subWithOverflow(res[1], 1);
        res[1] = ov1[0];
        borrow = ov1[1];
    }
    if (borrow == 1) {
        const ov2 = @subWithOverflow(res[2], 1);
        res[2] = ov2[0];
        borrow = ov2[1];
    }
    if (borrow == 1) {
        const ov3 = @subWithOverflow(res[3], 1);
        res[3] = ov3[0];
    }
    return res;
}

pub fn addU64(limbs: [4]u64, val: u64) [4]u64 {
    var res = limbs;
    const ov = @addWithOverflow(res[0], val);
    res[0] = ov[0];
    var carry = ov[1];

    if (carry == 1) {
        const ov1 = @addWithOverflow(res[1], 1);
        res[1] = ov1[0];
        carry = ov1[1];
    }
    if (carry == 1) {
        const ov2 = @addWithOverflow(res[2], 1);
        res[2] = ov2[0];
        carry = ov2[1];
    }
    if (carry == 1) {
        const ov3 = @addWithOverflow(res[3], 1);
        res[3] = ov3[0];
    }
    return res;
}
