const std = @import("std");
const field = @import("../field/root.zig");
const scalar = @import("../scalar/root.zig");
const point = @import("../point/root.zig");
const generator = @import("../generator/root.zig");
const config = @import("config.zig");

const BigInt256 = field.BigInt256;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;
const KangarooConfig = config.KangarooConfig;
const OptimalParams = config.OptimalParams;
const DivResult = config.DivResult;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/kangaroo/utils.zig — Kangaroo Helper Utilities
/// ═══════════════════════════════════════════════════════════════════════════
/// Genera los tamaños de salto para la tabla de saltos
/// Usa una distribución que favorece saltos más pequeños para mejor cobertura
pub fn generateJumpSizes(avg_jump: BigInt256, table_size: u32) []BigInt256 {
    var allocator = std.heap.page_allocator;
    var jumps = allocator.alloc(BigInt256, table_size) catch unreachable;

    for (0..table_size) |i| {
        const mod = i % 4;
        const i_big = BigInt256.fromU64(i + 1);

        jumps[i] = switch (mod) {
            0 => avg_jump.shiftRight1().shiftRight1().add(i_big).result,
            1 => avg_jump.shiftRight1().add(i_big).result,
            2 => avg_jump.add(i_big).result,
            3 => blk: {
                var doubled = avg_jump;
                var carry: u64 = 0;
                for (0..4) |k| {
                    const next_carry = doubled.limbs[k] >> 63;
                    doubled.limbs[k] = (doubled.limbs[k] << 1) | carry;
                    carry = next_carry;
                }
                break :blk doubled.add(i_big).result;
            },
            else => unreachable,
        };
    }

    return jumps;
}

/// Genera la máscara para puntos distinguidos
/// Un punto es distinguido si sus N bits menos significativos son 0
pub fn generateDistinguishedMask(bits: u32) BigInt256 {
    if (bits == 0) return BigInt256.zero;
    if (bits >= 256) {
        return BigInt256{ .limbs = .{ 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF } };
    }

    var mask = BigInt256.zero;
    const full_limbs = bits / 64;
    const remaining_bits = bits % 64;

    // Llenar limbs completos con 1s
    for (0..full_limbs) |i| {
        mask.limbs[i] = 0xFFFFFFFFFFFFFFFF;
    }

    // Llenar el último limb parcial
    if (remaining_bits > 0 and full_limbs < 4) {
        mask.limbs[full_limbs] = (@as(u64, 1) << @intCast(remaining_bits)) - 1;
    }

    return mask;
}

/// Verifica si un punto es distinguido según la máscara
pub fn isDistinguished(x: BigInt256, mask: BigInt256) bool {
    return (x.limbs[0] & mask.limbs[0]) == 0 and
        (x.limbs[1] & mask.limbs[1]) == 0 and
        (x.limbs[2] & mask.limbs[2]) == 0 and
        (x.limbs[3] & mask.limbs[3]) == 0;
}

/// Genera índices iniciales para walkers distribuidos uniformemente
pub fn generateWalkerOffsets(range_size: BigInt256, num_walkers: u32, worker_id: u32, total_workers: u32) []BigInt256 {
    var allocator = std.heap.page_allocator;
    var offsets = allocator.alloc(BigInt256, num_walkers) catch unreachable;

    // Dividir el rango entre todos los workers
    const range_per_worker = div(range_size, BigInt256.fromU64(total_workers)).quotient;
    const worker_start = div(range_per_worker, BigInt256.fromU64(worker_id)).quotient;

    // Dividir el rango del worker entre todos los walkers
    const range_per_walker = div(range_per_worker, BigInt256.fromU64(num_walkers)).quotient;

    for (0..num_walkers) |i| {
        const walker_offset = div(range_per_walker, BigInt256.fromU64(i)).quotient;
        offsets[i] = worker_start.add(walker_offset).result;
    }

    return offsets;
}

/// Calcula el índice de salto basado en la coordenada X del punto
pub fn getJumpIndex(x: BigInt256, table_size: u32) u32 {
    const mask: u32 = table_size - 1;
    return @intCast(x.limbs[0] & mask);
}

/// Verifica si la solución encontrada es correcta
pub fn verifySolution(private_key: BigInt256, target_point: Point) bool {
    const key_scalar = bigIntToScalar(private_key);
    const computed_point = generator.mulG(key_scalar);
    const computed_aff = computed_point.toAffine();
    const target_aff = target_point.toAffine();

    return computed_aff.x.isEqual(target_aff.x) and computed_aff.y.isEqual(target_aff.y);
}

/// Calcula estadísticas de rendimiento
pub const PerformanceStats = struct {
    iterations_per_second: u64,
    distinguished_points_per_second: f64,
    average_iterations_per_dp: f64,

    pub fn calculate(total_iterations: u64, total_dp: u32, elapsed_seconds: f64) PerformanceStats {
        const ips = if (elapsed_seconds > 0) @as(u64, @intFromFloat(@as(f64, @floatFromInt(total_iterations)) / elapsed_seconds)) else 0;
        const dp_per_sec = if (elapsed_seconds > 0) @as(f64, @floatFromInt(total_dp)) / elapsed_seconds else 0.0;
        const avg_iter = if (total_dp > 0) @as(f64, @floatFromInt(total_iterations)) / @as(f64, @floatFromInt(total_dp)) else 0.0;

        return .{
            .iterations_per_second = ips,
            .distinguished_points_per_second = dp_per_sec,
            .average_iterations_per_dp = avg_iter,
        };
    }
};

/// Contexto para hash map de puntos distinguidos
pub const BigIntContext = struct {
    pub fn hash(self: @This(), k: BigInt256) u64 {
        _ = self;
        return k.limbs[0] ^ k.limbs[1] ^ k.limbs[2] ^ k.limbs[3];
    }

    pub fn eql(self: @This(), a: BigInt256, b: BigInt256) bool {
        _ = self;
        return a.limbs[0] == b.limbs[0] and
            a.limbs[1] == b.limbs[1] and
            a.limbs[2] == b.limbs[2] and
            a.limbs[3] == b.limbs[3];
    }
};

/// Calcula el número esperado de iteraciones basado en el tamaño del rango
pub fn estimateIterations(range_size: BigInt256) u64 {
    const sqrt = config.bigIntSqrt(range_size);

    // Estimación conservadora: 2 * sqrt(range_size) iteraciones
    var result = sqrt;
    var carry: u64 = 0;
    for (0..4) |k| {
        const next_carry = result.limbs[k] >> 63;
        result.limbs[k] = (result.limbs[k] << 1) | carry;
        carry = next_carry;
    }

    // Convertir a u64 (asumiendo que cabe)
    if (result.limbs[1] != 0 or result.limbs[2] != 0 or result.limbs[3] != 0) {
        return 1_000_000_000; // Cap en 1B si es muy grande
    }

    return result.limbs[0];
}

/// Genera un punto inicial para un walker tame
pub fn generateTameStartPoint(distance: BigInt256) Point {
    const dist_scalar = bigIntToScalar(distance);
    return generator.mulG(dist_scalar);
}

/// Genera un punto inicial para un walker wild
pub fn generateWildStartPoint(target: Point, jump_x: BigInt256, jump_y: BigInt256) Point {
    return target.addMixed(jump_x, jump_y);
}

/// Convierte BigInt256 a Scalar256 (re-export desde config)
pub fn bigIntToScalar(b: BigInt256) Scalar256 {
    return config.bigIntToScalar(b);
}

/// Convierte Scalar256 a BigInt256 (re-export desde config)
pub fn scalarToBigInt(s: Scalar256) BigInt256 {
    return config.scalarToBigInt(s);
}

/// Re-export desde config para conveniencia
pub const div = config.div;
pub const bigIntSqrt = config.bigIntSqrt;
pub const calculateOptimalParams = config.calculateOptimalParams;
