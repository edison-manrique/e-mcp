// Nucleo del servidor de tiempo: version unica, mensajes de error por codigo,
// escritura del "ahora" y fachada de los modulos puros de `time/`.
//
// Esta es la puerta que usan `mcp/` y `cli/`: si necesitas una funcion de fecha,
// zona, duracion, feriado, etc., pasa por aqui.

const std = @import("std");
const Io = std.Io;

const errs = @import("errs.zig");
const registro = @import("../registro.zig");

// Identidad: fuente unica en `registro.zig` (la firma y el manifiesto salen de ahi).
pub const VERSION = registro.VERSION;
pub const SERVER_NAME = registro.SERVIDOR;
pub const PROTOCOL = registro.PROTOCOLO;

// Limites de entrada (evitan trabajo absurdo y respuestas gigantes).
pub const MAX_FECHA = 200;
pub const MAX_SUMA = 200;
pub const MAX_PATRON = 200;
pub const MAX_LISTA = 512; // fechas (lista de feriados/comparaciones)

// Fachada de los modulos de dominio.
pub const civil = @import("civil.zig");
pub const zona = @import("zona.zig");
pub const dst = @import("dst.zig");
pub const fecha = @import("fecha.zig");
pub const dur = @import("dur.zig");
pub const feriados = @import("feriados.zig");
pub const laborable = @import("laborable.zig");
pub const strftime = @import("strftime.zig");
pub const epoca = @import("epoca.zig");

pub const Error = errs.Error;

/// Fecha/hora completa en una zona (incluye fraccion de ms).
pub const DateTime = struct {
    year: i64,
    month: u8,
    day: u8,
    hour: u8,
    min: u8,
    sec: u8,
    ms: u16,
    wday: u8, // 0=domingo..6=sabado
    unix_sec: i64,
    unix_ms: i64,
};

pub fn nowMs(io: Io) i64 {
    return Io.Timestamp.now(io, .real).toMilliseconds();
}

/// "Ahora" (reloj del sistema) en la zona `z`, con su offset efectivo.
pub fn dateTimeIn(io: Io, z: zona.Z) DateTime {
    const ms_total = nowMs(io);
    return dateTimeOf(ms_total, z);
}

pub fn dateTimeOf(ms_total: i64, z: zona.Z) DateTime {
    const off = z.offsetAt(ms_total);
    const p = civil.msToCivil(ms_total, off);
    return .{
        .year = p.y,
        .month = p.mo,
        .day = p.d,
        .hour = p.h,
        .min = p.mi,
        .sec = p.s,
        .ms = @intCast(@mod(ms_total, 1000)),
        .wday = z.weekday(ms_total),
        .unix_sec = @divFloor(ms_total, 1000),
        .unix_ms = ms_total,
    };
}

/// Mensaje corto y accionable por codigo de error.
pub fn msgDe(e: Error) []const u8 {
    return switch (e) {
        error.FechaInvalida => "Fecha inválida. Ejemplos: 'ahora', '2026-10-16', '16/10/2026', '16 de octubre de 2026', 'próximo viernes', '1792126800'.",
        error.DuracionInvalida => "Duración inválida. Ejemplos: '100 dias', '-3 horas', '1 mes', '2 horas, 30 minutos', 'P1Y2M3D'.",
        error.Rango => "Rango fuera de límite (años 1-9999).",
        error.ZonaDesconocida => "Zona desconocida. Usa la herramienta 'time_help' con topic=zones para ver la lista.",
        error.FeriadoInvalido => "Feriado inválido. Usa 'MM-DD' (anual) o una fecha como '2026-07-28'.",
        error.PatronInvalido => "Patrón de formato inválido. Ejemplo: '%Y-%m-%d %H:%M:%S' (usa %% para el signo).",
        error.FormatoInvalido => "Formato inválido. Usa all|iso|human|unix (iso ahorra tokens).",
    };
}

// ---------- Tests ----------

test "tmtool: version y msgDe" {
    try std.testing.expect(VERSION.len > 0);
    try std.testing.expect(msgDe(error.Rango).len > 0);
    try std.testing.expect(msgDe(error.ZonaDesconocida).len > 0);
}
