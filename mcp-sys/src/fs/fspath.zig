// Rutas y globs: guardas de path, normalizacion y glob chico.
// Fase 3 (modularizacion): extraido de fstool.zig.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const fstool = @import("fstool.zig");

const MAX_PATH_LEN = fstool.MAX_PATH_LEN;

pub fn checkPath(path: []const u8) !void {
    if (path.len == 0) return error.PathVacio;
    if (path.len > MAX_PATH_LEN) return error.MuyLargo;
    if (std.mem.indexOfScalar(u8, path, 0) != null) return error.PathInvalido;
}

// Normaliza los separadores a los NATIVOS del SO, para que la misma ruta
// funcione escrita con '/' o con '\' en cualquier plataforma (ej.
// "src\main.zig" en Linux, o "src/main.zig" en Windows). Devuelve `p` si
// no hay nada que cambiar; si no, una copia del texto en `a`.
pub fn normPath(a: std.mem.Allocator, p: []const u8) ![]const u8 {
    const malo: u8 = if (builtin.os.tag == .windows) '/' else '\\';
    const bueno: u8 = if (builtin.os.tag == .windows) '\\' else '/';
    if (std.mem.indexOfScalar(u8, p, malo) == null) return p;
    const b = try a.dupe(u8, p);
    for (b) |*c| {
        if (c.* == malo) c.* = bueno;
    }
    return b;
}

// Valida cwd de exec/job antes de spawnear (no solo longitud).
pub fn checkCwd(io: Io, cwd: ?[]const u8) !void {
    const d = cwd orelse return;
    if (d.len == 0) return;
    if (d.len > MAX_PATH_LEN) return error.MuyLargo;
    const st = statUno(io, d) catch |e| {
        if (e == error.FileNotFound) return error.CwdNoExiste;
        return e;
    };
    if (st.kind != .directory) return error.CwdNoExiste;
}

// ¿El texto es UTF-8 válido? (para no emitir JSON inválido).
pub fn esUtf8(s: []const u8) bool {
    return std.unicode.utf8ValidateSlice(s);
}

// Guarda para borrados: rechaza raíces y cualquier componente "..".
pub fn checkRmSafe(path: []const u8) !void {
    try checkPath(path);
    const t = std.mem.trim(u8, path, " \t/\\");
    if (t.len == 0) return error.RutaPeligrosa;
    if (std.mem.eql(u8, t, ".") or std.mem.eql(u8, t, "..")) return error.RutaPeligrosa;
    if (t.len == 2 and t[1] == ':') return error.RutaPeligrosa; // "C:"
    if (t.len == 3 and t[1] == ':' and (t[2] == '/' or t[2] == '\\')) return error.RutaPeligrosa; // "C:/"
    var it = std.mem.splitAny(u8, t, "/\\");
    while (it.next()) |comp| {
        if (std.mem.eql(u8, comp, "..")) return error.RutaPeligrosa;
    }
}

// Abre en solo lectura (absoluto o relativo al cwd).
pub fn openRO(io: Io, path: []const u8) !Io.File {
    if (std.fs.path.isAbsolute(path)) return try Io.Dir.openFileAbsolute(io, path, .{});
    return try Io.Dir.cwd().openFile(io, path, .{});
}

// stat de una ruta (compartido por fsio/fssearch/fsdir).
pub fn statUno(io: Io, path: []const u8) !Io.File.Stat {
    try checkPath(path);
    var f = try openRO(io, path);
    defer f.close(io);
    return try f.stat(io);
}

// ---------- Glob ----------
pub fn globMatch(patron: []const u8, s: []const u8) bool {
    var px: usize = 0;
    var sx: usize = 0;
    var star: ?usize = null;
    var mark: usize = 0;
    while (sx < s.len) {
        if (px < patron.len and (patron[px] == '?' or baja(patron[px]) == baja(s[sx]))) {
            px += 1;
            sx += 1;
        } else if (px < patron.len and patron[px] == '*') {
            star = px;
            mark = sx;
            px += 1;
        } else if (star != null) {
            px = star.? + 1;
            mark += 1;
            sx = mark;
        } else return false;
    }
    while (px < patron.len and patron[px] == '*') px += 1;
    return px == patron.len;
}

pub fn baja(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

// ---------- Tests (los corre `zig build test`) ----------

test "glob: * y ?" {
    const t = std.testing;
    try t.expect(globMatch("*.zig", "main.zig"));
    try t.expect(globMatch("*.zig", "MAIN.ZIG")); // insensible a mayúsculas
    try t.expect(!globMatch("*.zig", "main.txt"));
    try t.expect(globMatch("a?c", "abc"));
    try t.expect(!globMatch("a?c", "ac"));
    try t.expect(globMatch("*", "loquesea.txt"));
    try t.expect(globMatch("a*b", "aXXXb"));
    try t.expect(!globMatch("a*b", "aXXXc"));
}

test "rm: rechaza raíces y .." {
    const t = std.testing;
    try t.expectError(error.RutaPeligrosa, checkRmSafe("/"));
    try t.expectError(error.RutaPeligrosa, checkRmSafe("C:\\"));
    try t.expectError(error.RutaPeligrosa, checkRmSafe("C:"));
    try t.expectError(error.RutaPeligrosa, checkRmSafe("a/../b"));
    try t.expectError(error.RutaPeligrosa, checkRmSafe(".."));
    try checkRmSafe("docs/nota.txt"); // válida no falla
}

test "normPath: separadores nativos (acepta \\ y /)" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    if (builtin.os.tag == .windows) {
        try t.expectEqualStrings("a\\b\\c", try normPath(a, "a/b/c"));
        try t.expectEqualStrings("a\\b", try normPath(a, "a\\b")); // ya nativa
        try t.expectEqualStrings("C:\\x", try normPath(a, "C:/x"));
    } else {
        try t.expectEqualStrings("a/b/c", try normPath(a, "a\\b\\c"));
        try t.expectEqualStrings("a/b", try normPath(a, "a/b")); // ya nativa
        try t.expectEqualStrings("/usr/x", try normPath(a, "/usr/x"));
    }
}

test "esUtf8: acepta UTF-8 y rechaza bytes sueltos" {
    const t = std.testing;
    try t.expect(esUtf8(""));
    try t.expect(esUtf8("hola ñ áéíóú 😀"));
    try t.expect(!esUtf8(&[_]u8{ 0xFF, 0xFE })); // bytes inválidos
    try t.expect(!esUtf8(&[_]u8{0xC3})); // multibyte truncado
}
