// Copyright (c) 2026 Edison Manrique Chocce
// Todos los derechos reservados.
// Licencia Dual: AGPL-3.0 para uso académico/personal | Licencia Comercial requerida para uso propietario.
// Ver archivo LICENSE en la raíz del proyecto para términos completos.

//! Autovalores de matrices reales cuadradas (pequeñas) mediante el algoritmo QR.
//!
//! Motivación: `computeDmd` necesita los autovalores de la matriz reducida
//! `A_tilde` (r × r, real, no simétrica). La versión anterior resolvía la
//! ecuación característica de la **submatriz 2×2 dominante** y asignaba esos dos
//! autovalores a los r modos, lo que daba frecuencias/tasas incorrectas para
//! r > 2. Aquí se diagonaliza toda la matriz.
//!
//! Estrategia (aritmética compleja, que evita el manejo explícito de bloques
//! 2×2 reales del algoritmo de Francis):
//!   1. Reducción a forma de Hessenberg superior con rotaciones de Givens.
//!   2. Iteración QR con desplazamiento de Wilkinson hasta deflactar todo.
//!   3. Los autovalores son la diagonal de la matriz (cuasi)triangular.
//!
//! Coste O(r³) por paso y O(r) pasos: adecuado para el r pequeño de DMD
//! (rank ≤ ~64). No pretende ser una librería LAPACK, pero es numéricamente
//! sólida para matrices bien condicionadas moderadas.

const std = @import("std");
const matrix_mod = @import("matrix.zig");
const DenseMatrix = matrix_mod.DenseMatrix;

pub const Complex = struct {
    re: f64 = 0.0,
    im: f64 = 0.0,
};

pub inline fn cadd(a: Complex, b: Complex) Complex {
    return .{ .re = a.re + b.re, .im = a.im + b.im };
}
pub inline fn csub(a: Complex, b: Complex) Complex {
    return .{ .re = a.re - b.re, .im = a.im - b.im };
}
pub inline fn cmul(a: Complex, b: Complex) Complex {
    return .{ .re = a.re * b.re - a.im * b.im, .im = a.re * b.im + a.im * b.re };
}
pub inline fn cdiv(a: Complex, b: Complex) Complex {
    const d = b.re * b.re + b.im * b.im;
    return .{ .re = (a.re * b.re + a.im * b.im) / d, .im = (a.im * b.re - a.re * b.im) / d };
}
pub inline fn cscale(a: Complex, s: f64) Complex {
    return .{ .re = a.re * s, .im = a.im * s };
}
pub inline fn cneg(a: Complex) Complex {
    return .{ .re = -a.re, .im = -a.im };
}
pub inline fn cabs(a: Complex) f64 {
    return @sqrt(a.re * a.re + a.im * a.im);
}
pub inline fn cconj(a: Complex) Complex {
    return .{ .re = a.re, .im = -a.im };
}
fn csqrt(a: Complex) Complex {
    if (a.re == 0.0 and a.im == 0.0) return .{};
    const r = cabs(a);
    const re = @sqrt(@max(0.0, 0.5 * (r + a.re)));
    var im = @sqrt(@max(0.0, 0.5 * (r - a.re)));
    if (a.im < 0.0) im = -im;
    return .{ .re = re, .im = im };
}

/// Rotación de Givens compleja: devuelve c (real ≥ 0) y s (complejo) con
/// c² + |s|² = 1 tales que [[c, s], [-conj(s), c]] · [x; y] = [r; 0].
const Givens = struct { c: f64, s: Complex };

fn givens(x: Complex, y: Complex) Givens {
    const xa = cabs(x);
    if (xa == 0.0) {
        const ya = cabs(y);
        if (ya == 0.0) return .{ .c = 1.0, .s = .{} };
        return .{ .c = 0.0, .s = cscale(cconj(y), 1.0 / ya) };
    }
    const ya = cabs(y);
    const t = @sqrt(xa * xa + ya * ya);
    const c = xa / t;
    // s = c · conj(y) / conj(x)
    const s = cscale(cdiv(cconj(y), cconj(x)), c);
    return .{ .c = c, .s = s };
}

/// Aplica G = [[c, s], [-conj(s), c]] por la izquierda a las filas (p, q)
/// de h (row-major, lado `n`), desde la columna `col0` hasta `col1` (exclusivo).
inline fn applyLeft(h: []Complex, n: usize, p: usize, q: usize, g: Givens, col0: usize, col1: usize) void {
    for (col0..col1) |j| {
        const a = h[p * n + j];
        const b = h[q * n + j];
        h[p * n + j] = cadd(cscale(a, g.c), cmul(g.s, b));
        h[q * n + j] = cadd(cscale(b, g.c), cmul(cconj(g.s), cneg(a)));
    }
}

/// Aplica Gᴴ por la derecha a las columnas (p, q) de h, desde la fila `row0`
/// hasta `row1` (exclusivo).
inline fn applyRight(h: []Complex, n: usize, p: usize, q: usize, g: Givens, row0: usize, row1: usize) void {
    for (row0..row1) |i| {
        const a = h[i * n + p];
        const b = h[i * n + q];
        h[i * n + p] = cadd(cscale(a, g.c), cmul(cconj(g.s), b));
        h[i * n + q] = cadd(cscale(b, g.c), cmul(g.s, cneg(a)));
    }
}

/// Reducción a Hessenberg superior (similitud ortogonal).
fn hessenberg(h: []Complex, n: usize) void {
    if (n < 3) return;
    var k: usize = 0;
    while (k + 2 < n) : (k += 1) {
        var i: usize = n - 1;
        while (i > k + 1) : (i -= 1) {
            const x = h[(i - 1) * n + k];
            const y = h[i * n + k];
            if (cabs(y) == 0.0) continue;
            const g = givens(x, y);
            applyLeft(h, n, i - 1, i, g, k, n);
            applyRight(h, n, i - 1, i, g, 0, n);
        }
    }
}

/// Un paso de QR implícito con desplazamiento `mu` sobre el bloque [0..m).
fn qrStep(h: []Complex, n: usize, m: usize, mu: Complex) void {
    var x = csub(h[0], mu);
    var y = h[n]; // h[1][0]
    var k: usize = 0;
    while (k + 1 < m) : (k += 1) {
        const g = givens(x, y);
        const col0 = if (k > 0) k - 1 else 0;
        applyLeft(h, n, k, k + 1, g, col0, m);
        applyRight(h, n, k, k + 1, g, 0, @min(k + 3, m));
        if (k + 2 < m) {
            x = h[(k + 1) * n + k];
            y = h[(k + 2) * n + k];
        }
    }
}

/// Itera el QR sobre la Hessenberg hasta triangularizarla.
fn schurQr(h: []Complex, n: usize) void {
    if (n < 2) return;
    var n_act = n;
    var iter: usize = 0;
    const max_iter = 100 * n + 200;

    while (n_act > 1) {
        // Deflación: subdiagonal despreciable.
        while (n_act > 1) {
            const i = n_act - 1;
            const sub = cabs(h[i * n + (i - 1)]);
            const d1 = cabs(h[(i - 1) * n + (i - 1)]);
            const d2 = cabs(h[i * n + i]);
            if (sub <= 1e-15 * (d1 + d2) or sub == 0.0) {
                h[i * n + (i - 1)] = .{};
                n_act -= 1;
            } else break;
        }
        if (n_act <= 1) break;

        iter += 1;
        if (iter > max_iter) break; // sin convergencia: se devuelven aproximaciones

        // Desplazamiento de Wilkinson a partir del bloque 2×2 inferior.
        const b = h[(n_act - 2) * n + (n_act - 2)];
        const c2 = h[(n_act - 1) * n + (n_act - 1)];
        const aa = h[(n_act - 2) * n + (n_act - 1)];
        const dd = h[(n_act - 1) * n + (n_act - 2)];

        const tr = cadd(b, c2);
        const bc = csub(b, c2);
        const disc = cadd(cmul(bc, bc), cscale(cmul(aa, dd), 4.0));
        const sq = csqrt(disc);
        const l1 = cscale(cadd(tr, sq), 0.5);
        const l2 = cscale(csub(tr, sq), 0.5);
        const mu = if (cabs(csub(l1, c2)) < cabs(csub(l2, c2))) l1 else l2;

        qrStep(h, n, n_act, mu);
    }
}

/// Autovalores complejos de una matriz real cuadrada `a`.
/// El llamador es dueño del slice devuelto.
pub fn realEigenvalues(allocator: std.mem.Allocator, a: DenseMatrix) ![]Complex {
    const n = a.rows;
    if (a.cols != n) return error.NotSquare;

    const ev = try allocator.alloc(Complex, n);
    errdefer allocator.free(ev);
    if (n == 0) return ev;
    if (n == 1) {
        ev[0] = .{ .re = a.data[0], .im = 0.0 };
        return ev;
    }

    const h = try allocator.alloc(Complex, n * n);
    defer allocator.free(h);
    for (0..n) |i| {
        for (0..n) |j| {
            h[i * n + j] = .{ .re = a.get(i, j), .im = 0.0 };
        }
    }

    hessenberg(h, n);
    schurQr(h, n);

    for (0..n) |i| ev[i] = h[i * n + i];
    return ev;
}

/// Factoriza `G = L·U` con pivoteo parcial **in situ** (G compleja r×r):
/// `lu` recibe L (unitaria, bajo la diagonal) y U (sobre/bajo ella); `piv`
/// registra los intercambios de fila. Si un pivote es nulo se regulariza.
pub fn luDecomposeInPlace(lu: []Complex, piv: []usize, r: usize) void {
    for (0..r) |i| piv[i] = i;
    var col: usize = 0;
    while (col < r) : (col += 1) {
        var best = cabs(lu[col * r + col]);
        var sel = col;
        var i = col + 1;
        while (i < r) : (i += 1) {
            const v = cabs(lu[i * r + col]);
            if (v > best) {
                best = v;
                sel = i;
            }
        }
        if (sel != col) {
            for (0..r) |j| {
                const t = lu[col * r + j];
                lu[col * r + j] = lu[sel * r + j];
                lu[sel * r + j] = t;
            }
            const t = piv[col];
            piv[col] = piv[sel];
            piv[sel] = t;
        }
        if (cabs(lu[col * r + col]) == 0.0) lu[col * r + col] = .{ .re = 1e-300 };
        const d = lu[col * r + col];
        var r2 = col + 1;
        while (r2 < r) : (r2 += 1) {
            const f = cdiv(lu[r2 * r + col], d);
            lu[r2 * r + col] = f; // L (unitaria)
            var j = col + 1;
            while (j < r) : (j += 1) {
                lu[r2 * r + j] = csub(lu[r2 * r + j], cmul(f, lu[col * r + j]));
            }
        }
    }
}

/// Resuelve `G x = b` reutilizando la factorización LU: sustitución hacia
/// adelante (L) y hacia atrás (U). O(r²) por cada término independiente, así
/// que resolver n sistemas cuesta O(r³ + n·r²) en vez de O(n·r³).
pub fn luSolve(lu: []const Complex, piv: []const usize, b: []const Complex, r: usize, x: []Complex) void {
    for (0..r) |i| x[i] = b[piv[i]];
    // L y = Pb (L unitaria)
    for (0..r) |i| {
        var s = x[i];
        for (0..i) |j| s = csub(s, cmul(lu[i * r + j], x[j]));
        x[i] = s;
    }
    // U x = y
    var i: usize = r;
    while (i > 0) {
        i -= 1;
        var s = x[i];
        var j = i + 1;
        while (j < r) : (j += 1) s = csub(s, cmul(lu[i * r + j], x[j]));
        const d = lu[i * r + i];
        x[i] = if (cabs(d) > 0.0) cdiv(s, d) else .{};
    }
}

// ------------------------------------------------------------------ pruebas

const testing = std.testing;

fn maxEigErr(a: DenseMatrix, expected: []const Complex) !void {
    const ev = try realEigenvalues(testing.allocator, a);
    defer testing.allocator.free(ev);

    // Comparación insensible al orden: para cada esperado, el más cercano.
    for (expected) |e| {
        var best: f64 = std.math.inf(f64);
        for (ev) |v| {
            const d = cabs(csub(v, e));
            if (d < best) best = d;
        }
        try testing.expect(best < 1e-7);
    }
}

test "realEigenvalues: diagonal" {
    var m = try DenseMatrix.init(testing.allocator, 3, 3);
    defer m.deinit();
    m.set(0, 0, 3.0);
    m.set(1, 1, -2.0);
    m.set(2, 2, 0.5);
    try maxEigErr(m, &.{ .{ .re = 3 }, .{ .re = -2 }, .{ .re = 0.5 } });
}

test "realEigenvalues: rotation (par complejo)" {
    // [[0, -1], [1, 0]] -> ±i
    var m = try DenseMatrix.init(testing.allocator, 2, 2);
    defer m.deinit();
    m.set(0, 1, -1.0);
    m.set(1, 0, 1.0);
    try maxEigErr(m, &.{ .{ .re = 0, .im = 1 }, .{ .re = 0, .im = -1 } });
}

test "realEigenvalues: companion (raices conocidas)" {
    // p(x) = (x-1)(x-2)(x-3) = x^3 -6x^2 +11x -6
    var m = try DenseMatrix.init(testing.allocator, 3, 3);
    defer m.deinit();
    m.set(0, 1, 1.0);
    m.set(1, 2, 1.0);
    m.set(2, 0, 6.0);
    m.set(2, 1, -11.0);
    m.set(2, 2, 6.0);
    try maxEigErr(m, &.{ .{ .re = 1 }, .{ .re = 2 }, .{ .re = 3 } });
}

test "realEigenvalues: no simetrica con par complejo + real" {
    var m = try DenseMatrix.init(testing.allocator, 4, 4);
    defer m.deinit();
    // bloque rotacion (autovalores ±2i) + reales 5 y -1, con acoplamiento
    m.set(0, 0, 0.0);
    m.set(0, 1, -2.0);
    m.set(0, 2, 1.0);
    m.set(1, 0, 2.0);
    m.set(1, 1, 0.0);
    m.set(1, 3, 0.5);
    m.set(2, 2, 5.0);
    m.set(3, 3, -1.0);
    try maxEigErr(m, &.{ .{ .re = 0, .im = 2 }, .{ .re = 0, .im = -2 }, .{ .re = 5 }, .{ .re = -1 } });
}

test "realEigenvalues: traza conservada en matrices aleatorias" {
    var prng = std.Random.DefaultPrng.init(0xC0FFEE);
    const rnd = prng.random();
    var r: usize = 1;
    while (r <= 20) : (r += 1) {
        var m = try DenseMatrix.init(testing.allocator, r, r);
        defer m.deinit();
        var trace: f64 = 0.0;
        for (0..r) |i| {
            for (0..r) |j| {
                const v = rnd.float(f64) * 2.0 - 1.0;
                m.set(i, j, v);
            }
            trace += m.get(i, i);
        }
        const ev = try realEigenvalues(testing.allocator, m);
        defer testing.allocator.free(ev);
        var sum_re: f64 = 0.0;
        var sum_im: f64 = 0.0;
        for (ev) |v| {
            sum_re += v.re;
            sum_im += v.im;
        }
        // Σλ = traza ; Σ Im(λ) = 0
        try testing.expect(@abs(sum_re - trace) < 1e-6 * (1.0 + @abs(trace)));
        try testing.expect(@abs(sum_im) < 1e-6);
    }
}
