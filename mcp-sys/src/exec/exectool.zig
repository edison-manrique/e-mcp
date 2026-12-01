// Ejecucion de comandos shell (datos puros; main.zig serializa).
// Drenaje manual con MultiReader: el timeout devuelve salida PARCIAL
// (timed_out), y max_bytes RECORTA en vez de abortar.

const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");
const fstool = @import("../fs/fstool.zig");
const proc = @import("proc.zig");

pub const DEF_TIMEOUT_MS: u32 = 8000;
pub const MIN_TIMEOUT_MS: u32 = 100;
pub const MAX_TIMEOUT_MS: u32 = 120000; // 2 min (más: usa job)
pub const DEF_MAX_BYTES: usize = 4096;
pub const MIN_MAX_BYTES: usize = 512;
pub const MAX_MAX_BYTES: usize = 8192;
pub const MAX_CMD: usize = 4000;

// Comandos que exigen confirmación (por palabra completa, insensible a
// mayúsculas). `force:true` los permite. No sustituye al guard de rm
// (sigue absoluto). Se exige límite de palabra a ambos lados para no
// marcar falsos positivos como "git add ." (subcadena "dd ") o
// "hard /s" (subcadena "rd /s").
// Comandos que exigen confirmacion (por palabra completa, insensible a
// mayusculas). `force:true` los permite. No sustituye al guard de rm
// (sigue absoluto). Verbo y flag son insensibles a mayusculas y el flag
// puede venir mas adelante y sin espacio: `del /s`, `del/s`, `del /q /s`,
// `erase /s`, `reg  delete`, `remove-item -recurse`.
const Regla = struct { verbo: []const u8, flag: []const u8 };
const PELIGROSOS = [_]Regla{
    .{ .verbo = "format", .flag = "" },
    .{ .verbo = "diskpart", .flag = "" },
    .{ .verbo = "shutdown", .flag = "" },
    .{ .verbo = "deltree", .flag = "" },
    .{ .verbo = "mkfs", .flag = "" },
    .{ .verbo = "dd", .flag = "" }, // dd if=... (no "git add": frontera por 'a')
    .{ .verbo = "reg", .flag = "delete" },
    .{ .verbo = "remove-item", .flag = "-recurse" }, // PowerShell
    .{ .verbo = "del", .flag = "/s" },
    .{ .verbo = "erase", .flag = "/s" }, // alias de del (antes se colaba)
    .{ .verbo = "rmdir", .flag = "/s" },
    .{ .verbo = "rd", .flag = "/s" },
};

fn alfanumerico(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
}

fn coincideEn(hay: []const u8, pat: []const u8, i: usize) bool {
    if (i + pat.len > hay.len) return false;
    for (pat, 0..) |c, j| if (minuscula(hay[i + j]) != minuscula(c)) return false;
    return true;
}

fn iniPalabra(hay: []const u8, i: usize) bool {
    return i == 0 or !alfanumerico(hay[i - 1]);
}

fn finPalabra(hay: []const u8, fin: usize) bool {
    return fin >= hay.len or !alfanumerico(hay[fin]);
}

pub fn esPeligroso(cmd: []const u8) bool {
    for (PELIGROSOS) |r| {
        var i: usize = 0;
        while (i + r.verbo.len <= cmd.len) : (i += 1) {
            if (!coincideEn(cmd, r.verbo, i)) continue;
            if (!iniPalabra(cmd, i)) continue;
            const fin_v = i + r.verbo.len;
            if (!finPalabra(cmd, fin_v)) continue;
            if (r.flag.len == 0) return true;
            // Flag en cualquier posicion posterior (otro orden, sin espacio).
            // Se exige fin de palabra; si el flag empieza alfanumerico,
            // tambien inicio de palabra.
            var k = fin_v;
            while (k + r.flag.len <= cmd.len) : (k += 1) {
                if (!coincideEn(cmd, r.flag, k)) continue;
                if (!finPalabra(cmd, k + r.flag.len)) continue;
                if (!alfanumerico(r.flag[0]) or iniPalabra(cmd, k)) return true;
            }
        }
    }
    return false;
}

fn minuscula(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

pub fn msgDe(err: anyerror) []const u8 {
    return switch (err) {
        error.CmdVacio => "Invalid params: falta cmd (texto no vacío).",
        error.CmdLargo => "Invalid params: cmd demasiado largo (max 4000).",
        error.CmdNul => "Invalid params: cmd con NUL.",
        error.Peligroso => "Comando potencialmente destructivo bloqueado. Tip: agrega force:true para confirmar.",
        error.NoUtf8 => "La salida no es UTF-8 válido. Tip: usa encoding:auto (defecto) u oem.",
        error.NoDecodifica => "No se pudo decodificar la salida (OEM).",
        error.SoloWindows => "encoding:oem solo tiene sentido en Windows.",
        error.Timeout => "Tiempo agotado: el comando no terminó a tiempo. Tip: sube timeout_ms o usa job.",
        error.FileNotFound => "No se pudo ejecutar: shell no encontrado.",
        error.AccessDenied, error.PermissionDenied => "Sin permiso para ejecutar.",
        error.SinEntorno => "Sin entorno (interno).",
        error.OutOfMemory => "Sin memoria.",
        else => "No se pudo ejecutar el comando.",
    };
}

pub fn checkCmd(cmd: []const u8) !void {
    if (cmd.len == 0) return error.CmdVacio;
    if (cmd.len > MAX_CMD) return error.CmdLargo;
    if (std.mem.indexOfScalar(u8, cmd, 0) != null) return error.CmdNul;
}

// Fuente del entorno base (se fija una vez en main; solo para PROMPT).
var g_env: ?*const std.process.Environ.Map = null;

pub fn setEnvSrc(m: *const std.process.Environ.Map) void {
    g_env = m;
}

// ---------- Encoding: transcodificar, no rechazar (P0) ----------

pub const Codif = enum { auto, utf8, oem, raw };

pub fn parseCodif(s: []const u8) ?Codif {
    if (std.mem.eql(u8, s, "auto")) return .auto;
    if (std.mem.eql(u8, s, "utf8")) return .utf8;
    if (std.mem.eql(u8, s, "oem")) return .oem;
    if (std.mem.eql(u8, s, "raw")) return .raw;
    return null;
}

const win32 = if (builtin.os.tag == .windows) struct {
    const HANDLE = std.os.windows.HANDLE;
    const DWORD = u32;
    const UINT = c_uint;
    const BOOL = c_int;
    extern "kernel32" fn GetOEMCP() callconv(.winapi) UINT;
    extern "kernel32" fn MultiByteToWideChar(CodePage: UINT, dwFlags: DWORD, lpMultiByteStr: [*]const u8, cbMultiByte: c_int, lpWideCharStr: ?[*]u16, cchWideChar: c_int) callconv(.winapi) c_int;
    extern "kernel32" fn WideCharToMultiByte(CodePage: UINT, dwFlags: DWORD, lpWideCharStr: [*]u16, cchWideChar: c_int, lpMultiByteStr: ?[*]u8, cbMultiByte: c_int, lpDefaultChar: ?[*]const u8, lpUsedDefaultChar: ?*BOOL) callconv(.winapi) c_int;
} else struct {};

// OEM (pipe de consola Windows) → UTF-8. Dueño: gpa.
fn transcodificarOem(gpa: std.mem.Allocator, crudo: []const u8) ![]u8 {
    if (builtin.os.tag != .windows) return error.SoloWindows;
    if (crudo.len == 0) return try gpa.dupe(u8, "");
    if (crudo.len > std.math.maxInt(c_int)) return error.MuyGrande;
    // OJO: GetOEMCP, no GetConsoleOutputCP (el pipe siempre es OEM
    // aunque la consola esté en UTF-8).
    const cp = win32.GetOEMCP();
    const n = crudo.len;
    const nw = win32.MultiByteToWideChar(cp, 0, crudo.ptr, @intCast(n), null, 0);
    if (nw <= 0) return error.NoDecodifica;
    const w = try gpa.alloc(u16, @intCast(nw));
    errdefer gpa.free(w);
    if (win32.MultiByteToWideChar(cp, 0, crudo.ptr, @intCast(n), w.ptr, nw) <= 0) return error.NoDecodifica;
    const nu = win32.WideCharToMultiByte(65001, 0, w.ptr, nw, null, 0, null, null);
    if (nu <= 0) return error.NoDecodifica;
    const out = try gpa.alloc(u8, @intCast(nu));
    errdefer gpa.free(out);
    if (win32.WideCharToMultiByte(65001, 0, w.ptr, nw, out.ptr, nu, null, null) <= 0) return error.NoDecodifica;
    gpa.free(w);
    return out;
}

pub const Texto = struct {
    texto: []u8, // dueño: gpa
    encoding: []const u8, // "utf8"|"oem"|"raw"|"base64" (estático)
};

// Aplica encoding (+base64 opcional). Toda salida queda UTF-8 válida
// o base64: el wire nunca se invalida.
pub fn decodificar(gpa: std.mem.Allocator, crudo: []const u8, modo: Codif, base64: bool) !Texto {
    if (base64) {
        const out = try gpa.alloc(u8, std.base64.standard.Encoder.calcSize(crudo.len));
        errdefer gpa.free(out);
        _ = std.base64.standard.Encoder.encode(out, crudo);
        return .{ .texto = out, .encoding = "base64" };
    }
    switch (modo) {
        .utf8 => {
            if (!fstool.esUtf8(crudo)) return error.NoUtf8;
            return .{ .texto = try gpa.dupe(u8, crudo), .encoding = "utf8" };
        },
        .oem => {
            const t = try transcodificarOem(gpa, crudo);
            return .{ .texto = t, .encoding = "oem" };
        },
        .raw => {
            return .{ .texto = try gpa.dupe(u8, crudo), .encoding = "raw" };
        },
        .auto => {
            if (fstool.esUtf8(crudo)) return .{ .texto = try gpa.dupe(u8, crudo), .encoding = "utf8" };
            if (transcodificarOem(gpa, crudo)) |t| {
                return .{ .texto = t, .encoding = "oem" };
            } else |_| {
                return .{ .texto = try gpa.dupe(u8, crudo), .encoding = "raw" };
            }
        },
    }
}

// NOTA: no se pasan stdout/stderr_limit a std.process.run porque
// en Zig 0.16.0 (Windows) colgarse con salidas mayores al limite.
// Se lee sin tope (el timeout acota tiempo/memoria) y se valida
// max_bytes despues. El dueño libera r.stdout y r.stderr.
pub const Salida = struct {
    term: ?std.process.Child.Term, // null si timed_out
    stdout: []u8, // dueño, decodificado, recortado a max_bytes
    stderr: []u8, // dueño, decodificado, recortado a max_bytes
    truncado: bool, // se recortó por max_bytes
    timed_out: bool,
    encoding: []const u8, // "utf8"|"oem"|"raw"|"base64"|"mixed" (estático)
};

// Ejecuta y drena con MultiReader concurrente. En timeout MATA al
// hijo y devuelve lo capturado hasta ahí (timed_out) en vez de error.
// max_bytes RECORTA (no aborta). El dueño libera stdout/stderr.
pub fn correr(
    gpa: std.mem.Allocator,
    io: Io,
    cmd: []const u8,
    cwd: ?[]const u8,
    timeout_ms: u32,
    max_bytes: usize,
    modo: Codif,
    base64: bool,
    force: bool,
) !Salida {
    try checkCmd(cmd);
    if (!force and esPeligroso(cmd)) return error.Peligroso;
    const is_win = builtin.os.tag == .windows;
    var em: std.process.Environ.Map = undefined;
    var tiene_em = false;
    if (is_win) {
        const base = g_env orelse return error.SinEntorno;
        em = .{ .array_hash_map = try base.array_hash_map.clone(gpa), .allocator = gpa };
        tiene_em = true;
        try em.array_hash_map.put(gpa, "PROMPT", "$H");
    }
    defer if (tiene_em) em.array_hash_map.deinit(gpa);
    const argv: []const []const u8 = if (is_win) &.{ "cmd.exe", "/D", "/Q" } else &.{ "sh", "-c", cmd };
    var child = try std.process.spawn(io, .{
        .argv = argv,
        // Unix: nuevo grupo de procesos (líder = hijo) para poder matar
        // TODO el árbol con kill(-pid). En Windows se ignora (null).
        .pgid = if (is_win) null else 0,
        .cwd = if (cwd) |d| .{ .path = d } else .inherit,
        .environ_map = if (tiene_em) &em else null,
        .stdin = if (is_win) .pipe else .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    });
    defer child.kill(io);
    // Job Object (Windows): asignar el hijo permite matar TODO el árbol
    // en timeout de forma atómica. Best-effort: si falla, se usa Toolhelp.
    var job = proc.Job.init();
    defer job.deinit();
    const en_job = if (proc.pidDe(&child)) |p| job.asignar(p) else false;
    if (is_win) {
        // Guion por stdin (comillas/%/multilínea intactos). `@echo off`
        // evita eco; blank corta `^`; tráiler propaga errorlevel.
        const guion = try std.fmt.allocPrint(gpa, "@echo off\r\n{s}\r\n\r\nexit %errorlevel%\r\n", .{cmd});
        defer gpa.free(guion);
        var wbuf: [4096]u8 = undefined;
        var w = child.stdin.?.writer(io, &wbuf);
        try w.interface.writeAll(guion);
        try w.interface.flush();
        child.stdin.?.close(io);
        child.stdin = null;
    }
    // Deadline ABSOLUTO (no `.duration`, que es solo por inactividad:
    // con salida continua el bucle nunca cortaba y `ping -n 600` corría
    // ~10 min aunque timeout_ms=2000).
    const to_rel: Io.Timeout = .{ .duration = .{ .raw = Io.Duration.fromMilliseconds(@as(i64, timeout_ms)), .clock = .awake } };
    const to: Io.Timeout = to_rel.toDeadline(io);
    const t0 = Io.Timestamp.now(io, .awake).toMilliseconds();
    var mrb: Io.File.MultiReader.Buffer(2) = undefined;
    var mr: Io.File.MultiReader = undefined;
    mr.init(gpa, io, mrb.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer mr.deinit();
    var timed_out = false;
    var term: ?std.process.Child.Term = null;
    while (true) {
        // Cota total (aunque fill siempre tenga datos disponibles).
        if (Io.Timestamp.now(io, .awake).toMilliseconds() - t0 >= @as(i64, timeout_ms)) {
            timed_out = true;
            break;
        }
        mr.fill(64, to) catch |e| switch (e) {
            error.EndOfStream => break,
            error.Timeout => {
                timed_out = true; // se cobra abajo lo capturado
                break;
            },
            else => |x| return x,
        };
    }
    if (timed_out) {
        // Mata el ÁRBOL entero (no solo cmd.exe): si no, el nieto
        // (ping/node/python) sobrevive como huérfano. Job Object si se
        // pudo asignar (atómico, sin reuso de PID); si no, Toolhelp.
        if (en_job) {
            job.terminar();
        } else if (proc.pidDe(&child)) |p| {
            _ = proc.matarArbol(p, 0);
        }
        child.kill(io); // reapa el hijo directo (id=null después)
    } else {
        try mr.checkAnyError();
        term = try child.wait(io);
    }
    var so: ?[]u8 = null;
    var se: ?[]u8 = null;
    errdefer {
        if (so) |s| gpa.free(s);
        if (se) |s| gpa.free(s);
    }
    so = try mr.toOwnedSlice(0);
    se = try mr.toOwnedSlice(1);
    var o = so.?;
    var e = se.?;
    if (is_win) {
        const l = try limpiarSalida(gpa, o);
        gpa.free(o);
        o = l;
    }
    // Decodifica (utf8/oem/raw/base64) y recorta a max_bytes.
    const do_ = try decodificar(gpa, o, modo, base64);
    gpa.free(o);
    const de_ = try decodificar(gpa, e, modo, base64);
    gpa.free(e);
    o = do_.texto;
    e = de_.texto;
    var truncado = false;
    if (o.len > max_bytes) {
        const n = try gpa.realloc(o, max_bytes);
        o = n;
        truncado = true;
    }
    if (e.len > max_bytes) {
        const n = try gpa.realloc(e, max_bytes);
        e = n;
        truncado = true;
    }
    so = null;
    se = null;
    // Flujos vacíos no cuentan (son válidos en todo): solo hay "mixed"
    // si ambos traen bytes con distinta codificación.
    const enc: []const u8 = if (de_.texto.len == 0) do_.encoding else if (do_.texto.len == 0) de_.encoding else if (std.mem.eql(u8, do_.encoding, de_.encoding)) do_.encoding else "mixed";
    return .{ .term = term, .stdout = o, .stderr = e, .truncado = truncado, .timed_out = timed_out, .encoding = enc };
}

// Quita el banner inicial de `cmd` interactivo (prefijo invariante
// de idioma) y el prompt único (`PROMPT=$H` se renderiza como
// `\x08 \x08`; es único porque el guion ≤4KB viaja en un solo
// paquete pipe = una sola lectura). Solo recorta al inicio: jamás
// toca la salida real. También lo usa job para colas de log.
pub fn limpiarSalida(gpa: std.mem.Allocator, crudo: []const u8) ![]u8 {
    var s = crudo;
    if (std.mem.startsWith(u8, s, "Microsoft Windows [")) {
        if (std.mem.indexOf(u8, s, "\r\n\r\n")) |i| s = s[i + 4 ..];
    }
    if (std.mem.startsWith(u8, s, "\x08 \x08")) s = s[3..];
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var inicio = true;
    for (s) |c| {
        if (inicio and c == 0x08) continue;
        try out.append(gpa, c);
        inicio = (c == '\n');
    }
    return out.toOwnedSlice(gpa);
}

// Código de salida portable (POSIX: 128+señal).
pub fn exitDe(term: std.process.Child.Term) u8 {
    return switch (term) {
        .exited => |c| c,
        .signal => |s| @min(255, 128 + @backingInt(s)),
        .stopped => |s| @min(255, 128 + @backingInt(s)),
        .unknown => 127,
    };
}

test "esPeligroso y parseCodif" {
    const t = std.testing;
    try t.expect(esPeligroso("format c:"));
    try t.expect(esPeligroso("DISKPART list"));
    try t.expect(esPeligroso("echo shutdown /a"));
    try t.expect(esPeligroso("del /s /q x"));
    try t.expect(esPeligroso("dd if=/dev/zero of=x"));
    try t.expect(!esPeligroso("echo hola"));
    try t.expect(!esPeligroso("formatear"));
    try t.expect(!esPeligroso("git add .")); // antes: falso positivo (subcadena "dd ")
    try t.expect(!esPeligroso("echo add 1")); // idem
    try t.expect(!esPeligroso("echo hard /s")); // antes: falso positivo ("rd /s")
    // Bypass cerrados: erase (alias de del), sin espacio, otro orden de flags.
    try t.expect(esPeligroso("erase /s /q x"));
    try t.expect(esPeligroso("del/s /q x"));
    try t.expect(esPeligroso("del /q /s x"));
    try t.expect(esPeligroso("rd /q /s x"));
    try t.expect(esPeligroso("reg   delete HKLM\\X"));
    try t.expect(esPeligroso("powershell -c \"Remove-Item -Recurse -Force C:\\x\""));
    // Sin falsos positivos nuevos.
    try t.expect(!esPeligroso("reg query HKLM\\X"));
    try t.expect(!esPeligroso("dir /s"));
    try t.expect(!esPeligroso("del a.txt")); // sin /s no es recursivo
    try t.expect(!esPeligroso("erase a.txt"));
    try t.expect(!esPeligroso("rd vacio")); // rd sin /s
    try t.expect(parseCodif("auto") == .auto);
    try t.expect(parseCodif("oem") == .oem);
    try t.expect(parseCodif("x") == null);
}
