const std = @import("std");
const bigint = @import("bigint");
const point = @import("point");
const scalar = @import("scalar");
const ScalarMul = @import("main.zig").ScalarMul;

const BigInt256 = bigint.BigInt256;
const Point = point.Point;
const Scalar256 = scalar.Scalar256;

test "ScalarMul basic" {
    // 2 * G
    const two = Scalar256.fromU64(2);
    const p2 = ScalarMul.mulG(two);
    const g2 = Point.G.double();

    const aff1 = p2.toAffine();
    const aff2 = g2.toAffine();

    try std.testing.expect(std.mem.eql(u64, &aff1.x.limbs, &aff2.x.limbs));
    try std.testing.expect(std.mem.eql(u64, &aff1.y.limbs, &aff2.y.limbs));
}
