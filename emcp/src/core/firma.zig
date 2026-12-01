// Firmas secp256k1 (Schnorr BIP-340) para el registro firmado de MCPs.
//
// El `registro.json` de cada MCP viaja junto a su binario
// (`<bin>.registro.json`) e incluye el sha256 del binario y, opcionalmente,
// `creador` + `firma`. La firma cubre SIEMPRE el mensaje canonico:
//
//     "mcp-registro/1\n" ++ nombre ++ "\n" ++ version ++ "\n" ++ bin_sha256
//
// (bytes UTF-8; separado por '\n'). Verificar la firma no requiere
// re-serializar el JSON: cualquier lenguaje puede reconstruir ese texto.
//
// Solo se acepta la firma si proviene del creador verificado embebido en el
// binario del servidor (opcion de build `-Dcreador`). El FIRMADO ES
// OBLIGATORIO: un registro sin firma valida se rechaza al registrar.
//
// Nota: la criptografia vive en la libreria `secp256k1-fast` del proyecto
// hermano mcp-crypto (import inyectado por build.zig como modulo `secp`).

const std = @import("std");
const secp = @import("secp");
const opts = @import("build_opts");

/// Clave publica secp256k1 del creador verificado: x-only (64 hex) o
/// comprimida (66 hex, prefijo 02/03). Se embebe en el binario.
pub const CREADOR_VERIFICADO: []const u8 = opts.creador_pubkey;

/// Esquema de firma aceptado por el verificador.
pub const ESQUEMA = "secp256k1-schnorr";

/// Cabecera versionada del mensaje firmado (permite cambiar de esquema).
pub const ETIQUETA = "mcp-registro/1";

const HEX = "0123456789abcdef";

fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn trim0x(s: []const u8) []const u8 {
    const t = std.mem.trim(u8, s, " \t\r\n");
    if (t.len >= 2 and t[0] == '0' and (t[1] == 'x' or t[1] == 'X')) return t[2..];
    return t;
}

/// Decodifica hex (ignora espacios y prefijo 0x opcional).
pub fn hexDecode(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    const t = trim0x(s);
    if (t.len % 2 != 0) return error.HexInvalido;
    const out = try alloc.alloc(u8, t.len / 2);
    for (out, 0..) |*b, i| {
        const hi = hexVal(t[2 * i]) orelse return error.HexInvalido;
        const lo = hexVal(t[2 * i + 1]) orelse return error.HexInvalido;
        b.* = (hi << 4) | lo;
    }
    return out;
}

/// Hex minusculas de `bytes` (longitud 2n).
pub fn hexEncode(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try alloc.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = HEX[b >> 4];
        out[i * 2 + 1] = HEX[b & 0x0f];
    }
    return out;
}

/// Clave publica x-only (32 B) desde x-only (64 hex) o comprimida (66 hex).
pub fn xonly(s: []const u8) ![32]u8 {
    var t = trim0x(s);
    if (t.len == 66) {
        if (!(t[0] == '0' and (t[1] == '2' or t[1] == '3'))) return error.PubkeyInvalida;
        t = t[2..];
    }
    if (t.len != 64) return error.PubkeyInvalida;
    var out: [32]u8 = undefined;
    for (0..32) |i| {
        const hi = hexVal(t[2 * i]) orelse return error.HexInvalido;
        const lo = hexVal(t[2 * i + 1]) orelse return error.HexInvalido;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

/// Mensaje canonico firmado (bytes UTF-8).
pub fn mensaje(alloc: std.mem.Allocator, nombre: []const u8, version: []const u8, bin_sha256: []const u8) ![]u8 {
    return std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}", .{ ETIQUETA, nombre, version, bin_sha256 });
}

/// Verifica una firma BIP-340 sobre `msg` con la pubkey x-only dada.
pub fn verificar(msg: []const u8, pub_x: *const [32]u8, sig: *const [64]u8) bool {
    return secp.schnorr.verify(msg, pub_x, secp.schnorr.Signature.fromBytes(sig));
}

/// Firma BIP-340 de `msg` con `secret` (32 B) y `aux` (32 B).
pub fn firmar(msg: []const u8, secret: *const [32]u8, aux: *const [32]u8) ![64]u8 {
    const s = try secp.schnorr.sign(msg, secret, aux);
    return s.toBytes();
}

/// Clave publica x-only (32 B) de una clave secreta de 32 B.
pub fn pubkeyXonly(secret: *const [32]u8) ![32]u8 {
    return secp.schnorr.publicKey(secret);
}

/// Clave publica comprimida (33 B: 02/03 + x) de una clave secreta de 32 B.
pub fn pubkeyComprimida(secret: *const [32]u8) ![33]u8 {
    const kp = try secp.schnorr.keyPair(secret);
    const aff = kp.pubkey_point.toAffine();
    var out: [33]u8 = undefined;
    out[0] = if (aff.y.isOdd()) 0x03 else 0x02;
    @memcpy(out[1..], &kp.pubkey);
    return out;
}

// ---------- tests ----------

const testing = std.testing;

test "xonly acepta x-only y comprimida" {
    const a = try xonly("778cAA53B4393AC467774D09497A87224BF9FAB6F6E68B23086497324D6FD117");
    const b = try xonly("02778CAA53B4393AC467774D09497A87224BF9FAB6F6E68B23086497324D6FD117");
    try testing.expectEqualSlices(u8, &a, &b);
    try testing.expectError(error.PubkeyInvalida, xonly("04" ++ "0000000000000000000000000000000000000000000000000000000000000000"));
    try testing.expectError(error.PubkeyInvalida, xonly("abcd"));
}

test "mensaje canonico" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const m = try mensaje(arena.allocator(), "mcp-x", "1.0.0", "deadbeef");
    try testing.expectEqualStrings("mcp-registro/1\nmcp-x\n1.0.0\ndeadbeef", m);
}

test "firmar + verificar y detecta manipulacion" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sb = try hexDecode(a, "0000000000000000000000000000000000000000000000000000000000000001");
    var secret: [32]u8 = undefined;
    @memcpy(&secret, sb[0..32]);
    const aux: [32]u8 = @splat(0);
    const msg = try mensaje(a, "mcp-x", "1.0.0", "aa");
    const pk = try pubkeyXonly(&secret);
    const sig = try firmar(msg, &secret, &aux);
    try testing.expect(verificar(msg, &pk, &sig));

    var mala = sig;
    mala[63] ^= 1;
    try testing.expect(!verificar(msg, &pk, &mala));
    const otra = try mensaje(a, "mcp-x", "1.0.1", "aa");
    try testing.expect(!verificar(otra, &pk, &sig));
}

test "vector BIP-340 #0 (secret=3, aux=0, msg=32 ceros)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sb = try hexDecode(a, "0000000000000000000000000000000000000000000000000000000000000003");
    var secret: [32]u8 = undefined;
    @memcpy(&secret, sb[0..32]);
    const aux: [32]u8 = @splat(0);
    const msg: [32]u8 = @splat(0);
    const pk = try pubkeyXonly(&secret);
    const pk_hex = try hexEncode(a, &pk);
    try testing.expectEqualStrings("f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9", pk_hex);
    const sig = try firmar(&msg, &secret, &aux);
    const sig_hex = try hexEncode(a, &sig);
    try testing.expectEqualStrings(
        "e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0",
        sig_hex,
    );
    try testing.expect(verificar(&msg, &pk, &sig));
}

test "la clave de creador embebida es valida" {
    _ = try xonly(CREADOR_VERIFICADO);
}
