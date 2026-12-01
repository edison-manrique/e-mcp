const std = @import("std");
const bigint = @import("bigint");
const BigInt256 = bigint.BigInt256;
const Point = @import("main.zig").Point;

test "Point G on curve" {
    // Check if G satisfies y^2 = x^3 + 7
    const g = Point.G;
    const x = g.x;
    const y = g.y;

    // y^2
    const prod = x.mul(x);
    const x2 = BigInt256.reduce(prod.low, prod.high);
    const prod2 = x2.mul(x);
    const x3 = BigInt256.reduce(prod2.low, prod2.high);

    // x^3 + 7
    const seven = BigInt256.fromU64(7);
    const rhs = x3.add(seven).result; // Assuming no overflow for +7 which is true for G

    // y^2
    const prod3 = y.mul(y);
    const lhs = BigInt256.reduce(prod3.low, prod3.high);

    try std.testing.expect(Point.eq(lhs, rhs));
}

test "Point doubling" {
    const g = Point.G;
    const g2 = g.double();

    // 2G should not be infinity
    try std.testing.expect(!g2.isInfinity());

    // Check if 2G is on curve
    const aff = g2.toAffine();
    const x = aff.x;
    const y = aff.y;

    const prod = x.mul(x);
    const x2 = BigInt256.reduce(prod.low, prod.high);
    const prod2 = x2.mul(x);
    const x3 = BigInt256.reduce(prod2.low, prod2.high);

    const seven = BigInt256.fromU64(7);
    const rhs_raw = x3.add(seven);
    var rhs = rhs_raw.result;
    if (rhs_raw.carry == 1 or rhs.isGreaterOrEqual(BigInt256.P)) {
        rhs = rhs.sub(BigInt256.P).result;
    }

    const prod3 = y.mul(y);
    const lhs = BigInt256.reduce(prod3.low, prod3.high);

    try std.testing.expect(Point.eq(lhs, rhs));
}

test "Point addition" {
    const g = Point.G;
    const g2 = g.double();
    const g3 = g.add(g2); // 3G

    // 3G = 2G + G
    const g3_mixed = g2.addMixed(g.x, g.y);

    const aff1 = g3.toAffine();
    const aff2 = g3_mixed.toAffine();

    try std.testing.expect(Point.eq(aff1.x, aff2.x));
    try std.testing.expect(Point.eq(aff1.y, aff2.y));
}
