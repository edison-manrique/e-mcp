// Verificación BIP-39 multi-idioma.
//
// Los vectores en español fueron generados con la librería de referencia
// `mnemonic` (Python) y su wordlist coincide byte a byte con la oficial
// (sha256 46846a5a…). Cada vector fija: entropía -> frase (bytes NFKD exactos)
// y frase -> seed (PBKDF2 con passphrase "TREZOR").

const std = @import("std");
const b39 = @import("root.zig");

fn hexVal(c: u8) u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => unreachable,
    };
}

fn unhex(out: []u8, s: []const u8) []u8 {
    const n = s.len / 2;
    for (0..n) |i| {
        out[i] = (hexVal(s[2 * i]) << 4) | hexVal(s[2 * i + 1]);
    }
    return out[0..n];
}

fn joinWords(lang: b39.Lang, indices: []const u11, out: []u8) ![]const u8 {
    var pos: usize = 0;
    for (indices, 0..) |idx, k| {
        if (k > 0) {
            out[pos] = ' ';
            pos += 1;
        }
        const w = b39.getWordLang(lang, idx);
        if (pos + w.len > out.len) return error.OutputBufferTooSmall;
        @memcpy(out[pos..][0..w.len], w);
        pos += w.len;
    }
    return out[0..pos];
}

/// ent_hex -> mnem_hex (bytes exactos) -> seed_hex, más ida y vuelta.
fn expectVector(
    comptime lang: b39.Lang,
    comptime ent_hex: []const u8,
    comptime mnem_hex: []const u8,
    comptime seed_hex: []const u8,
) !void {
    var ent_buf: [32]u8 = undefined;
    const ent = unhex(&ent_buf, ent_hex);

    var m_buf: [384]u8 = undefined;
    const mnem = try b39.entropyToMnemonicLang(lang, ent, &m_buf);

    var exp_buf: [384]u8 = undefined;
    const exp = unhex(&exp_buf, mnem_hex);
    try std.testing.expectEqualSlices(u8, exp, mnem);

    // Ida y vuelta: la entropía decodificada coincide.
    var back_buf: [32]u8 = undefined;
    const back = try b39.mnemonicToEntropyLang(lang, mnem, &back_buf);
    try std.testing.expectEqualSlices(u8, ent, back);
    try std.testing.expect(b39.validateMnemonicLang(lang, mnem));

    // Seed con passphrase "TREZOR" (PBKDF2-HMAC-SHA512).
    var seed: [64]u8 = undefined;
    b39.mnemonicToSeed(mnem, "TREZOR", &seed);
    var exp_seed_buf: [64]u8 = undefined;
    const exp_seed = unhex(&exp_seed_buf, seed_hex);
    try std.testing.expectEqualSlices(u8, exp_seed, &seed);
}

test "es: vector cero16 (12 palabras)" {
    try expectVector(
        .es,
        "00000000000000000000000000000000",
        "61cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f206162696572746f",
        "29a2ee16de47d07025de37e7d9c596869439f9bcd26a702d2bae64db2bf0f68383841c5444b5b3bd39dd720d2ebe59969e110e5955c8e6d32c6c3294fd87439b",
    );
}

test "es: vector sec16 (12 palabras)" {
    try expectVector(
        .es,
        "000102030405060708090a0b0c0d0e0f",
        "61cc816261636f2061cc816c62756d206c69cc81717569646f2061cc816c62756d20657370756d612061637564697220626f6c65726f20626f7371756520616d616e74652067616974612064696374617220626f6361",
        "f4a6a1e18445ed556bf9bfc4c574d8d45906132a1dd4bf1f548e4de1678f0ed0fca00782d52ca7081dd096c8693ae18f21588885c337b5edea73d4a882186b21",
    );
}

test "es: vector a5_20 (15 palabras)" {
    try expectVector(
        .es,
        "a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5",
        "6f7267756c6c6f2063617a6f206861cc8162696c20656d6275646f2066696e676972207361706f206d7573656f20706972617461206f7267756c6c6f2063617a6f206861cc8162696c20656d6275646f2066696e676972207361706f206d7563686f",
        "0b30a4abee9692f2faf3fd658787a21bbc4750021d7ae508bdf14a15b227b2be8f4134a5e599a6d27a4886ae1802891fa1eaab2342b4d2e87739c2beed96011b",
    );
}

test "es: vector cero32 (24 palabras)" {
    try expectVector(
        .es,
        "0000000000000000000000000000000000000000000000000000000000000000",
        "61cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f2061cc816261636f20616e636c61",
        "f600536eca941ed937318828e9ebab24b3b571558250e7a8342fc3cf16c458b2d7b36c36155a86cc308f7bef6d87b05d5dbe347f1a83c3dfbabd89e9c45b7883",
    );
}

test "es: vector rnd32 (24 palabras)" {
    try expectVector(
        .es,
        "f555c1cfa4711ebb12f410b7f19a039ad6510e9158f24459bfd3faa2659724f1",
        "76616c6f7220706563686f20696e747569722065637561646f722061cc81726561206672616e6a6120656d70656ecc836f206c6c6567617220706f6c6c6f206d656e7465206c69736f20636f6a6f20676f6d61206d616d757420646976696e6f20626963686f2064696c656d612072756269cc812076616c652076616c6f7220636164656e6120726f6365206d6f73636120626f6c61",
        "3565db245a81a99055904fb784822796b8c2dfbf304336ddd7d1e1a7f298f7a2ec00f049d9bd88f11e836ad2887b253c460ba26745617de85e96918fc54e2a9e",
    );
}

test "en: vector oficial cero16 (sigue intacto)" {
    const ent: [16]u8 = @splat(0);
    var m_buf: [384]u8 = undefined;
    const mnem = try b39.entropyToMnemonicLang(.en, &ent, &m_buf);
    try std.testing.expectEqualStrings(
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about",
        mnem,
    );

    var seed: [64]u8 = undefined;
    b39.mnemonicToSeed(mnem, "TREZOR", &seed);
    var seed_buf: [64]u8 = undefined;
    const exp = unhex(&seed_buf, "c55257c360c07c72029aebc1b53c05ed0362ada38ead3e3e9efa3708e53495531f09a6987599d18264c1e1c92f2cf141630c7a3c4ab7c81b2f001698e7463b04");
    try std.testing.expectEqualSlices(u8, exp, &seed);
}

test "es: palabras base (findWord/getWord)" {
    // "ábaco" en NFKD, sin depender de la normalización del editor.
    const abaco = "a\xcc\x81baco";
    try std.testing.expectEqual(@as(?u11, 0), b39.findWordLang(.es, abaco));
    try std.testing.expectEqualStrings(abaco, b39.getWordLang(.es, 0));
    try std.testing.expectEqual(@as(?u11, 2047), b39.findWordLang(.es, b39.getWordLang(.es, 2047)));
    try std.testing.expect(b39.findWordLang(.es, "abandon") == null);
    try std.testing.expectEqual(@as(?u11, 0), b39.findWordLang(.en, "abandon"));
}

test "es: no se valida con la wordlist inglesa" {
    var m_buf: [384]u8 = undefined;
    const idxs = [_]u11{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3 }; // ábaco... + abierto (checksum válido)
    const mnem = try joinWords(.es, &idxs, &m_buf);
    try std.testing.expect(b39.validateMnemonicLang(.es, mnem));
    try std.testing.expect(!b39.validateMnemonicLang(.en, mnem));
}

test "es: checksum invalido" {
    var m_buf: [384]u8 = undefined;
    // 11 ábaco + abdomen: la última palabra debería ser "abierto" (índice 3).
    const idxs = [_]u11{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };
    const mnem = try joinWords(.es, &idxs, &m_buf);
    try std.testing.expect(!b39.validateMnemonicLang(.es, mnem));
}
