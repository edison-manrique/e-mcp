const std = @import("std");
const field = @import("../field/root.zig");
const scalar = @import("../scalar/root.zig");
const point = @import("../point/root.zig");
const wnaf = @import("../wnaf/root.zig");
const glv = @import("../glv/root.zig");
const generator = @import("../generator/root.zig");

const BigInt256 = field.BigInt256;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/scalarmul/scalarmul.zig — Generic & Constant-Time Scalar Multiplication
/// ═══════════════════════════════════════════════════════════════════════════
pub const ScalarMul = struct {
    pub const mulG = generator.mulG;
    pub const mulGLV = glv.mulGLV;
    pub const glvDecompose = glv.decompose;

    /// Generic wNAF Scalar Multiplication: k · P (width = 5)
    pub fn mul(p: Point, k: Scalar256) Point {
        if (k.isZero()) return Point.infinity;
        if (p.isInfinity()) return Point.infinity;

        const width = 5;
        const wnaf_res = wnaf.computeWNAF(k, width);
        const wnaf_buf = wnaf_res.wnaf;
        const len = wnaf_res.len;

        var table: [8]Point = undefined;
        table[0] = p;

        const p2 = p.double();
        var curr = p;
        var i: usize = 1;
        while (i < 8) : (i += 1) {
            curr = curr.add(p2);
            table[i] = curr;
        }

        var res = Point.infinity;
        var idx: usize = len;
        while (idx > 0) {
            idx -= 1;
            res = res.double();

            const digit = wnaf_buf[idx];
            if (digit != 0) {
                var abs_digit = digit;
                var negate_point = false;
                if (abs_digit < 0) {
                    abs_digit = -abs_digit;
                    negate_point = true;
                }

                const table_idx = @as(usize, @intCast((abs_digit - 1) >> 1));
                var entry = table[table_idx];

                if (negate_point) {
                    entry = entry.negate();
                }

                res = res.add(entry);
            }
        }
        return res;
    }

    /// Montgomery Ladder — Constant-Time Scalar Multiplication k · P
    pub fn mulMontgomery(p: Point, k: Scalar256) Point {
        if (k.isZero()) return Point.infinity;
        if (p.isInfinity()) return Point.infinity;

        var r0 = Point.infinity;
        var r1 = p;

        var bit_idx: usize = 256;
        while (bit_idx > 0) {
            bit_idx -= 1;

            const limb_idx = bit_idx / 64;
            const bit_pos = @as(u6, @intCast(bit_idx % 64));
            const bit = (k.limbs[limb_idx] >> bit_pos) & 1;

            if (bit == 0) {
                r1 = r0.add(r1);
                r0 = r0.double();
            } else {
                r0 = r0.add(r1);
                r1 = r1.double();
            }
        }

        return r0;
    }
};
