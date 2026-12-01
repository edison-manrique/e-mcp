// ═══════════════════════════════════════════════════════════════════════════
//  source/bip32/root.zig — BIP-32 Public API Entrypoint
// ═══════════════════════════════════════════════════════════════════════════

pub const constants = @import("constants.zig");
pub const xkey = @import("xkey.zig");
pub const ckd = @import("ckd.zig");
pub const path = @import("path.zig");
pub const serialize = @import("serialize.zig");

pub const ExtendedKey = xkey.ExtendedKey;
pub const HARDENED_OFFSET = constants.HARDENED_OFFSET;
pub const BITCOIN_SEED = constants.BITCOIN_SEED;
pub const Error = constants.Error;

pub const fromSeed = ckd.fromSeed;
pub const ckdPriv = ckd.ckdPriv;
pub const ckdPub = ckd.ckdPub;
pub const derive = ckd.derive;

pub const derivePath = path.derivePath;
pub const deriveAccount = path.deriveAccount;
pub const deriveAddress = path.deriveAddress;

pub const serializeXpub = serialize.serializeXpub;
pub const serializeXprv = serialize.serializeXprv;
pub const serializeRaw = serialize.serializeRaw;
pub const deserialize = serialize.deserialize;
