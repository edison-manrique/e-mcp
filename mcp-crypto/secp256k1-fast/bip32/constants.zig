// ═══════════════════════════════════════════════════════════════════════════
//  source/bip32/constants.zig — BIP-32 Constants and Versions
// ═══════════════════════════════════════════════════════════════════════════

pub const HARDENED_OFFSET: u32 = 0x80000000;
pub const BITCOIN_SEED = "Bitcoin seed";

// Standard Version Bytes (4 bytes each)
pub const VER_XPUB_MAINNET = [4]u8{ 0x04, 0x88, 0xB2, 0x1E };
pub const VER_XPRV_MAINNET = [4]u8{ 0x04, 0x88, 0xAD, 0xE4 };

pub const VER_TPUB_TESTNET = [4]u8{ 0x04, 0x35, 0x87, 0xCF };
pub const VER_TPRV_TESTNET = [4]u8{ 0x04, 0x35, 0x83, 0x94 };

// BIP-49 (P2WPKH-in-P2SH)
pub const VER_YPUB_MAINNET = [4]u8{ 0x04, 0x9D, 0x7E, 0xC2 };
pub const VER_YPRV_MAINNET = [4]u8{ 0x04, 0x9D, 0x78, 0x78 };

// BIP-84 (Native SegWit P2WPKH)
pub const VER_ZPUB_MAINNET = [4]u8{ 0x04, 0xB2, 0x47, 0x46 };
pub const VER_ZPRV_MAINNET = [4]u8{ 0x04, 0xB2, 0x43, 0x0C };

pub const Error = error{
    InvalidSeedLength,
    InvalidKey,
    InvalidLength,
    HardenedFromPublic,
    InvalidPath,
    InvalidChild,
    NotPrivateKey,
    InvalidVersion,
    InvalidEncoding,
    OutputBufferTooSmall,
};
