const std = @import("std");
const hash160 = @import("../hash/hash160.zig");
const sha256 = @import("../hash/sha256.zig");
const base58 = @import("base58.zig");
const bech32 = @import("bech32.zig");
const Point = @import("../point/root.zig").Point;
const generator = @import("../generator/root.zig");
const BigInt256 = @import("../field/root.zig").BigInt256;
const Scalar256 = @import("../scalar/root.zig").Scalar256;

// ═══════════════════════════════════════════════════════════════════════════
//  source/address/btc.zig — Bitcoin Addresses (Zero-Alloc, Pure Speed)
// ═══════════════════════════════════════════════════════════════════════════

pub const VER_P2PKH: u8 = 0x00;
pub const VER_P2SH: u8 = 0x05;

/// SHA256("TapTweak") as 32-byte tag hash (BIP-341)
const TAP_TWEAK_TAG_HASH = [32]u8{
    0xe8, 0x0f, 0xe1, 0x63, 0x9c, 0x9c, 0xa0, 0x50,
    0xe3, 0xaf, 0x1b, 0x39, 0xc1, 0x43, 0xc6, 0x3e,
    0x42, 0x9c, 0xbc, 0xeb, 0x15, 0xd9, 0x40, 0xfb,
    0xb5, 0xc5, 0xa1, 0xf4, 0xaf, 0x57, 0xc5, 0xe9,
};

fn isValidPubkey(pubkey: []const u8) bool {
    if (pubkey.len == 33) {
        return pubkey[0] == 0x02 or pubkey[0] == 0x03;
    }
    if (pubkey.len == 65) {
        return pubkey[0] == 0x04;
    }
    return false;
}

/// P2PKH — Base58Check( 0x00 ‖ hash160(pub) ) → "1..."
pub fn p2pkh(pubkey: []const u8, out_buf: []u8) ![]u8 {
    if (!isValidPubkey(pubkey)) return error.InvalidPubkey;

    var payload: [21]u8 = undefined;
    payload[0] = VER_P2PKH;
    hash160.hash(pubkey, payload[1..21]);

    return base58.checkEncode(&payload, out_buf);
}

/// P2SH-P2WPKH — Base58Check( 0x05 ‖ hash160( 0x00 0x14 ‖ hash160(pub) ) ) → "3..."
pub fn p2sh_p2wpkh(pubkey: []const u8, out_buf: []u8) ![]u8 {
    if (!isValidPubkey(pubkey)) return error.InvalidPubkey;

    var redeem_script: [22]u8 = undefined;
    redeem_script[0] = 0x00;
    redeem_script[1] = 0x14;
    hash160.hash(pubkey, redeem_script[2..22]);

    var payload: [21]u8 = undefined;
    payload[0] = VER_P2SH;
    hash160.hash(&redeem_script, payload[1..21]);

    return base58.checkEncode(&payload, out_buf);
}

/// P2WPKH — Bech32( "bc", witness_v0 ‖ convertBits(hash160(pub)) ) → "bc1q..."
pub fn p2wpkh(pubkey: []const u8, out_buf: []u8) ![]u8 {
    if (!isValidPubkey(pubkey)) return error.InvalidPubkey;

    var h160: [20]u8 = undefined;
    hash160.hash(pubkey, &h160);

    var data_5bit: [65]u8 = undefined;
    data_5bit[0] = 0; // Witness version 0

    const conv_len = try bech32.convertBits(&h160, 8, 5, true, data_5bit[1..]);
    return bech32.encode("bc", data_5bit[0 .. conv_len + 1], bech32.BECH32_CONST, out_buf);
}

/// P2TR (Taproot, BIP-341) — Bech32m( "bc", witness_v1 ‖ x_only(Q) ) → "bc1p..."
/// Q = P + SHA256(tagHash ‖ tagHash ‖ x_only(P)) · G
pub fn p2tr(pubkey: []const u8, out_buf: []u8) ![]u8 {
    if (!isValidPubkey(pubkey)) return error.InvalidPubkey;

    // Extract x-only pubkey (32 bytes)
    var x_bytes: [32]u8 = undefined;
    @memcpy(&x_bytes, pubkey[1..33]);

    // 1. P = lift_x(x) with even Y → Jacobian [X, Y, Z=1]
    const p_x = BigInt256.fromBytes(&x_bytes);
    var p_y = try p_x.liftX();
    if (p_y.isOdd()) {
        p_y = BigInt256.P.sub(p_y).result;
    }
    const P_point = Point{ .x = p_x, .y = p_y, .z = BigInt256.one };

    // 2. msg = tagHash ‖ tagHash ‖ x_only(P) (96 bytes)
    var msg: [96]u8 = undefined;
    @memcpy(msg[0..32], &TAP_TWEAK_TAG_HASH);
    @memcpy(msg[32..64], &TAP_TWEAK_TAG_HASH);
    @memcpy(msg[64..96], &x_bytes);

    // 3. tweak = SHA256(msg)
    var tweak_bytes: [32]u8 = undefined;
    sha256.hash(&msg, &tweak_bytes);
    const tweak_scalar = Scalar256.fromBytes(&tweak_bytes);

    // 4. T = tweak · G
    const T_point = generator.mulG(tweak_scalar);

    // 5. Q = P + T
    const Q_point = P_point.add(T_point);
    const q_aff = Q_point.toAffine();
    var q_x_bytes: [32]u8 = undefined;
    q_aff.x.toBytes(&q_x_bytes);

    // 6. Convert 8->5 + Witness v1
    var data_5bit: [65]u8 = undefined;
    data_5bit[0] = 1; // Witness version 1

    const conv_len = try bech32.convertBits(&q_x_bytes, 8, 5, true, data_5bit[1..]);
    return bech32.encode("bc", data_5bit[0 .. conv_len + 1], bech32.BECH32M_CONST, out_buf);
}
