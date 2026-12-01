// Registro (`registro.json`) de un MCP (ver DEVELOPER.md §3).
//
// Es el JSON que cada MCP expone junto a su binario (`<bin>.registro.json`)
// y que `emcp` usa para registrar: identidad (nombre/version/...) y
// el sha256 del binario; opcionalmente `creador` + `firma`.
//
// Tambien parsea la salida de `<bin> --registro`, que es el mismo objeto sin
// `bin`/`bin_sha256`/`creador`/`firma` (lo usa `--generar-registro`).
//
// Parseo tolerante + utilidades de identidad (nombre, hash).

const std = @import("std");

pub const Datos = struct {
    nombre: []const u8 = "",
    version: []const u8 = "",
    descripcion: []const u8 = "",
    tipo: []const u8 = "mcp",
    protocolo: []const u8 = "",
    comandos: []const []const u8 = &.{},
    /// Nombre del archivo del binario (ej. "world-time.exe"). Informativo.
    bin: []const u8 = "",
    /// sha256 del binario (hex, 64). Obligatorio para registrar.
    bin_sha256: []const u8 = "",
    /// Clave publica del firmante: x-only (64 hex) o comprimida (66 hex).
    creador: []const u8 = "",
    /// Firma BIP-340 (128 hex = 64 bytes). Opcional.
    firma: []const u8 = "",
    /// Esquema de firma; por defecto `firma.ESQUEMA`.
    firma_algo: []const u8 = "",
};

fn campo(o: std.json.ObjectMap, k: []const u8) ?[]const u8 {
    const v = o.get(k) orelse return null;
    if (v != .string) return null;
    return v.string;
}

/// Parseo tolerante: null si `texto` no es un objeto JSON.
/// Los slices apuntan a memoria del `arena` (que debe sobrevivir su uso).
pub fn parsear(arena: std.mem.Allocator, texto: []const u8) ?Datos {
    const parsed = std.json.parseFromSlice(std.json.Value, arena, texto, .{}) catch return null;
    const v = parsed.value;
    if (v != .object) return null;
    const o = v.object;

    var cmds: std.ArrayList([]const u8) = .empty;
    if (o.get("comandos")) |cv| {
        if (cv == .array) {
            for (cv.array.items) |it| {
                if (it == .string) cmds.append(arena, it.string) catch {};
            }
        }
    }
    return .{
        .nombre = campo(o, "nombre") orelse "",
        .version = campo(o, "version") orelse "",
        .descripcion = campo(o, "descripcion") orelse "",
        .tipo = campo(o, "tipo") orelse "mcp",
        .protocolo = campo(o, "protocolo") orelse "",
        .comandos = cmds.items,
        .bin = campo(o, "bin") orelse "",
        .bin_sha256 = campo(o, "bin_sha256") orelse "",
        .creador = campo(o, "creador") orelse "",
        .firma = campo(o, "firma") orelse "",
        .firma_algo = campo(o, "firma_algo") orelse "",
    };
}

/// Ruta del `registro.json` hermano del binario: `<bin>.registro.json`.
pub fn rutaRegistro(arena: std.mem.Allocator, bin_path: []const u8) ![]u8 {
    return std.fmt.allocPrint(arena, "{s}.registro.json", .{bin_path});
}

/// `^[a-z0-9][a-z0-9-]{0,30}$`: minusculas, digitos y guion; sin rutas.
pub fn nombreValido(s: []const u8) bool {
    if (s.len == 0 or s.len > 31) return false;
    const c0 = s[0];
    if (!(std.ascii.isLower(c0) or std.ascii.isDigit(c0))) return false;
    for (s) |c| {
        if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-')) return false;
    }
    return true;
}

/// Deriva un nombre seguro a partir de un texto libre (serverInfo.name,
/// basename de URL). Vacio si no queda nada utilizable.
pub fn sanear(arena: std.mem.Allocator, raw: []const u8) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (raw) |c| {
        const lc = std.ascii.toLower(c);
        if (std.ascii.isLower(lc) or std.ascii.isDigit(lc) or lc == '-') {
            out.append(arena, lc) catch {};
        } else {
            // Separador u otro caracter: se vuelve '-' para no fundir palabras.
            out.append(arena, '-') catch {};
        }
    }
    var s = out.items;
    if (s.len > 31) s = s[0..31];
    var i: usize = 0;
    while (i < s.len and s[i] == '-') i += 1;
    s = s[i..];
    if (s.len == 0) return "";
    // Un nombre que empieza con digito es valido segun nombreValido.
    return s;
}

pub fn sha256Hex(arena: std.mem.Allocator, data: []const u8) ![]u8 {
    var d: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &d, .{});
    const hex = std.fmt.bytesToHex(&d, .lower);
    return arena.dupe(u8, &hex);
}

test "parsear un registro.json completo" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const txt =
        "{\"registro\":1,\"nombre\":\"mcp-time\",\"version\":\"3.0.0\"," ++
        "\"descripcion\":\"Hora.\",\"tipo\":\"mcp\",\"protocolo\":\"2024-11-05\"," ++
        "\"comandos\":[\"time\",\"fecha\"],\"bin\":\"world-time.exe\"," ++
        "\"bin_sha256\":\"aa\",\"creador\":\"02ab\",\"firma\":\"bb\",\"firma_algo\":\"secp256k1-schnorr\"}";
    const d = parsear(arena.allocator(), txt).?;
    try t.expectEqualStrings("mcp-time", d.nombre);
    try t.expectEqualStrings("3.0.0", d.version);
    try t.expectEqual(@as(usize, 2), d.comandos.len);
    try t.expectEqualStrings("world-time.exe", d.bin);
    try t.expectEqualStrings("aa", d.bin_sha256);
    try t.expectEqualStrings("bb", d.firma);
    try t.expect(parsear(arena.allocator(), "no-json") == null);
}

test "parsear la salida de --registro (sin hash)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const txt = "{\"registro\":1,\"nombre\":\"mcp-x\",\"version\":\"1.0.0\",\"comandos\":[\"a\"]}";
    const d = parsear(arena.allocator(), txt).?;
    try t.expectEqualStrings("mcp-x", d.nombre);
    try t.expectEqualStrings("", d.bin_sha256);
    try t.expectEqual(@as(usize, 1), d.comandos.len);
}

test "nombreValido y sanear" {
    const t = std.testing;
    try t.expect(nombreValido("mcp-time"));
    try t.expect(nombreValido("mcp1"));
    try t.expect(!nombreValido(""));
    try t.expect(!nombreValido("MCP"));
    try t.expect(!nombreValido("-x"));
    try t.expect(!nombreValido("a b"));
    try t.expect(!nombreValido("../evil"));
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectEqualStrings("mcp-x", sanear(arena.allocator(), "MCP/X"));
    try t.expectEqualStrings("", sanear(arena.allocator(), "..."));
}

test "rutaRegistro y sha256Hex" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const r = try rutaRegistro(arena.allocator(), "mcps/x/bin.exe");
    try t.expectEqualStrings("mcps/x/bin.exe.registro.json", r);
    const h = try sha256Hex(arena.allocator(), "abc");
    try t.expectEqualStrings("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", h);
}
