// Copyright (c) 2026 Edison Manrique Chocce
// Todos los derechos reservados.
// Licencia Dual: AGPL-3.0 para uso académico/personal | Licencia Comercial requerida para uso propietario.
// Ver archivo LICENSE en la raíz del proyecto para términos completos.

//! Dynamic Mode Decomposition (DMD) para Extracción de Modos Espacio-Temporales y Frecuencias Coherentes
//!
//! Algoritmo exacto de Schmid / Tu et al. / Kutz:
//! Descompone series temporales de instantáneas de alta dimensión (sensores, fluidos, PDE)
//! en modos espaciales coherentes Φ_k y dinámicas temporales e^(ω_k * t).
//! Permite identificar frecuencias dominantes, tasas de amortiguamiento y predecir
//! estados futuros sin integrar ecuaciones diferenciales costosas.

const std = @import("std");
const svd_mod = @import("../linalg/svd.zig");
const matrix_mod = @import("../linalg/matrix.zig");
const eigen = @import("../linalg/eigen.zig");
const DenseMatrix = matrix_mod.DenseMatrix;
const simd = @import("../core/simd.zig");

pub const DmdMode = struct {
    frequency_rad_s: f64, // Frecuencia de oscilación ω (rad/s)
    growth_rate: f64, // Tasa de crecimiento/amortiguamiento γ (1/s)
    amplitude: f64, // Amplitud inicial del modo
    spatial_mode: []f64, // Vector espacial Φ_k (dimensión n_state)
};

pub const DmdResult = struct {
    allocator: std.mem.Allocator,
    n_states: usize,
    rank: usize,
    modes: []DmdMode,
    dt: f64,

    pub fn deinit(self: *DmdResult) void {
        for (self.modes) |m| {
            self.allocator.free(m.spatial_mode);
        }
        self.allocator.free(self.modes);
    }

    /// Pronostica el estado del sistema en un tiempo arbitrario t a partir de los modos DMD:
    /// x̂(t) = ∑ b_k * Φ_k * exp(γ_k * t) * cos(ω_k * t)
    pub fn predict(self: DmdResult, t: f64, out_state: []f64) void {
        std.debug.assert(out_state.len == self.n_states);
        @memset(out_state, 0.0);

        for (self.modes) |mode| {
            const decay = @exp(mode.growth_rate * t);
            const osc = @cos(mode.frequency_rad_s * t);
            const temporal_factor = mode.amplitude * decay * osc;

            for (0..self.n_states) |s| {
                out_state[s] += temporal_factor * mode.spatial_mode[s];
            }
        }
    }
};

/// Computa la descomposición modal dinámica (DMD) sobre una matriz de snapshots de tamaño n_states × n_snapshots.
/// Cada columna j representa el estado x(t_j) con paso constante dt.
pub fn computeDmd(
    allocator: std.mem.Allocator,
    snapshots: DenseMatrix,
    dt: f64,
    rank_truncation: usize,
) !DmdResult {
    const n = snapshots.rows;
    const m = snapshots.cols;
    if (n < 1 or m < 3) return error.InvalidCharacter;
    if (!(dt > 0.0)) return error.InvalidCharacter;
    if (rank_truncation < 1) return error.RankInvalido;

    const n_snap = m - 1;
    const r = @min(@min(rank_truncation, n_snap), n);

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const temp_alloc = arena.allocator();

    // 1. Construir matrices de snapshots X1 = [x_0, ..., x_{m-2}] y X2 = [x_1, ..., x_{m-1}]
    // Dimensión de X1 y X2: n × (m-1)
    var x1 = try DenseMatrix.init(temp_alloc, n, n_snap);
    var x2 = try DenseMatrix.init(temp_alloc, n, n_snap);

    for (0..n) |i| {
        for (0..n_snap) |j| {
            x1.set(i, j, snapshots.get(i, j));
            x2.set(i, j, snapshots.get(i, j + 1));
        }
    }

    // 2. SVD de X1: X1 ≈ U_r Σ_r V_rᵀ
    // Si n >= n_snap, aplicamos SVD directo sobre X1
    // Si n < n_snap, aplicamos SVD sobre X1ᵀ (n_snap × n) y transponemos
    var u_r = try DenseMatrix.init(temp_alloc, n, r);
    var s_r = try temp_alloc.alloc(f64, r);
    var v_r = try DenseMatrix.init(temp_alloc, n_snap, r);

    if (n >= n_snap) {
        const svd_x1 = try svd_mod.computeSvd(temp_alloc, x1, 100, 1e-12);
        for (0..r) |k| {
            s_r[k] = svd_x1.s[k];
            for (0..n) |i| u_r.set(i, k, svd_x1.u.get(i, k));
            for (0..n_snap) |j| v_r.set(j, k, svd_x1.v.get(j, k));
        }
    } else {
        const x1_t = try x1.transpose(temp_alloc);
        const svd_x1t = try svd_mod.computeSvd(temp_alloc, x1_t, 100, 1e-12);
        for (0..r) |k| {
            s_r[k] = svd_x1t.s[k];
            for (0..n) |i| u_r.set(i, k, svd_x1t.v.get(i, k));
            for (0..n_snap) |j| v_r.set(j, k, svd_x1t.u.get(j, k));
        }
    }

    // 3. Matriz reducida de Koopman A_tilde = U_rᵀ * X2 * V_r * Σ_r⁻¹ (dimensión r × r)
    // Primero M = X2 * V_r (n × r)
    var m_mat = try DenseMatrix.init(temp_alloc, n, r);
    for (0..n) |i| {
        for (0..r) |k| {
            var sum: f64 = 0.0;
            for (0..n_snap) |j| {
                sum += x2.get(i, j) * v_r.get(j, k);
            }
            m_mat.set(i, k, sum);
        }
    }

    // Luego N = U_rᵀ * M (r × r)
    var a_tilde = try DenseMatrix.init(temp_alloc, r, r);
    const s_max = s_r[0];
    const inv_tol = s_max * @as(f64, @floatFromInt(@max(n_snap, n))) * 2.220446049250313e-16;
    for (0..r) |i| {
        for (0..r) |j| {
            var sum: f64 = 0.0;
            for (0..n) |k| {
                sum += u_r.get(k, i) * m_mat.get(k, j);
            }
            // Multiplicar por 1 / σ_j (umbral relativo: invariante de escala)
            const inv_s = if (s_r[j] > inv_tol) 1.0 / s_r[j] else 0.0;
            a_tilde.set(i, j, sum * inv_s);
        }
    }

    // 4. Autovalores de A_tilde (r × r, no simétrica) con el algoritmo QR.
    //    Nota: la version anterior resolvia la ecuacion caracteristica de la
    //    submatriz 2x2 dominante y asignaba esos dos autovalores a TODOS los
    //    modos, dando frecuencias incorrectas para r > 2.
    const ev = try eigen.realEigenvalues(temp_alloc, a_tilde);
    defer temp_alloc.free(ev);

    // 5. Amplitudes y modos por minimos cuadrados sobre la base temporal de
    //    Vandermonde V[k][j] = λ_k^j :  X1 ≈ C · V  =>  C = (X1 Vᴴ)(V Vᴴ)⁻¹.
    const G = try temp_alloc.alloc(eigen.Complex, r * r);
    @memset(G, .{});
    const rhs = try temp_alloc.alloc(eigen.Complex, n * r);
    @memset(rhs, .{});
    const pow = try temp_alloc.alloc(eigen.Complex, r);
    for (0..r) |k| pow[k] = .{ .re = 1.0 };

    var jj: usize = 0;
    while (jj < n_snap) : (jj += 1) {
        for (0..r) |k| {
            const cpk = eigen.cconj(pow[k]);
            for (0..r) |l| {
                G[k * r + l] = eigen.cadd(G[k * r + l], eigen.cmul(pow[k], eigen.cconj(pow[l])));
            }
            for (0..n) |i| {
                rhs[i * r + k] = eigen.cadd(rhs[i * r + k], eigen.cscale(cpk, x1.get(i, jj)));
            }
        }
        for (0..r) |k| pow[k] = eigen.cmul(pow[k], ev[k]);
    }

    // Regularizacion para autovalores repetidos (G singular).
    var gtrace: f64 = 0.0;
    for (0..r) |k| gtrace += G[k * r + k].re;
    const ridge = (gtrace / @as(f64, @floatFromInt(r))) * 1e-12;
    for (0..r) |k| G[k * r + k] = eigen.cadd(G[k * r + k], .{ .re = ridge });

    const Cmat = try temp_alloc.alloc(eigen.Complex, n * r);
    const bin = try temp_alloc.alloc(eigen.Complex, r);
    const xout = try temp_alloc.alloc(eigen.Complex, r);
    // Factorizamos G una sola vez (LU) y reutilizamos para las n filas:
    // O(r^3 + n*r^2) en vez de O(n*r^3).
    const lu = try temp_alloc.alloc(eigen.Complex, r * r);
    @memcpy(lu, G);
    const piv = try temp_alloc.alloc(usize, r);
    eigen.luDecomposeInPlace(lu, piv, r);
    for (0..n) |i| {
        for (0..r) |k| bin[k] = eigen.cconj(rhs[i * r + k]);
        eigen.luSolve(lu, piv, bin, r, xout);
        for (0..r) |k| Cmat[i * r + k] = eigen.cconj(xout[k]);
    }

    // 6. Construir los modos (frecuencia/crecimiento por autovalor, amplitud y
    //    patron espacial por minimos cuadrados).
    var modes_list = try allocator.alloc(DmdMode, r);
    var initialized: usize = 0;
    errdefer {
        for (modes_list[0..initialized]) |mm| allocator.free(mm.spatial_mode);
        allocator.free(modes_list);
    }

    for (0..r) |k| {
        const lam = ev[k];
        const mag = eigen.cabs(lam);
        const growth = if (mag > 0.0) @log(mag) / dt else 0.0;
        const freq = std.math.atan2(lam.im, lam.re) / dt;

        var amp2: f64 = 0.0;
        for (0..n) |i| {
            const cv = Cmat[i * r + k];
            amp2 += cv.re * cv.re + cv.im * cv.im;
        }
        const amp = @sqrt(amp2);

        var phi = try allocator.alloc(f64, n);
        initialized += 1;
        const inv_amp = if (amp > 0.0) 1.0 / amp else 0.0;
        for (0..n) |i| phi[i] = Cmat[i * r + k].re * inv_amp;

        modes_list[k] = .{
            .frequency_rad_s = freq,
            .growth_rate = growth,
            .amplitude = amp,
            .spatial_mode = phi,
        };
    }

    // Ordenar por amplitud descendente; en empate, frecuencia positiva primero
    // (los dos miembros de un par conjugado de una senal real comparten amplitud).
    var a: usize = 1;
    while (a < r) : (a += 1) {
        const key = modes_list[a];
        var b: usize = a;
        while (b > 0) : (b -= 1) {
            const prev = modes_list[b - 1];
            const better = prev.amplitude < key.amplitude or
                (prev.amplitude == key.amplitude and prev.frequency_rad_s < key.frequency_rad_s);
            if (!better) break;
            modes_list[b] = prev;
        }
        modes_list[b] = key;
    }

    return DmdResult{
        .allocator = allocator,
        .n_states = n,
        .rank = r,
        .modes = modes_list,
        .dt = dt,
    };
}
