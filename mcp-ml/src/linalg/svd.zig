// Copyright (c) 2026 Edison Manrique Chocce
// Todos los derechos reservados.
// Licencia Dual: AGPL-3.0 para uso académico/personal | Licencia Comercial requerida para uso propietario.
// Ver archivo LICENSE en la raíz del proyecto para términos completos.

//! Descomposición en Valores Singulares (SVD) mediante Rotaciones de Jacobi Unilaterales
//!
//! Factoriza cualquier matriz A (m × n) en A = U Σ Vᵀ (SVD económica):
//! si m < n, las (n-m) columnas extra de U quedan a cero (σ = 0).
//! - U (m × n): Columnas ortonormales en ℝᵐ
//! - Σ: Vector de valores singulares ordenados σ₁ ≥ σ₂ ≥ ... ≥ σₙ ≥ 0
//! - V (n × n): Matriz ortogonal en ℝⁿˣⁿ (Vᵀ V = I)
//!
//! Proporciona:
//! - Rango numérico de la matriz
//! - Número de condición κ(A) = σ_max / σ_min
//! - Pseudoinversa de Moore-Penrose A⁺ = V Σ⁺ Uᵀ
//! - Aproximación óptima de bajo rango (Teorema de Eckart-Young-Mirsky)

const std = @import("std");
const matrix_mod = @import("matrix.zig");
const DenseMatrix = matrix_mod.DenseMatrix;

pub const SvdResult = struct {
    allocator: std.mem.Allocator,
    m: usize,
    n: usize,
    u: DenseMatrix,
    s: []f64,
    v: DenseMatrix,

    pub fn deinit(self: *SvdResult) void {
        self.u.deinit();
        self.v.deinit();
        self.allocator.free(self.s);
    }

    /// Calcula el rango numérico efectivo basado en tolerancia ε
    pub fn rank(self: SvdResult, tol: ?f64) usize {
        if (self.s.len == 0) return 0;
        const default_tol = @as(f64, @floatFromInt(@max(self.m, self.n))) * self.s[0] * 2.220446049250313e-16;
        const effective_tol = tol orelse default_tol;

        var r: usize = 0;
        for (self.s) |sigma| {
            if (sigma > effective_tol) {
                r += 1;
            }
        }
        return r;
    }

    /// Calcula el número de condición κ(A) = σ₁ / σₙ
    ///
    /// El umbral anterior era absoluto (`s_min < 1e-15`), de modo que una matriz
    /// perfectamente condicionada pero escalada (p. ej. diag(1e-16,1e-16))
    /// reportaba `inf`. Aquí solo el caso σ_max = 0 es degenerado.
    pub fn conditionNumber(self: SvdResult) f64 {
        if (self.s.len == 0) return 1.0;
        const s_max = self.s[0];
        if (!(s_max > 0.0)) return std.math.inf(f64);
        const s_min = self.s[self.s.len - 1];
        // σ_min = 0 -> división por cero -> +inf (correcto para rango deficiente).
        return s_max / s_min;
    }

    /// Calcula la pseudoinversa de Moore-Penrose: A⁺ = V Σ⁺ Uᵀ (dimensión n × m)
    pub fn pseudoInverse(self: SvdResult, allocator: std.mem.Allocator) !DenseMatrix {
        var pinv = try DenseMatrix.init(allocator, self.n, self.m);
        errdefer pinv.deinit();

        const tol = @as(f64, @floatFromInt(@max(self.m, self.n))) * self.s[0] * 1e-15;

        // A⁺ = ∑ (1 / σ_k) * v_k * u_kᵀ
        for (0..self.n) |k| {
            const sigma = self.s[k];
            if (sigma <= tol) continue;
            const inv_sigma = 1.0 / sigma;

            for (0..self.n) |i| {
                const v_ik = self.v.get(i, k);
                for (0..self.m) |j| {
                    const u_jk = self.u.get(j, k);
                    const cur = pinv.get(i, j);
                    pinv.set(i, j, cur + inv_sigma * v_ik * u_jk);
                }
            }
        }

        return pinv;
    }

    /// Reconstruye la matriz aproximada A_reconstructed = U Σ Vᵀ (dimensión m × n)
    pub fn reconstruct(self: SvdResult, allocator: std.mem.Allocator) !DenseMatrix {
        var a_rec = try DenseMatrix.init(allocator, self.m, self.n);
        errdefer a_rec.deinit();

        for (0..self.m) |i| {
            for (0..self.n) |j| {
                var sum: f64 = 0.0;
                for (0..self.n) |k| {
                    sum += self.u.get(i, k) * self.s[k] * self.v.get(j, k);
                }
                a_rec.set(i, j, sum);
            }
        }

        return a_rec;
    }
};

/// Calcula la Descomposición en Valores Singulares (SVD) de una matriz A (m × n)
/// utilizando el método de Jacobi Unilateral de Hestenes.
///
/// Implementación: la matriz de trabajo se guarda **transpuesta** (n × m), de
/// forma que las columnas de B (que es lo que se ortogonaliza) son filas
/// contiguas en memoria; lo mismo para V. Así los productos punto y las
/// rotaciones son recorridos secuenciales que el compilador vectoriza, en lugar
/// de accesos con stride `cols` (una falta de caché por elemento para matrices
/// grandes).
///
/// Todos los umbrales son **relativos** (invariantes de escala): el umbral
/// absoluto anterior rompía matrices de magnitud < ~1e-8 (no se ortogonalizaban
/// las columnas y el "rango" resultaba erróneo).
pub fn computeSvd(
    allocator: std.mem.Allocator,
    a: DenseMatrix,
    max_iters: usize,
    tolerance: f64,
) !SvdResult {
    const m = a.rows;
    const n = a.cols;
    // En ReleaseFast los asserts se compilan fuera: validamos de verdad.
    if (m == 0 or n == 0) return error.EmptyMatrix;

    // bt[fila j] = columna j de A  =>  bt[j*m + r] = A[r][j]
    const bt = try allocator.alloc(f64, n * m);
    defer allocator.free(bt);
    for (0..m) |r| {
        const row = a.data[r * n .. r * n + n];
        for (0..n) |j| bt[j * m + r] = row[j];
    }

    // vt[fila i] = columna i de V  =>  vt[i*n + r] = V[r][i]. Inicia como I.
    const vt = try allocator.alloc(f64, n * n);
    defer allocator.free(vt);
    @memset(vt, 0.0);
    for (0..n) |i| vt[i * n + i] = 1.0;

    const s = try allocator.alloc(f64, n);
    errdefer allocator.free(s);

    // Umbral relativo: una columna ya ortogonal no se rota.
    const ortho_eps: f64 = 1e-15;

    // Acumuladores vectoriales: sin reasociacion el compilador no vectoriza las
    // reducciones (dependencia serial) y el producto punto se vuelve el cuello
    // de botella (era ~0.5 GFLOP/s). 4 carriles -> ~4x.
    const Vec = @Vector(4, f64);

    var iter: usize = 0;
    while (iter < max_iters) : (iter += 1) {
        var max_ortho_err: f64 = 0.0;

        for (0..n) |i| {
            const bi = bt[i * m .. i * m + m];
            for ((i + 1)..n) |j| {
                const bj = bt[j * m .. j * m + m];

                // Producto punto ⟨b_i, b_j⟩ y normas cuadráticas (vectorizado)
                var va: Vec = @splat(0.0);
                var vb: Vec = @splat(0.0);
                var vg: Vec = @splat(0.0);
                var r: usize = 0;
                while (r + 4 <= m) : (r += 4) {
                    const x: Vec = bi[r..][0..4].*;
                    const y: Vec = bj[r..][0..4].*;
                    va += x * x;
                    vb += y * y;
                    vg += x * y;
                }
                var alpha: f64 = @reduce(.Add, va);
                var beta: f64 = @reduce(.Add, vb);
                var gamma: f64 = @reduce(.Add, vg);
                while (r < m) : (r += 1) {
                    const x = bi[r];
                    const y = bj[r];
                    alpha += x * x;
                    beta += y * y;
                    gamma += x * y;
                }

                const denom = @sqrt(alpha * beta);
                if (!(denom > 0.0)) continue; // alguna columna es (casi) nula

                const err = @abs(gamma) / denom;
                if (err > max_ortho_err) max_ortho_err = err;
                if (err <= ortho_eps) continue;

                // Parámetro de rotación de Jacobi
                const zeta = (beta - alpha) / (2.0 * gamma);
                const t = if (zeta >= 0.0)
                    1.0 / (zeta + @sqrt(1.0 + zeta * zeta))
                else
                    -1.0 / (-zeta + @sqrt(1.0 + zeta * zeta));

                const c = 1.0 / @sqrt(1.0 + t * t);
                const sn = t * c;

                // Aplicar rotación a las columnas i y j de B (filas de bt)
                const vc: Vec = @splat(c);
                const vsn: Vec = @splat(sn);
                var rr: usize = 0;
                while (rr + 4 <= m) : (rr += 4) {
                    const x: Vec = bi[rr..][0..4].*;
                    const y: Vec = bj[rr..][0..4].*;
                    bi[rr..][0..4].* = vc * x - vsn * y;
                    bj[rr..][0..4].* = vsn * x + vc * y;
                }
                while (rr < m) : (rr += 1) {
                    const x = bi[rr];
                    const y = bj[rr];
                    bi[rr] = c * x - sn * y;
                    bj[rr] = sn * x + c * y;
                }

                // Aplicar rotación a las columnas i y j de V (filas de vt)
                const vi = vt[i * n .. i * n + n];
                const vj = vt[j * n .. j * n + n];
                var rv: usize = 0;
                while (rv + 4 <= n) : (rv += 4) {
                    const x: Vec = vi[rv..][0..4].*;
                    const y: Vec = vj[rv..][0..4].*;
                    vi[rv..][0..4].* = vc * x - vsn * y;
                    vj[rv..][0..4].* = vsn * x + vc * y;
                }
                while (rv < n) : (rv += 1) {
                    const x = vi[rv];
                    const y = vj[rv];
                    vi[rv] = c * x - sn * y;
                    vj[rv] = sn * x + c * y;
                }
            }
        }

        if (max_ortho_err < tolerance) break;
    }

    // σ_k = ‖columna k de B‖ = ‖fila k de bt‖
    for (0..n) |k| {
        var sumsq: f64 = 0.0;
        const row = bt[k * m .. k * m + m];
        for (0..m) |r| sumsq += row[r] * row[r];
        s[k] = @sqrt(sumsq);
    }

    // Orden decreciente permutando filas de bt (=> columnas de U) y de vt (=> columnas de V)
    for (0..n) |i| {
        var max_idx = i;
        var max_val = s[i];
        for ((i + 1)..n) |j| {
            if (s[j] > max_val) {
                max_val = s[j];
                max_idx = j;
            }
        }
        if (max_idx != i) {
            s[max_idx] = s[i];
            s[i] = max_val;

            for (0..m) |r| {
                const tmp = bt[i * m + r];
                bt[i * m + r] = bt[max_idx * m + r];
                bt[max_idx * m + r] = tmp;
            }
            for (0..n) |r| {
                const tmp = vt[i * n + r];
                vt[i * n + r] = vt[max_idx * n + r];
                vt[max_idx * n + r] = tmp;
            }
        }
    }

    var u = try DenseMatrix.init(allocator, m, n);
    errdefer u.deinit();
    var v = try DenseMatrix.init(allocator, n, n);
    errdefer v.deinit();

    // Umbral relativo para decidir si una columna de U es genuina: por debajo de
    // eps·σ_max la dirección es ruido numérico (antes era el absoluto 1e-14, que
    // anulaba columnas legítimas de matrices pequeñas).
    const u_cut = s[0] * 2.220446049250313e-16;
    for (0..n) |k| {
        const sigma = s[k];
        const row = bt[k * m .. k * m + m];
        const inv = if (sigma > u_cut) 1.0 / sigma else 0.0;
        const valid = inv > 0.0 and std.math.isFinite(inv);
        for (0..m) |r| u.data[r * n + k] = if (valid) row[r] * inv else 0.0;
        for (0..n) |r| v.data[r * n + k] = vt[k * n + r];
    }

    return SvdResult{
        .allocator = allocator,
        .m = m,
        .n = n,
        .u = u,
        .s = s,
        .v = v,
    };
}
