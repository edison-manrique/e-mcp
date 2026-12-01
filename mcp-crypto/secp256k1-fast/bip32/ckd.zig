const std = @import("std");
const hmac_sha512 = @import("../hash/hmac_sha512.zig");
const generator = @import("../generator/root.zig");
const Scalar256 = @import("../scalar/root.zig").Scalar256;
const BigInt256 = @import("../field/root.zig").BigInt256;
const Point = @import("../point/root.zig").Point;
const constants = @import("constants.zig");
const xkey_mod = @import("xkey.zig");
const ExtendedKey = xkey_mod.ExtendedKey;

// ═══════════════════════════════════════════════════════════════════════════
//  source/bip32/ckd.zig — BIP-32 Child Key Derivation (CKDpriv & CKDpub)
// ═══════════════════════════════════════════════════════════════════════════

fn isScalarInvalid(s: Scalar256) bool {
    return s.isZero() or s.isGreaterOrEqual(Scalar256.N);
}

/// Generates master extended key from seed (16..64 bytes)
pub fn fromSeed(seed: []const u8) constants.Error!ExtendedKey {
    if (seed.len < 16 or seed.len > 64) {
        return error.InvalidSeedLength;
    }

    var hmac_out: [64]u8 = undefined;
    hmac_sha512.hmac(constants.BITCOIN_SEED, seed, &hmac_out);

    const il_bytes: *const [32]u8 = @ptrCast(hmac_out[0..32]);
    const ir_bytes: *const [32]u8 = @ptrCast(hmac_out[32..64]);

    const il_scalar = Scalar256.fromBytes(il_bytes);
    if (isScalarInvalid(il_scalar)) {
        return error.InvalidKey;
    }

    var key_data: [33]u8 = undefined;
    key_data[0] = 0x00;
    @memcpy(key_data[1..33], il_bytes);

    return ExtendedKey{
        .depth = 0,
        .parent_fingerprint = [_]u8{ 0, 0, 0, 0 },
        .child_index = 0,
        .chain_code = ir_bytes.*,
        .key_data = key_data,
        .is_private = true,
    };
}

/// CKDpriv: Derives a child private key from a parent private key
pub fn ckdPriv(parent: *const ExtendedKey, index: u32) constants.Error!ExtendedKey {
    if (!parent.is_private) {
        return error.NotPrivateKey;
    }

    const is_hardened = index >= constants.HARDENED_OFFSET;
    var data: [37]u8 = undefined;

    if (is_hardened) {
        // 0x00 || privkey (32 bytes) || index (4 bytes BE)
        data[0] = 0x00;
        @memcpy(data[1..33], parent.key_data[1..33]);
        std.mem.writeInt(u32, data[33..37], index, .big);
    } else {
        // pubkey (33 bytes) || index (4 bytes BE)
        const parent_pub = parent.getPublicKey();
        @memcpy(data[0..33], &parent_pub);
        std.mem.writeInt(u32, data[33..37], index, .big);
    }

    var hmac_out: [64]u8 = undefined;
    hmac_sha512.hmac(&parent.chain_code, &data, &hmac_out);

    const il_bytes: *const [32]u8 = @ptrCast(hmac_out[0..32]);
    const ir_bytes: *const [32]u8 = @ptrCast(hmac_out[32..64]);

    const il_scalar = Scalar256.fromBytes(il_bytes);
    if (isScalarInvalid(il_scalar)) {
        return error.InvalidKey;
    }

    const parent_scalar = Scalar256.fromBytes(@ptrCast(parent.key_data[1..33]));
    const child_scalar = il_scalar.add(parent_scalar);

    if (isScalarInvalid(child_scalar)) {
        return error.InvalidChild;
    }

    var key_data: [33]u8 = undefined;
    key_data[0] = 0x00;
    child_scalar.toBytes(@ptrCast(key_data[1..33]));

    return ExtendedKey{
        .depth = parent.depth + 1,
        .parent_fingerprint = parent.getFingerprint(),
        .child_index = index,
        .chain_code = ir_bytes.*,
        .key_data = key_data,
        .is_private = true,
    };
}

/// CKDpub: Derives a child public key from a parent public key (non-hardened only)
pub fn ckdPub(parent: *const ExtendedKey, index: u32) constants.Error!ExtendedKey {
    if (index >= constants.HARDENED_OFFSET) {
        return error.HardenedFromPublic;
    }

    const parent_pub = parent.getPublicKey();
    var data: [37]u8 = undefined;
    @memcpy(data[0..33], &parent_pub);
    std.mem.writeInt(u32, data[33..37], index, .big);

    var hmac_out: [64]u8 = undefined;
    hmac_sha512.hmac(&parent.chain_code, &data, &hmac_out);

    const il_bytes: *const [32]u8 = @ptrCast(hmac_out[0..32]);
    const ir_bytes: *const [32]u8 = @ptrCast(hmac_out[32..64]);

    const il_scalar = Scalar256.fromBytes(il_bytes);
    if (isScalarInvalid(il_scalar)) {
        return error.InvalidKey;
    }

    // Point(IL)
    const point_il = generator.mulG(il_scalar);

    // Decompress parent pubkey
    var px_bytes: [32]u8 = undefined;
    @memcpy(&px_bytes, parent_pub[1..33]);
    const p_x = BigInt256.fromBytes(&px_bytes);
    var p_y = p_x.liftX() catch return error.InvalidKey;
    const is_odd = (parent_pub[0] == 0x03);
    if (p_y.isOdd() != is_odd) {
        p_y = BigInt256.P.sub(p_y).result;
    }
    const parent_point = Point{ .x = p_x, .y = p_y, .z = BigInt256.one };

    // child_point = Point(IL) + parent_point
    const child_point = point_il.add(parent_point);
    const child_aff = child_point.toAffine();

    var key_data: [33]u8 = undefined;
    key_data[0] = if (child_aff.y.isOdd()) 0x03 else 0x02;
    child_aff.x.toBytes(key_data[1..33]);

    return ExtendedKey{
        .depth = parent.depth + 1,
        .parent_fingerprint = parent.getFingerprint(),
        .child_index = index,
        .chain_code = ir_bytes.*,
        .key_data = key_data,
        .is_private = false,
    };
}

/// Derives a child key (automatically chooses ckdPriv or ckdPub)
pub fn derive(parent: *const ExtendedKey, index: u32) constants.Error!ExtendedKey {
    if (parent.is_private) {
        return ckdPriv(parent, index);
    }
    return ckdPub(parent, index);
}
