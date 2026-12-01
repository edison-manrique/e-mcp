const std = @import("std");
pub const schnorr_mod = @import("schnorr.zig");

/// ═══════════════════════════════════════════════════════════════════════════
///  secp256k1-fast/schnorr/root.zig — Schnorr BIP-340 Module Public API
/// ═══════════════════════════════════════════════════════════════════════════
pub const Schnorr = schnorr_mod;
pub const Signature = schnorr_mod.Signature;
pub const KeyPair = schnorr_mod.KeyPair;
pub const Error = schnorr_mod.Error;

pub const taggedHash = schnorr_mod.taggedHash;
pub const liftX = schnorr_mod.liftX;
pub const modN = schnorr_mod.modN;
pub const keyPair = schnorr_mod.keyPair;
pub const publicKey = schnorr_mod.publicKey;
pub const sign = schnorr_mod.sign;
pub const verify = schnorr_mod.verify;

pub const TAG_AUX = schnorr_mod.TAG_AUX;
pub const TAG_NONCE = schnorr_mod.TAG_NONCE;
pub const TAG_CHALLENGE = schnorr_mod.TAG_CHALLENGE;
