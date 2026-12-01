// ═══════════════════════════════════════════════════════════════════════════
//  source/bip44/root.zig — BIP-44 Public API Entrypoint
// ═══════════════════════════════════════════════════════════════════════════

pub const bip44 = @import("bip44.zig");

pub const BIP44_PURPOSE = bip44.BIP44_PURPOSE;
pub const BIP49_PURPOSE = bip44.BIP49_PURPOSE;
pub const BIP84_PURPOSE = bip44.BIP84_PURPOSE;
pub const BIP86_PURPOSE = bip44.BIP86_PURPOSE;
pub const COIN_BTC = bip44.COIN_BTC;
pub const COIN_BTC_TESTNET = bip44.COIN_BTC_TESTNET;
pub const COIN_ETH = bip44.COIN_ETH;

pub const deriveLeafFromSeed = bip44.deriveLeafFromSeed;
pub const derivePrivkeyFromSeed = bip44.derivePrivkeyFromSeed;
pub const derivePubkeyFromSeed = bip44.derivePubkeyFromSeed;
pub const deriveDirectPubkeyFromSeed = bip44.deriveDirectPubkeyFromSeed;
pub const deriveLeafFromMnemonic = bip44.deriveLeafFromMnemonic;
pub const deriveAddressFromSeed = bip44.deriveAddressFromSeed;
pub const deriveAddressFromMnemonic = bip44.deriveAddressFromMnemonic;
