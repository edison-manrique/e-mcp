// Semillas y entropía del MCP.
//
// Fachada del motor endurecido de la librería (`secp.rng.entropy`) + el CSPRNG
// del harness (`Io.randomSecure`). Reglas de la casa:
//   - `semilla` (texto libre, UTF-8) -> SHA-256 con separación de dominio ->
//     32 bytes DETERMINISTAS. Cualquier texto sirve; nada se interpreta "tal
//     cual" ni cae en silencio a cero.
//   - `semilla_hex` (expert)         -> material crudo de 32 bytes.
//   - sin semilla                    -> entropía fresca del sistema: CSPRNG del
//     SO por varias vías (getrandom/BCrypt/arc4random/urandom) + jitter + ASLR
//     + identidad de proceso. Funciona aunque el sandbox no exponga un CSPRNG.
//
// El modo determinista NO mezcla entropía fresca (si no dejaría de ser
// reproducible); el modo automático sí.

const std = @import("std");
const Io = std.Io;
const secp = @import("secp");

pub const ent = secp.rng.entropy;
pub const Fuentes = ent.Fuentes;

const HEX = "0123456789abcdef";

/// 32 bytes deterministas desde cualquier texto (UTF-8).
pub fn semillaDeTexto(texto: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    ent.semillaDeTexto(texto, &out);
    return out;
}

fn aHex(b: *const [32]u8, out: *[64]u8) void {
    for (b, 0..) |x, i| {
        out[i * 2] = HEX[x >> 4];
        out[i * 2 + 1] = HEX[x & 0x0f];
    }
}

/// Informe de semilla para la respuesta JSON.
pub const Info = struct {
    origen: []const u8 = "auto",
    hash: ?[]const u8 = null, // solo texto: hex de la semilla derivada
    os: bool = false,
    io_seguro: bool = false,
    kat: bool = false,
    fuentes: []const u8 = "",
};

pub const Entropia = struct {
    bytes: [32]u8 = undefined,
    io_seguro: bool = false,
    kat: bool = false,
    ok: bool = false,
    fuentes: Fuentes = .{},
};

/// Entropía fresca del sistema. Nunca devuelve algo degenerado: aunque fallen
/// TODAS las fuentes del SO, quedan jitter + ASLR + proceso.
pub fn delSistema(io: Io) Entropia {
    var e = Entropia{};
    @memset(&e.bytes, 0);
    e.kat = ent.katOk();
    // 1) CSPRNG del harness (la fuente preferente).
    if (io.randomSecure(&e.bytes)) |_| {
        e.io_seguro = true;
    } else |_| {}
    // 2) Fundir fuentes directas del SO + jitter + ASLR + proceso.
    var k = ent.Kdf.init(ent.TAG_RAIZ);
    k.part("io-seguro", &e.bytes);
    ent.recolectar(&k, &e.fuentes);
    k.final(&e.bytes);
    e.ok = ent.pareceAleatorio(&e.bytes);
    return e;
}

/// Origen de semilla resuelto. IMPORTANTE: no copiar el struct (los slices
/// `hex`/`info.*` apuntan a buffers internos); pasar siempre por puntero.
pub const Origen = struct {
    auto: bool = false,
    texto: bool = false,
    hex: []const u8 = "",
    hexbuf: [64]u8 = undefined,
    entropia: Entropia = .{},
    fuentes_txt: [192]u8 = undefined,
    info: Info = .{},

    /// Semilla hex efectiva (null = modo automático).
    pub fn semillaHex(self: *const Origen) ?[]const u8 {
        return if (self.auto) null else self.hex;
    }

    /// Entropía fresca a fundir (solo en modo automático).
    pub fn extraEntropia(self: *const Origen) ?[]const u8 {
        return if (self.auto) self.entropia.bytes[0..] else null;
    }

    /// Hex efectivo en TODOS los modos: en automático usa la entropía fresca
    /// como semilla (p. ej. para la tabla de saltos del Kangaroo).
    pub fn hexSiempre(self: *Origen) []const u8 {
        if (self.auto) {
            aHex(&self.entropia.bytes, &self.hexbuf);
            self.hex = self.hexbuf[0..64];
        }
        return self.hex;
    }
};

/// Resuelve el origen de la semilla en `dst`. Prioridad: texto > hex > auto.
pub fn resolver(io: Io, dst: *Origen, semilla: ?[]const u8, semilla_hex: ?[]const u8) void {
    dst.* = .{};
    if (semilla) |s| {
        if (s.len > 0) {
            var b: [32]u8 = undefined;
            ent.semillaDeTexto(s, &b);
            aHex(&b, &dst.hexbuf);
            @memset(&b, 0);
            dst.texto = true;
            dst.hex = dst.hexbuf[0..64];
            dst.info.origen = "texto-hasheada";
            dst.info.hash = dst.hex;
            return;
        }
    }
    if (semilla_hex) |h| {
        if (h.len > 0) {
            dst.hex = h;
            dst.info.origen = "hex";
            return;
        }
    }
    dst.auto = true;
    dst.entropia = delSistema(io);
    dst.info.origen = "auto";
    dst.info.os = dst.entropia.fuentes.hayOs();
    dst.info.io_seguro = dst.entropia.io_seguro;
    dst.info.kat = dst.entropia.kat;
    dst.info.fuentes = dst.entropia.fuentes.lista(&dst.fuentes_txt);
}

// ---------- health check (herramienta `entropia`) ----------

pub const Muestras = 16;

pub const Salud = struct {
    kat: bool,
    os: bool,
    io_seguro: bool,
    fuentes: Fuentes,
    unicos: u32,
    bit_min: u32,
    bit_max: u32,
    unos_total: u32,

    pub fn ok(self: *const Salud) bool {
        // Prueba de humo robusta: sin duplicados exactos, sin posiciones de bit
        // "clavadas" y con densidad global de unos dentro de +/-5% (~7 sigma
        // sobre 4096 bits, así que no falla por azar en la práctica).
        const total: u32 = Muestras * 256;
        const lo = total * 45 / 100;
        const hi = total * 55 / 100;
        return self.kat and self.unicos == Muestras and
            self.bit_min >= 1 and self.bit_max <= Muestras - 1 and
            self.unos_total >= lo and self.unos_total <= hi;
    }
};

/// Toma `Muestras` bloques frescos y mide diversidad: duplicados exactos y
/// cuántas veces se pone a 1 cada una de las 256 posiciones de bit.
pub fn salud(io: Io) Salud {
    var buf: [Muestras][32]u8 = undefined;
    var f: Fuentes = .{};
    var io_ok = false;
    var kat = false;
    var i: usize = 0;
    while (i < Muestras) : (i += 1) {
        const e = delSistema(io);
        buf[i] = e.bytes;
        f.getrandom = f.getrandom or e.fuentes.getrandom;
        f.bcrypt = f.bcrypt or e.fuentes.bcrypt;
        f.rtl = f.rtl or e.fuentes.rtl;
        f.arc4random = f.arc4random or e.fuentes.arc4random;
        f.urandom = f.urandom or e.fuentes.urandom;
        f.jitter = f.jitter or e.fuentes.jitter;
        f.aslr = f.aslr or e.fuentes.aslr;
        io_ok = io_ok or e.io_seguro;
        kat = kat or e.kat;
    }

    var unicos: u32 = 0;
    for (0..Muestras) |a| {
        var dup = false;
        for (0..a) |b| {
            if (std.mem.eql(u8, &buf[a], &buf[b])) {
                dup = true;
                break;
            }
        }
        if (!dup) unicos += 1;
    }

    var bit_min: u32 = Muestras;
    var bit_max: u32 = 0;
    var unos_total: u32 = 0;
    for (0..256) |bit| {
        var unos: u32 = 0;
        for (0..Muestras) |s| {
            const byte = buf[s][bit / 8];
            if ((byte >> @intCast(bit % 8)) & 1 == 1) unos += 1;
        }
        unos_total += unos;
        bit_min = @min(bit_min, unos);
        bit_max = @max(bit_max, unos);
    }

    @memset(std.mem.asBytes(&buf), 0);
    return .{
        .kat = kat,
        .os = f.hayOs(),
        .io_seguro = io_ok,
        .fuentes = f,
        .unicos = unicos,
        .bit_min = bit_min,
        .bit_max = bit_max,
        .unos_total = unos_total,
    };
}

// ---------- tests ----------

test "semilla de texto: determinista, unicode y sensible al texto" {
    const a = semillaDeTexto("hola mundo");
    const b = semillaDeTexto("hola mundo");
    const c = semillaDeTexto("hola mundo ");
    try std.testing.expectEqualSlices(u8, &a, &b);
    try std.testing.expect(!std.mem.eql(u8, &a, &c));
    const u = semillaDeTexto("ñáéíóú 🔑 スペイン語");
    try std.testing.expect(!std.mem.eql(u8, &a, &u));
}

test "resolver: texto / hex / auto y sin mezcla en modo determinista" {
    const io = std.testing.io;
    var o: Origen = undefined;

    resolver(io, &o, "semilla uno", null);
    try std.testing.expect(o.texto and !o.auto);
    try std.testing.expectEqualStrings("texto-hasheada", o.info.origen);
    try std.testing.expect(o.semillaHex() != null);
    try std.testing.expect(o.extraEntropia() == null);
    const h1 = try std.testing.allocator.dupe(u8, o.semillaHex().?);
    defer std.testing.allocator.free(h1);

    resolver(io, &o, "semilla uno", null);
    try std.testing.expectEqualStrings(h1, o.semillaHex().?);

    resolver(io, &o, "otra", null);
    try std.testing.expect(!std.mem.eql(u8, h1, o.semillaHex().?));

    resolver(io, &o, null, "0000000000000000000000000000000000000000000000000000000000000001");
    try std.testing.expectEqualStrings("hex", o.info.origen);
    try std.testing.expectEqualStrings("0000000000000000000000000000000000000000000000000000000000000001", o.semillaHex().?);

    resolver(io, &o, null, null);
    try std.testing.expect(o.auto);
    try std.testing.expectEqualStrings("auto", o.info.origen);
    try std.testing.expect(o.extraEntropia() != null);
    try std.testing.expect(o.entropia.ok);
    try std.testing.expect(o.info.fuentes.len > 0);
    // hexSiempre funciona también en automático (para Kangaroo).
    try std.testing.expectEqual(@as(usize, 64), o.hexSiempre().len);
}

test "entropia del sistema: dos llamadas difieren y el KAT pasa" {
    const io = std.testing.io;
    const a = delSistema(io);
    const b = delSistema(io);
    try std.testing.expect(!std.mem.eql(u8, &a.bytes, &b.bytes));
    try std.testing.expect(a.kat);
    try std.testing.expect(a.ok);
}

test "salud: 16 muestras sin duplicados y densidad de bits sana" {
    const io = std.testing.io;
    const s = salud(io);
    try std.testing.expect(s.kat);
    try std.testing.expectEqual(@as(u32, Muestras), s.unicos);
    try std.testing.expect(s.bit_min >= 1 and s.bit_max <= Muestras - 1);
    const total: u32 = Muestras * 256;
    try std.testing.expect(s.unos_total >= total * 45 / 100 and s.unos_total <= total * 55 / 100);
    try std.testing.expect(s.ok());
}
