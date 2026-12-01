const std = @import("std");
const constants = @import("../constants.zig");
const field = @import("../field/root.zig");
const scalar = @import("../scalar/root.zig");
const point = @import("../point/root.zig");
const wnaf = @import("../wnaf/root.zig");
const generator = @import("../generator/root.zig");

const BigInt256 = field.BigInt256;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/glv/glv.zig — GLV Endomorphism & Scalar Decomposition
/// ═══════════════════════════════════════════════════════════════════════════
const BETA = BigInt256{ .limbs = constants.BETA_LIMBS };
const LAMBDA = Scalar256{ .limbs = constants.LAMBDA_LIMBS };
const GLV_G1 = Scalar256{ .limbs = constants.GLV_G1_LIMBS };
const GLV_G2 = Scalar256{ .limbs = constants.GLV_G2_LIMBS };
const GLV_MINUS_B1 = Scalar256{ .limbs = constants.GLV_MINUS_B1_LIMBS };
const GLV_MINUS_B2 = Scalar256{ .limbs = constants.GLV_MINUS_B2_LIMBS };

pub const GlvDecomposition = struct {
    k1: Scalar256,
    k2: Scalar256,
    neg_k1: bool,
    neg_k2: bool,
};

/// `round((k * g) / 2^384)`: los 128 bits altos del producto de 512 bits más
/// el bit de redondeo (bit 383). Equivale a `secp256k1_scalar_mul_shift_var`.
fn mulShift384(k: Scalar256, g: Scalar256) Scalar256 {
    const wide = k.mulWide(g);
    var r = Scalar256{ .limbs = .{ wide.high.limbs[2], wide.high.limbs[3], 0, 0 } };
    const round_bit = (wide.high.limbs[1] >> 63) & 1;
    if (round_bit != 0) r = r.add(Scalar256.one); // r < 2^128, no desborda N
    return r;
}

/// GLV Decomposition: Split k into k1, k2 such that
///   (±k1) + λ·(±k2) ≡ k (mod n)   y   |k1|,|k2| < 2^128.
/// Implementa `secp256k1_scalar_split_lambda` de libsecp256k1.
pub fn decompose(k: Scalar256) GlvDecomposition {
    const n = Scalar256.N;
    const n_half = n.shiftRight(1);

    // c1 = round(k·g1 / 2^384), c2 = round(k·g2 / 2^384)
    const c1 = mulShift384(k, GLV_G1).mul(GLV_MINUS_B1);
    const c2 = mulShift384(k, GLV_G2).mul(GLV_MINUS_B2);

    // r2 = k2 mod n ; r1 = k − r2·λ mod n
    const r2 = c1.add(c2);
    const r1 = k.sub(r2.mul(LAMBDA));

    var k1 = r1;
    var neg_k1 = false;
    if (r1.isGreaterOrEqual(n_half)) {
        k1 = n.sub(r1);
        neg_k1 = true;
    }

    var k2 = r2;
    var neg_k2 = false;
    if (r2.isGreaterOrEqual(n_half)) {
        k2 = n.sub(r2);
        neg_k2 = true;
    }

    return .{ .k1 = k1, .k2 = k2, .neg_k1 = neg_k1, .neg_k2 = neg_k2 };
}

/// `true` si el punto es exactamente el generador (Z=1, x=GX, y=GY).
fn isGenerator(p: Point) bool {
    if (!p.z.isOne()) return false;
    return Point.eq(p.x, Point.G.x) and Point.eq(p.y, Point.G.y);
}

/// Multiply using GLV endomorphism (fastest for arbitrary points)
pub fn mulGLV(p: Point, k: Scalar256) Point {
    if (k.isZero()) return Point.infinity;
    if (p.isInfinity()) return Point.infinity;

    // Para k·G la tabla comb de `generator` (precalculada en comptime) es mucho
    // más rápida que el wNAF-GLV: sin doblados ni build de tablas.
    if (isGenerator(p)) return generator.mulG(k);

    const decomp = decompose(k);
    const k1 = decomp.k1;
    const k2 = decomp.k2;

    const width = 4;
    const wnaf1 = wnaf.computeWNAF(k1, width);
    const wnaf2 = wnaf.computeWNAF(k2, width);

    // Múltiplos impares de p: p, 3p, 5p, 7p (Jacobiano).
    var table_p_proj: [4]Point = undefined;
    table_p_proj[0] = p;
    const p2 = p.double();
    var curr = p;
    var i: usize = 1;
    while (i < 4) : (i += 1) {
        curr = curr.add(p2);
        table_p_proj[i] = curr;
    }

    // φ(p) = (β·x, y) es un homomorfismo del grupo, así que φ(a·p) = a·φ(p):
    // la tabla de φ(p) se deriva de la de p con 4 multiplicaciones de campo, en
    // vez de repetir el doblado y las 3 sumas en Jacobiano.
    var table_beta_p_proj: [4]Point = undefined;
    i = 0;
    while (i < 4) : (i += 1) {
        table_beta_p_proj[i] = Point{
            .x = mulModP(table_p_proj[i].x, BETA),
            .y = table_p_proj[i].y,
            .z = table_p_proj[i].z,
        };
    }

    var res = Point.infinity;
    const len = @max(wnaf1.len, wnaf2.len);

    var idx: usize = len;
    while (idx > 0) {
        idx -= 1;
        res = res.double();

        const d1 = if (idx < wnaf1.len) wnaf1.wnaf[idx] else 0;
        if (d1 != 0) {
            var abs_d1 = d1;
            var neg1 = decomp.neg_k1;
            if (abs_d1 < 0) {
                abs_d1 = -abs_d1;
                neg1 = !neg1;
            }
            const table_idx1 = @as(usize, @intCast((abs_d1 - 1) >> 1));
            var entry1 = table_p_proj[table_idx1];
            if (neg1) {
                entry1 = entry1.negate();
            }
            res = res.add(entry1);
        }

        const d2 = if (idx < wnaf2.len) wnaf2.wnaf[idx] else 0;
        if (d2 != 0) {
            var abs_d2 = d2;
            var neg2 = decomp.neg_k2;
            if (abs_d2 < 0) {
                abs_d2 = -abs_d2;
                neg2 = !neg2;
            }
            const table_idx2 = @as(usize, @intCast((abs_d2 - 1) >> 1));
            var entry2 = table_beta_p_proj[table_idx2];
            if (neg2) {
                entry2 = entry2.negate();
            }
            res = res.add(entry2);
        }
    }

    return res;
}

fn mulModP(a: BigInt256, b: BigInt256) BigInt256 {
    const prod = a.mul(b);
    return BigInt256.reduce(prod.low, prod.high);
}
