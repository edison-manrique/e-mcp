// file: rng/entropy.zig
//
// Motor de entropía endurecido (SIN dependencias de Io).
//
// Objetivo doble:
//   1. Que generar claves siga siendo seguro en entornos SIN CSPRNG del
//      sistema (VPS/sandbox que bloquean `getrandom`) usando una escalera de
//      fuentes independientes.
//   2. Que una semilla de TEXTO LIBRE se convierta en material de clave
//      sólido: SHA-256 con separación de dominio (nunca "texto tal cual").
//
// Capas, todas fundidas con SHA-256 (ninguna decide el resultado por sí sola):
//   - CSPRNG del SO por llamada directa: getrandom / BCryptGenRandom /
//     RtlGenRandom / arc4random / /dev/urandom.
//   - Jitter temporal: contador volátil + reloj monótono del SO.
//   - ASLR: direcciones de pila, código y datos estáticos.
//   - Proceso: pid, tid, contador global de inicializaciones.
//   - Contexto: versión de Zig, modo de build, target, SO y arquitectura.
//
// Nota: no pretende sustituir a un CSPRNG auditado; suma profundidad de
// defensa. Los bytes de OS disponibles se mezclan SIEMPRE que existan.

const std = @import("std");
const builtin = @import("builtin");
const Sha256 = std.crypto.hash.sha2.Sha256;

/// Raíz de dominio: separa estas derivaciones de cualquier otro protocolo.
pub const DOMINIO = "mcp-crypto/entropia/v1";

pub const TAG_RAIZ = DOMINIO ++ "/raiz";
pub const TAG_SEMILLA_TEXTO = DOMINIO ++ "/semilla-texto";
pub const TAG_SEMILLA_HEX = DOMINIO ++ "/semilla-hex";
pub const TAG_HILO = DOMINIO ++ "/hilo";
pub const TAG_EXTRA = DOMINIO ++ "/extra";
pub const TAG_OS = DOMINIO ++ "/os";
pub const TAG_JITTER = DOMINIO ++ "/jitter";
pub const TAG_ASLR = DOMINIO ++ "/aslr";
pub const TAG_PROCESO = DOMINIO ++ "/proceso";
pub const TAG_ENTORNO = DOMINIO ++ "/entorno";
pub const TAG_REKEY = DOMINIO ++ "/rekey";

// ═══════════════════════════════════════════════════════════════════════════
// KDF: SHA-256 con separación de dominio y longitudes explícitas
// ═══════════════════════════════════════════════════════════════════════════

pub const Kdf = struct {
    h: Sha256,

    pub fn init(tag: []const u8) Kdf {
        var k = Kdf{ .h = Sha256.init(.{}) };
        k.h.update(DOMINIO);
        k.part("tag", tag);
        return k;
    }

    /// Añade una parte etiquetada y con longitud (evita ambigüedad tipo
    /// "ab"+"c" == "a"+"bc").
    pub fn part(self: *Kdf, etiqueta: []const u8, datos: []const u8) void {
        var len: [8]u8 = undefined;
        std.mem.writeInt(u64, &len, datos.len, .little);
        self.h.update(etiqueta);
        self.h.update("\x00");
        self.h.update(&len);
        self.h.update(datos);
    }

    pub fn num(self: *Kdf, etiqueta: []const u8, v: u64) void {
        var b: [8]u8 = undefined;
        std.mem.writeInt(u64, &b, v, .little);
        self.part(etiqueta, &b);
    }

    /// Bytes crudos de un valor (sin normalizar endianness).
    pub fn crudo(self: *Kdf, etiqueta: []const u8, v: anytype) void {
        self.part(etiqueta, std.mem.asBytes(&v));
    }

    pub fn final(self: *Kdf, out: *[32]u8) void {
        self.h.final(out);
    }
};

/// Atajo: KDF de una sola pasada sobre varias partes.
pub fn kdf(tag: []const u8, partes: []const []const u8, out: *[32]u8) void {
    var k = Kdf.init(tag);
    for (partes) |p| k.part("p", p);
    k.final(out);
}

// ═══════════════════════════════════════════════════════════════════════════
// Informe de fuentes (para diagnóstico en VPS/sandbox)
// ═══════════════════════════════════════════════════════════════════════════

pub const Fuentes = struct {
    getrandom: bool = false, // Linux/BSD getrandom()
    bcrypt: bool = false, // Windows BCryptGenRandom
    rtl: bool = false, // Windows RtlGenRandom (SystemFunction036)
    arc4random: bool = false, // BSD/macOS arc4random_buf
    urandom: bool = false, // /dev/urandom (Linux)
    jitter: bool = false, // reloj monótono + sonda volátil
    aslr: bool = false, // direcciones del espacio de direcciones

    pub fn hayOs(self: *const Fuentes) bool {
        return self.getrandom or self.bcrypt or self.rtl or self.arc4random or self.urandom;
    }

    /// Numero de fuentes de sistema activas.
    pub fn cuentaOs(self: *const Fuentes) u32 {
        var n: u32 = 0;
        if (self.getrandom) n += 1;
        if (self.bcrypt) n += 1;
        if (self.rtl) n += 1;
        if (self.arc4random) n += 1;
        if (self.urandom) n += 1;
        return n;
    }

    /// Lista legible de las fuentes que SÍ aportaron bytes.
    pub fn lista(self: *const Fuentes, buf: *[192]u8) []const u8 {
        var n: usize = 0;
        const Poner = struct {
            fn add(b: *[192]u8, i: *usize, s: []const u8) void {
                const m = @min(s.len, b.len - i.*);
                @memcpy(b[i.* .. i.* + m], s[0..m]);
                i.* += m;
            }
        };
        Poner.add(buf, &n, "os=");
        if (self.hayOs()) {
            var primero = true;
            const nombres = [_]struct { on: bool, nom: []const u8 }{
                .{ .on = self.getrandom, .nom = "getrandom" },
                .{ .on = self.bcrypt, .nom = "bcrypt" },
                .{ .on = self.rtl, .nom = "rtl" },
                .{ .on = self.arc4random, .nom = "arc4random" },
                .{ .on = self.urandom, .nom = "urandom" },
            };
            for (nombres) |x| {
                if (!x.on) continue;
                if (!primero) Poner.add(buf, &n, "+");
                Poner.add(buf, &n, x.nom);
                primero = false;
            }
        } else {
            Poner.add(buf, &n, "no");
        }
        if (self.jitter) Poner.add(buf, &n, ",jitter");
        if (self.aslr) Poner.add(buf, &n, ",aslr");
        return buf[0..n];
    }
};

// ═══════════════════════════════════════════════════════════════════════════
// Reloj monótono y sondas del SO
// ═══════════════════════════════════════════════════════════════════════════

const win = if (builtin.os.tag == .windows) struct {
    extern "bcrypt" fn BCryptGenRandom(
        hAlgorithm: ?*anyopaque,
        pbBuffer: [*]u8,
        cbBuffer: u32,
        dwFlags: u32,
    ) callconv(.winapi) i32;
    extern "advapi32" fn SystemFunction036(buffer: *anyopaque, len: u32) callconv(.winapi) u8;
    extern "kernel32" fn QueryPerformanceCounter(c: *i64) callconv(.winapi) i32;
    extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;
    extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;
} else struct {};

/// Reloj monótono en nanosegundos (o ciclos equivalentes).
pub fn ahora() u64 {
    switch (builtin.os.tag) {
        .windows => {
            var c: i64 = 0;
            _ = win.QueryPerformanceCounter(&c);
            return @bitCast(c);
        },
        .linux => {
            var ts: std.os.linux.timespec = undefined;
            const rc = std.os.linux.clock_gettime(.MONOTONIC, &ts);
            if (std.os.linux.errno(rc) == .SUCCESS) {
                return @as(u64, @intCast(ts.sec)) *% 1_000_000_000 +% @as(u64, @intCast(ts.nsec));
            }
            return @intFromPtr(&ts);
        },
        else => {
            var d: u8 = undefined;
            return @intFromPtr(&d);
        },
    }
}

fn pid() u64 {
    return switch (builtin.os.tag) {
        .windows => win.GetCurrentProcessId(),
        .linux => @intCast(std.os.linux.getpid()),
        else => 0,
    };
}

fn tid() u64 {
    return switch (builtin.os.tag) {
        .windows => win.GetCurrentThreadId(),
        .linux => @intCast(std.os.linux.gettid()),
        else => 0,
    };
}

/// Contador global: distingue inicializaciones dentro del mismo proceso y
/// garantiza que dos RNG del mismo instante no compartan material.
var g_contador = std.atomic.Value(u64).init(0);

/// Sonda volátil: impide que el compilador elimine el bucle de jitter.
var g_sonda: u64 = 0;

// ═══════════════════════════════════════════════════════════════════════════
// Escalera de fuentes del SO
// ═══════════════════════════════════════════════════════════════════════════

fn osGetrandom(out: []u8, f: *Fuentes) void {
    if (builtin.os.tag != .linux) return;
    const rc = std.os.linux.getrandom(out.ptr, out.len, 0);
    if (std.os.linux.errno(rc) == .SUCCESS and rc > 0) f.getrandom = true;
}

fn osBcrypt(out: []u8, f: *Fuentes) void {
    if (builtin.os.tag != .windows) return;
    const BCRYPT_USE_SYSTEM_PREFERRED_RNG: u32 = 0x0000_0002;
    const st = win.BCryptGenRandom(null, out.ptr, @intCast(out.len), BCRYPT_USE_SYSTEM_PREFERRED_RNG);
    if (st == 0) {
        f.bcrypt = true;
        return;
    }
    // Respaldo clásico de Windows.
    if (win.SystemFunction036(out.ptr, @intCast(out.len)) != 0) f.rtl = true;
}

fn osArc4random(out: []u8, f: *Fuentes) void {
    const soporta = builtin.os.tag == .macos or builtin.os.tag == .ios or
        builtin.os.tag == .freebsd or builtin.os.tag == .netbsd or
        builtin.os.tag == .openbsd or builtin.os.tag == .dragonfly;
    if (!soporta) return;
    const c_arc4random_buf = struct {
        extern "c" fn arc4random_buf(buf: [*]u8, n: usize) void;
    };
    c_arc4random_buf.arc4random_buf(out.ptr, out.len);
    f.arc4random = true;
}

/// Última red de seguridad POSIX: /dev/urandom (por syscall cruda en Linux).
fn osUrandom(out: []u8, f: *Fuentes) void {
    if (builtin.os.tag != .linux) return;
    const fd = std.os.linux.open("/dev/urandom", .{}, 0);
    if (std.os.linux.errno(fd) != .SUCCESS) return;
    defer _ = std.os.linux.close(@intCast(fd));
    var off: usize = 0;
    while (off < out.len) {
        const rc = std.os.linux.read(@intCast(fd), out[off..].ptr, out.len - off);
        if (std.os.linux.errno(rc) != .SUCCESS or rc == 0) break;
        off += rc;
    }
    if (off == out.len) f.urandom = true;
}

/// Jitter: muestrea el reloj monótono mientras se agita una variable volátil.
/// En sandboxes sin CSPRNG esto aporta imprevisibilidad real (ruido del
/// planificador y de la contención entre núcleos).
fn jitter(k: *Kdf, f: *Fuentes) void {
    const p: *volatile u64 = &g_sonda;
    var muestras: [24]u64 = undefined;
    var prev = ahora();
    for (&muestras) |*m| {
        var giro: usize = 0;
        while (giro < 48) : (giro += 1) p.* +%= 1;
        const t = ahora();
        m.* = t ^ (t -% prev) ^ (p.* *% 0x9E37_79B9_7F4A_7C15);
        prev = t;
    }
    k.crudo("jitter", muestras);
    f.jitter = true;
}

/// ASLR: direcciones de pila, código y datos (distintas en cada proceso).
fn aslr(k: *Kdf, f: *Fuentes) void {
    var pila: u8 = 0;
    const dirs = [_]usize{
        @intFromPtr(&pila),
        @intFromPtr(&k),
        @intFromPtr(&g_sonda),
        @intFromPtr(&aslr),
        @intFromPtr(&osGetrandom),
    };
    k.crudo("aslr", dirs);
    f.aslr = true;
}

// ═══════════════════════════════════════════════════════════════════════════
// Recolección completa
// ═══════════════════════════════════════════════════════════════════════════

/// Funde TODAS las fuentes disponibles en el KDF dado. Siempre aporta algo,
/// aunque no haya CSPRNG del sistema.
pub fn recolectar(k: *Kdf, f: *Fuentes) void {
    // 1) CSPRNG del SO (escalera: se intentan todas las que apliquen).
    var os_buf: [64]u8 = undefined;
    @memset(&os_buf, 0);
    osGetrandom(&os_buf, f);
    osBcrypt(&os_buf, f);
    osArc4random(&os_buf, f);
    osUrandom(&os_buf, f);
    if (f.hayOs()) k.part(TAG_OS, &os_buf);
    @memset(&os_buf, 0);

    // 2) Jitter temporal.
    jitter(k, f);

    // 3) ASLR.
    aslr(k, f);

    // 4) Identidad de proceso.
    var hp = Kdf.init(TAG_PROCESO);
    hp.num("pid", pid());
    hp.num("tid", tid());
    hp.num("inicio", g_contador.fetchAdd(1, .monotonic));
    hp.num("cpu", @intCast(std.Thread.getCpuCount() catch 0));
    var hv: [32]u8 = undefined;
    hp.final(&hv);
    k.part("proceso", &hv);

    // 5) Contexto de compilación (varía por binario/versión).
    var hc = Kdf.init(TAG_ENTORNO);
    hc.part("zig", builtin.zig_version_string);
    hc.part("modo", @tagName(builtin.mode));
    hc.part("os", @tagName(builtin.os.tag));
    hc.part("arch", @tagName(builtin.cpu.arch));
    var hv2: [32]u8 = undefined;
    hc.final(&hv2);
    k.part("entorno", &hv2);
}

/// Entropía "suelta" de 32 bytes (para `extra_entropy`).
pub fn recolectar32(out: *[32]u8, f: *Fuentes) void {
    var k = Kdf.init(TAG_RAIZ);
    recolectar(&k, f);
    k.final(out);
}

// ═══════════════════════════════════════════════════════════════════════════
// Auto-prueba (health check)
// ═══════════════════════════════════════════════════════════════════════════

/// KAT de SHA-256: detecta una compilación rota del hash (lo único de lo que
/// dependen todas las derivaciones). Vector: SHA-256("abc").
pub fn katOk() bool {
    var d: [32]u8 = undefined;
    Sha256.hash("abc", &d, .{});
    const esperado = [32]u8{
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea,
        0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
        0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c,
        0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad,
    };
    return std.mem.eql(u8, &d, &esperado);
}

/// Sanidad de un bloque de 32 bytes: descarta todo-ceros/todo-unos y exige
/// que la mitad de bits estén balanceados (prueba de humo, no estadística).
pub fn pareceAleatorio(b: *const [32]u8) bool {
    var unos: u32 = 0;
    for (b) |x| unos += @popCount(x);
    if (unos == 0 or unos == 256) return false;
    return unos >= 80 and unos <= 176;
}

// ═══════════════════════════════════════════════════════════════════════════
// Semillas de texto
// ═══════════════════════════════════════════════════════════════════════════

/// Cualquier texto UTF-8 → 32 bytes deterministas (SHA-256 + dominio).
pub fn semillaDeTexto(texto: []const u8, out: *[32]u8) void {
    kdf(TAG_SEMILLA_TEXTO, &.{texto}, out);
}

/// Hex flexible (con/sin 0x, par o impar, <=64) → 32 bytes alineados por la
/// IZQUIERDA (relleno de ceros). Devuelve error si hay caracteres inválidos.
pub fn parseHex32(s: []const u8, out: *[32]u8) !void {
    var t = std.mem.trim(u8, s, " \t\r\n");
    if (t.len >= 2 and t[0] == '0' and (t[1] == 'x' or t[1] == 'X')) t = t[2..];
    if (t.len == 0 or t.len > 64) return error.LongitudInvalida;
    @memset(out, 0);
    const pad: usize = t.len % 2;
    const off = 32 - (t.len + pad) / 2;
    for (t, 0..) |c, i| {
        const n: u8 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => return error.HexInvalido,
        };
        const j = i + pad;
        const bi = off + j / 2;
        if (j % 2 == 0) out[bi] |= n << 4 else out[bi] |= n;
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// tests
// ═══════════════════════════════════════════════════════════════════════════

test "KAT SHA-256 y sanidad" {
    try std.testing.expect(katOk());
    var b: [32]u8 = undefined;
    @memset(&b, 0);
    try std.testing.expect(!pareceAleatorio(&b));
    @memset(&b, 0xFF);
    try std.testing.expect(!pareceAleatorio(&b));
}

test "semillaDeTexto: determinista y sensible al texto" {
    var a: [32]u8 = undefined;
    var b: [32]u8 = undefined;
    var c: [32]u8 = undefined;
    semillaDeTexto("hola mundo", &a);
    semillaDeTexto("hola mundo", &b);
    semillaDeTexto("hola mundo!", &c);
    try std.testing.expectEqualSlices(u8, &a, &b);
    try std.testing.expect(!std.mem.eql(u8, &a, &c));

    // Vector explícito del esquema KDF (tag + dominio + longitud + datos):
    // fija el formato para que un cambio accidental no pase inadvertido.
    var h = Sha256.init(.{});
    h.update(DOMINIO);
    h.update("tag");
    h.update("\x00");
    var l1: [8]u8 = undefined;
    std.mem.writeInt(u64, &l1, TAG_SEMILLA_TEXTO.len, .little);
    h.update(&l1);
    h.update(TAG_SEMILLA_TEXTO);
    h.update("p");
    h.update("\x00");
    var l2: [8]u8 = undefined;
    std.mem.writeInt(u64, &l2, "hola mundo".len, .little);
    h.update(&l2);
    h.update("hola mundo");
    var exp: [32]u8 = undefined;
    h.final(&exp);
    try std.testing.expectEqualSlices(u8, &exp, &a);
}

test "parseHex32: par, impar, 0x y errores" {
    var a: [32]u8 = undefined;
    var b: [32]u8 = undefined;
    var c: [32]u8 = undefined;
    try parseHex32("01", &a);
    try std.testing.expectEqual(@as(u8, 1), a[31]);
    try parseHex32("0x1", &b);
    try std.testing.expectEqual(@as(u8, 1), b[31]);
    try parseHex32("0xAbc", &c);
    try std.testing.expectEqual(@as(u8, 0x0a), c[30]);
    try std.testing.expectEqual(@as(u8, 0xbc), c[31]);
    try std.testing.expectError(error.HexInvalido, parseHex32("zz", &c));
    try std.testing.expectError(error.LongitudInvalida, parseHex32("", &c));
    try std.testing.expectError(error.LongitudInvalida, parseHex32("0x", &c));
}

test "recolectar: sin CSPRNG sigue aportando y no es degenerado" {
    // Simula un sandbox sin getrandom: fuentes OS a cero, solo jitter/aslr.
    var f = Fuentes{};
    var k = Kdf.init(TAG_RAIZ);
    jitter(&k, &f);
    aslr(&k, &f);
    var out: [32]u8 = undefined;
    k.final(&out);
    try std.testing.expect(!f.hayOs());
    try std.testing.expect(f.jitter and f.aslr);
    try std.testing.expect(pareceAleatorio(&out));
}

test "recolectar32: dos llamadas difieren (contador + jitter)" {
    var f1 = Fuentes{};
    var f2 = Fuentes{};
    var a: [32]u8 = undefined;
    var b: [32]u8 = undefined;
    recolectar32(&a, &f1);
    recolectar32(&b, &f2);
    try std.testing.expect(!std.mem.eql(u8, &a, &b));
}
