const std = @import("std");
const cfg = @import("config.zig");
const AddressType = cfg.AddressType;
const Rule = cfg.Rule;

// ═══════════════════════════════════════════════════════════════════════════
//  source/vanity/validator.zig — Pattern Validation for Address Types
// ═══════════════════════════════════════════════════════════════════════════

pub const ValidationError = error{
    InvalidBase58Char,
    InvalidBech32Char,
    InvalidHexChar,
    EmptyPattern,
    PatternTooLong,
};

/// Validate that a pattern is valid for the target address type
pub fn validatePattern(pattern: []const u8, addr_type: AddressType) ValidationError!void {
    if (pattern.len == 0) return error.EmptyPattern;
    if (pattern.len > 40) return error.PatternTooLong;

    switch (addr_type) {
        .btc_p2pkh, .btc_p2sh_p2wpkh => {
            // Base58 validation (No '0', 'O', 'I', 'l')
            for (pattern) |c| {
                if (!isBase58Char(c)) {
                    return error.InvalidBase58Char;
                }
            }
        },
        .btc_p2wpkh, .btc_p2tr => {
            // Bech32 / Bech32m charset: "qpzry9x8gf2tvdw0s3jn54khce6mua7l" (case-insensitive)
            for (pattern) |c| {
                if (!isBech32Char(c)) {
                    return error.InvalidBech32Char;
                }
            }
        },
        .eth => {
            // Hex validation (0-9, a-f, A-F)
            for (pattern) |c| {
                if (!isHexChar(c)) {
                    return error.InvalidHexChar;
                }
            }
        },
    }
}

/// Validate all rules in a configuration
pub fn validateRules(rules: []const Rule, addr_type: AddressType) ValidationError!void {
    for (rules) |rule| {
        try validatePattern(rule.pattern, addr_type);
    }
}

// ── Charset Helpers ────────────────────────────────────────────────────────

fn isBase58Char(c: u8) bool {
    // Base58 alphabet: 1-9, A-Z (no I, O), a-z (no l)
    if (c == '0' or c == 'O' or c == 'I' or c == 'l') return false;
    return (c >= '1' and c <= '9') or (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z');
}

fn isBech32Char(c: u8) bool {
    // Bech32 charset: qpzry9x8gf2tvdw0s3jn54khce6mua7l (case-insensitive)
    const lower = if (c >= 'A' and c <= 'Z') c + 32 else c;
    const charset = "qpzry9x8gf2tvdw0s3jn54khce6mua7l";
    return std.mem.indexOfScalar(u8, charset, lower) != null;
}

fn isHexChar(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
}
