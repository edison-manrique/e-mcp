const std = @import("std");
const field = @import("../field/root.zig");
const scalar = @import("../scalar/root.zig");
const point = @import("../point/root.zig");
const generator = @import("../generator/root.zig");
const rng_module = @import("../rng/chacha20.zig");
const rng_entropy = @import("../rng/entropy.zig");
const utils = @import("utils.zig");
const config = @import("config.zig");

const BigInt256 = field.BigInt256;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;
const AffinePoint = point.AffinePoint;
const ChaCha20Rng = rng_module.ChaCha20Rng;
const RngConfig = rng_module.RngConfig;

const parseDecimalToBytes = rng_module.parseDecimalToBytes;
const parseHexToBytes = rng_module.parseHexToBytes;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/kangaroo/jump_table.zig — Precomputed Jump Table
/// ═══════════════════════════════════════════════════════════════════════════
/// Un salto individual en la tabla
pub const Jump = struct {
    /// Coordenada X afín del punto de salto
    x: BigInt256,
    /// Coordenada Y afín del punto de salto
    y: BigInt256,
    /// Distancia escalar del salto
    d: BigInt256,
};

/// Tabla de saltos precomputada para el algoritmo Kangaroo.
/// Almacena puntos afines (para addMixed rápido) y sus distancias.
/// Generación determinística usando ChaCha20Rng con seed opcional.
pub const JumpTable = struct {
    allocator: std.mem.Allocator,

    /// Puntos de salto en coordenadas afines (para addMixed)
    points: []AffinePoint,

    /// Distancias escalares de cada salto
    distances: []BigInt256,

    /// Tamaño de la tabla (potencia de 2 para masking rápido)
    size: u32,

    /// Distancia promedio de salto
    avg_jump: BigInt256,

    /// Inicializa y precomputa la tabla de saltos.
    /// Usa RNG determinístico si se proporciona seed.
    pub fn init(
        allocator: std.mem.Allocator,
        avg_jump: BigInt256,
        table_size: u32,
        manual_seed: ?[]const u8,
        manual_seed_hex: ?[]const u8,
    ) !JumpTable {
        const size = nextPowerOfTwo(table_size);

        // ═══ Seed ACOTADO: varía los saltos SIN romper su magnitud ═══
        // Los saltos deben quedar ~[avg_jump, 1.5*avg_jump], no en 256 bits.
        var seed_offset = BigInt256.zero;
        if (manual_seed) |s| {
            if (s.len > 0) {
                // Texto libre → SHA-256 con dominio (cualquier semilla sirve).
                var b: [32]u8 = undefined;
                rng_entropy.semillaDeTexto(s, &b);
                const full = BigInt256.fromBytes(&b);
                // acotar: (seed mod avg_jump) / 2  →  offset en [0, avg_jump/2]
                seed_offset = config.div(full, avg_jump).remainder.shiftRight1();
            }
        }
        if (manual_seed_hex) |s| {
            if (s.len > 0) {
                var b: [32]u8 = undefined;
                parseHexToBytes(s, &b) catch @memset(&b, 0);
                const full = BigInt256.fromBytes(&b);
                seed_offset = config.div(full, avg_jump).remainder.shiftRight1();
            }
        }

        // Ahora effective_avg queda en [avg_jump, 1.5*avg_jump] → correcto
        const effective_avg = avg_jump.add(seed_offset).result;

        var jump_sizes = try allocator.alloc(BigInt256, size);
        defer allocator.free(jump_sizes);

        for (0..size) |i| {
            const mod = i % 4;
            const i_big = BigInt256.fromU64(i + 1);
            jump_sizes[i] = switch (mod) {
                0 => effective_avg.shiftRight1().shiftRight1().add(i_big).result,
                1 => effective_avg.shiftRight1().add(i_big).result,
                2 => effective_avg.add(i_big).result,
                3 => blk: {
                    var doubled = effective_avg;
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

        // ... resto de la función (precomputación de puntos) igual que antes
        var points = try allocator.alloc(AffinePoint, size);
        var distances = try allocator.alloc(BigInt256, size);

        for (0..size) |i| {
            const jump_scalar = config.bigIntToScalar(jump_sizes[i]);
            const p = generator.mulG(jump_scalar);
            const aff = p.toAffine();
            points[i] = aff;
            distances[i] = jump_sizes[i];
        }

        return JumpTable{
            .allocator = allocator,
            .points = points,
            .distances = distances,
            .size = size,
            .avg_jump = effective_avg,
        };
    }

    /// Libera la memoria de la tabla
    pub fn deinit(self: *JumpTable) void {
        self.allocator.free(self.points);
        self.allocator.free(self.distances);
    }

    /// Obtiene un salto por índice
    pub fn getJump(self: *const JumpTable, index: u32) Jump {
        const idx = index & (self.size - 1); // masking rápido
        return Jump{
            .x = self.points[idx].x,
            .y = self.points[idx].y,
            .d = self.distances[idx],
        };
    }

    /// Obtiene un salto por coordenada X (índice derivado del punto)
    pub fn getJumpForX(self: *const JumpTable, x: BigInt256) Jump {
        const index = utils.getJumpIndex(x, self.size);
        return self.getJump(index);
    }

    /// Obtiene el tamaño de la tabla
    pub fn getSize(self: *const JumpTable) u32 {
        return self.size;
    }

    /// Obtiene la máscara para índices (size - 1)
    pub fn getMask(self: *const JumpTable) u32 {
        return self.size - 1;
    }

    /// Obtiene la distancia promedio
    pub fn getAvgJump(self: *const JumpTable) BigInt256 {
        return self.avg_jump;
    }
};

/// Calcula la siguiente potencia de 2 >= n
fn nextPowerOfTwo(n: u32) u32 {
    if (n == 0) return 1;
    var result: u32 = 1;
    while (result < n) {
        result <<= 1;
    }
    return result;
}

/// Genera una tabla de saltos con parámetros óptimos calculados automáticamente.
/// Conveniencia para no tener que calcular avg_jump manualmente.
pub fn initOptimal(
    allocator: std.mem.Allocator,
    range_size: BigInt256,
    table_size: u32,
    manual_seed: ?[]const u8,
    manual_seed_hex: ?[]const u8,
) !JumpTable {
    const params = config.calculateOptimalParams(range_size, 1);
    return JumpTable.init(allocator, params.avg_jump_distance, table_size, manual_seed, manual_seed_hex);
}
