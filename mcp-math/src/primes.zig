const std = @import("std");

// =========================================================================
//  OMNI-PRIME SUITE (Portado de Rust a Zig 0.17.0)
//  1. Cantor-Primorial: Criba segmentada paralela Wheel-30 (L1 cache friendly)
//  2. Diophantine Prover: Miller-Rabin determinista (u64) + Pollard's Rho
//     con mapeo a simetria bilateral 6k +/- 1.
// =========================================================================

pub const cantor_primorial = struct {
    const PRIMES_IN_W3 = [_]u64{ 2, 3, 5 };
    const CANTOR_GAPS = [_]u64{ 6, 4, 2, 4, 2, 4, 6, 2 };
    const RESIDUES = [_]u64{ 1, 7, 11, 13, 17, 19, 23, 29 };

    const RESIDUE_TO_BIT = [30]u8{
        255, 0,   255, 255, 255, 255, 255, 1,   255, 255,
        255, 2,   255, 3,   255, 255, 255, 4,   255, 5,
        255, 255, 255, 6,   255, 255, 255, 255, 255, 7,
    };

    const MOD_INVERSE_30 = [30]u8{
        0, 1,  0, 0,  0, 0, 0, 13, 0, 0,
        0, 11, 0, 7,  0, 0, 0, 23, 0, 19,
        0, 0,  0, 17, 0, 0, 0, 0,  0, 29,
    };

    const BLOCK_SIZE_BYTES: usize = 16_384; // L1 Cache Optimizado (16 KB)
    const PARALLEL_THRESHOLD_QS: usize = 4_096;

    fn simpleSieveOddFlat(alloc: std.mem.Allocator, limit: u64) ![]u64 {
        if (limit < 2) return try alloc.alloc(u64, 0);

        const size_bits: usize = @intCast((limit - 1) >> 1);
        const sieve = try alloc.alloc(bool, size_bits + 1);
        defer alloc.free(sieve);
        @memset(sieve, true);

        const sqrt_limit = std.math.sqrt(limit);
        var i: u64 = 3;
        while (i <= sqrt_limit) : (i += 2) {
            const idx: usize = @intCast((i - 1) >> 1);
            if (sieve[idx]) {
                var j: usize = @intCast(((i * i) - 1) >> 1);
                const step: usize = @intCast(i);
                while (j <= size_bits) : (j += step) {
                    sieve[j] = false;
                }
            }
        }

        var primes: std.ArrayList(u64) = .empty;
        errdefer primes.deinit(alloc);
        try primes.append(alloc, 2);

        var v: u64 = 3;
        while (v <= limit) : (v += 2) {
            if (sieve[@intCast((v - 1) >> 1)]) {
                try primes.append(alloc, v);
            }
        }
        return try primes.toOwnedSlice(alloc);
    }

    fn obtenerPrimosBaseUltraEscalable(alloc: std.mem.Allocator, limite: u64) ![]u64 {
        if (limite < 2) return try alloc.alloc(u64, 0);
        if (limite < 10) {
            const small = [_]u64{ 2, 3, 5, 7 };
            var count: usize = 0;
            for (small) |p| {
                if (p <= limite) count += 1;
            }
            const out = try alloc.alloc(u64, count);
            var idx: usize = 0;
            for (small) |p| {
                if (p <= limite) {
                    out[idx] = p;
                    idx += 1;
                }
            }
            return out;
        }

        const raiz_limite = std.math.sqrt(limite);
        const primos_semilla = try simpleSieveOddFlat(alloc, raiz_limite);
        defer alloc.free(primos_semilla);

        var primos_resultado: std.ArrayList(u64) = .empty;
        errdefer primos_resultado.deinit(alloc);
        try primos_resultado.append(alloc, 2);

        const block_size: u64 = 32_768;
        const segment = try alloc.alloc(bool, block_size);
        defer alloc.free(segment);

        var low: u64 = 3;
        while (low <= limite) {
            const high = @min(low + block_size - 1, limite);
            @memset(segment, true);

            for (primos_semilla) |p| {
                if (p == 2) continue;
                const p_squared = p * p;
                if (p_squared > high) break;

                var start = ((low + p - 1) / p) * p;
                if (start < p_squared) start = p_squared;
                if ((start & 1) == 0) start += p;

                var j = start;
                while (j <= high) : (j += 2 * p) {
                    segment[@intCast((j - low) >> 1)] = false;
                }
            }

            var i = low;
            if ((i & 1) == 0) i += 1;
            while (i <= high) : (i += 2) {
                if (segment[@intCast((i - low) >> 1)]) {
                    try primos_resultado.append(alloc, i);
                }
            }
            low += block_size;
        }

        return try primos_resultado.toOwnedSlice(alloc);
    }

    fn sieveCantorSegment(
        start_q: usize,
        end_q: usize,
        base_primes: []const u64,
        n_target: u64,
        block: []u8,
    ) u64 {
        const block_len = end_q - start_q;
        if (start_q == 0) {
            block[0] &= ~@as(u8, 1); // 1 no es primo
        }

        const val_end: u64 = @as(u64, end_q) * 30;
        const val_start: u64 = @as(u64, start_q) * 30;

        for (base_primes) |p| {
            if (p <= 5) continue;
            const p_squared = p * p;
            if (p_squared >= val_end) break;

            const min_val = @max(p_squared, val_start);
            var start_mult = ((min_val + p - 1) / p) * p;

            while (RESIDUE_TO_BIT[@intCast(start_mult % 30)] == 255) {
                start_mult += p;
            }

            const p_mod: usize = @intCast(p % 30);
            const inv_p: u64 = MOD_INVERSE_30[p_mod];
            const r_start: usize = @intCast(((start_mult % 30) * inv_p) % 30);
            const r_idx: usize = RESIDUE_TO_BIT[r_start];

            var q: usize = @intCast(start_mult / 30);

            var q_step: [8]usize = undefined;
            var bit_pos: [8]u8 = undefined;
            var curr_r_idx = r_idx;

            for (0..8) |i| {
                const r_val = RESIDUES[curr_r_idx];
                const val_mod: usize = @intCast((p * r_val) % 30);
                bit_pos[i] = RESIDUE_TO_BIT[val_mod];

                const gap = CANTOR_GAPS[curr_r_idx];
                const step = p * gap;
                q_step[i] = @intCast((val_mod + step) / 30);

                curr_r_idx = (curr_r_idx + 1) & 7;
            }

            var r_loop_idx: usize = 0;
            while (q < end_q) {
                const bit_to_clear: u3 = @intCast(bit_pos[r_loop_idx]);
                block[q - start_q] &= ~(@as(u8, 1) << bit_to_clear);

                q += q_step[r_loop_idx];
                r_loop_idx = (r_loop_idx + 1) & 7;
            }
        }

        const q_limit: usize = @intCast(n_target / 30);
        if (q_limit >= start_q and q_limit < end_q) {
            const r_limit = n_target % 30;
            var mask: u8 = 0;
            for (0..8) |i| {
                if (RESIDUES[i] <= r_limit) {
                    mask |= @as(u8, 1) << @intCast(i);
                }
            }
            const last_idx = q_limit - start_q;
            block[last_idx] &= mask;
            if (last_idx + 1 < block_len) {
                @memset(block[last_idx + 1 .. block_len], 0);
            }
        }

        var count: u64 = 0;
        for (block[0..block_len]) |byte| {
            count += @popCount(byte);
        }
        return count;
    }

    fn workerRange(
        start_q: usize,
        end_q: usize,
        base_primes: []const u64,
        n_target: u64,
        out_count: *u64,
    ) void {
        var thread_buffer: [BLOCK_SIZE_BYTES]u8 = undefined;
        var local_count: u64 = 0;
        var b_start = start_q;

        while (b_start < end_q) {
            const b_end = @min(end_q, b_start + BLOCK_SIZE_BYTES);
            const current_len = b_end - b_start;
            @memset(thread_buffer[0..current_len], 0xFF);
            local_count += sieveCantorSegment(
                b_start,
                b_end,
                base_primes,
                n_target,
                thread_buffer[0..current_len],
            );
            b_start = b_end;
        }
        out_count.* = local_count;
    }

    /// Cuenta la cantidad de primos pi(n_target) en [1, n_target].
    pub fn countPrimes(alloc: std.mem.Allocator, n_target: u64) !u64 {
        if (n_target < 2) return 0;
        if (n_target < 7) {
            var c: u64 = 0;
            for (PRIMES_IN_W3) |p| {
                if (p <= n_target) c += 1;
            }
            return c;
        }

        const sqrt_n = std.math.sqrt(n_target);
        const base_primes = try obtenerPrimosBaseUltraEscalable(alloc, sqrt_n);
        defer alloc.free(base_primes);

        const limit_q: usize = @intCast(n_target / 30);
        const total_qs = limit_q + 1;

        if (total_qs <= PARALLEL_THRESHOLD_QS) {
            var count: u64 = 0;
            workerRange(0, total_qs, base_primes, n_target, &count);
            return 3 + count;
        }

        const cpu_count = std.Thread.getCpuCount() catch 4;
        const num_threads: usize = @min(@max(cpu_count, 1), 64);
        const chunk_size = (total_qs + num_threads - 1) / num_threads;

        const handles = try alloc.alloc(?std.Thread, num_threads);
        defer alloc.free(handles);
        @memset(handles, null);

        const counts = try alloc.alloc(u64, num_threads);
        defer alloc.free(counts);
        @memset(counts, 0);

        var spawned: usize = 0;
        for (0..num_threads) |i| {
            const start_q = i * chunk_size;
            if (start_q >= total_qs) break;
            const end_q = @min(total_qs, start_q + chunk_size);
            handles[i] = std.Thread.spawn(.{}, workerRange, .{
                start_q,
                end_q,
                base_primes,
                n_target,
                &counts[i],
            }) catch null;
            if (handles[i] == null) {
                // Fallback sincrono si no se puede crear el hilo
                workerRange(start_q, end_q, base_primes, n_target, &counts[i]);
            }
            spawned += 1;
        }

        for (handles[0..spawned]) |h_opt| {
            if (h_opt) |h| h.join();
        }

        var total_primes: u64 = 3; // Virtuales: 2, 3, 5
        for (counts[0..spawned]) |c| {
            total_primes += c;
        }
        return total_primes;
    }
};

pub const diophantine_prover = struct {
    pub const ProofResult = struct {
        is_prime: bool,
        divisor: u64,
        formula_buf: [96]u8 = undefined,
        formula_len: usize = 0,

        pub fn formula(self: *const ProofResult) []const u8 {
            return self.formula_buf[0..self.formula_len];
        }

        fn setFormula(self: *ProofResult, comptime fmt: []const u8, args: anytype) void {
            const s = std.fmt.bufPrint(&self.formula_buf, fmt, args) catch self.formula_buf[0..0];
            self.formula_len = s.len;
        }
    };

    inline fn mulMod(a: u64, b: u64, m: u64) u64 {
        return @intCast((@as(u128, a) * @as(u128, b)) % @as(u128, m));
    }

    inline fn powMod(base_in: u64, exp_in: u64, m: u64) u64 {
        var res: u64 = 1;
        var base = base_in % m;
        var exp = exp_in;
        while (exp > 0) {
            if ((exp & 1) == 1) res = mulMod(res, base, m);
            base = mulMod(base, base, m);
            exp >>= 1;
        }
        return res;
    }

    /// Test de Primalidad Determinista de Miller-Rabin para todo el rango u64 (7 bases de Jaeschke).
    pub fn millerRabin(n: u64) bool {
        if (n < 2) return false;
        if (n == 2 or n == 3) return true;
        if ((n & 1) == 0) return false;

        var d = n - 1;
        var s: u6 = 0;
        while ((d & 1) == 0) {
            d >>= 1;
            s += 1;
        }

        const bases = [_]u64{ 2, 325, 9375, 28178, 450775, 9780504, 1795265022 };
        for (bases) |a| {
            const temp_a = a % n;
            if (temp_a == 0) continue;

            var x = powMod(temp_a, d, n);
            if (x == 1 or x == n - 1) continue;

            var composite = true;
            var r: u6 = 0;
            while (r < s - 1) : (r += 1) {
                x = mulMod(x, x, n);
                if (x == n - 1) {
                    composite = false;
                    break;
                }
            }
            if (composite) return false;
        }
        return true;
    }

    inline fn gcd(a_in: u64, b_in: u64) u64 {
        var a = a_in;
        var b = b_in;
        while (b != 0) {
            const t = b;
            b = a % b;
            a = t;
        }
        return a;
    }

    inline fn rhoStep(val: u64, c_val: u64, mod_val: u64) u64 {
        return (mulMod(val, val, mod_val) + c_val) % mod_val;
    }

    /// Algoritmo Rho de Pollard para factorizacion rapida en O(N^0.25).
    pub fn pollardRho(n: u64) u64 {
        if (n <= 1) return n;
        if ((n & 1) == 0) return 2;
        if (n % 3 == 0) return 3;
        if (millerRabin(n)) return n;

        var x: u64 = 2;
        var y: u64 = 2;
        var d: u64 = 1;
        var c: u64 = 1;

        while (d == 1) {
            x = rhoStep(x, c, n);
            y = rhoStep(rhoStep(y, c, n), c, n);
            const diff = if (x > y) x - y else y - x;
            d = gcd(diff, n);
            if (d == n) {
                x = 2;
                y = 2;
                c += 1;
                d = 1;
            }
        }
        return d;
    }

    /// Comprueba primalidad de forma determinista y sin asignaciones en heap.
    pub fn provePrimality(num: u64) ProofResult {
        var res = ProofResult{ .is_prime = false, .divisor = 1 };

        if (num < 5) {
            if (num == 2 or num == 3) {
                res.is_prime = true;
                res.divisor = num;
                res.setFormula("Excepcion base (Primo elemental)", .{});
                return res;
            }
            res.divisor = num;
            res.setFormula("Compuesto elemental", .{});
            return res;
        }

        if ((num & 1) == 0) {
            res.divisor = 2;
            res.setFormula("Multiplo de 2", .{});
            return res;
        }
        if (num % 3 == 0) {
            res.divisor = 3;
            res.setFormula("Multiplo de 3", .{});
            return res;
        }

        const is_left = (num % 6) == 5;
        const is_right = (num % 6) == 1;
        if (!is_left and !is_right) {
            res.setFormula("No cumple con simetria estructural 6k +/- 1", .{});
            return res;
        }

        if (millerRabin(num)) {
            res.is_prime = true;
            res.divisor = 1;
            if (is_left) {
                res.setFormula("Insoluble: k != 6ab + a - b para todo {{a, b}}", .{});
            } else {
                res.setFormula("Insoluble: k != 6ab +/- (a + b) para todo {{a, b}}", .{});
            }
            return res;
        }

        const divisor_found = pollardRho(num);
        const cofactor = num / divisor_found;
        res.divisor = divisor_found;

        if (is_left) {
            const d_l = if ((divisor_found + 1) % 6 == 0) divisor_found else cofactor;
            const c_r = if ((divisor_found + 1) % 6 == 0) cofactor else divisor_found;
            const a = (d_l + 1) / 6;
            const b = (c_r - 1) / 6;
            res.setFormula("6k - 1 = L_{d} * R_{d}", .{ a, b });
        } else {
            if ((divisor_found + 1) % 6 == 0) {
                const a = (divisor_found + 1) / 6;
                const b = (cofactor + 1) / 6;
                res.setFormula("6k + 1 = L_{d} * L_{d}", .{ a, b });
            } else {
                const a = (divisor_found - 1) / 6;
                const b = (cofactor - 1) / 6;
                res.setFormula("6k + 1 = R_{d} * R_{d}", .{ a, b });
            }
        }
        return res;
    }

    /// Devuelve el menor primo >= n, o null si supera el mayor primo de 64 bits (2^64 - 59).
    pub fn nextPrime(n: u64) ?u64 {
        const MAX_U64_PRIME: u64 = 18_446_744_073_709_551_557;
        if (n > MAX_U64_PRIME) return null;
        if (n <= 2) return 2;
        if (n <= 3) return 3;
        if (n <= 5) return 5;

        var cand = if ((n & 1) == 0) n + 1 else n;
        while (true) {
            if (cand % 3 != 0 and millerRabin(cand)) return cand;
            if (cand >= MAX_U64_PRIME) return null;
            cand += 2;
        }
    }

    fn factorRec(n: u64, out_buf: *[64]u64, count: *usize) void {
        if (n <= 1 or count.* >= 64) return;
        if (millerRabin(n)) {
            out_buf[count.*] = n;
            count.* += 1;
            return;
        }
        const d = pollardRho(n);
        factorRec(d, out_buf, count);
        factorRec(n / d, out_buf, count);
    }

    /// Factoriza completamente `n` en factores primos ordenados (sin asignaciones en heap).
    pub fn factorize(n_in: u64, out_buf: *[64]u64) []const u64 {
        var n = n_in;
        var count: usize = 0;
        if (n <= 1) return out_buf[0..0];

        inline for (.{ 2, 3, 5 }) |p| {
            while (n % p == 0) {
                out_buf[count] = p;
                count += 1;
                n /= p;
            }
        }
        if (n > 1) {
            factorRec(n, out_buf, &count);
        }
        std.mem.sort(u64, out_buf[0..count], {}, std.sort.asc(u64));
        return out_buf[0..count];
    }
};

test "cantor_primorial countPrimes known values" {
    const alloc = std.testing.allocator;
    try std.testing.expectEqual(@as(u64, 0), try cantor_primorial.countPrimes(alloc, 0));
    try std.testing.expectEqual(@as(u64, 0), try cantor_primorial.countPrimes(alloc, 1));
    try std.testing.expectEqual(@as(u64, 1), try cantor_primorial.countPrimes(alloc, 2));
    try std.testing.expectEqual(@as(u64, 3), try cantor_primorial.countPrimes(alloc, 6));
    try std.testing.expectEqual(@as(u64, 4), try cantor_primorial.countPrimes(alloc, 10));
    try std.testing.expectEqual(@as(u64, 25), try cantor_primorial.countPrimes(alloc, 100));
    try std.testing.expectEqual(@as(u64, 168), try cantor_primorial.countPrimes(alloc, 1_000));
    try std.testing.expectEqual(@as(u64, 9_592), try cantor_primorial.countPrimes(alloc, 100_000));
    try std.testing.expectEqual(@as(u64, 78_498), try cantor_primorial.countPrimes(alloc, 1_000_000));
}

test "diophantine_prover millerRabin and provePrimality" {
    try std.testing.expect(!diophantine_prover.millerRabin(0));
    try std.testing.expect(!diophantine_prover.millerRabin(1));
    try std.testing.expect(diophantine_prover.millerRabin(2));
    try std.testing.expect(diophantine_prover.millerRabin(3));
    try std.testing.expect(!diophantine_prover.millerRabin(4));

    // Numeros de Carmichael (falsos primos de Fermat) deben ser rechazados
    try std.testing.expect(!diophantine_prover.millerRabin(561));
    try std.testing.expect(!diophantine_prover.millerRabin(1105));
    try std.testing.expect(!diophantine_prover.millerRabin(1729));

    // Primos astronomicos de omniprime_suite_v2_mr.rs
    const p1 = diophantine_prover.provePrimality(999_999_999_999_999_989);
    try std.testing.expect(p1.is_prime);
    try std.testing.expectEqualStrings("Insoluble: k != 6ab + a - b para todo {a, b}", p1.formula());

    const m61 = diophantine_prover.provePrimality(2_305_843_009_213_693_951);
    try std.testing.expect(m61.is_prime);
    try std.testing.expectEqualStrings("Insoluble: k != 6ab +/- (a + b) para todo {a, b}", m61.formula());

    // Compuesto gigante de omniprime_suite_v2_mr.rs
    const c1 = diophantine_prover.provePrimality(999_999_999_999_999_997);
    try std.testing.expect(!c1.is_prime);
    try std.testing.expect(c1.divisor > 1);
    try std.testing.expectEqual(@as(u64, 0), 999_999_999_999_999_997 % c1.divisor);

    // Limite superior u64 sin desbordamiento (2^64 - 1 = 3 * 5 * 17 * 257 * 641 * 65537 * 6700417)
    const u64_max = diophantine_prover.provePrimality(std.math.maxInt(u64));
    try std.testing.expect(!u64_max.is_prime);
    try std.testing.expectEqual(@as(u64, 3), u64_max.divisor);
}

test "diophantine_prover nextPrime and factorize" {
    try std.testing.expectEqual(@as(?u64, 2), diophantine_prover.nextPrime(0));
    try std.testing.expectEqual(@as(?u64, 2), diophantine_prover.nextPrime(2));
    try std.testing.expectEqual(@as(?u64, 11), diophantine_prover.nextPrime(8));
    try std.testing.expectEqual(@as(?u64, 18_446_744_073_709_551_557), diophantine_prover.nextPrime(18_446_744_073_709_551_550));
    try std.testing.expectEqual(@as(?u64, null), diophantine_prover.nextPrime(18_446_744_073_709_551_558));

    var buf: [64]u64 = undefined;
    const f1 = diophantine_prover.factorize(360, &buf);
    try std.testing.expectEqualSlices(u64, &[_]u64{ 2, 2, 2, 3, 3, 5 }, f1);

    const f2 = diophantine_prover.factorize(std.math.maxInt(u64), &buf);
    try std.testing.expectEqualSlices(u64, &[_]u64{ 3, 5, 17, 257, 641, 65537, 6700417 }, f2);
}
