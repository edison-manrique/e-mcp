const std = @import("std");
const base58 = @import("../address/base58.zig");
const constants = @import("constants.zig");
const xkey_mod = @import("xkey.zig");
const ExtendedKey = xkey_mod.ExtendedKey;

// ═══════════════════════════════════════════════════════════════════════════
//  source/bip32/serialize.zig — BIP-32 Extended Key Serialization (Base58Check)
// ═══════════════════════════════════════════════════════════════════════════

pub const SER_LEN: usize = 78;

/// Serializes an ExtendedKey into a 78-byte raw payload
pub fn serializeRaw(key: *const ExtendedKey, version: [4]u8, out_78: *[78]u8) constants.Error!void {
    if (std.mem.eql(u8, &version, &constants.VER_XPRV_MAINNET) or
        std.mem.eql(u8, &version, &constants.VER_TPRV_TESTNET) or
        std.mem.eql(u8, &version, &constants.VER_YPRV_MAINNET) or
        std.mem.eql(u8, &version, &constants.VER_ZPRV_MAINNET))
    {
        if (!key.is_private) return error.NotPrivateKey;
    }

    // 0..4: Version
    @memcpy(out_78[0..4], &version);

    // 4: Depth
    out_78[4] = key.depth;

    // 5..9: Parent Fingerprint
    @memcpy(out_78[5..9], &key.parent_fingerprint);

    // 9..13: Child Index (Big Endian)
    std.mem.writeInt(u32, out_78[9..13], key.child_index, .big);

    // 13..45: Chain Code (32 bytes)
    @memcpy(out_78[13..45], &key.chain_code);

    // 45..78: Key Data (33 bytes)
    if (std.mem.eql(u8, &version, &constants.VER_XPUB_MAINNET) or
        std.mem.eql(u8, &version, &constants.VER_TPUB_TESTNET) or
        std.mem.eql(u8, &version, &constants.VER_YPUB_MAINNET) or
        std.mem.eql(u8, &version, &constants.VER_ZPUB_MAINNET))
    {
        const pub_key = key.getPublicKey();
        @memcpy(out_78[45..78], &pub_key);
    } else {
        out_78[45] = 0x00;
        @memcpy(out_78[46..78], key.key_data[1..33]);
    }
}

/// Serializes ExtendedKey as xpub (Base58Check)
pub fn serializeXpub(key: *const ExtendedKey, out_buf: []u8) constants.Error![]u8 {
    var raw: [78]u8 = undefined;
    try serializeRaw(key, constants.VER_XPUB_MAINNET, &raw);
    return base58.checkEncode(&raw, out_buf) catch error.OutputBufferTooSmall;
}

/// Serializes ExtendedKey as xprv (Base58Check)
pub fn serializeXprv(key: *const ExtendedKey, out_buf: []u8) constants.Error![]u8 {
    if (!key.is_private) return error.NotPrivateKey;
    var raw: [78]u8 = undefined;
    try serializeRaw(key, constants.VER_XPRV_MAINNET, &raw);
    return base58.checkEncode(&raw, out_buf) catch error.OutputBufferTooSmall;
}

/// Deserializes a Base58Check string (xpub/xprv) into an ExtendedKey
pub fn deserialize(b58_str: []const u8) constants.Error!ExtendedKey {
    var payload: [128]u8 = undefined;
    const decoded = base58.checkDecode(b58_str, &payload) catch return error.InvalidEncoding;
    if (decoded.len != SER_LEN) return error.InvalidLength;

    const depth = decoded[4];
    var parent_fp: [4]u8 = undefined;
    @memcpy(&parent_fp, decoded[5..9]);

    const child_index = std.mem.readInt(u32, decoded[9..13], .big);

    var chain_code: [32]u8 = undefined;
    @memcpy(&chain_code, decoded[13..45]);

    const is_xpub = (std.mem.eql(u8, decoded[0..4], &constants.VER_XPUB_MAINNET) or
        std.mem.eql(u8, decoded[0..4], &constants.VER_TPUB_TESTNET) or
        std.mem.eql(u8, decoded[0..4], &constants.VER_YPUB_MAINNET) or
        std.mem.eql(u8, decoded[0..4], &constants.VER_ZPUB_MAINNET));

    const is_xprv = (std.mem.eql(u8, decoded[0..4], &constants.VER_XPRV_MAINNET) or
        std.mem.eql(u8, decoded[0..4], &constants.VER_TPRV_TESTNET) or
        std.mem.eql(u8, decoded[0..4], &constants.VER_YPRV_MAINNET) or
        std.mem.eql(u8, decoded[0..4], &constants.VER_ZPRV_MAINNET));

    if (!is_xpub and !is_xprv) return error.InvalidVersion;

    var key_data: [33]u8 = undefined;
    if (is_xpub) {
        @memcpy(&key_data, decoded[45..78]);
        return ExtendedKey{
            .depth = depth,
            .parent_fingerprint = parent_fp,
            .child_index = child_index,
            .chain_code = chain_code,
            .key_data = key_data,
            .is_private = false,
        };
    } else {
        if (decoded[45] != 0x00) return error.InvalidKey;
        @memcpy(&key_data, decoded[45..78]);
        return ExtendedKey{
            .depth = depth,
            .parent_fingerprint = parent_fp,
            .child_index = child_index,
            .chain_code = chain_code,
            .key_data = key_data,
            .is_private = true,
        };
    }
}
