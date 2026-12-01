const std = @import("std");
const field = @import("../field/root.zig");
const point = @import("../point/root.zig");

const BigInt256 = field.BigInt256;
const Point = point.Point;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/kangaroo/config.zig — Kangaroo Types & Configuration
/// ═══════════════════════════════════════════════════════════════════════════
/// Tipo de kangaroo (tame o wild)
pub const KangarooType = enum(u8) {
    Tame = 0,
    Wild = 1,

    pub fn toString(self: KangarooType) []const u8 {
        return switch (self) {
            .Tame => "tame",
            .Wild => "wild",
        };
    }
};

/// Punto distinguido encontrado durante la búsqueda
pub const DistinguishedPoint = struct {
    x: BigInt256,
    d: BigInt256,
    t: KangarooType,
};

/// Configuración completa para Pollard's Kangaroo
pub const KangarooConfig = struct {
    /// Rango mínimo de búsqueda (inclusive)
    range_min: BigInt256,

    /// Rango máximo de búsqueda (inclusive)
    range_max: BigInt256,

    /// Punto objetivo cuya clave privada buscamos
    target_point: Point,

    /// Número de threads (0 = auto-detectar CPU cores)
    num_threads: u32 = 0,

    /// Bits distinguidos (0 = calcular automáticamente)
    distinguished_bits: u32 = 0,

    /// Tamaño de la tabla de saltos (0 = calcular automáticamente)
    jump_table_size: u32 = 0,

    /// Máximo de iteraciones (0 = ilimitado hasta encontrar solución)
    max_iterations: u64 = 0,

    /// Seed manual en base 10 para modo determinístico
    manual_seed: ?[]const u8 = null,

    /// Seed manual en hexadecimal para modo determinístico
    manual_seed_hex: ?[]const u8 = null,

    /// Intervalo de reporte de progreso (iteraciones entre reportes)
    progress_interval: u64 = 1_000_000,

    /// Callback opcional para reportar progreso
    on_progress: ?*const fn (u64, u32) void = null,

    /// Callback opcional cuando se encuentra la solución
    on_solution: ?*const fn (*const KangarooResult) void = null,

    /// Retorna true si se proporcionó un seed manual
    pub fn hasManualSeed(self: *const KangarooConfig) bool {
        if (self.manual_seed) |s| if (s.len > 0) return true;
        if (self.manual_seed_hex) |s| if (s.len > 0) return true;
        return false;
    }

    /// Calcula el tamaño del rango
    pub fn getRangeSize(self: *const KangarooConfig) BigInt256 {
        return self.range_max.sub(self.range_min).result;
    }

    /// Retorna el número efectivo de threads
    pub fn getEffectiveThreads(self: *const KangarooConfig) u32 {
        if (self.num_threads == 0) {
            const cpus = std.Thread.getCpuCount() catch 4;
            return @intCast(@max(1, cpus));
        }
        return self.num_threads;
    }
};

/// Resultado de la búsqueda Kangaroo
pub const KangarooResult = struct {
    /// Clave privada encontrada
    private_key: BigInt256,

    /// Número total de iteraciones realizadas
    iterations: u64,

    /// Tiempo transcurrido en segundos
    elapsed_seconds: f64,

    /// Número de puntos distinguidos encontrados
    distinguished_points: u32,

    /// Retorna la clave privada como array de 32 bytes big-endian
    pub fn toBytes(self: *const KangarooResult, out: *[32]u8) void {
        self.private_key.toBytes(out);
    }

    /// Retorna la clave privada en formato hexadecimal
    pub fn toHex(self: *const KangarooResult) [64]u8 {
        var bytes: [32]u8 = undefined;
        self.toBytes(&bytes);
        return std.fmt.bytesToHex(bytes, .lower);
    }

    /// Retorna la velocidad promedio en iteraciones por segundo
    pub fn getSpeed(self: *const KangarooResult) u64 {
        if (self.elapsed_seconds < 0.001) return 0;
        return @intFromFloat(@as(f64, @floatFromInt(self.iterations)) / self.elapsed_seconds);
    }
};

/// Error de validación de configuración
pub const ConfigError = error{
    InvalidRange,
    RangeTooSmall,
    InvalidTargetPoint,
    InvalidThreads,
    InvalidDistinguishedBits,
    InvalidJumpTableSize,
};

/// Valida que la configuración sea correcta
pub fn validateConfig(config: *const KangarooConfig) ConfigError!void {
    // Validar rango
    if (config.range_min.isGreaterOrEqual(config.range_max)) {
        return error.InvalidRange;
    }

    // Validar que el rango no sea demasiado pequeño
    const range_size = config.getRangeSize();
    if (range_size.isLessThan(BigInt256.fromU64(10))) {
        return error.RangeTooSmall;
    }

    // Validar que el punto objetivo no sea infinito
    if (config.target_point.isInfinity()) {
        return error.InvalidTargetPoint;
    }

    // Validar número de threads
    if (config.num_threads > 256) {
        return error.InvalidThreads;
    }

    // Validar distinguished bits si se especificó
    if (config.distinguished_bits > 0 and config.distinguished_bits > 32) {
        return error.InvalidDistinguishedBits;
    }

    // Validar jump table size si se especificó
    if (config.jump_table_size > 0) {
        if (config.jump_table_size < 8 or config.jump_table_size > 1024) {
            return error.InvalidJumpTableSize;
        }
    }
}

/// Parámetros óptimos calculados automáticamente
pub const OptimalParams = struct {
    distinguished_bits: u32,
    jump_table_size: u32,
    max_iterations: u64,
    avg_jump_distance: BigInt256,
};

/// Calcula parámetros óptimos basados en el tamaño del rango
pub fn calculateOptimalParams(range_size: BigInt256, num_threads: u32) OptimalParams {
    // Calcular raíz cuadrada del rango
    const sqrt_range = bigIntSqrt(range_size);

    // Calcular bits del rango
    var bits: u32 = 0;
    var temp = sqrt_range;
    while (!temp.isZero()) {
        temp = temp.shiftRight1();
        bits += 1;
    }

    // Bits distinguidos: aproximadamente la mitad de los bits del sqrt(range)
    // Ajustado por número de threads (más threads = más DP esperados)
    const thread_factor = std.math.log2(num_threads);
    const dp_bits: u32 = if (bits > 4) @max(2, (bits / 2) - 1 + thread_factor) else 2;

    // Tamaño de tabla de saltos: 32 es un buen balance entre memoria y velocidad
    const jump_size: u32 = 32;

    // Máximo de iteraciones: basado en el tamaño del rango
    const max_iter: u64 = if (bits > 30) 1_000_000_000 else @as(u64, 1) << @as(u6, @intCast(@min(63, bits + 5)));

    // Distancia promedio de salto: sqrt(range) / 2
    var avg_jump = sqrt_range.shiftRight1();
    if (avg_jump.isZero()) avg_jump = BigInt256.one;

    return .{
        .distinguished_bits = dp_bits,
        .jump_table_size = jump_size,
        .max_iterations = max_iter,
        .avg_jump_distance = avg_jump,
    };
}

/// Integer square root for 256-bit BigInt (Binary search method)
pub fn bigIntSqrt(val: BigInt256) BigInt256 {
    if (val.isZero()) return BigInt256.zero;
    if (val.isOne()) return BigInt256.one;

    // Búsqueda binaria: sqrt(val) está en [1, val]
    var low = BigInt256.one;
    var high = val;
    var result = BigInt256.zero;

    while (low.isLessThan(high) or low.isEqual(high)) {
        const mid = low.add(high).result.shiftRight1();
        const mid_squared = mid.mul(mid);

        // Para enteros, NO usar reduce (que es para campo finito)
        // Comparar directamente: si high part es cero y low <= val
        const mid_sq_val = mid_squared.low;

        // Verificar si mid² == val (sin overflow)
        if (mid_squared.high.isZero() and mid_sq_val.isEqual(val)) {
            return mid;
        }
        // Verificar si mid² < val (sin overflow)
        else if (mid_squared.high.isZero() and mid_sq_val.isLessThan(val)) {
            result = mid;
            if (mid.isEqual(high)) break;
            low = mid.add(BigInt256.one).result;
        }
        // mid² > val o hay overflow
        else {
            if (mid.isEqual(low)) break;
            high = mid.sub(BigInt256.one).result;
        }
    }

    return result;
}

/// Resultado de división
pub const DivResult = struct {
    quotient: BigInt256,
    remainder: BigInt256,
};

/// División de BigInt256 (256-bit unsigned division)
pub fn div(numerator: BigInt256, denominator: BigInt256) DivResult {
    if (denominator.isZero()) {
        @panic("Division by zero in Kangaroo utils");
    }

    if (numerator.isLessThan(denominator)) {
        return .{ .quotient = BigInt256.zero, .remainder = numerator };
    }

    var q = BigInt256.zero;
    var r = BigInt256.zero;

    var i: usize = 256;
    while (i > 0) {
        i -= 1;
        r = r.shiftLeft(1);

        const limb_idx = i / 64;
        const bit_pos = @as(u6, @intCast(i % 64));
        const bit = (numerator.limbs[limb_idx] >> bit_pos) & 1;
        r.limbs[0] |= bit;

        if (!r.isLessThan(denominator)) {
            const sub_res = r.sub(denominator);
            r = sub_res.result;

            const q_limb_idx = i / 64;
            const q_bit_pos = @as(u6, @intCast(i % 64));
            q.limbs[q_limb_idx] |= (@as(u64, 1) << q_bit_pos);
        }
    }

    return .{ .quotient = q, .remainder = r };
}

/// Convierte BigInt256 a Scalar256 (asumiendo mismo layout de limbs)
pub fn bigIntToScalar(b: BigInt256) @import("../scalar/root.zig").Scalar256 {
    const Scalar256 = @import("../scalar/root.zig").Scalar256;
    return Scalar256{ .limbs = b.limbs };
}

/// Convierte Scalar256 a BigInt256 (asumiendo mismo layout de limbs)
pub fn scalarToBigInt(s: @import("../scalar/root.zig").Scalar256) BigInt256 {
    return BigInt256{ .limbs = s.limbs };
}
