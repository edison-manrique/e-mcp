// Utilidades hex/decimal y puentes con BigInt256. Puro: sin IO.
// Errores devueltos ∈ errs.Error para que los handlers los traduzcan.

const std = @import("std");
const secp = @import("secp");

const BigInt256 = secp.BigInt256;

pub fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

const HEX_LO = "0123456789abcdef";

pub fn trim0x(s: []const u8) []const u8 {
    if (s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) return s[2..];
    return s;
}

pub fn isAllHex(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (hexVal(c) == null) return false;
    return true;
}

pub fn isAllDigit(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (c < '0' or c > '9') return false;
    return true;
}

/// Hex flexible (par, impar, con o sin 0x, ≤64) rellenado a 32 bytes por la izquierda.
pub fn parseBytes32Flex(s: []const u8) ![32]u8 {
    const t = trim0x(std.mem.trim(u8, s, " \t\r\n"));
    if (t.len == 0 or t.len > 64) return error.LongitudInvalida;
    var out: [32]u8 = @splat(0);
    // Para longitud impar se antepone un nibble 0 virtual.
    const pad: usize = t.len % 2;
    const off = 32 - (t.len + pad) / 2;
    for (t, 0..) |c, i| {
        const n = hexVal(c) orelse return error.HexInvalido;
        const j = i + pad;
        const bi = off + j / 2;
        if (j % 2 == 0) out[bi] |= n << 4 else out[bi] |= n;
    }
    return out;
}

/// Hex exacto de 32 bytes (64 dígitos, opcional 0x).
pub fn parse32(s: []const u8) ![32]u8 {
    const t = trim0x(s);
    if (t.len != 64) return error.LongitudInvalida;
    var out: [32]u8 = undefined;
    for (0..32) |i| {
        const hi = hexVal(t[2 * i]) orelse return error.HexInvalido;
        const lo = hexVal(t[2 * i + 1]) orelse return error.HexInvalido;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

/// Decimal (hasta 78 dígitos, sin signo) -> 32 bytes big-endian.
pub fn decToBytes(input: []const u8, out: *[32]u8) !void {
    @memset(out, 0);
    const t = std.mem.trim(u8, input, " \t\r\n");
    if (t.len == 0 or t.len > 78) return error.DecimalInvalido;
    for (t) |c| {
        if (c < '0' or c > '9') return error.DecimalInvalido;
        var carry: u16 = @as(u16, c - '0');
        var i: usize = 32;
        while (i > 0) {
            i -= 1;
            const v: u16 = @as(u16, out[i]) * 10 + carry;
            out[i] = @truncate(v);
            carry = v >> 8;
        }
        if (carry != 0) return error.DecimalInvalido; // > 2^256-1
    }
}

pub fn bytesToHexInto(b: []const u8, out: []u8) []u8 {
    const n = @min(b.len, out.len / 2);
    for (0..n) |i| {
        out[2 * i] = HEX_LO[b[i] >> 4];
        out[2 * i + 1] = HEX_LO[b[i] & 0x0f];
    }
    return out[0 .. n * 2];
}

/// 32 bytes -> decimal sin ceros a la izquierda.
pub fn bytesToDecInto(b: *const [32]u8, out: *[78]u8) []u8 {
    var tmp: [32]u8 = b.*;
    var rev: [78]u8 = undefined;
    var n: usize = 0;
    var nonzero = false;
    for (tmp) |x| {
        if (x != 0) {
            nonzero = true;
            break;
        }
    }
    if (!nonzero) {
        out[0] = '0';
        return out[0..1];
    }
    while (true) {
        var rem: u16 = 0;
        var allz = true;
        for (0..32) |i| {
            const cur: u32 = (@as(u32, rem) << 8) | tmp[i];
            tmp[i] = @intCast(cur / 10);
            rem = @intCast(cur % 10);
            if (tmp[i] != 0) allz = false;
        }
        rev[n] = '0' + @as(u8, @intCast(rem));
        n += 1;
        if (allz) break;
    }
    for (0..n) |i| out[i] = rev[n - 1 - i];
    return out[0..n];
}

/// Texto -> BigInt256. Si solo contiene dígitos 0-9 se lee como DECIMAL;
/// en otro caso, como hex (≤64 dígitos, prefijo 0x opcional).
/// Un valor hex solo-numérico debe llevar `0x` para no leerse como decimal.
pub fn parseBigIntAny(s: []const u8) !BigInt256 {
    const t = std.mem.trim(u8, s, " \t\r\n");
    if (t.len == 0) return error.LongitudInvalida;
    if (isAllDigit(t)) {
        var b: [32]u8 = undefined;
        try decToBytes(t, &b);
        return BigInt256.fromBytes(&b);
    }
    const u = trim0x(t);
    if (u.len == 0 or u.len > 64 or !isAllHex(u)) return error.HexInvalido;
    var b: [32]u8 = @splat(0);
    const pad: usize = u.len % 2;
    const off = 32 - (u.len + pad) / 2;
    for (u, 0..) |c, i| {
        const n = hexVal(c).?;
        const j = i + pad;
        const bi = off + j / 2;
        if (j % 2 == 0) b[bi] |= n << 4 else b[bi] |= n;
    }
    return BigInt256.fromBytes(&b);
}

/// BigInt256 -> hex sin ceros a la izquierda (mínimo "0").
pub fn bigToHexTrim(b: BigInt256, out: *[64]u8) []u8 {
    var raw: [32]u8 = undefined;
    b.toBytes(&raw);
    _ = bytesToHexInto(raw[0..], out[0..]);
    return trimHex(out[0..64]);
}

pub fn trimHex(hex: []u8) []u8 {
    var i: usize = 0;
    while (i + 1 < hex.len and hex[i] == '0') i += 1;
    return hex[i..];
}

// ---------- tests ----------

test "parseBytes32Flex: par, impar y 0x" {
    var dec: [78]u8 = undefined;
    const a = try parseBytes32Flex("f4240");
    try std.testing.expectEqualStrings("1000000", bytesToDecInto(&a, &dec));
    const b = try parseBytes32Flex("0x01");
    try std.testing.expectEqualStrings("1", bytesToDecInto(&b, &dec));
    const c = try parseBytes32Flex("ff");
    try std.testing.expectEqualStrings("255", bytesToDecInto(&c, &dec));
}

test "decToBytes y bytesToDecInto son inversas" {
    var b: [32]u8 = undefined;
    try decToBytes("16000000", &b);
    var dec: [78]u8 = undefined;
    try std.testing.expectEqualStrings("16000000", bytesToDecInto(&b, &dec));
}

test "parse32 exige 64 digitos" {
    try std.testing.expectError(error.LongitudInvalida, parse32("ab"));
    const a = try parse32("0000000000000000000000000000000000000000000000000000000000000001");
    var dec: [78]u8 = undefined;
    try std.testing.expectEqualStrings("1", bytesToDecInto(&a, &dec));
}

test "bigToHexTrim quita ceros a la izquierda" {
    var out: [64]u8 = undefined;
    try std.testing.expectEqualStrings("f4240", bigToHexTrim(try parseBigIntAny("f4240"), &out));
    try std.testing.expectEqualStrings("0", bigToHexTrim(try parseBigIntAny("0"), &out));
}

test "parseBigIntAny acepta decimal y hex" {
    var out: [64]u8 = undefined;
    try std.testing.expectEqualStrings("f4240", bigToHexTrim(try parseBigIntAny("1000000"), &out));
    try std.testing.expectEqualStrings("f4240", bigToHexTrim(try parseBigIntAny("0xf4240"), &out));
}
