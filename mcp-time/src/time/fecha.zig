// Fechas en español: parseo (clasico + lenguaje natural), aritmetica y textos
// relativos. Puro (el "ahora" y la zona los pasa el llamador).
//
// Formatos clasicos: ahora|hoy|ayer|mañana|anteayer, unix (s/ms, @ opcional),
// ISO (YYYY-MM-DD[Thh:mm[:ss[.mmm]][Z|±HH:MM]]), D/M/A, "D de mes de A",
// eventos historicos ("segunda guerra mundial", "apollo 11", "año 2400").
//
// Lenguaje natural: "próximo viernes", "el lunes que viene", "este sábado",
// "último lunes de mayo", "primer día de febrero", "fin de mes", "en 3 semanas",
// "hace 2 meses", "mañana a las 9", "próxima semana", "medianoche", "mediodía".

const std = @import("std");
const civil = @import("civil.zig");
const zona = @import("zona.zig");
const dur = @import("dur.zig");
const errs = @import("errs.zig");

pub const Error = errs.Error;

// ---------- Utilidades de texto ----------

fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

fn allDigits(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| {
        if (!isDigit(c)) return false;
    }
    return true;
}

fn lowerAscii(buf: []u8) []u8 {
    for (buf) |*c| {
        if (c.* >= 'A' and c.* <= 'Z') c.* += 32;
    }
    return buf;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn parseU(s: []const u8) Error!u64 {
    return std.fmt.parseInt(u64, s, 10) catch return error.FechaInvalida;
}

fn parse2(s: []const u8) Error!u8 {
    if (s.len != 2 or !isDigit(s[0]) or !isDigit(s[1])) return error.FechaInvalida;
    return @intCast((s[0] - '0') * 10 + (s[1] - '0'));
}

/// 1..12 o 0 si no es mes en español (acepta "setiembre" y abreviaturas).
pub fn mesNum(s: []const u8) u8 {
    if (eql(s, "setiembre")) return 9;
    const list = [_][]const u8{ "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre" };
    for (list, 0..) |m, i| {
        if (eql(s, m)) return @intCast(i + 1);
    }
    const abr = [_][]const u8{ "ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "set", "oct", "nov", "dic" };
    for (abr, 0..) |m, i| {
        if (eql(s, m)) {
            if (i == 9) return 9;
            if (i > 9) return @intCast(i);
            return @intCast(i + 1);
        }
    }
    return 0;
}

/// 0=domingo..6=sabado, o null. Acepta nombre completo y 3 letras (c/ sin tilde).
pub fn weekdayNum(s: []const u8) ?u8 {
    const full = [_]struct { n: []const u8, v: u8 }{
        .{ .n = "lunes", .v = 1 },     .{ .n = "martes", .v = 2 },
        .{ .n = "miércoles", .v = 3 },
        .{ .n = "miercoles", .v = 3 }, .{ .n = "jueves", .v = 4 },
        .{ .n = "viernes", .v = 5 },
        .{ .n = "sábado", .v = 6 },
        .{ .n = "sabado", .v = 6 },    .{ .n = "domingo", .v = 0 },
    };
    for (full) |f| {
        if (eql(s, f.n)) return f.v;
    }
    const abr = [_]struct { n: []const u8, v: u8 }{
        .{ .n = "lun", .v = 1 }, .{ .n = "mar", .v = 2 },
        .{ .n = "mié", .v = 3 },
        .{ .n = "mie", .v = 3 }, .{ .n = "jue", .v = 4 },
        .{ .n = "vie", .v = 5 },
        .{ .n = "sáb", .v = 6 },
        .{ .n = "sab", .v = 6 }, .{ .n = "dom", .v = 0 },
    };
    for (abr) |f| {
        if (eql(s, f.n)) return f.v;
    }
    return null;
}

/// Numero ordinal escrito: "primer"->1 ... "ultimo"->-1.
fn indexWord(s: []const u8) ?i32 {
    const t = [_]struct { n: []const u8, v: i32 }{
        .{ .n = "primer", .v = 1 },      .{ .n = "primero", .v = 1 }, .{ .n = "1er", .v = 1 },     .{ .n = "1ero", .v = 1 },
        .{ .n = "1ro", .v = 1 },
        .{ .n = "1º", .v = 1 },
        .{ .n = "1°", .v = 1 },
        .{ .n = "1o", .v = 1 },          .{ .n = "segundo", .v = 2 }, .{ .n = "2do", .v = 2 },
        .{ .n = "2º", .v = 2 },
        .{ .n = "2°", .v = 2 },
        .{ .n = "2o", .v = 2 },          .{ .n = "tercer", .v = 3 },  .{ .n = "tercero", .v = 3 }, .{ .n = "3er", .v = 3 },
        .{ .n = "3ro", .v = 3 },
        .{ .n = "3º", .v = 3 },
        .{ .n = "3°", .v = 3 },
        .{ .n = "3o", .v = 3 },          .{ .n = "cuarto", .v = 4 },  .{ .n = "4to", .v = 4 },
        .{ .n = "4º", .v = 4 },
        .{ .n = "5to", .v = 5 },         .{ .n = "ultimo", .v = -1 },
        .{ .n = "último", .v = -1 },
        .{ .n = "ultima", .v = -1 },
        .{ .n = "última", .v = -1 },
        .{ .n = "ultimo dia", .v = -1 },
    };
    for (t) |e| {
        if (eql(s, e.n)) return e.v;
    }
    return null;
}

fn isDia(s: []const u8) bool {
    return eql(s, "dia") or eql(s, "día");
}

// ---------- Eventos históricos / futuros ----------

const Event = struct { name: []const u8, y: i64, mo: u8, d: u8 };

const EVENTS = [_]Event{
    .{ .name = "toma de la bastilla", .y = 1789, .mo = 7, .d = 14 },
    .{ .name = "revolucion francesa", .y = 1789, .mo = 7, .d = 14 },
    .{ .name = "independencia de eeuu", .y = 1776, .mo = 7, .d = 4 },
    .{ .name = "independencia de usa", .y = 1776, .mo = 7, .d = 4 },
    .{ .name = "independencia del peru", .y = 1821, .mo = 7, .d = 28 },
    .{ .name = "independencia peru", .y = 1821, .mo = 7, .d = 28 },
    .{ .name = "primer vuelo wright", .y = 1903, .mo = 12, .d = 17 },
    .{ .name = "hundimiento del titanic", .y = 1912, .mo = 4, .d = 15 },
    .{ .name = "titanic", .y = 1912, .mo = 4, .d = 15 },
    .{ .name = "inicio de la primera guerra mundial", .y = 1914, .mo = 7, .d = 28 },
    .{ .name = "primera guerra mundial", .y = 1914, .mo = 7, .d = 28 },
    .{ .name = "fin de la primera guerra mundial", .y = 1918, .mo = 11, .d = 11 },
    .{ .name = "inicio de la segunda guerra mundial", .y = 1939, .mo = 9, .d = 1 },
    .{ .name = "segunda guerra mundial", .y = 1939, .mo = 9, .d = 1 },
    .{ .name = "sgm", .y = 1939, .mo = 9, .d = 1 },
    .{ .name = "wwii", .y = 1939, .mo = 9, .d = 1 },
    .{ .name = "bombardeo de hiroshima", .y = 1945, .mo = 8, .d = 6 },
    .{ .name = "hiroshima", .y = 1945, .mo = 8, .d = 6 },
    .{ .name = "dia de la victoria en europa", .y = 1945, .mo = 5, .d = 8 },
    .{ .name = "fin de la segunda guerra mundial", .y = 1945, .mo = 9, .d = 2 },
    .{ .name = "rendicion de japon", .y = 1945, .mo = 9, .d = 2 },
    .{ .name = "fundacion de la onu", .y = 1945, .mo = 10, .d = 24 },
    .{ .name = "onu", .y = 1945, .mo = 10, .d = 24 },
    .{ .name = "llegada a la luna", .y = 1969, .mo = 7, .d = 20 },
    .{ .name = "apollo 11", .y = 1969, .mo = 7, .d = 20 },
    .{ .name = "hombre en la luna", .y = 1969, .mo = 7, .d = 20 },
    .{ .name = "caida del muro de berlin", .y = 1989, .mo = 11, .d = 9 },
    .{ .name = "muro de berlin", .y = 1989, .mo = 11, .d = 9 },
    .{ .name = "atentados del 11s", .y = 2001, .mo = 9, .d = 11 },
    .{ .name = "11s", .y = 2001, .mo = 9, .d = 11 },
    .{ .name = "torres gemelas", .y = 2001, .mo = 9, .d = 11 },
    .{ .name = "eclipse total 2026", .y = 2026, .mo = 8, .d = 12 },
    .{ .name = "eclipse de 2026", .y = 2026, .mo = 8, .d = 12 },
    .{ .name = "eclipse total 2027", .y = 2027, .mo = 8, .d = 2 },
    .{ .name = "eclipse de 2027", .y = 2027, .mo = 8, .d = 2 },
    .{ .name = "cometa halley", .y = 2061, .mo = 7, .d = 28 },
    .{ .name = "halley", .y = 2061, .mo = 7, .d = 28 },
    .{ .name = "tricentenario del peru", .y = 2121, .mo = 7, .d = 28 },
    .{ .name = "ano 2400", .y = 2400, .mo = 1, .d = 1 },
    .{ .name = "año 2400", .y = 2400, .mo = 1, .d = 1 },
};

fn lookupEvent(s: []const u8) ?Event {
    for (EVENTS) |e| {
        if (eql(s, e.name)) return e;
    }
    return null;
}

/// Clave de evento: minusculas, sin tildes (ñ se conserva), sin espacios dobles.
fn eventKey(src: []const u8, dst: []u8) []u8 {
    var n: usize = 0;
    var i: usize = 0;
    var prev_space = true;
    while (i < src.len and n + 1 < dst.len) {
        const c = src[i];
        if (c == ' ' or c == '\t') {
            if (!prev_space) {
                dst[n] = ' ';
                n += 1;
            }
            prev_space = true;
            i += 1;
            continue;
        }
        prev_space = false;
        if (c == 0xC3 and i + 1 < src.len) {
            const d = src[i + 1];
            const base: ?u8 = switch (d) {
                0xA1, 0xA0 => 'a',
                0xA9, 0xA8 => 'e',
                0xAD, 0xAC => 'i',
                0xB3, 0xB2 => 'o',
                0xBA, 0xB9, 0xBC => 'u',
                else => null,
            };
            if (base) |b| {
                dst[n] = b;
                n += 1;
                i += 2;
                continue;
            }
        }
        dst[n] = if (c >= 'A' and c <= 'Z') c + 32 else c;
        n += 1;
        i += 1;
    }
    if (n > 0 and dst[n - 1] == ' ') n -= 1;
    return dst[0..n];
}

// ---------- Desplazamiento de dias preservando la hora ----------

fn shiftDays(now_ms: i64, z: zona.Z, delta: i64) Error!i64 {
    const p = z.msToCivil(now_ms);
    const day = civil.daysFromCivil(p.y, p.mo, p.d) + delta;
    const r = civil.civilFromDays(day);
    const base = try z.wallToMs(r.y, r.mo, r.d, p.h, p.mi, p.s);
    return base + @mod(now_ms, 1000);
}

// ---------- Aritmetica ----------

/// Suma meses de calendario (fija el dia si desborda: 31 ene + 1 mes = 28 feb).
pub fn addMonths(ms: i64, z: zona.Z, dm: i64) Error!i64 {
    if (dm == 0) return ms;
    const p = z.msToCivil(ms);
    const total: i64 = p.y * 12 + (@as(i64, p.mo) - 1) + dm;
    const y2: i64 = @divFloor(total, 12);
    const m2: u8 = @intCast(@mod(total, 12) + 1);
    if (y2 < 1 or y2 > civil.MAX_YEAR) return error.Rango;
    const d2 = @min(p.d, civil.dim(y2, m2));
    const base = try z.wallToMs(y2, m2, d2, p.h, p.mi, p.s);
    return base + @mod(ms, 1000);
}

pub fn addDuracion(ms: i64, z: zona.Z, d: dur.Dur) Error!i64 {
    var r = try addMonths(ms, z, d.months);
    r += d.secs * 1000;
    const y = z.msToCivil(r).y;
    if (y < 1 or y > civil.MAX_YEAR) return error.Rango;
    return r;
}

// ---------- Textos relativos ----------

fn plural(v: i64, sing: []const u8, plur: []const u8) []const u8 {
    return if (v == 1) sing else plur;
}

/// "hace 100 días" / "en 2 horas" / "ahora mismo" (buf >= 64).
pub fn relacion(now_ms: i64, target_ms: i64, buf: []u8) []u8 {
    const diff: i64 = target_ms - now_ms;
    const adiff: i64 = if (diff < 0) -diff else diff;
    if (adiff < 45000) return std.fmt.bufPrint(buf, "ahora mismo", .{}) catch buf[0..0];
    const fut = diff > 0;
    const pre = if (fut) "en " else "hace ";
    var tmp: [64]u8 = undefined;
    const body: []u8 = body: {
        if (adiff < 3600000) {
            const v: i64 = @divFloor(adiff, 60000);
            break :body std.fmt.bufPrint(&tmp, "{d} {s}", .{ v, plural(v, "minuto", "minutos") }) catch buf[0..0];
        } else if (adiff < 86400000) {
            const v: i64 = @divFloor(adiff, 3600000);
            break :body std.fmt.bufPrint(&tmp, "{d} {s}", .{ v, plural(v, "hora", "horas") }) catch buf[0..0];
        } else if (adiff < 30 * 86400000) {
            const v: i64 = @divFloor(adiff, 86400000);
            break :body std.fmt.bufPrint(&tmp, "{d} {s}", .{ v, plural(v, "día", "días") }) catch buf[0..0];
        } else if (adiff < 365 * 86400000) {
            const v: i64 = @divFloor(adiff, 30 * 86400000);
            break :body std.fmt.bufPrint(&tmp, "{d} {s}", .{ v, plural(v, "mes", "meses") }) catch buf[0..0];
        } else {
            const v: i64 = @divFloor(adiff, 365 * 86400000);
            break :body std.fmt.bufPrint(&tmp, "{d} {s}", .{ v, plural(v, "año", "años") }) catch buf[0..0];
        }
    };
    return std.fmt.bufPrint(buf, "{s}{s}", .{ pre, body }) catch buf[0..0];
}

/// "100 días" / "2 días, 3 horas" / "45 segundos" (buf >= 96).
pub fn desglose(abs_sec: i64, buf: []u8) []u8 {
    if (abs_sec == 0) return std.fmt.bufPrint(buf, "0 segundos", .{}) catch buf[0..0];
    var w: std.Io.Writer = .fixed(buf);
    var first = true;
    const d: i64 = @divFloor(abs_sec, 86400);
    const h: i64 = @divFloor(@mod(abs_sec, 86400), 3600);
    const m: i64 = @divFloor(@mod(abs_sec, 3600), 60);
    const s: i64 = @mod(abs_sec, 60);
    if (d > 0) {
        w.print("{d} {s}", .{ d, plural(d, "día", "días") }) catch return buf[0..0];
        first = false;
    }
    if (h > 0) {
        if (!first) w.writeAll(", ") catch return buf[0..0];
        w.print("{d} {s}", .{ h, plural(h, "hora", "horas") }) catch return buf[0..0];
        first = false;
    }
    if (m > 0) {
        if (!first) w.writeAll(", ") catch return buf[0..0];
        w.print("{d} {s}", .{ m, plural(m, "minuto", "minutos") }) catch return buf[0..0];
        first = false;
    }
    if (s > 0 or first) {
        if (!first) w.writeAll(", ") catch return buf[0..0];
        w.print("{d} {s}", .{ s, plural(s, "segundo", "segundos") }) catch return buf[0..0];
    }
    return w.buffered();
}

// ---------- Lenguaje natural ----------

const AtTime = struct { start: usize, h: u8, mi: u8, s: u8 };

/// Detecta " a las HH[:MM[:SS]]" (o " a la ") y devuelve donde empieza el marcador.
fn findAtTime(s: []const u8) ?AtTime {
    const markers = [_][]const u8{ " a las ", " a la " };
    for (markers) |mk| {
        if (std.mem.indexOf(u8, s, mk)) |idx| {
            const tail = std.mem.trim(u8, s[idx + mk.len ..], " ");
            if (tail.len == 0 or !isDigit(tail[0])) continue;
            var h: u8 = 0;
            var mi: u8 = 0;
            var se: u8 = 0;
            var i: usize = 0;
            var hd: usize = 0;
            while (i < tail.len and isDigit(tail[i]) and hd < 2) : (i += 1) {
                h = h * 10 + (tail[i] - '0');
                hd += 1;
            }
            if (hd == 0 or h > 23) continue;
            if (i + 2 < tail.len + 1 and i < tail.len and tail[i] == ':') {
                mi = (tail[i + 1] - '0') * 10 + (tail[i + 2] - '0');
                i += 3;
                if (i < tail.len and tail[i] == ':') {
                    se = (tail[i + 1] - '0') * 10 + (tail[i + 2] - '0');
                }
            }
            if (mi > 59 or se > 59) continue;
            return .{ .start = idx, .h = h, .mi = mi, .s = se };
        }
    }
    return null;
}

/// Interpreta frases naturales. Devuelve null si nada casa (para no romper el
/// parseo clasico).
pub fn parseNatural(low: []const u8, z: zona.Z, now_ms: i64) Error!?i64 {
    var work = std.mem.trim(u8, low, " ");
    if (work.len == 0) return null;
    const td = z.msToCivil(now_ms);
    var h: u8 = 0;
    var mi: u8 = 0;
    var s: u8 = 0;
    var has_time = false;
    if (findAtTime(work)) |at| {
        work = std.mem.trim(u8, work[0..at.start], " ");
        h = at.h;
        mi = at.mi;
        s = at.s;
        has_time = true;
    }

    // Dias relativos simples (+ hora opcional).
    const DayWord = struct { n: []const u8, delta: i64 };
    const words = [_]DayWord{
        .{ .n = "pasado mañana", .delta = 2 },
        .{ .n = "pasado manana", .delta = 2 },
        .{ .n = "anteayer", .delta = -2 },
        .{ .n = "ayer", .delta = -1 },
        .{ .n = "mañana", .delta = 1 },
        .{ .n = "manana", .delta = 1 },
        .{ .n = "hoy", .delta = 0 },
    };
    for (words) |w| {
        if (eql(work, w.n)) {
            if (has_time) {
                const day = civil.daysFromCivil(td.y, td.mo, td.d) + w.delta;
                const r = civil.civilFromDays(day);
                return try z.wallToMs(r.y, r.mo, r.d, h, mi, s);
            }
            if (w.delta == 0) return now_ms;
            return try shiftDays(now_ms, z, w.delta);
        }
    }

    // Semana/mes/año relativo.
    if (eql(work, "semana que viene") or eql(work, "próxima semana") or eql(work, "proxima semana") or eql(work, "la semana que viene"))
        return try shiftDays(now_ms, z, 7);
    if (eql(work, "mes que viene") or eql(work, "próximo mes") or eql(work, "proximo mes"))
        return try addMonths(now_ms, z, 1);
    if (eql(work, "año que viene") or eql(work, "ano que viene") or eql(work, "próximo año") or eql(work, "proximo ano"))
        return try addMonths(now_ms, z, 12);

    // Limites de periodo.
    if (eql(work, "medianoche")) return try z.wallToMs(td.y, td.mo, td.d, 0, 0, 0);
    if (eql(work, "mediodía") or eql(work, "mediodia")) return try z.wallToMs(td.y, td.mo, td.d, 12, 0, 0);
    if (eql(work, "fin de mes") or eql(work, "final de mes") or eql(work, "fin del mes")) {
        return try z.wallToMs(td.y, td.mo, civil.dim(td.y, td.mo), 23, 59, 59);
    }
    if (eql(work, "principio de mes") or eql(work, "inicio de mes") or eql(work, "comienzo de mes") or eql(work, "primer dia del mes") or eql(work, "primer día del mes")) {
        return try z.wallToMs(td.y, td.mo, 1, 0, 0, 0);
    }
    if (eql(work, "fin de año") or eql(work, "fin de ano") or eql(work, "fin del año")) {
        return try z.wallToMs(td.y, 12, 31, 23, 59, 59);
    }
    if (eql(work, "inicio de año") or eql(work, "inicio de ano") or eql(work, "principio de año")) {
        return try z.wallToMs(td.y, 1, 1, 0, 0, 0);
    }

    // Duraciones relativas: "en ...", "dentro de ...", "hace ...".
    const durPrefs = [_]struct { pre: []const u8, neg: bool }{
        .{ .pre = "hace ", .neg = true },
        .{ .pre = "dentro de ", .neg = false },
        .{ .pre = "en ", .neg = false },
    };
    for (durPrefs) |dp| {
        if (std.mem.startsWith(u8, work, dp.pre)) {
            const body = std.mem.trim(u8, work[dp.pre.len..], " ");
            var d = dur.parseEspanol(body) catch return error.DuracionInvalida;
            if (dp.neg) {
                d.months = -d.months;
                d.secs = -d.secs;
            }
            return try addDuracion(now_ms, z, d);
        }
    }

    // "de <mes>" con ordinal y dia/semana: "primer lunes de mayo", "ultimo dia de febrero".
    if (std.mem.indexOf(u8, work, " de ") != null) {
        if (try parseMesRelativo(work, td, z, h, mi, s, has_time)) |v| return v;
    }

    // Dia de la semana: "próximo viernes", "el lunes que viene", "este sábado".
    if (try parseWeekdayRel(work, td, z, h, mi, s)) |v| return v;

    return null;
}

fn parseWeekdayRel(work: []const u8, td: civil.Parts, z: zona.Z, h: u8, mi: u8, s: u8) Error!?i64 {
    var w = work;
    var prox = false;
    if (std.mem.startsWith(u8, w, "el ")) w = w[3..];
    const pres = [_][]const u8{ "próximo ", "proximo ", "próxima ", "proxima " };
    for (pres) |p| {
        if (std.mem.startsWith(u8, w, p)) {
            w = w[p.len..];
            prox = true;
            break;
        }
    }
    if (std.mem.startsWith(u8, w, "este ") or std.mem.startsWith(u8, w, "esta ")) {
        w = w[5..];
    }
    const sufs = [_][]const u8{ " que viene", " proximo", " próximo", " siguiente" };
    for (sufs) |p| {
        if (std.mem.endsWith(u8, w, p)) {
            w = std.mem.trim(u8, w[0 .. w.len - p.len], " ");
            prox = true;
            break;
        }
    }
    if (std.mem.startsWith(u8, w, "next ")) {
        w = w[5..];
        prox = true;
    }
    const wd = weekdayNum(w) orelse return null;
    const cur = civil.weekdayYmd(td.y, td.mo, td.d);
    var delta: i64 = @mod(@as(i64, wd) - cur + 7, 7);
    if (prox and delta == 0) delta = 7;
    const day = civil.daysFromCivil(td.y, td.mo, td.d) + delta;
    const r = civil.civilFromDays(day);
    return try z.wallToMs(r.y, r.mo, r.d, h, mi, s);
}

fn parseMesRelativo(work: []const u8, td: civil.Parts, z: zona.Z, h: u8, mi: u8, s: u8, has_time: bool) Error!?i64 {
    _ = has_time;
    var parts: [4][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.splitSequence(u8, work, " de ");
    while (it.next()) |p| {
        if (n >= parts.len) break;
        parts[n] = std.mem.trim(u8, p, " ");
        n += 1;
    }
    if (n < 2) return null;
    // Localiza el mes y el año.
    var mi_idx: ?usize = null;
    for (parts[0..n], 0..) |p, i| {
        if (mesNum(p) != 0) {
            mi_idx = i;
            break;
        }
    }
    const midx = mi_idx orelse return null;
    if (midx != 1) return null; // patron simple: "<ordinal> <dia|weekday> de <mes> [de <año>]"
    const mo = mesNum(parts[1]);
    var year: i64 = td.y;
    if (n >= 3 and allDigits(parts[2])) {
        year = @intCast(parseU(parts[2]) catch return null);
    }
    // prefix = parts[0]: "<ordinal> <dia|weekday>"
    var toks: [2][]const u8 = undefined;
    var tn: usize = 0;
    var pit = std.mem.splitScalar(u8, parts[0], ' ');
    while (pit.next()) |t| {
        if (t.len == 0) continue;
        if (tn >= 2) return null;
        toks[tn] = t;
        tn += 1;
    }
    if (tn != 2) return null;
    const nth = indexWord(toks[0]) orelse return null;
    var day: u8 = 0;
    if (isDia(toks[1])) {
        if (nth == -1) {
            day = civil.dim(year, mo);
        } else if (nth == 1) {
            day = 1;
        } else return null;
    } else {
        const wd = weekdayNum(toks[1]) orelse return null;
        day = civil.nthWeekdayOfMonth(year, mo, wd, nth);
        if (day > civil.dim(year, mo)) return error.FechaInvalida;
    }
    return try z.wallToMs(year, mo, day, h, mi, s);
}

// ---------- Parseo clasico ----------

pub fn parseFecha(raw: []const u8, z: zona.Z, now_ms: i64) Error!i64 {
    var lbuf: [256]u8 = undefined;
    const t0 = std.mem.trim(u8, raw, " \t\r\n");
    if (t0.len == 0 or t0.len >= lbuf.len) return error.FechaInvalida;
    @memcpy(lbuf[0..t0.len], t0);
    const low = lowerAscii(lbuf[0..t0.len]);

    if (try parseNatural(low, z, now_ms)) |v| return v;

    if (eql(low, "ahora") or eql(low, "now") or eql(low, "hoy")) return now_ms;
    if (eql(low, "ayer")) return try shiftDays(now_ms, z, -1);
    if (eql(low, "mañana") or eql(low, "manana")) return try shiftDays(now_ms, z, 1);
    if (eql(low, "anteayer")) return try shiftDays(now_ms, z, -2);
    if (eql(low, "pasado mañana") or eql(low, "pasado manana")) return try shiftDays(now_ms, z, 2);

    {
        var kbuf: [256]u8 = undefined;
        const key = eventKey(t0, &kbuf);
        if (lookupEvent(key)) |e| {
            return try z.wallToMs(e.y, e.mo, e.d, 0, 0, 0);
        }
    }

    var s: []const u8 = low;
    if (s.len > 0 and s[0] == '@') s = s[1..];
    if (s.len > 1 and s[0] == '-' and allDigits(s[1..])) {
        if (s.len - 1 > 10) return error.FechaInvalida;
        const sec = parseU(s[1..]) catch return error.FechaInvalida;
        if (sec > 62135596800) return error.Rango;
        return -@as(i64, @intCast(sec)) * 1000;
    }
    if (allDigits(s)) {
        if (s.len <= 10) {
            const sec = parseU(s) catch return error.FechaInvalida;
            if (sec > 253402300799) return error.Rango;
            return @as(i64, @intCast(sec)) * 1000;
        }
        if (s.len <= 13) {
            const ms = parseU(s) catch return error.FechaInvalida;
            if (ms > 253402300799000) return error.Rango;
            return @intCast(ms);
        }
        return error.FechaInvalida;
    }
    if (s.len >= 10 and isDigit(s[0]) and isDigit(s[1]) and isDigit(s[2]) and isDigit(s[3]) and s[4] == '-') {
        return parseIso(s, z);
    }
    if (std.mem.indexOfScalar(u8, s, '/') != null) {
        return parseDma(s, z);
    }
    if (std.mem.indexOf(u8, s, " de ") != null) {
        return parseDe(s, z);
    }
    return error.FechaInvalida;
}

fn parseIso(s: []const u8, z: zona.Z) Error!i64 {
    if (s.len < 10 or s[4] != '-' or s[7] != '-') return error.FechaInvalida;
    for ([_]usize{ 0, 1, 2, 3, 5, 6, 8, 9 }) |i| {
        if (!isDigit(s[i])) return error.FechaInvalida;
    }
    const y: i64 = @intCast(parseU(s[0..4]) catch return error.FechaInvalida);
    const mo = parse2(s[5..7]) catch return error.FechaInvalida;
    const d = parse2(s[8..10]) catch return error.FechaInvalida;
    var h: u8 = 0;
    var mi: u8 = 0;
    var se: u8 = 0;
    var rest: []const u8 = if (s.len > 10) s[10..] else "";
    if (rest.len > 0) {
        if (rest[0] != 't' and rest[0] != ' ') return error.FechaInvalida;
        rest = rest[1..];
        if (rest.len < 5 or rest[2] != ':') return error.FechaInvalida;
        h = parse2(rest[0..2]) catch return error.FechaInvalida;
        mi = parse2(rest[3..5]) catch return error.FechaInvalida;
        rest = rest[5..];
        if (rest.len >= 3 and rest[0] == ':') {
            se = parse2(rest[1..3]) catch return error.FechaInvalida;
            rest = rest[3..];
        }
        if (rest.len > 0 and rest[0] == '.') {
            var j: usize = 1;
            while (j < rest.len and isDigit(rest[j]) and j < 4) : (j += 1) {}
            if (j == 1) return error.FechaInvalida;
            rest = rest[j..];
        }
    }
    if (rest.len > 0) {
        if (rest[0] == 'z' and rest.len == 1) {
            return civil.wallToMs(y, mo, d, h, mi, se, 0);
        }
        if (rest[0] != '+' and rest[0] != '-') return error.FechaInvalida;
        const sign: i64 = if (rest[0] == '+') 1 else -1;
        const oh_mi = parseOffsetTail(rest[1..]) catch return error.FechaInvalida;
        return civil.wallToMs(y, mo, d, h, mi, se, @intCast(sign * oh_mi));
    }
    return z.wallToMs(y, mo, d, h, mi, se);
}

fn parseOffsetTail(s: []const u8) Error!i64 {
    if (s.len == 2 and allDigits(s)) {
        const h = parseU(s) catch return error.FechaInvalida;
        if (h > 14) return error.FechaInvalida;
        return @as(i64, @intCast(h)) * 60;
    }
    if (s.len == 4 and allDigits(s)) {
        const h = parseU(s[0..2]) catch return error.FechaInvalida;
        const m = parseU(s[2..4]) catch return error.FechaInvalida;
        if (h > 14 or m > 59) return error.FechaInvalida;
        return @as(i64, @intCast(h * 60 + m));
    }
    if (s.len == 5 and s[2] == ':') {
        const h = parseU(s[0..2]) catch return error.FechaInvalida;
        const m = parseU(s[3..5]) catch return error.FechaInvalida;
        if (h > 14 or m > 59) return error.FechaInvalida;
        return @as(i64, @intCast(h * 60 + m));
    }
    return error.FechaInvalida;
}

fn splitTime(s: []const u8) struct { date: []const u8, h: u8, mi: u8, se: u8 } {
    if (std.mem.lastIndexOfScalar(u8, s, ' ')) |sp| {
        const tail = s[sp + 1 ..];
        if (tail.len >= 4 and isDigit(tail[0]) and isDigit(tail[1]) and tail[2] == ':') {
            const hh = (tail[0] - '0') * 10 + (tail[1] - '0');
            if (tail.len >= 5 and isDigit(tail[3]) and isDigit(tail[4])) {
                const mm = (tail[3] - '0') * 10 + (tail[4] - '0');
                var ss: u8 = 0;
                if (tail.len >= 8 and tail[5] == ':' and isDigit(tail[6]) and isDigit(tail[7])) {
                    ss = (tail[6] - '0') * 10 + (tail[7] - '0');
                }
                if (hh <= 23 and mm <= 59 and ss <= 59) {
                    return .{ .date = std.mem.trim(u8, s[0..sp], " "), .h = hh, .mi = mm, .se = ss };
                }
            }
        }
    }
    return .{ .date = s, .h = 0, .mi = 0, .se = 0 };
}

fn parseDma(s: []const u8, z: zona.Z) Error!i64 {
    const st = splitTime(s);
    var it = std.mem.splitScalar(u8, st.date, '/');
    const ds = it.next() orelse return error.FechaInvalida;
    const ms = it.next() orelse return error.FechaInvalida;
    const ys = it.next() orelse return error.FechaInvalida;
    if (it.next() != null) return error.FechaInvalida;
    const d = parseU(std.mem.trim(u8, ds, " ")) catch return error.FechaInvalida;
    const mo = parseU(std.mem.trim(u8, ms, " ")) catch return error.FechaInvalida;
    const y: i64 = @intCast(parseU(std.mem.trim(u8, ys, " ")) catch return error.FechaInvalida);
    if (d < 1 or d > 31 or mo < 1 or mo > 12) return error.FechaInvalida;
    return z.wallToMs(y, @intCast(mo), @intCast(d), st.h, st.mi, st.se);
}

fn parseDe(s: []const u8, z: zona.Z) Error!i64 {
    const st = splitTime(s);
    var it = std.mem.splitSequence(u8, st.date, " de ");
    const ds = std.mem.trim(u8, it.next() orelse return error.FechaInvalida, " ");
    const ms = std.mem.trim(u8, it.next() orelse return error.FechaInvalida, " ");
    const ys = std.mem.trim(u8, it.next() orelse return error.FechaInvalida, " ");
    if (it.next() != null) return error.FechaInvalida;
    const d = parseU(ds) catch return error.FechaInvalida;
    const mo = mesNum(ms);
    if (mo == 0) return error.FechaInvalida;
    const y: i64 = @intCast(parseU(ys) catch return error.FechaInvalida);
    if (d < 1 or d > 31) return error.FechaInvalida;
    return z.wallToMs(y, mo, @intCast(d), st.h, st.mi, st.se);
}

// ---------- Tests ----------

fn utc() zona.Z {
    return zona.resolveZone("UTC").?;
}

test "fecha: parseo clasico ISO/DMA/de/unix/eventos" {
    const z = zona.resolveZone("Lima").?;
    const now: i64 = 1792169119000;
    const mid: i64 = 1792126800000; // 2026-10-16 00:00 Lima
    try std.testing.expectEqual(mid, try parseFecha("2026-10-16", z, now));
    try std.testing.expectEqual(mid, try parseFecha("16/10/2026", z, now));
    try std.testing.expectEqual(mid, try parseFecha("16 de octubre de 2026", z, now));
    try std.testing.expectEqual(mid, try parseFecha("1792126800", z, now));
    try std.testing.expectError(error.FechaInvalida, parseFecha("32 de octubre de 2026", z, now));
    try std.testing.expectError(error.FechaInvalida, parseFecha("29 de febrero de 2026", z, now));
    const sgm = try parseFecha("inicio de la segunda guerra mundial", z, now);
    try std.testing.expect(z.msToCivil(sgm).y == 1939);
}

test "fecha: lenguaje natural" {
    const z = utc();
    // Viernes 2026-10-16 11:00 UTC.
    const now = try z.wallToMs(2026, 10, 16, 11, 0, 0);
    // Próximo lunes = 2026-10-19.
    const pl = try parseFecha("próximo lunes", z, now);
    const p = z.msToCivil(pl);
    try std.testing.expect(p.y == 2026 and p.mo == 10 and p.d == 19 and p.h == 0);
    // Este viernes (hoy es viernes) = hoy 00:00.
    const ev = try parseFecha("este viernes", z, now);
    try std.testing.expect(z.msToCivil(ev).d == 16);
    // Lunes que viene = 19.
    const lq = try parseFecha("el lunes que viene", z, now);
    try std.testing.expect(z.msToCivil(lq).d == 19);
    // En 3 semanas = 6 de noviembre.
    const e3 = try parseFecha("en 3 semanas", z, now);
    try std.testing.expect(z.msToCivil(e3).d == 6);
    // Hace 2 meses = 16 de agosto.
    const h2 = try parseFecha("hace 2 meses", z, now);
    const ph = z.msToCivil(h2);
    try std.testing.expect(ph.mo == 8 and ph.d == 16);
    // Último lunes de mayo de 2026 = 25 de mayo.
    const ul = try parseFecha("último lunes de mayo de 2026", z, now);
    try std.testing.expect(z.msToCivil(ul).d == 25);
    // Primer día de febrero de 2027 = 1 de febrero.
    const pd = try parseFecha("primer día de febrero de 2027", z, now);
    try std.testing.expect(z.msToCivil(pd).mo == 2 and z.msToCivil(pd).d == 1);
    // Mañana a las 9.
    const ma = try parseFecha("mañana a las 9", z, now);
    const pm = z.msToCivil(ma);
    try std.testing.expect(pm.d == 17 and pm.h == 9);
    // Fin de mes = 31 de octubre 23:59:59.
    const fm = try parseFecha("fin de mes", z, now);
    try std.testing.expect(z.msToCivil(fm).d == 31);
    // Mediodía.
    try std.testing.expect(z.msToCivil(try parseFecha("mediodía", z, now)).h == 12);
}

test "fecha: aritmetica y DST aware" {
    const z = utc();
    const now = try z.wallToMs(2026, 10, 16, 12, 0, 0);
    const base = try parseFecha("2026-10-16", z, now);
    const r = try addDuracion(base, z, try dur.parseEspanol("-100 dias"));
    const p = z.msToCivil(r);
    try std.testing.expect(p.y == 2026 and p.mo == 7 and p.d == 8);
    // 31 ene + 1 mes = 28 feb.
    const e31 = try parseFecha("31/01/2026", z, now);
    const f28 = try addDuracion(e31, z, try dur.parseEspanol("1 mes"));
    try std.testing.expect(z.msToCivil(f28).mo == 2 and z.msToCivil(f28).d == 28);
    // DST: NY 8 marzo 2026 12:00 + 7 dias conserva la hora local (sigue 12:00).
    const ny = zona.resolveZone("New York").?;
    const m = try ny.wallToMs(2026, 3, 8, 12, 0, 0);
    const later = try addDuracion(m, ny, dur.Dur{ .secs = 7 * 86400 });
    try std.testing.expect(ny.msToCivil(later).h == 12);
}

test "fecha: textos relativos" {
    var b1: [64]u8 = undefined;
    try std.testing.expectEqualStrings("en 3 meses", relacion(1000, 1000 + 100 * 86400000, &b1));
    var b1b: [64]u8 = undefined;
    try std.testing.expectEqualStrings("hace 10 días", relacion(1000 + 10 * 86400000, 1000, &b1b));
    var b2: [96]u8 = undefined;
    try std.testing.expectEqualStrings("1 día, 1 hora, 1 minuto, 1 segundo", desglose(90061, &b2));
}
