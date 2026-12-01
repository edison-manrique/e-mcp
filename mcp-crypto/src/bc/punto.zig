// Aritmética de puntos sobre secp256k1 (puro: sin IO).
//
// Envuelve la librería `secp` (glv/point/generator/field/scalar) con la semántica
// de las herramientas MCP: pubkey hex (x-only/33/65) -> punto, suma, resta,
// negación, multiplicación y división escalar, y el "hexágono" del GLV.
//
// Semántica de la división (documentada en la ayuda): P/m = (m^-1 mod n)·P.
// Siempre existe, es único y cumple (P/m)·m = P (n es primo, m ∈ 1..n-1).
// Solo coincide con (k/m)·G si P = kG.

const std = @import("std");
const secp = @import("secp");
const hexu = @import("hex.zig");

const BigInt256 = secp.BigInt256;
const Scalar256 = secp.Scalar256;
const Point = secp.Point;
const AffinePoint = secp.AffinePoint;

/// β (raíz cúbica de 1 mod P) y λ (raíz cúbica de 1 mod N) del endomorfismo GLV.
pub const BETA = BigInt256{ .limbs = secp.constants.BETA_LIMBS };
pub const LAMBDA = Scalar256{ .limbs = secp.constants.LAMBDA_LIMBS };

pub const GENERADOR = "generador";

// ---------- campo F_p ----------

pub fn mulModP(a: BigInt256, b: BigInt256) BigInt256 {
    const prod = a.mul(b);
    return BigInt256.reduce(prod.low, prod.high);
}

pub fn addModP(a: BigInt256, b: BigInt256) BigInt256 {
    const r = a.add(b);
    if (r.carry == 1 or r.result.isGreaterOrEqual(BigInt256.P)) return r.result.sub(BigInt256.P).result;
    return r.result;
}

fn eqLimb(a: BigInt256, b: BigInt256) bool {
    return a.limbs[0] == b.limbs[0] and a.limbs[1] == b.limbs[1] and
        a.limbs[2] == b.limbs[2] and a.limbs[3] == b.limbs[3];
}

/// Igualdad de dos elementos de F_p (misma representación en limbs).
pub fn mismoBig(a: BigInt256, b: BigInt256) bool {
    return eqLimb(a, b);
}

/// y^2 == x^3 + 7 (mod P), con coordenadas ya reducidas al campo.
pub fn onCurve(af: AffinePoint) bool {
    if (af.x.isGreaterOrEqual(BigInt256.P) or af.y.isGreaterOrEqual(BigInt256.P)) return false;
    if (af.x.isZero() and af.y.isZero()) return false; // (0,0) no está en la curva
    const x2 = mulModP(af.x, af.x);
    const x3 = mulModP(x2, af.x);
    const rhs = addModP(x3, BigInt256.fromU64(7));
    const lhs = mulModP(af.y, af.y);
    return eqLimb(lhs, rhs);
}

// ---------- lectura de puntos ----------

/// Pubkey hex -> punto afín verificado. Acepta:
///   - x-only  (64 hex): se levanta la Y; `y_impar` elige la paridad (def. par).
///   - comprimida (66 hex, 02/03).
///   - sin comprimir (130 hex, 04...) o cruda (128 hex, x||y).
/// Rechaza coordenadas fuera de F_p y puntos que no están en la curva.
pub fn parsePunto(s: []const u8, y_impar: bool) !AffinePoint {
    const t = hexu.trim0x(std.mem.trim(u8, s, " \t\r\n"));
    if (!hexu.isAllHex(t)) return error.PubkeyInvalida;

    if (t.len == 64) {
        const xb = try hexu.parse32(t);
        const x = BigInt256.fromBytes(&xb);
        if (x.isGreaterOrEqual(BigInt256.P)) return error.PubkeyInvalida;
        var y = x.liftX() catch return error.PuntoInvalido;
        if (y.isOdd() != y_impar) y = BigInt256.P.sub(y).result;
        return .{ .x = x, .y = y };
    }
    if (t.len == 66) {
        const prefix = (hexu.hexVal(t[0]) orelse return error.PubkeyInvalida) << 4 |
            (hexu.hexVal(t[1]) orelse return error.PubkeyInvalida);
        if (prefix != 0x02 and prefix != 0x03) return error.PubkeyInvalida;
        const xb = try hexu.parse32(t[2..66]);
        const x = BigInt256.fromBytes(&xb);
        if (x.isGreaterOrEqual(BigInt256.P)) return error.PubkeyInvalida;
        var y = x.liftX() catch return error.PuntoInvalido;
        const want_odd = prefix == 0x03;
        if (y.isOdd() != want_odd) y = BigInt256.P.sub(y).result;
        return .{ .x = x, .y = y };
    }
    if (t.len == 130) {
        if (t[0] != '0' or t[1] != '4') return error.PubkeyInvalida;
        return parseXY(t[2..66], t[66..130]);
    }
    if (t.len == 128) return parseXY(t[0..64], t[64..128]);
    return error.PubkeyInvalida;
}

fn parseXY(xs: []const u8, ys: []const u8) !AffinePoint {
    const xb = try hexu.parse32(xs);
    const yb = try hexu.parse32(ys);
    const af = AffinePoint{ .x = BigInt256.fromBytes(&xb), .y = BigInt256.fromBytes(&yb) };
    if (!onCurve(af)) return error.PuntoInvalido;
    return af;
}

pub fn aPoint(af: AffinePoint) Point {
    return .{ .x = af.x, .y = af.y, .z = BigInt256.one };
}

/// Escalar en rango 1..N-1. Si el texto solo contiene dígitos 0-9 se
/// interpreta como DECIMAL; en otro caso, como hex (hasta 64 dígitos, con
/// prefijo 0x opcional). Para forzar hex con un valor solo-numérico, prefija 0x.
pub fn parseEscalar(s: []const u8) !Scalar256 {
    const b = try hexu.parseBigIntAny(s);
    var raw: [32]u8 = undefined;
    b.toBytes(&raw);
    const sc = Scalar256.fromBytes(&raw);
    if (sc.isZero() or !sc.isLessThan(Scalar256.N)) return error.RangoInvalido;
    return sc;
}

// ---------- operaciones ----------

/// P + Q.
pub fn sumar(p: Point, q: Point) Point {
    return p.add(q);
}

/// -P.
pub fn negar(p: Point) Point {
    return p.negate();
}

/// P - Q = P + (-Q).
pub fn restar(p: Point, q: Point) Point {
    return p.add(q.negate());
}

/// k·P (GLV; atajo a la tabla de G cuando P = G).
pub fn multiplicar(p: Point, k: Scalar256) Point {
    return secp.glv.mulGLV(p, k);
}

/// k·G.
pub fn multiplicarG(k: Scalar256) Point {
    return secp.generator.mulG(k);
}

/// (m^-1 mod N)·P.
pub fn dividir(p: Point, m: Scalar256) Point {
    return secp.glv.mulGLV(p, m.invert());
}

/// Igualdad de puntos (compara afines; dos infinitos son iguales).
pub fn iguales(a: Point, b: Point) bool {
    if (a.isInfinity() or b.isInfinity()) return a.isInfinity() and b.isInfinity();
    const aa = a.toAffine();
    const bb = b.toAffine();
    return eqLimb(aa.x, bb.x) and eqLimb(aa.y, bb.y);
}

/// φ(P) = (β·X, Y, Z): el endomorfismo GLV, gratis salvo 1 multiplicación de campo.
pub fn phi(p: Point) Point {
    if (p.isInfinity()) return p;
    return .{ .x = mulModP(p.x, BETA), .y = p.y, .z = p.z };
}

/// β·x (mod P), para contrastar X(λP) = β·X(P).
pub fn betaX(x: BigInt256) BigInt256 {
    return mulModP(x, BETA);
}

/// β^2·x (mod P).
pub fn beta2X(x: BigInt256) BigInt256 {
    return mulModP(betaX(x), BETA);
}

// ---------- codificación de resultados ----------

/// Vista serializable de un punto (afín) lista para el JSON de salida.
pub const Info = struct {
    infinito: bool = true,
    on_curve: bool = false,
    comp: [33]u8 = undefined,
    uncomp: [65]u8 = undefined,
    x_dec: [78]u8 = undefined,
    x_dec_len: usize = 0,
    y_dec: [78]u8 = undefined,
    y_dec_len: usize = 0,
    x_hex: [64]u8 = undefined,
    y_hex: [64]u8 = undefined,

    pub fn pubComp(self: *const Info) []const u8 {
        return self.comp[0..];
    }
    pub fn pubUncomp(self: *const Info) []const u8 {
        return self.uncomp[0..];
    }
    pub fn xDec(self: *const Info) []const u8 {
        return self.x_dec[0..self.x_dec_len];
    }
    pub fn yDec(self: *const Info) []const u8 {
        return self.y_dec[0..self.y_dec_len];
    }
};

pub fn infoDe(p: Point, out: *Info) void {
    if (p.isInfinity()) {
        out.* = .{ .infinito = true, .on_curve = false };
        return;
    }
    const af = p.toAffine();
    var xb: [32]u8 = undefined;
    var yb: [32]u8 = undefined;
    af.x.toBytes(&xb);
    af.y.toBytes(&yb);

    out.infinito = false;
    out.on_curve = onCurve(af);
    out.comp[0] = if (af.y.isOdd()) 0x03 else 0x02;
    @memcpy(out.comp[1..33], &xb);
    out.uncomp[0] = 0x04;
    @memcpy(out.uncomp[1..33], &xb);
    @memcpy(out.uncomp[33..65], &yb);
    _ = hexu.bytesToHexInto(&xb, &out.x_hex);
    _ = hexu.bytesToHexInto(&yb, &out.y_hex);
    out.x_dec_len = hexu.bytesToDecInto(&xb, &out.x_dec).len;
    out.y_dec_len = hexu.bytesToDecInto(&yb, &out.y_dec).len;
}

/// Punto afín -> (Info) sin pasar por Jacobiano (ya lo tenemos afín).
pub fn infoDeAf(af: AffinePoint, out: *Info) void {
    infoDe(aPoint(af), out);
}

/// Escalar -> decimal sin ceros a la izquierda.
pub fn scalarDec(sc: Scalar256, out: *[78]u8) []u8 {
    var raw: [32]u8 = undefined;
    sc.toBytes(&raw);
    return hexu.bytesToDecInto(&raw, out);
}

/// Escalar -> hex de 64 dígitos.
pub fn scalarHex(sc: Scalar256, out: *[64]u8) []u8 {
    var raw: [32]u8 = undefined;
    sc.toBytes(&raw);
    return hexu.bytesToHexInto(&raw, out);
}

/// BigInt256 (coordenada) -> decimal sin ceros a la izquierda.
pub fn bigDec(b: BigInt256, out: *[78]u8) []u8 {
    var raw: [32]u8 = undefined;
    b.toBytes(&raw);
    return hexu.bytesToDecInto(&raw, out);
}

/// BigInt256 (coordenada) -> hex de 64 dígitos.
pub fn bigHex(b: BigInt256, out: *[64]u8) []u8 {
    var raw: [32]u8 = undefined;
    b.toBytes(&raw);
    return hexu.bytesToHexInto(&raw, out);
}

// ---------- tests ----------

// ---------- hexágono GLV ----------

/// Vista serializable de un vértice del hexágono.
pub const Vertice = struct {
    etiqueta: []const u8,
    tiene_escalar: bool = false,
    escalar_dec: [78]u8 = undefined,
    escalar_dec_len: usize = 0,
    escalar_hex: [64]u8 = undefined,
    info: Info = .{},
};

/// Vista serializable de un eje X.
pub const EjeX = struct {
    etiqueta: []const u8,
    hex: [64]u8 = undefined,
    dec: [78]u8 = undefined,
    dec_len: usize = 0,
};

/// Hexágono GLV ya calculado y listo para serializar.
pub const Hexagono = struct {
    vertices: [6]Vertice,
    x: [3]EjeX,
    x_lambdaP_igual_betaX: bool,
    x_lambda2P_igual_beta2X: bool,
    phi_igual_lambda: bool,
    paridades_opuestas: bool,
};

pub const ETIQUETAS = [_][]const u8{ "P", "-P", "lambda*P", "-lambda*P", "lambda^2*P", "-lambda^2*P" };
pub const ETIQUETAS_X = [_][]const u8{ "P", "lambda*P", "lambda^2*P" };

/// Calcula los 6 vértices {±P, ±λP, ±λ²P}, los 3 X {X, βX, β²X} y verifica las
/// relaciones del GLV. Si `k` viene, añade los 6 escalares correspondientes.
pub fn hexagono(base: Point, k: ?Scalar256) Hexagono {
    const lp = multiplicar(base, LAMBDA);
    const l2p = multiplicar(lp, LAMBDA);
    const af = base.toAffine();
    const x0 = af.x;
    const x1 = lp.toAffine().x;
    const x2 = l2p.toAffine().x;

    const puntos = [6]Point{ base, base.negate(), lp, lp.negate(), l2p, l2p.negate() };

    var escs: [6]Scalar256 = undefined;
    if (k) |kk| {
        const lk = LAMBDA.mul(kk);
        const l2k = LAMBDA.mul(lk);
        const n = Scalar256.N;
        escs = .{ kk, n.sub(kk), lk, n.sub(lk), l2k, n.sub(l2k) };
    }

    var h: Hexagono = undefined;
    for (0..6) |i| {
        var v = Vertice{ .etiqueta = ETIQUETAS[i] };
        infoDe(puntos[i], &v.info);
        if (k != null) {
            v.tiene_escalar = true;
            v.escalar_dec_len = scalarDec(escs[i], &v.escalar_dec).len;
            _ = scalarHex(escs[i], &v.escalar_hex);
        }
        h.vertices[i] = v;
    }

    const xs = [3]BigInt256{ x0, x1, x2 };
    for (0..3) |i| {
        var e = EjeX{ .etiqueta = ETIQUETAS_X[i] };
        _ = bigHex(xs[i], &e.hex);
        e.dec_len = bigDec(xs[i], &e.dec).len;
        h.x[i] = e;
    }

    h.x_lambdaP_igual_betaX = mismoBig(x1, betaX(x0));
    h.x_lambda2P_igual_beta2X = mismoBig(x2, beta2X(x0));
    h.phi_igual_lambda = mismoBig(phi(base).toAffine().x, x1);

    var paridades_opuestas = true;
    const p0_odd = af.y.isOdd();
    for (0..6) |i| {
        const yodd = puntos[i].toAffine().y.isOdd();
        const esperado = if (i % 2 == 0) p0_odd else !p0_odd;
        if (yodd != esperado) paridades_opuestas = false;
    }
    h.paridades_opuestas = paridades_opuestas;
    return h;
}

const testing = std.testing;

test "punto: parsePunto acepta x-only, comprimida y sin comprimir" {
    const gx = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798";
    const comp = "02" ++ gx;
    const unc = "04" ++ gx ++ "483ada7726a3c4655da4fbfc0e1108a8fd17b448a68554199c47d08ffb10d4b8";
    const a = try parsePunto(gx, false); // x-only -> Y par (la de G es par)
    const b = try parsePunto(comp, false);
    const c = try parsePunto(unc, false);
    try testing.expect(eqLimb(a.x, b.x) and eqLimb(a.y, b.y));
    try testing.expect(eqLimb(a.x, c.x) and eqLimb(a.y, c.y));
    // y_impar elige la otra Y (misma X).
    const d = try parsePunto(gx, true);
    try testing.expect(eqLimb(d.x, c.x) and !eqLimb(d.y, c.y));
}

test "punto: parsePunto rechaza X sin Y y puntos fuera de curva" {
    // X=0 no tiene Y en la curva (0^3+7 no es residuo cuadrático relevante aquí).
    const x0 = "0000000000000000000000000000000000000000000000000000000000000000";
    try testing.expectError(error.PuntoInvalido, parsePunto(x0, false));
    // (0,0) no está en la curva.
    try testing.expectError(error.PuntoInvalido, parsePunto(
        "0000000000000000000000000000000000000000000000000000000000000000" ++
            "0000000000000000000000000000000000000000000000000000000000000000",
        false,
    ));
}

test "punto: suma, resta y negación con el generador" {
    const g = aPoint(try parsePunto("79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798", false));
    const k2 = Scalar256.fromU64(2);
    const dob = multiplicarG(k2);
    const suma = sumar(g, g);
    const a = suma.toAffine();
    const b = dob.toAffine();
    try testing.expect(eqLimb(a.x, b.x) and eqLimb(a.y, b.y));

    // G - G = infinito.
    try testing.expect(restar(g, g).isInfinity());

    // G + (-G) = infinito.
    try testing.expect(sumar(g, negar(g)).isInfinity());

    // 23G - 5G = 18G.
    const g23 = multiplicarG(Scalar256.fromU64(23));
    const g5 = multiplicarG(Scalar256.fromU64(5));
    const g18 = multiplicarG(Scalar256.fromU64(18));
    const r = restar(g23, g5).toAffine();
    const e = g18.toAffine();
    try testing.expect(eqLimb(r.x, e.x) and eqLimb(r.y, e.y));
}

test "punto: multiplicación y división son inversas (m in {2,3,7})" {
    const base = multiplicarG(try parseEscalar("123456789"));
    for ([_]u64{ 2, 3, 7 }) |m| {
        const mm = Scalar256.fromU64(m);
        const div = dividir(base, mm);
        const back = multiplicar(div, mm);
        const a = back.toAffine();
        const b = base.toAffine();
        try testing.expect(eqLimb(a.x, b.x) and eqLimb(a.y, b.y));
    }
}

test "punto: mitad de 36G = 18G y P/3 siempre tiene sentido" {
    const g36 = multiplicarG(Scalar256.fromU64(36));
    const half = dividir(g36, Scalar256.fromU64(2));
    const g18 = multiplicarG(Scalar256.fromU64(18));
    try testing.expect(eqLimb(half.toAffine().x, g18.toAffine().x));

    // (P/3)·3 = P aunque 3 no divida a k.
    const p = multiplicarG(Scalar256.fromU64(5));
    const r = multiplicar(dividir(p, Scalar256.fromU64(3)), Scalar256.fromU64(3));
    try testing.expect(eqLimb(r.toAffine().x, p.toAffine().x));
}

test "punto: hexágono GLV (X(lambdaP)=beta*X, paridad en los 6 vértices)" {
    const base = multiplicarG(try parseEscalar("deadbeef"));
    const af = base.toAffine();
    const lp = multiplicar(base, LAMBDA);
    const l2p = multiplicar(lp, LAMBDA);

    try testing.expect(eqLimb(lp.toAffine().x, betaX(af.x)));
    try testing.expect(eqLimb(l2p.toAffine().x, beta2X(af.x)));

    // φ(P) == λP y φ^2(P) == λ²P.
    try testing.expect(eqLimb(phi(base).toAffine().x, lp.toAffine().x));
    try testing.expect(eqLimb(phi(phi(base)).toAffine().x, l2p.toAffine().x));

    // φ(P/2) = φ(P)/2 (el hexágono también se divide).
    const half = dividir(base, Scalar256.fromU64(2));
    try testing.expect(eqLimb(phi(half).toAffine().x, dividir(phi(base), Scalar256.fromU64(2)).toAffine().x));
}

test "punto: x-only de k y de n-k dan la misma X" {
    const k = try parseEscalar("1234567");
    const nk = Scalar256.N.sub(k);
    const a = multiplicarG(k).toAffine();
    const b = multiplicarG(nk).toAffine();
    try testing.expect(eqLimb(a.x, b.x));
    try testing.expect(a.y.isOdd() != b.y.isOdd());
}

test "punto: parseEscalar rechaza 0, N y basura" {
    try testing.expectError(error.RangoInvalido, parseEscalar("0"));
    try testing.expectError(error.RangoInvalido, parseEscalar("fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141"));
    try testing.expectError(error.HexInvalido, parseEscalar("zz"));
}
