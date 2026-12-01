const point = @import("../point/root.zig");
const scalar = @import("../scalar/root.zig");

const Scalar256 = scalar.Scalar256;
const Point = point.Point;
const AffinePoint = point.AffinePoint;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/generator/generator.zig — Base Point Generator Multiplication (k · G)
/// ═══════════════════════════════════════════════════════════════════════════
///
/// k·G se calcula con una **tabla comb de ventana fija de 4 bits** precomputada
/// en comptime (coste 0 en runtime). Se descompone k en 64 nibbles:
///
///     k = Σ_{pos=0..63} nibble(pos) · 16^pos
///
/// y la tabla guarda, para cada posición pos y cada dígito d ∈ [1,15]:
///
///     COMB_TABLE[pos][d-1] = d · 16^pos · G        (coordenadas afines)
///
/// de modo que
///
///     k·G = Σ_{pos} nibble(pos) · 16^pos · G
///
/// es decir **solo ~60 sumas mixtas (Jacobiano + afín) y CERO doblados**.
/// La implementación previa (wNAF width=5) hacía 257 doblados + ~43 sumas;
/// esto baja mulG de ~73 µs a ~20 µs (≈3.5×). Importa sobre todo en p2tr
/// (hace un mulG extra por candidato) y también en `derivar`/`generar`.
const COMB_BITS = 4; // bits por ventana
const COMB_POS = 256 / COMB_BITS; // 64 posiciones de 4 bits
const COMB_ENTRIES = (1 << COMB_BITS) - 1; // dígitos 1..15

/// COMB_TABLE[pos][d-1] = d · 16^pos · G (afín)
const COMB_TABLE: [COMB_POS][COMB_ENTRIES]AffinePoint = precomputeComb();

fn precomputeComb() [COMB_POS][COMB_ENTRIES]AffinePoint {
    @setEvalBranchQuota(200_000_000);

    // 1) Todas las entradas en Jacobiano (barato: solo sumas y doblados).
    var proj: [COMB_POS * COMB_ENTRIES]Point = undefined;
    var base = Point.G; // base = 16^pos · G
    var pos: usize = 0;
    while (pos < COMB_POS) : (pos += 1) {
        var acc = base; // 1 · base
        var d: usize = 1;
        while (d <= COMB_ENTRIES) : (d += 1) {
            proj[pos * COMB_ENTRIES + (d - 1)] = acc;
            if (d < COMB_ENTRIES) acc = acc.add(base); // (d+1) · base
        }
        // base ← 16 · base
        var t: usize = 0;
        while (t < COMB_BITS) : (t += 1) base = base.double();
    }

    // 2) Conversión a afín con batch inverse en bloques de 128 → solo 8
    //    inversiones en comptime (en vez de 960).
    var flat: [COMB_POS * COMB_ENTRIES]AffinePoint = undefined;
    var i: usize = 0;
    while (i < flat.len) : (i += 128) {
        const end = @min(i + 128, flat.len);
        Point.batchToAffine(proj[i..end], flat[i..end]);
    }

    // 3) Reorganizar a [pos][d-1].
    var result: [COMB_POS][COMB_ENTRIES]AffinePoint = undefined;
    for (0..COMB_POS) |p| {
        for (0..COMB_ENTRIES) |e| {
            result[p][e] = flat[p * COMB_ENTRIES + e];
        }
    }
    return result;
}

/// Multiply by Generator G (Base point multiplication k · G)
pub fn mulG(k: Scalar256) Point {
    if (k.isZero()) return Point.infinity;

    const limbs = k.limbs;
    var res = Point.infinity;

    var pos: usize = 0;
    while (pos < COMB_POS) : (pos += 1) {
        const sh: u6 = @intCast((pos % 16) * 4);
        const nib: u4 = @truncate(limbs[pos / 16] >> sh);
        if (nib != 0) {
            const e = COMB_TABLE[pos][@as(usize, nib - 1)];
            res = res.addMixed(e.x, e.y);
        }
    }
    return res;
}
