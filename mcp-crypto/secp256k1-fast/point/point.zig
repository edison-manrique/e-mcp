const std = @import("std");
const builtin = @import("builtin");
const constants = @import("../constants.zig");
const field = @import("../field/root.zig");
const BigInt256 = field.BigInt256;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/point/point.zig — Point Operations in Jacobian & Affine
/// ═══════════════════════════════════════════════════════════════════════════
/// Affine Point (x, y) - coordenadas normalizadas
pub const AffinePoint = struct {
    x: BigInt256,
    y: BigInt256,

    /// Punto al infinito en coordenadas afines
    pub const infinity = AffinePoint{
        .x = BigInt256.zero,
        .y = BigInt256.zero,
    };

    /// Verifica si este punto es el punto al infinito
    pub fn isInfinity(self: AffinePoint) bool {
        return self.x.isZero() and self.y.isZero();
    }
};

/// Jacobian Point (X, Y, Z) representing (X/Z^2, Y/Z^3)
pub const Point = struct {
    x: BigInt256,
    y: BigInt256,
    z: BigInt256,

    /// Generator Point G
    pub const G = Point{
        .x = BigInt256{ .limbs = constants.GX_LIMBS },
        .y = BigInt256{ .limbs = constants.GY_LIMBS },
        .z = BigInt256.one,
    };

    /// Point at Infinity (Identity element)
    pub const infinity = Point{
        .x = BigInt256.one,
        .y = BigInt256.one,
        .z = BigInt256.zero,
    };

    /// Check if point is infinity (Z == 0)
    pub fn isInfinity(self: Point) bool {
        return (self.z.limbs[0] | self.z.limbs[1] | self.z.limbs[2] | self.z.limbs[3]) == 0;
    }

    /// Point Negation: -P = (X, -Y, Z)
    pub fn negate(self: Point) Point {
        if (self.isInfinity()) return self;
        const neg_y = BigInt256.P.sub(self.y).result;
        return Point{ .x = self.x, .y = neg_y, .z = self.z };
    }

    /// Convert to Affine Coordinates (x, y) - retorna AffinePoint
    pub fn toAffine(self: Point) AffinePoint {
        if (self.isInfinity()) {
            return AffinePoint.infinity;
        }

        const zInv = modInverse(self.z);
        const zInv2_full = zInv.sqr();
        const zInv2 = BigInt256.reduce(zInv2_full.low, zInv2_full.high);
        const zInv3 = mulMod(zInv2, zInv);

        const x = mulMod(self.x, zInv2);
        const y = mulMod(self.y, zInv3);

        return .{ .x = x, .y = y };
    }

    /// Convert N Jacobian points to Affine using Montgomery batch inverse.
    /// Costo: 1 inversión + 3N multiplicaciones (en vez de N inversiones).
    pub fn batchToAffine(points: []const Point, affine_out: []AffinePoint) void {
        const n = points.len;
        if (n == 0) return;

        if (n == 1) {
            affine_out[0] = points[0].toAffine();
            return;
        }

        // Paso 1: productos acumulados de Z's
        var z_prod: [128]BigInt256 = undefined;
        z_prod[0] = points[0].z;
        for (1..n) |i| {
            z_prod[i] = mulMod(z_prod[i - 1], points[i].z);
        }

        // Paso 2: UNA sola inversión del producto total
        var inv_prod = modInverse(z_prod[n - 1]);

        // Paso 3: recuperar cada 1/Z[i] (Montgomery trick)
        var i: usize = n;
        while (i > 0) {
            i -= 1;

            const inv_z: BigInt256 = if (i == 0)
                inv_prod
            else
                mulMod(inv_prod, z_prod[i - 1]);

            if (i > 0) {
                inv_prod = mulMod(inv_prod, points[i].z);
            }

            const zInv2_full = inv_z.sqr();
            const zInv2 = BigInt256.reduce(zInv2_full.low, zInv2_full.high);
            const zInv3 = mulMod(zInv2, inv_z);

            affine_out[i].x = mulMod(points[i].x, zInv2);
            affine_out[i].y = mulMod(points[i].y, zInv3);
        }
    }

    /// Point Doubling: 2P (Optimized for secp256k1 a=0)
    pub fn double(self: Point) Point {
        if (self.isInfinity()) return self;

        const y2_full = self.y.sqr();
        const y2 = BigInt256.reduce(y2_full.low, y2_full.high);
        const xy2 = mulMod(self.x, y2);
        var s = doubleMod(xy2);
        s = doubleMod(s);

        const x2_full = self.x.sqr();
        const x2 = BigInt256.reduce(x2_full.low, x2_full.high);
        const m = addMod(doubleMod(x2), x2);

        const m2_full = m.sqr();
        const m2 = BigInt256.reduce(m2_full.low, m2_full.high);
        const s2 = doubleMod(s);
        const x_prime = subMod(m2, s2);

        const yz = mulMod(self.y, self.z);
        const z_prime = doubleMod(yz);

        const y2_2_full = y2.sqr();
        const y2_2 = BigInt256.reduce(y2_2_full.low, y2_2_full.high);
        var y4_8 = doubleMod(y2_2);
        y4_8 = doubleMod(y4_8);
        y4_8 = doubleMod(y4_8);

        const s_minus_x = subMod(s, x_prime);
        const m_s_x = mulMod(m, s_minus_x);
        const y_prime = subMod(m_s_x, y4_8);

        return Point{ .x = x_prime, .y = y_prime, .z = z_prime };
    }

    /// Point Addition: P + Q
    pub fn add(self: Point, other: Point) Point {
        if (self.isInfinity()) return other;
        if (other.isInfinity()) return self;

        const z1z1_full = self.z.sqr();
        const z1z1 = BigInt256.reduce(z1z1_full.low, z1z1_full.high);
        const z2z2_full = other.z.sqr();
        const z2z2 = BigInt256.reduce(z2z2_full.low, z2z2_full.high);

        const uu1 = mulMod(self.x, z2z2);
        const uu2 = mulMod(other.x, z1z1);

        const z2z2z2 = mulMod(z2z2, other.z);
        const s1 = mulMod(self.y, z2z2z2);
        const z1z1z1 = mulMod(z1z1, self.z);
        const s2 = mulMod(other.y, z1z1z1);

        if (eq(uu1, uu2)) {
            if (eq(s1, s2)) {
                return self.double();
            } else {
                return infinity;
            }
        }

        const h = subMod(uu2, uu1);
        const r = subMod(s2, s1);

        const h2_full = h.sqr();
        const h2 = BigInt256.reduce(h2_full.low, h2_full.high);
        const h3 = mulMod(h, h2);

        const u1h2 = mulMod(uu1, h2);
        const u1h2_2 = doubleMod(u1h2);
        const r2_full = r.sqr();
        const r2 = BigInt256.reduce(r2_full.low, r2_full.high);

        var x3 = subMod(r2, h3);
        x3 = subMod(x3, u1h2_2);

        const term1 = subMod(u1h2, x3);
        const term2 = mulMod(r, term1);
        const term3 = mulMod(s1, h3);
        const y3 = subMod(term2, term3);

        const z1z2 = mulMod(self.z, other.z);
        const z3 = mulMod(z1z2, h);

        return Point{ .x = x3, .y = y3, .z = z3 };
    }

    /// Mixed Addition: Jacobian P + Affine Q (Z2=1)
    /// Más rápido que add() cuando Q está en forma afín
    pub fn addMixed(self: Point, other_affine_x: BigInt256, other_affine_y: BigInt256) Point {
        if (self.isInfinity()) {
            return Point{ .x = other_affine_x, .y = other_affine_y, .z = BigInt256.one };
        }

        const z1z1_full = self.z.sqr();
        const z1z1 = BigInt256.reduce(z1z1_full.low, z1z1_full.high);

        const uu2 = mulMod(other_affine_x, z1z1);
        const z1z1z1 = mulMod(z1z1, self.z);
        const s2 = mulMod(other_affine_y, z1z1z1);

        const uu1 = self.x;
        const s1 = self.y;

        if (eq(uu1, uu2)) {
            if (eq(s1, s2)) {
                return self.double();
            } else {
                return infinity;
            }
        }

        const h = subMod(uu2, uu1);
        const r = subMod(s2, s1);

        const h2 = mulMod(h, h);
        const h3 = mulMod(h, h2);

        const v = mulMod(uu1, h2);

        const r2_full = r.sqr();
        const r2 = BigInt256.reduce(r2_full.low, r2_full.high);
        var x3 = subMod(r2, h3);
        x3 = subMod(x3, doubleMod(v));

        const term1 = subMod(v, x3);
        const term2 = mulMod(r, term1);
        const term3 = mulMod(s1, h3);
        const y3 = subMod(term2, term3);

        const z3 = mulMod(self.z, h);

        return Point{ .x = x3, .y = y3, .z = z3 };
    }

    // --- Helpers ---

    fn mulMod(a: BigInt256, b: BigInt256) BigInt256 {
        const prod = a.mul(b);
        return BigInt256.reduce(prod.low, prod.high);
    }

    fn subMod(a: BigInt256, b: BigInt256) BigInt256 {
        const res = a.sub(b);
        if (res.borrow == 1) {
            return res.result.add(BigInt256.P).result;
        }
        return res.result;
    }

    fn addMod(a: BigInt256, b: BigInt256) BigInt256 {
        const res = a.add(b);
        if (res.carry == 1 or res.result.isGreaterOrEqual(BigInt256.P)) {
            return res.result.sub(BigInt256.P).result;
        }
        return res.result;
    }

    fn doubleMod(a: BigInt256) BigInt256 {
        return addMod(a, a);
    }

    pub fn eq(a: BigInt256, b: BigInt256) bool {
        return a.limbs[0] == b.limbs[0] and
            a.limbs[1] == b.limbs[1] and
            a.limbs[2] == b.limbs[2] and
            a.limbs[3] == b.limbs[3];
    }

    fn modInverse(a: BigInt256) BigInt256 {
        return a.pow(BigInt256.P_MINUS_2);
    }
};
