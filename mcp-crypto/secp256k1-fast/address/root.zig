// ═══════════════════════════════════════════════════════════════════════════
//  source/address/root.zig — Address Derivation Public API
// ═══════════════════════════════════════════════════════════════════════════

pub const base58 = @import("base58.zig");
pub const bech32 = @import("bech32.zig");
pub const btc = @import("btc.zig");
pub const eth = @import("eth.zig");

pub const p2pkh = btc.p2pkh;
pub const p2sh_p2wpkh = btc.p2sh_p2wpkh;
pub const p2wpkh = btc.p2wpkh;
pub const p2tr = btc.p2tr;
pub const ethAddress = eth.ethAddress;
