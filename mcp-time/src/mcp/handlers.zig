// Handlers de herramientas MCP (1 por herramienta). Cada uno:
//   1. lee y valida parametros,
//   2. resuelve zona,
//   3. llama al nucleo (`time/tmtool.zig`),
//   4. arma el JSON (`core/jsonw.zig`) y lo envia (`core/proto.zig`).
//
// Agregar una herramienta = handler aqui + LIST_* + 1 linea en `mcp/tools.zig`.

const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const jsonw = @import("../core/jsonw.zig");
const tm = @import("../time/tmtool.zig");
const ayuda = @import("../ayuda.zig");

const zona = tm.zona;
const fecha = tm.fecha;
const dur = tm.dur;

fn isValidFormat(f: []const u8) bool {
    return std.mem.eql(u8, f, "all") or std.mem.eql(u8, f, "iso") or std.mem.eql(u8, f, "human") or std.mem.eql(u8, f, "unix");
}

fn resolveZ(ctx: proto.Ctx, zone_in: []const u8) !?zona.Z {
    return zona.resolveZone(zone_in) orelse {
        try proto.sendToolError(ctx.out, ctx.id, tm.msgDe(error.ZonaDesconocida));
        return null;
    };
}

fn sendJson(ctx: proto.Ctx, buf: []u8, w: *Io.Writer) !void {
    _ = buf;
    try proto.sendToolText(ctx.out, ctx.id, w.buffered());
}

fn errDe(ctx: proto.Ctx, e: anyerror) !void {
    try proto.sendToolError(ctx.out, ctx.id, msgFor(e));
}

/// Traduce un error (global) a mensaje. `msgDe` solo acepta `tm.Error`; aqui
/// mapeamos por código para no hacer un cast a un conjunto menor.
fn msgFor(e: anyerror) []const u8 {
    return switch (e) {
        error.FechaInvalida => tm.msgDe(error.FechaInvalida),
        error.DuracionInvalida => tm.msgDe(error.DuracionInvalida),
        error.Rango => tm.msgDe(error.Rango),
        error.ZonaDesconocida => tm.msgDe(error.ZonaDesconocida),
        error.FeriadoInvalido => tm.msgDe(error.FeriadoInvalido),
        error.PatronInvalido => tm.msgDe(error.PatronInvalido),
        error.FormatoInvalido => tm.msgDe(error.FormatoInvalido),
        else => "Error inesperado. Revisa los parámetros.",
    };
}

// ---------- time ----------

pub fn runTime(ctx: proto.Ctx) !void {
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    const format = proto.argStr(ctx.args, "format", "all");
    const patron = proto.argStrOpt(ctx.args, "patron");
    {
        var hbuf: [32]u8 = undefined;
        const hn = zona.normalizeZone(zone_in, &hbuf);
        if (std.mem.eql(u8, hn, "help") or std.mem.eql(u8, hn, "ayuda") or std.mem.eql(u8, hn, "?")) {
            try proto.sendToolText(ctx.out, ctx.id, "Usa la herramienta 'time_help' (topic=all). Ejemplo: time con zone=Lima, Tokyo o UTC-5 y format=iso|human|unix.");
            return;
        }
    }
    if (!isValidFormat(format)) return errDe(ctx, error.FormatoInvalido);
    if (patron) |p| {
        if (p.len > tm.MAX_PATRON) return errDe(ctx, error.PatronInvalido);
    }
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const t = tm.dateTimeIn(ctx.io, z);
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeTime(&w, t, z, format, patron) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

pub fn runLimaAlias(ctx: proto.Ctx) !void {
    const format = proto.argStr(ctx.args, "format", "all");
    const patron = proto.argStrOpt(ctx.args, "patron");
    if (!isValidFormat(format)) return errDe(ctx, error.FormatoInvalido);
    const z = zona.resolveZone("Lima").?;
    const t = tm.dateTimeIn(ctx.io, z);
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeTime(&w, t, z, format, patron) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

// ---------- fecha ----------

pub fn runFecha(ctx: proto.Ctx) !void {
    const fecha_in = proto.argStr(ctx.args, "fecha", "ahora");
    const suma_in = proto.argStr(ctx.args, "suma", "");
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    const format = proto.argStr(ctx.args, "format", "all");
    const patron = proto.argStrOpt(ctx.args, "patron");
    if (fecha_in.len > tm.MAX_FECHA or suma_in.len > tm.MAX_SUMA) {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: fecha o suma demasiado largas.");
        return;
    }
    if (!isValidFormat(format)) return errDe(ctx, error.FormatoInvalido);
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const now = tm.nowMs(ctx.io);
    const base = fecha.parseFecha(fecha_in, z, now) catch |e| return errDe(ctx, e);
    var target = base;
    if (suma_in.len > 0) {
        const d = dur.parse(suma_in) catch return errDe(ctx, error.DuracionInvalida);
        target = fecha.addDuracion(base, z, d) catch |e| return errDe(ctx, e);
    }
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeFecha(&w, target, base, z, format, suma_in, now, patron) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

// ---------- dif ----------

pub fn runDif(ctx: proto.Ctx) !void {
    const desde_in = proto.argStr(ctx.args, "desde", "");
    const hasta_in = proto.argStr(ctx.args, "hasta", "ahora");
    const en = proto.argStr(ctx.args, "en", "dias");
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    if (desde_in.len == 0) {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta desde. Ej: '2026-01-01'.");
        return;
    }
    if (desde_in.len > tm.MAX_FECHA or hasta_in.len > tm.MAX_FECHA) {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: fecha demasiado larga.");
        return;
    }
    const en_sec: i64 = if (std.mem.eql(u8, en, "segundos"))
        1
    else if (std.mem.eql(u8, en, "minutos"))
        60
    else if (std.mem.eql(u8, en, "horas"))
        3600
    else if (std.mem.eql(u8, en, "dias"))
        86400
    else if (std.mem.eql(u8, en, "semanas"))
        604800
    else {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: en debe ser segundos|minutos|horas|dias|semanas.");
        return;
    };
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const now = tm.nowMs(ctx.io);
    const m_desde = fecha.parseFecha(desde_in, z, now) catch |e| return errDe(ctx, e);
    const m_hasta = fecha.parseFecha(hasta_in, z, now) catch |e| return errDe(ctx, e);
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeDif(&w, m_desde, m_hasta, z, en, en_sec, now) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

// ---------- laborable ----------

const MAX_H = 128;

fn buildCfg(ctx: proto.Ctx, z: zona.Z, now: i64, exactas: *[MAX_H][3]i32, ne: *usize, anuales: *[MAX_H][2]u8, na: *usize) !?tm.feriados.Cfg {
    const pais_in = proto.argStr(ctx.args, "pais", "");
    const p = tm.feriados.parsePais(pais_in) orelse {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: pais debe ser pe|us|mx|es|cl|ar (o vacío).");
        return null;
    };
    ne.* = 0;
    na.* = 0;
    if (ctx.args) |a| {
        if (a == .object) {
            if (a.object.get("feriados")) |v| {
                if (v == .array) {
                    for (v.array.items) |item| {
                        if (item != .string) continue;
                        const s = std.mem.trim(u8, item.string, " \t");
                        if (s.len == 5 and s[2] == '-' and isDig(s[0]) and isDig(s[1]) and isDig(s[3]) and isDig(s[4])) {
                            if (na.* >= MAX_H) break;
                            anuales[na.*] = .{ @intCast((s[0] - '0') * 10 + (s[1] - '0')), @intCast((s[3] - '0') * 10 + (s[4] - '0')) };
                            na.* += 1;
                        } else {
                            const ms = fecha.parseFecha(s, z, now) catch {
                                try proto.sendToolError(ctx.out, ctx.id, tm.msgDe(error.FeriadoInvalido));
                                return null;
                            };
                            const cp = z.msToCivil(ms);
                            if (ne.* >= MAX_H) break;
                            exactas[ne.*] = .{ @intCast(cp.y), cp.mo, cp.d };
                            ne.* += 1;
                        }
                    }
                }
            }
        }
    }
    return tm.feriados.Cfg{ .pais = p, .exactas = exactas[0..ne.*], .anuales = anuales[0..na.*] };
}

fn isDig(c: u8) bool {
    return c >= '0' and c <= '9';
}

pub fn runLaborable(ctx: proto.Ctx) !void {
    const modo = proto.argStr(ctx.args, "modo", "contar");
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    const pais_in = proto.argStr(ctx.args, "pais", "");
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const now = tm.nowMs(ctx.io);
    var exactas: [MAX_H][3]i32 = undefined;
    var anuales: [MAX_H][2]u8 = undefined;
    var ne: usize = 0;
    var na: usize = 0;
    const cfg = (try buildCfg(ctx, z, now, &exactas, &ne, &anuales, &na)) orelse return;
    const pais_out: []const u8 = if (pais_in.len == 0) "ninguno" else pais_in;

    if (std.mem.eql(u8, modo, "contar")) {
        const desde_in = proto.argStr(ctx.args, "desde", "");
        const hasta_in = proto.argStr(ctx.args, "hasta", "ahora");
        if (desde_in.len == 0) {
            try proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta desde (modo=contar).");
            return;
        }
        const m_desde = fecha.parseFecha(desde_in, z, now) catch |e| return errDe(ctx, e);
        const m_hasta = fecha.parseFecha(hasta_in, z, now) catch |e| return errDe(ctx, e);
        const lab = tm.laborable.contar(m_desde, m_hasta, z, cfg);
        const a = z.msToCivil(m_desde);
        const b = z.msToCivil(m_hasta);
        var nat = tm.civil.daysFromCivil(b.y, b.mo, b.d) - tm.civil.daysFromCivil(a.y, a.mo, a.d);
        if (nat < 0) nat = -nat;
        var buf: [4096]u8 = undefined;
        var w: Io.Writer = .fixed(&buf);
        jsonw.writeLabContar(&w, m_desde, m_hasta, z, lab, nat, pais_out) catch |e| return errDe(ctx, e);
        try sendJson(ctx, &buf, &w);
        return;
    }
    if (std.mem.eql(u8, modo, "sumar")) {
        const fecha_in = proto.argStr(ctx.args, "fecha", "ahora");
        const dias_in = proto.argStr(ctx.args, "dias", "");
        if (dias_in.len == 0) {
            try proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta dias (modo=sumar).");
            return;
        }
        const n = std.fmt.parseInt(i64, std.mem.trim(u8, dias_in, " "), 10) catch {
            try proto.sendToolError(ctx.out, ctx.id, "Invalid params: dias debe ser un entero (puede ser negativo).");
            return;
        };
        const m = fecha.parseFecha(fecha_in, z, now) catch |e| return errDe(ctx, e);
        const res = tm.laborable.sumar(m, n, z, cfg) catch |e| return errDe(ctx, e);
        var buf: [4096]u8 = undefined;
        var w: Io.Writer = .fixed(&buf);
        jsonw.writeLabSumar(&w, m, n, res, z, pais_out) catch |e| return errDe(ctx, e);
        try sendJson(ctx, &buf, &w);
        return;
    }
    if (std.mem.eql(u8, modo, "es")) {
        const fecha_in = proto.argStr(ctx.args, "fecha", "ahora");
        const m = fecha.parseFecha(fecha_in, z, now) catch |e| return errDe(ctx, e);
        const cp = z.msToCivil(m);
        const wd = tm.civil.weekdayYmd(cp.y, cp.mo, cp.d);
        const es_lab = tm.laborable.esLaborableMs(m, z, cfg);
        const motivo: []const u8 = if (wd == 0 or wd == 6) "fin de semana" else if (tm.feriados.esFeriado(cp.y, cp.mo, cp.d, cfg)) "feriado" else "laborable";
        var buf: [4096]u8 = undefined;
        var w: Io.Writer = .fixed(&buf);
        jsonw.writeLabEs(&w, m, z, es_lab, motivo, pais_out) catch |e| return errDe(ctx, e);
        try sendJson(ctx, &buf, &w);
        return;
    }
    try proto.sendToolError(ctx.out, ctx.id, "Invalid params: modo debe ser contar|sumar|es.");
}

// ---------- detalle ----------

pub fn runDetalle(ctx: proto.Ctx) !void {
    const fecha_in = proto.argStr(ctx.args, "fecha", "ahora");
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    if (fecha_in.len > tm.MAX_FECHA) return errDe(ctx, error.FechaInvalida);
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const now = tm.nowMs(ctx.io);
    const m = fecha.parseFecha(fecha_in, z, now) catch |e| return errDe(ctx, e);
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeDetalle(&w, m, z) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

// ---------- epoca ----------

pub fn runEpoca(ctx: proto.Ctx) !void {
    const fecha_in = proto.argStr(ctx.args, "fecha", "ahora");
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    if (fecha_in.len > tm.MAX_FECHA) return errDe(ctx, error.FechaInvalida);
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const now = tm.nowMs(ctx.io);
    const m = fecha.parseFecha(fecha_in, z, now) catch |e| return errDe(ctx, e);
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeEpoca(&w, m, z) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

// ---------- formato ----------

pub fn runFormato(ctx: proto.Ctx) !void {
    const patron = proto.argStr(ctx.args, "patron", "");
    const fecha_in = proto.argStr(ctx.args, "fecha", "ahora");
    const zone_in = proto.argStr(ctx.args, "zone", "Lima");
    if (patron.len == 0 or patron.len > tm.MAX_PATRON) return errDe(ctx, error.PatronInvalido);
    const z = (try resolveZ(ctx, zone_in)) orelse return;
    const now = tm.nowMs(ctx.io);
    const m = fecha.parseFecha(fecha_in, z, now) catch |e| return errDe(ctx, e);
    var buf: [4096]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    jsonw.writeFormato(&w, patron, m, z) catch |e| return errDe(ctx, e);
    try sendJson(ctx, &buf, &w);
}

// ---------- help ----------

pub fn runHelp(ctx: proto.Ctx) !void {
    const topic = proto.argStr(ctx.args, "topic", "all");
    const md = ayuda.topicMd(topic) orelse {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: topic debe ser all|time|fecha|dif|laborable|detalle|epoca|formato|zones.");
        return;
    };
    try proto.sendToolText(ctx.out, ctx.id, md);
}
