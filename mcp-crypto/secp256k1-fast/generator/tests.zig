const std = @import("std");
const testing = std.testing;
const generator = @import("root.zig");
const scalar = @import("../scalar/root.zig");
const point_mod = @import("../point/root.zig");

const Scalar256 = scalar.Scalar256;
const Point = point_mod.Point;

/// ═══════════════════════════════════════════════════════════════════════════
///  secp256k1-fast/generator/tests.zig — Regresión de k·G (tabla comb 4 bits)
/// ═══════════════════════════════════════════════════════════════════════════
///  `mulG` pasó de wNAF width=5 (257 doblados + ~43 sumas) a una tabla comb de
///  ventana fija de 4 bits (60 sumas mixtas, 0 doblados). Aquí se contrasta
///  contra una referencia double-and-add binaria escrita en el propio test
///  (independiente de la tabla) y contra las identidades del grupo.
/// ═══════════════════════════════════════════════════════════════════════════
/// Referencia: k·G binario MSB→LSB (double-and-add), sin tablas.
fn naiveMulG(k: Scalar256) Point {
    var res = Point.infinity;
    var bit: usize = 256;
    while (bit > 0) {
        bit -= 1;
        res = res.double();
        const s: u6 = @intCast(bit % 64);
        if (((k.limbs[bit / 64] >> s) & 1) == 1) res = res.add(Point.G);
    }
    return res;
}

fn expectAffineEq(a: Point, b: Point) !void {
    const af = a.toAffine();
    const bf = b.toAffine();
    try testing.expectEqualSlices(u64, &af.x.limbs, &bf.x.limbs);
    try testing.expectEqualSlices(u64, &af.y.limbs, &bf.y.limbs);
}

test "generator: mulG casos base (0, 1, 2, N-1)" {
    try testing.expect(generator.mulG(Scalar256.zero).isInfinity());
    try expectAffineEq(generator.mulG(Scalar256.one), Point.G);
    try expectAffineEq(generator.mulG(Scalar256.fromU64(2)), Point.G.double());
    try expectAffineEq(generator.mulG(Scalar256.N.sub(Scalar256.one)), Point.G.negate());
}

test "generator: mulG == double-and-add (bordes + aleatorio)" {
    const boundary = [_]Scalar256{
        Scalar256.one,
        Scalar256.fromU64(2),
        Scalar256.fromU64(3),
        Scalar256.fromU64(15), // último dígito lleno
        Scalar256.fromU64(16), // primer acarreo entre ventanas
        Scalar256.fromU64(17),
        Scalar256.fromU64(255),
        Scalar256.fromU64(256),
        Scalar256.one.shiftLeft(63),
        Scalar256.one.shiftLeft(64),
        Scalar256.one.shiftLeft(128),
        Scalar256.one.shiftLeft(192),
        Scalar256.one.shiftLeft(255),
        Scalar256.N.sub(Scalar256.one),
        Scalar256.N.sub(Scalar256.fromU64(2)),
        Scalar256.N.shiftRight(1),
    };

    var seed: u64 = 0xDEADBEEFCAFEBABE;
    var i: usize = 0;
    while (i < 96) : (i += 1) {
        var k: Scalar256 = undefined;
        if (i < boundary.len) {
            k = boundary[i];
        } else {
            var b: [32]u8 = undefined;
            for (&b) |*x| {
                seed = seed *% 6364136223846793005 +% 1442695040888963407;
                x.* = @truncate(seed >> 33);
            }
            k = Scalar256.fromBytes(&b);
            if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) k = Scalar256.one;
        }
        try expectAffineEq(generator.mulG(k), naiveMulG(k));
    }
}

test "generator: patrones de nibbles (0x0/0xF y 0xF en todas las posiciones)" {
    // Nibbles alternos 0 y 0xF: fuerza a saltar dígitos cero en la tabla comb.
    const alterno = Scalar256{ .limbs = .{
        0xF0F0F0F0F0F0F0F0,
        0x0F0F0F0F0F0F0F0F,
        0xF0F0F0F0F0F0F0F0,
        0x0F0F0F0F0F0F0F0F,
    } };
    try expectAffineEq(generator.mulG(alterno), naiveMulG(alterno));

    // Todos los nibbles a 0xF (< N): usa las 64 entradas de la tabla.
    const lleno = Scalar256{ .limbs = .{
        0xFFFFFFFFFFFFFFFF,
        0xFFFFFFFFFFFFFFFF,
        0xFFFFFFFFFFFFFFFF,
        0x0FFFFFFFFFFFFFFF,
    } };
    try expectAffineEq(generator.mulG(lleno), naiveMulG(lleno));
}

test "generator: mulG es homomorfismo (a+b)·G == a·G + b·G" {
    const pairs = [_][2]u64{
        .{ 1, 2 },
        .{ 7, 9 },
        .{ 123456789, 987654321 },
        .{ 0xFFFFFFFFFFFFFFFF, 3 },
        .{ 16, 16 },
        .{ 15, 1 },
    };
    for (pairs) |pr| {
        const a = Scalar256.fromU64(pr[0]);
        const b = Scalar256.fromU64(pr[1]);
        const ga = generator.mulG(a);
        const gb = generator.mulG(b);
        try expectAffineEq(generator.mulG(a.add(b)), ga.add(gb));
    }
}
