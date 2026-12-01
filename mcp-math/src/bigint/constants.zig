// Constantes secp256k1. P = 2^256 - 2^32 - 977.
// Limbs little-endian: limbs[0] = palabra baja.
pub const P_LIMBS: [4]u64 = .{
    0xFFFFFFFEFFFFFC2F,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
};
pub const P_MINUS_2_LIMBS: [4]u64 = .{
    0xFFFFFFFEFFFFFC2D,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
};
// (P+1)/4 para sqrt mod P (P = 3 mod 4): shift right 2 de P+1.
pub const P_PLUS1_DIV4_LIMBS: [4]u64 = .{
    0xFFFFFFFFBFFFFF0C,
    0xFFFFFFFFFFFFFFFF,
    0xFFFFFFFFFFFFFFFF,
    0x3FFFFFFFFFFFFFFF,
};
