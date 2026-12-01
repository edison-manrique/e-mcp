/// ═══════════════════════════════════════════════════════════════════════════
///  source/root.zig — Secp256k1 Zig Library Root Entrypoint
/// ═══════════════════════════════════════════════════════════════════════════
pub const constants = @import("constants.zig");
pub const field = @import("field/root.zig");
pub const scalar = @import("scalar/root.zig");
pub const point = @import("point/root.zig");
pub const wnaf = @import("wnaf/root.zig");
pub const glv = @import("glv/root.zig");
pub const generator = @import("generator/root.zig");
pub const scalarmul = @import("scalarmul/root.zig");
pub const ecdsa = @import("ecdsa/root.zig");
pub const schnorr = @import("schnorr/root.zig");
pub const hash = @import("hash/root.zig");
pub const address = @import("address/root.zig");
pub const kangaroo = @import("kangaroo/root.zig");
pub const vanity = @import("vanity/root.zig");
pub const rng = @import("rng/root.zig");

// BIP standards
pub const bip32 = @import("bip32/root.zig");
pub const bip39 = @import("bip39/root.zig");
pub const bip44 = @import("bip44/root.zig");
pub const recovery = @import("recovery/root.zig");

// Primary Type Aliases
pub const BigInt256 = field.BigInt256;
pub const Scalar256 = scalar.Scalar256;
pub const Point = point.Point;
pub const AffinePoint = point.AffinePoint;
pub const ScalarMul = scalarmul.ScalarMul;
pub const Ecdsa = ecdsa.Ecdsa;
pub const Signature = ecdsa.Signature;
pub const Schnorr = schnorr.Schnorr;
pub const SchnorrSignature = schnorr.Signature;
pub const ChaCha20Rng = rng.ChaCha20Rng;
pub const ExtendedKey = bip32.ExtendedKey;

// API access
pub const kangaroo_solve = kangaroo.solve;
pub const KangarooConfig = kangaroo.KangarooConfig;
pub const KangarooResult = kangaroo.KangarooResult;
pub const recover_solve = recovery.solveOneMissingWord;
