const std = @import("std");
const testing = std.testing;
const ecdsa = @import("ecdsa");
const scalar = @import("scalar");
const point = @import("point");
const scalarmul = @import("scalarmul");

const Ecdsa = ecdsa.Ecdsa;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;
const ScalarMul = scalarmul.ScalarMul;

test "ECDSA Sign and Verify" {
    // Private key d = 12345
    const d = Scalar256.fromU64(12345);

    // Public key Q = d * G
    const Q = ScalarMul.mulG(d);

    // Message hash z = 0xdeadbeef
    const z = Scalar256.fromU64(0xdeadbeef);

    // Nonce k = 67890 (must be random in real usage)
    const k = Scalar256.fromU64(67890);

    // Sign
    const sig = Ecdsa.sign(z, d, k);

    // Verify
    const valid = Ecdsa.verify(z, Q, sig);
    try testing.expect(valid);
}

test "ECDSA Verify Failure" {
    const d = Scalar256.fromU64(12345);
    const Q = ScalarMul.mulG(d);
    const z = Scalar256.fromU64(0xdeadbeef);
    const k = Scalar256.fromU64(67890);
    const sig = Ecdsa.sign(z, d, k);

    // Verify with wrong message
    const z_wrong = Scalar256.fromU64(0xcafebabe);
    const valid = Ecdsa.verify(z_wrong, Q, sig);
    try testing.expect(!valid);
}
