const std = @import("std");
const hash160 = @import("../hash/hash160.zig");
const generator = @import("../generator/root.zig");
const Scalar256 = @import("../scalar/root.zig").Scalar256;
const Point = @import("../point/root.zig").Point;
const constants = @import("constants.zig");

// ═══════════════════════════════════════════════════════════════════════════
//  source/bip32/xkey.zig — BIP-32 Extended Key (xprv / xpub)
// ═══════════════════════════════════════════════════════════════════════════

pub const ExtendedKey = struct {
    depth: u8,
    parent_fingerprint: [4]u8,
    child_index: u32,
    chain_code: [32]u8,
    key_data: [33]u8,
    is_private: bool,

    /// Returns the 32-byte raw private key if this is a private extended key
    pub fn getPrivateKey(self: *const ExtendedKey) ?[32]u8 {
        if (!self.is_private) return null;
        var priv: [32]u8 = undefined;
        @memcpy(&priv, self.key_data[1..33]);
        return priv;
    }

    /// Returns the 33-byte compressed public key (computed if private, or copied if public)
    pub fn getPublicKey(self: *const ExtendedKey) [33]u8 {
        if (!self.is_private) {
            return self.key_data;
        }
        const priv_bytes = self.key_data[1..33];
        const scalar_k = Scalar256.fromBytes(priv_bytes);
        const point_P = generator.mulG(scalar_k);
        const affine = point_P.toAffine();

        var pub_bytes: [33]u8 = undefined;
        pub_bytes[0] = if (affine.y.isOdd()) 0x03 else 0x02;
        affine.x.toBytes(pub_bytes[1..33]);
        return pub_bytes;
    }

    /// Calculates the 4-byte key fingerprint: first 4 bytes of HASH160(pubkey)
    pub fn getFingerprint(self: *const ExtendedKey) [4]u8 {
        const pub_key = self.getPublicKey();
        var h160: [20]u8 = undefined;
        hash160.hash(&pub_key, &h160);
        var fp: [4]u8 = undefined;
        @memcpy(&fp, h160[0..4]);
        return fp;
    }

    /// Neuter: converts a private extended key to its public counterpart (xprv -> xpub)
    pub fn neuter(self: *const ExtendedKey) ExtendedKey {
        if (!self.is_private) {
            return self.*;
        }
        const pub_key = self.getPublicKey();
        return ExtendedKey{
            .depth = self.depth,
            .parent_fingerprint = self.parent_fingerprint,
            .child_index = self.child_index,
            .chain_code = self.chain_code,
            .key_data = pub_key,
            .is_private = false,
        };
    }
};
