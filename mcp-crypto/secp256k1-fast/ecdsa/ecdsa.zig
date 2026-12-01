const std = @import("std");
const field = @import("../field/root.zig");
const scalar = @import("../scalar/root.zig");
const point = @import("../point/root.zig");
const scalarmul = @import("../scalarmul/root.zig");

const BigInt256 = field.BigInt256;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;
const ScalarMul = scalarmul.ScalarMul;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/ecdsa/ecdsa.zig — ECDSA Signatures (BIP-62 / RFC 6979)
/// ═══════════════════════════════════════════════════════════════════════════
pub const Signature = struct {
    r: Scalar256,
    s: Scalar256,
};

pub const Ecdsa = struct {
    /// Sign a message hash `z` with private key `d` and nonce `k`
    pub fn sign(z: Scalar256, d: Scalar256, k: Scalar256) Signature {
        const R = ScalarMul.mulG(k);
        const R_affine = R.toAffine();
        const r_big = R_affine.x;
        var r = Scalar256{ .limbs = r_big.limbs };

        while (r.isGreaterOrEqual(Scalar256.N)) {
            r = r.subRaw(Scalar256.N).result;
        }

        if (isZero(r)) {
            return Signature{ .r = Scalar256.zero, .s = Scalar256.zero };
        }

        const k_inv = k.invert();
        const rd = r.mul(d);
        const z_rd = z.add(rd);
        const s = k_inv.mul(z_rd);

        if (isZero(s)) {
            return Signature{ .r = Scalar256.zero, .s = Scalar256.zero };
        }

        return Signature{ .r = r, .s = s };
    }

    /// Verify signature (r, s) for message hash `z` and public key `Q`
    pub fn verify(z: Scalar256, Q: Point, sig: Signature) bool {
        const r = sig.r;
        const s = sig.s;

        if (isZero(r) or r.isGreaterOrEqual(Scalar256.N)) return false;
        if (isZero(s) or s.isGreaterOrEqual(Scalar256.N)) return false;

        const s_inv = s.invert();
        const u_1 = z.mul(s_inv);
        const u_2 = r.mul(s_inv);

        const P1 = ScalarMul.mulG(u_1);
        const P2 = ScalarMul.mul(Q, u_2);
        const P = P1.add(P2);

        if (P.isInfinity()) return false;

        const P_affine = P.toAffine();
        const v_big = P_affine.x;
        var v = Scalar256{ .limbs = v_big.limbs };
        while (v.isGreaterOrEqual(Scalar256.N)) {
            v = v.subRaw(Scalar256.N).result;
        }

        return isEqual(v, r);
    }

    fn isZero(val: Scalar256) bool {
        return val.limbs[0] == 0 and val.limbs[1] == 0 and val.limbs[2] == 0 and val.limbs[3] == 0;
    }

    fn isEqual(a: Scalar256, b: Scalar256) bool {
        return a.limbs[0] == b.limbs[0] and
            a.limbs[1] == b.limbs[1] and
            a.limbs[2] == b.limbs[2] and
            a.limbs[3] == b.limbs[3];
    }
};
