const std = @import("std");

// Conversion entre u64 / hex / decimal y limbs little-endian.
// Hex: "0x..." o "..." (mayus/minus, cualquier largo <= 64 digitos).
// Dec: "0".."2^256-1" (sin signo, sin espacios).

/// Limbs desde u64.
pub fn fromU64(val: u64) [4]u64 {
    return .{ val, 0, 0, 0 };
}

/// Nibble hex -> valor. -1 si invalido.
fn hexVal(c: u8) i8 {
    if (c >= '0' and c <= '9') return @intCast(c - '0');
    if (c >= 'a' and c <= 'f') return @intCast(c - 'a' + 10);
    if (c >= 'A' and c <= 'F') return @intCast(c - 'A' + 10);
    return -1;
}

/// Parsea hex a limbs. Acepta "0x" opcional. Error si vacio, >64 digitos o char invalido.
pub fn fromHex(s: []const u8) ![4]u64 {
    var t = s;
    if (t.len >= 2 and t[0] == '0' and (t[1] == 'x' or t[1] == 'X')) t = t[2..];
    if (t.len == 0 or t.len > 64) return error.Invalid;
    var limbs: [4]u64 = .{ 0, 0, 0, 0 };
    // Digerir de derecha a izquierda, 16 nibbles por limb.
    var limb: usize = 0;
    var shift: u7 = 0;
    var i: usize = t.len;
    while (i > 0) {
        i -= 1;
        const v = hexVal(t[i]);
        if (v < 0) return error.Invalid;
        limbs[limb] |= @as(u64, @intCast(v)) << @truncate(shift);
        shift += 4;
        if (shift == 64) {
            shift = 0;
            limb += 1;
        }
    }
    return limbs;
}

/// Parsea decimal a limbs (hasta 2^256-1). Error si vacio, no-digito u overflow.
pub fn fromDec(s: []const u8) ![4]u64 {
    if (s.len == 0) return error.Invalid;
    var limbs: [4]u64 = .{ 0, 0, 0, 0 };
    for (s) |c| {
        if (c < '0' or c > '9') return error.Invalid;
        // limbs = limbs * 10 + digito, con acarreo en u128.
        var carry: u64 = @as(u64, c - '0');
        var k: usize = 0;
        while (k < 4) : (k += 1) {
            const p: u128 = @as(u128, limbs[k]) * 10 + carry;
            limbs[k] = @truncate(p);
            carry = @truncate(p >> 64);
        }
        if (carry != 0) return error.Overflow;
    }
    return limbs;
}

/// Escribe hex minusculas con padding a 64 digitos en buf[64]. Devuelve buf.
pub fn toHex(limbs: [4]u64, buf: *[64]u8) []u8 {
    const hex = "0123456789abcdef";
    // Limb alto primero.
    var o: usize = 0;
    var li: usize = 4;
    while (li > 0) {
        li -= 1;
        var sh: u6 = 60;
        while (true) {
            buf[o] = hex[@truncate((limbs[li] >> sh) & 0xF)];
            o += 1;
            if (sh == 0) break;
            sh -= 4;
        }
    }
    return buf[0..64];
}

/// Divide limbs por d (u64), in-place (cociente), devuelve resto.
pub fn divModU64(limbs: *[4]u64, d: u64) u64 {
    var rem: u128 = 0;
    var i: usize = 4;
    while (i > 0) {
        i -= 1;
        const cur: u128 = (rem << 64) | limbs[i];
        limbs[i] = @truncate(cur / d);
        rem = cur % d;
    }
    return @truncate(rem);
}

/// Escribe decimal sin padding en buf (cap 78 digitos). Devuelve slice.
pub fn toDec(limbs: [4]u64, buf: *[78]u8) []u8 {
    var tmp = limbs;
    if (tmp[0] == 0 and tmp[1] == 0 and tmp[2] == 0 and tmp[3] == 0) {
        buf[0] = '0';
        return buf[0..1];
    }
    var o: usize = 78;
    while (!(tmp[0] == 0 and tmp[1] == 0 and tmp[2] == 0 and tmp[3] == 0)) {
        const r = divModU64(&tmp, 10);
        o -= 1;
        buf[o] = @intCast('0' + r);
    }
    return buf[o..78];
}

test "convert: hex roundtrip" {
    const l = try fromHex("0xFFFFFFFEFFFFFC2F");
    try std.testing.expect(l[0] == 0xFFFFFFFEFFFFFC2F and l[1] == 0);
    var buf: [64]u8 = undefined;
    const h = toHex(l, &buf);
    try std.testing.expect(h.len == 64);
    try std.testing.expect(std.mem.endsWith(u8, h, "fffffffefffffc2f"));
}

test "convert: dec roundtrip" {
    const l = try fromDec("115792089237316195423570985008687907853269984665640564039457584007913129639935");
    // 2^256-1 = 64 F en hex.
    var hbuf: [64]u8 = undefined;
    const h = toHex(l, &hbuf);
    for (h) |c| try std.testing.expect(c == 'f');
    var dbuf: [78]u8 = undefined;
    const d = toDec(l, &dbuf);
    try std.testing.expectEqualStrings("115792089237316195423570985008687907853269984665640564039457584007913129639935", d);
    // 0 y errores.
    const z = try fromDec("0");
    try std.testing.expect(z[0] == 0);
    try std.testing.expectError(error.Invalid, fromHex("0xzz"));
    try std.testing.expectError(error.Overflow, fromDec("115792089237316195423570985008687907853269984665640564039457584007913129639936"));
}
