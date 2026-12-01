// Resolución de DLP (puzzle) con Pollard's Kangaroo, con presupuesto de tiempo.
//
// Replica `kangaroo.solve()` pero con un reloj externo: lanzamos los workers
// nosotros mismos y detenemos la búsqueda al llegar a `segundos` (o al tope de
// iteraciones). La librería expone `state`/`worker`/`jump_table`/`config`, así
// que no hace falta tocar el código original.

const std = @import("std");
const Io = std.Io;
const secp = @import("secp");
const hexu = @import("hex.zig");

const BigInt256 = secp.BigInt256;
const Point = secp.Point;

const kcfg = secp.kangaroo.config;
const kutils = secp.kangaroo.utils;
const kjump = secp.kangaroo.jump_table;
const kstate = secp.kangaroo.state;
const kworker = secp.kangaroo.worker;

pub const MAX_HILOS = 64;

pub const Pet = struct {
    target: Point,
    min: BigInt256,
    max: BigInt256,
    segundos: u32,
    max_iteraciones: u64 = 0,
    hilos: u32 = 0,
    dist_bits: u32 = 0,
    jump_size: u32 = 0,
    semilla: ?[]const u8 = null,
    semilla_hex: ?[]const u8 = null,
};

pub const Res = struct {
    encontrada: bool,
    clave: [32]u8 = undefined,
    iteraciones: u64,
    puntos: u32,
    ms: u64,
};

fn ahoraMs(io: Io) i64 {
    return Io.Timestamp.now(io, .awake).toMilliseconds();
}

pub fn resolver(io: Io, allocator: std.mem.Allocator, pet: *const Pet) !Res {
    if (pet.min.isGreaterOrEqual(pet.max)) return error.RangoInvalido;
    const range_size = pet.max.sub(pet.min).result;

    var num_threads: u32 = pet.hilos;
    if (num_threads == 0) {
        const cpus = std.Thread.getCpuCount() catch 4;
        num_threads = @intCast(@max(1, @min(cpus, MAX_HILOS)));
    }
    if (num_threads == 0 or num_threads > 256) return error.HilosInvalidos;

    var params = kcfg.calculateOptimalParams(range_size, num_threads);
    if (pet.dist_bits > 0) params.distinguished_bits = pet.dist_bits;
    if (pet.jump_size > 0) params.jump_table_size = pet.jump_size;
    if (pet.max_iteraciones > 0) params.max_iterations = pet.max_iteraciones;

    var jt = try kjump.JumpTable.init(allocator, params.avg_jump_distance, params.jump_table_size, pet.semilla, pet.semilla_hex);
    defer jt.deinit();

    const dp_mask = kutils.generateDistinguishedMask(params.distinguished_bits);

    var shared = kstate.SharedState.init(allocator, pet.target, pet.min, pet.max, &jt, dp_mask, params.max_iterations, num_threads, null, null);
    defer shared.deinit();

    const threads = try allocator.alloc(std.Thread, num_threads);
    var spawned: usize = 0;
    while (spawned < num_threads) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, kworker.workerFn, .{ &shared, @as(u32, @intCast(spawned)) }) catch break;
    }

    const t0 = ahoraMs(io);
    const deadline = t0 + @as(i64, pet.segundos) * 1000;
    if (spawned > 0) {
        while (true) {
            if (shared.hasSolution()) break;
            if (ahoraMs(io) >= deadline) break;
            Io.sleep(io, Io.Duration.fromMilliseconds(5), .awake) catch {};
        }
    }
    shared.requestStop();
    for (threads[0..spawned]) |*t| t.join();

    const elapsed = ahoraMs(io) - t0;
    var r = Res{
        .encontrada = false,
        .iteraciones = shared.total_iterations.load(.monotonic),
        .puntos = shared.total_distinguished.load(.monotonic),
        .ms = @intCast(@max(0, elapsed)),
    };
    if (shared.hasSolution()) {
        r.encontrada = true;
        const s = shared.getSolution();
        s.toBytes(&r.clave);
    }
    return r;
}

// ---------- tests ----------

test "puzzle resuelve un rango diminuto (target=200 en [128,255])" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const target = secp.generator.mulG(secp.Scalar256.fromU64(200));
    const pet = Pet{
        .target = target,
        .min = BigInt256{ .limbs = .{ 128, 0, 0, 0 } },
        .max = BigInt256{ .limbs = .{ 255, 0, 0, 0 } },
        .segundos = 30,
        .hilos = 2,
    };
    const res = try resolver(io, arena, &pet);
    try std.testing.expect(res.encontrada);
    var dec: [78]u8 = undefined;
    try std.testing.expectEqualStrings("200", hexu.bytesToDecInto(&res.clave, &dec));
}

test "puzzle rechaza rango invertido" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const pet = Pet{
        .target = secp.generator.mulG(secp.Scalar256.fromU64(5)),
        .min = BigInt256{ .limbs = .{ 255, 0, 0, 0 } },
        .max = BigInt256{ .limbs = .{ 128, 0, 0, 0 } },
        .segundos = 1,
    };
    try std.testing.expectError(error.RangoInvalido, resolver(io, arena, &pet));
}
