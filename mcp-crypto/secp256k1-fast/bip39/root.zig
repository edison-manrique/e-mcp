// ═══════════════════════════════════════════════════════════════════════════
//  source/bip39/root.zig — BIP-39 Public API Entrypoint
//
//  Idiomas: inglés (`en`, por defecto / compatibilidad) y español (`es`).
//  La API sin sufijo usa inglés; las funciones `*Lang` reciben un `Lang`.
//  `mnemonicToSeed` no depende del idioma (PBKDF2 sobre los bytes NFKD).
// ═══════════════════════════════════════════════════════════════════════════

pub const wordlist_en = @import("wordlist_en.zig");
pub const wordlist_es = @import("wordlist_es.zig");

/// Compatibilidad: la wordlist por defecto sigue siendo la inglesa.
pub const wordlist = wordlist_en;

pub const bip39 = @import("bip39.zig");

/// Idioma de la wordlist BIP-39.
pub const Lang = enum { en, es };

/// Módulo wordlist de un idioma (para APIs que lo piden en comptime).
pub fn wordlistFor(lang: Lang) type {
    return switch (lang) {
        .en => wordlist_en,
        .es => wordlist_es,
    };
}

// ---------- API inglesa (compatibilidad) ----------

pub fn entropyToMnemonic(entropy: []const u8, out_buf: []u8) Error![]u8 {
    return bip39.entropyToMnemonic(wordlist_en, entropy, out_buf);
}

pub fn mnemonicToEntropy(mnemonic: []const u8, out_entropy: []u8) Error![]u8 {
    return bip39.mnemonicToEntropy(wordlist_en, mnemonic, out_entropy);
}

pub const mnemonicToSeed = bip39.mnemonicToSeed;

pub fn validateMnemonic(mnemonic: []const u8) bool {
    return bip39.validateMnemonic(wordlist_en, mnemonic);
}

// ---------- API por idioma ----------

pub fn entropyToMnemonicLang(lang: Lang, entropy: []const u8, out_buf: []u8) Error![]u8 {
    return switch (lang) {
        .en => bip39.entropyToMnemonic(wordlist_en, entropy, out_buf),
        .es => bip39.entropyToMnemonic(wordlist_es, entropy, out_buf),
    };
}

pub fn mnemonicToEntropyLang(lang: Lang, mnemonic: []const u8, out_entropy: []u8) Error![]u8 {
    return switch (lang) {
        .en => bip39.mnemonicToEntropy(wordlist_en, mnemonic, out_entropy),
        .es => bip39.mnemonicToEntropy(wordlist_es, mnemonic, out_entropy),
    };
}

pub fn validateMnemonicLang(lang: Lang, mnemonic: []const u8) bool {
    return switch (lang) {
        .en => bip39.validateMnemonic(wordlist_en, mnemonic),
        .es => bip39.validateMnemonic(wordlist_es, mnemonic),
    };
}

// ---------- Palabras ----------

pub const Error = bip39.Error;

pub fn findWord(word: []const u8) ?u11 {
    return wordlist_en.findWord(word);
}

pub fn getWord(index: u11) []const u8 {
    return wordlist_en.getWord(index);
}

pub fn findWordLang(lang: Lang, word: []const u8) ?u11 {
    return switch (lang) {
        .en => wordlist_en.findWord(word),
        .es => wordlist_es.findWord(word),
    };
}

pub fn getWordLang(lang: Lang, index: u11) []const u8 {
    return switch (lang) {
        .en => wordlist_en.getWord(index),
        .es => wordlist_es.getWord(index),
    };
}

pub const WORDS = wordlist_en.WORDS;
pub const WORDS_ES = wordlist_es.WORDS;
