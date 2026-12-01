const std = @import("std");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/constants.zig — Secp256k1 Curve Constants
/// ═══════════════════════════════════════════════════════════════════════════
/// Prime field modulo P = 2^256 - 2^32 - 977
/// P = FFFFFFFF FFFFFFFF FFFFFFFF FFFFFFFF FFFFFFFF FFFFFFFF FFFFFFFE FFFFFC2F
pub const P_LIMBS: [4]u64 = .{
    0xFFFFFFFEFFFFFC2F,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
};

/// P - 2 (Used for Fermat's Little Theorem inversion in F_p)
pub const P_MINUS_2_LIMBS: [4]u64 = .{
    0xFFFFFFFEFFFFFC2D,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
};

/// Curve Order N
/// N = FFFFFFFF FFFFFFFF FFFFFFFF FFFFFFFE BAAEDCE6 AF48A03B BFD25E8C D0364141
pub const N_LIMBS: [4]u64 = .{
    0xBFD25E8CD0364141,
    0xBAAEDCE6AF48A03B,
    0xFFFFFFFFFFFFFFFE,
    0xFFFFFFFFFFFFFFFF,
};

/// N - 2 (Used for modular inversion mod N)
pub const N_MINUS_2_LIMBS: [4]u64 = .{
    0xBFD25E8CD036413F,
    0xBAAEDCE6AF48A03B,
    0xFFFFFFFFFFFFFFFE,
    0xFFFFFFFFFFFFFFFF,
};

/// Generator Point G (Affine X Coordinate)
pub const GX_LIMBS: [4]u64 = .{
    0x59F2815B16F81798,
    0x029BFCDB2DCE28D9,
    0x55A06295CE870B07,
    0x79BE667EF9DCBBAC,
};

/// Generator Point G (Affine Y Coordinate)
pub const GY_LIMBS: [4]u64 = .{
    0x9C47D08FFB10D4B8,
    0xFD17B448A6855419,
    0x5DA4FBFC0E1108A8,
    0x483ADA7726A3C465,
};

/// GLV Endomorphism constant Beta = cube root of 1 mod P
pub const BETA_LIMBS: [4]u64 = .{
    0xc1396c28719501ee,
    0x9cf0497512f58995,
    0x6e64479eac3434e9,
    0x7ae96a2b657c0710,
};

/// GLV Endomorphism constant Lambda = cube root of 1 mod N
pub const LAMBDA_LIMBS: [4]u64 = .{
    0xdf02967c1b23bd72,
    0x122e22ea20816678,
    0xa5261c028812645a,
    0x5363ad4cc05c30e0,
};

/// GLV decomposition constants (equivalentes a libsecp256k1
/// `secp256k1_scalar_split_lambda`). Los valores `g1,g2` son de 256 bits y
/// `minus_b1,minus_b2` los multiplicadores mod n del cociente redondeado.
pub const GLV_G1_LIMBS: [4]u64 = .{
    0xe893209a45dbb031,
    0x3daa8a1471e8ca7f,
    0xe86c90e49284eb15,
    0x3086d221a7d46bcd,
};

pub const GLV_G2_LIMBS: [4]u64 = .{
    0x1571b4ae8ac47f71,
    0x221208ac9df506c6,
    0x6f547fa90abfe4c4,
    0xe4437ed6010e8828,
};

pub const GLV_MINUS_B1_LIMBS: [4]u64 = .{
    0x6f547fa90abfe4c3,
    0xe4437ed6010e8828,
    0x0000000000000000,
    0x0000000000000000,
};

pub const GLV_MINUS_B2_LIMBS: [4]u64 = .{
    0xd765cda83db1562c,
    0x8a280ac50774346d,
    0xfffffffffffffffe,
    0xffffffffffffffff,
};
