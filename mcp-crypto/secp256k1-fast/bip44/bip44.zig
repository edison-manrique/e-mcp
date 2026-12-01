const std = @import("std");
const bip32 = @import("../bip32/root.zig");
const bip39 = @import("../bip39/root.zig");
const btc_address = @import("../address/btc.zig");
const eth_address = @import("../address/eth.zig");
const hmac_sha512 = @import("../hash/hmac_sha512.zig");
const generator = @import("../generator/root.zig");
const Scalar256 = @import("../scalar/root.zig").Scalar256;
const ExtendedKey = bip32.ExtendedKey;

// ═══════════════════════════════════════════════════════════════════════════
//  source/bip44/bip44.zig — BIP-44 Multi-Account Derivation Hierarchy
// ═══════════════════════════════════════════════════════════════════════════

pub const BIP44_PURPOSE: u32 = 44; // m/44' (P2PKH -> 1...)
pub const BIP49_PURPOSE: u32 = 49; // m/49' (P2SH-P2WPKH -> 3...)
pub const BIP84_PURPOSE: u32 = 84; // m/84' (P2WPKH -> bc1q...)
pub const BIP86_PURPOSE: u32 = 86; // m/86' (P2TR -> bc1p...)

pub const COIN_BTC: u32 = 0;
pub const COIN_BTC_TESTNET: u32 = 1;
pub const COIN_ETH: u32 = 60;

/// Derives 33-byte compressed public key directly from seed without intermediate struct allocation
pub fn deriveDirectPubkeyFromSeed(
    seed: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
) bip32.Error![33]u8 {
    if (seed.len < 16 or seed.len > 64) return error.InvalidSeedLength;

    // Master
    var hmac_out: [64]u8 = undefined;
    hmac_sha512.hmac(bip32.constants.BITCOIN_SEED, seed, &hmac_out);
    var k = Scalar256.fromBytes(@ptrCast(hmac_out[0..32]));
    if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) return error.InvalidKey;
    var chain_code: [32]u8 = hmac_out[32..64].*;

    var data: [37]u8 = undefined;

    // 1. Purpose' (Hardened: 0x00 || privkey || index_be)
    data[0] = 0x00;
    k.toBytes(@ptrCast(data[1..33]));
    std.mem.writeInt(u32, data[33..37], purpose + bip32.constants.HARDENED_OFFSET, .big);
    hmac_sha512.hmac(&chain_code, &data, &hmac_out);
    k = k.add(Scalar256.fromBytes(@ptrCast(hmac_out[0..32])));
    if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) return error.InvalidChild;
    chain_code = hmac_out[32..64].*;

    // 2. Coin Type' (Hardened)
    data[0] = 0x00;
    k.toBytes(@ptrCast(data[1..33]));
    std.mem.writeInt(u32, data[33..37], coin_type + bip32.constants.HARDENED_OFFSET, .big);
    hmac_sha512.hmac(&chain_code, &data, &hmac_out);
    k = k.add(Scalar256.fromBytes(@ptrCast(hmac_out[0..32])));
    if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) return error.InvalidChild;
    chain_code = hmac_out[32..64].*;

    // 3. Account' (Hardened)
    data[0] = 0x00;
    k.toBytes(@ptrCast(data[1..33]));
    std.mem.writeInt(u32, data[33..37], account + bip32.constants.HARDENED_OFFSET, .big);
    hmac_sha512.hmac(&chain_code, &data, &hmac_out);
    k = k.add(Scalar256.fromBytes(@ptrCast(hmac_out[0..32])));
    if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) return error.InvalidChild;
    chain_code = hmac_out[32..64].*;

    // 4. Change (Non-Hardened: pubkey || index_be)
    const pt_change = generator.mulG(k).toAffine();
    data[0] = if (pt_change.y.isOdd()) 0x03 else 0x02;
    pt_change.x.toBytes(data[1..33]);
    std.mem.writeInt(u32, data[33..37], change, .big);
    hmac_sha512.hmac(&chain_code, &data, &hmac_out);
    k = k.add(Scalar256.fromBytes(@ptrCast(hmac_out[0..32])));
    if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) return error.InvalidChild;
    chain_code = hmac_out[32..64].*;

    // 5. Index (Non-Hardened: pubkey || index_be)
    const pt_idx = generator.mulG(k).toAffine();
    data[0] = if (pt_idx.y.isOdd()) 0x03 else 0x02;
    pt_idx.x.toBytes(data[1..33]);
    std.mem.writeInt(u32, data[33..37], index, .big);
    hmac_sha512.hmac(&chain_code, &data, &hmac_out);
    k = k.add(Scalar256.fromBytes(@ptrCast(hmac_out[0..32])));
    if (k.isZero() or k.isGreaterOrEqual(Scalar256.N)) return error.InvalidChild;

    // Final leaf pubkey
    const pt_leaf = generator.mulG(k).toAffine();
    var pub_bytes: [33]u8 = undefined;
    pub_bytes[0] = if (pt_leaf.y.isOdd()) 0x03 else 0x02;
    pt_leaf.x.toBytes(pub_bytes[1..33]);
    return pub_bytes;
}

/// Derives child extended key for BIP-44 leaf: m / purpose' / coin_type' / account' / change / index
pub fn deriveLeafFromSeed(
    seed: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
) bip32.Error!ExtendedKey {
    const master = try bip32.fromSeed(seed);
    return bip32.deriveAddress(&master, purpose, coin_type, account, change, index);
}

/// Derives 32-byte private key for BIP-44 leaf directly
pub fn derivePrivkeyFromSeed(
    seed: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
) bip32.Error![32]u8 {
    const leaf = try deriveLeafFromSeed(seed, purpose, coin_type, account, change, index);
    return leaf.getPrivateKey() orelse error.NotPrivateKey;
}

/// Derives 33-byte compressed public key for BIP-44 leaf directly
pub fn derivePubkeyFromSeed(
    seed: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
) bip32.Error![33]u8 {
    return deriveDirectPubkeyFromSeed(seed, purpose, coin_type, account, change, index);
}

/// Derives child extended key from mnemonic + passphrase
pub fn deriveLeafFromMnemonic(
    mnemonic: []const u8,
    passphrase: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
) bip32.Error!ExtendedKey {
    var seed: [64]u8 = undefined;
    bip39.mnemonicToSeed(mnemonic, passphrase, &seed);
    return deriveLeafFromSeed(&seed, purpose, coin_type, account, change, index);
}

/// Derives Bitcoin / Ethereum address corresponding to purpose & coin_type into out_addr
pub fn deriveAddressFromSeed(
    seed: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
    out_addr: []u8,
) ![]u8 {
    const pub_key = try deriveDirectPubkeyFromSeed(seed, purpose, coin_type, account, change, index);

    if (coin_type == COIN_ETH) {
        return eth_address.ethAddress(&pub_key, out_addr);
    }

    switch (purpose) {
        BIP44_PURPOSE => return btc_address.p2pkh(&pub_key, out_addr),
        BIP49_PURPOSE => return btc_address.p2sh_p2wpkh(&pub_key, out_addr),
        BIP84_PURPOSE => return btc_address.p2wpkh(&pub_key, out_addr),
        BIP86_PURPOSE => return btc_address.p2tr(&pub_key, out_addr),
        else => return btc_address.p2pkh(&pub_key, out_addr),
    }
}

/// Derives address directly from mnemonic
pub fn deriveAddressFromMnemonic(
    mnemonic: []const u8,
    passphrase: []const u8,
    purpose: u32,
    coin_type: u32,
    account: u32,
    change: u32,
    index: u32,
    out_addr: []u8,
) ![]u8 {
    var seed: [64]u8 = undefined;
    bip39.mnemonicToSeed(mnemonic, passphrase, &seed);
    return deriveAddressFromSeed(&seed, purpose, coin_type, account, change, index, out_addr);
}
