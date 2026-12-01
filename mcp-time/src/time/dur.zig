// Duraciones: español ("100 dias", "-3 horas", "1 año, 2 meses") e ISO-8601
// ("P1Y2M3DT4H5M6S"). Puro. La representacion separa meses (calendario) de
// segundos (reloj) porque un mes no tiene longitud fija.
//
// La suma real la hace `fecha.addDuracion`: primero aplica meses (calendario,
// fijando el dia si desborda) y luego los segundos (reloj de pared DST-aware).

const std = @import("std");

fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

fn lowerAscii(buf: []u8) []u8 {
    for (buf) |*c| {
        if (c.* >= 'A' and c.* <= 'Z') c.* += 32;
    }
    return buf;
}

fn isUnit(s: []const u8, opts: []const []const u8) bool {
    for (opts) |o| {
        if (std.mem.eql(u8, s, o)) return true;
    }
    return false;
}

pub const Dur = struct {
    months: i64 = 0,
    secs: i64 = 0,

    pub fn isZero(self: Dur) bool {
        return self.months == 0 and self.secs == 0;
    }
};

pub const Error = error{DuracionInvalida};

// ---------- Español ----------

pub fn parseEspanol(raw: []const u8) Error!Dur {
    var lbuf: [256]u8 = undefined;
    const t0 = std.mem.trim(u8, raw, " \t\r\n");
    if (t0.len == 0 or t0.len >= lbuf.len) return error.DuracionInvalida;
    @memcpy(lbuf[0..t0.len], t0);
    const low = lowerAscii(lbuf[0..t0.len]);
    var months: i64 = 0;
    var secs: i64 = 0;
    var it = std.mem.splitScalar(u8, low, ',');
    var nparts: usize = 0;
    while (it.next()) |chunk| {
        const c = std.mem.trim(u8, chunk, " ");
        if (c.len == 0) continue;
        nparts += 1;
        if (nparts > 8) return error.DuracionInvalida;
        var j: usize = 0;
        if (j < c.len and (c[j] == '+' or c[j] == '-')) j += 1;
        const ns = j;
        while (j < c.len and isDigit(c[j])) : (j += 1) {}
        if (j == ns) return error.DuracionInvalida;
        const neg = c[0] == '-';
        const n: i64 = std.fmt.parseInt(i64, c[ns..j], 10) catch return error.DuracionInvalida;
        const unit = std.mem.trim(u8, c[j..], " ");
        if (unit.len == 0) return error.DuracionInvalida;
        const v = if (neg) -n else n;
        if (isUnit(unit, &.{ "s", "seg", "segundo", "segundos" })) {
            secs += v;
        } else if (isUnit(unit, &.{ "min", "minuto", "minutos" })) {
            secs += v * 60;
        } else if (isUnit(unit, &.{ "h", "hora", "horas" })) {
            secs += v * 3600;
        } else if (isUnit(unit, &.{ "d", "dia", "dias", "día", "días" })) {
            secs += v * 86400;
        } else if (isUnit(unit, &.{ "sem", "semana", "semanas" })) {
            secs += v * 7 * 86400;
        } else if (isUnit(unit, &.{ "mes", "meses" })) {
            months += v;
        } else if (isUnit(unit, &.{ "a", "ano", "anos", "año", "años" })) {
            months += v * 12;
        } else {
            return error.DuracionInvalida;
        }
    }
    if (nparts == 0) return error.DuracionInvalida;
    return .{ .months = months, .secs = secs };
}

// ---------- ISO-8601 (P... / PT...) ----------

/// Lee un entero (con fraccion opcional truncada) desde `i` y avanza `i`.
fn readNum(s: []const u8, i: *usize) ?i64 {
    const start = i.*;
    var whole: i64 = 0;
    var any = false;
    while (i.* < s.len and isDigit(s[i.*])) : (i.* += 1) {
        whole = whole * 10 + (s[i.*] - '0');
        any = true;
        if (whole > 100_000_000_000_000) return null;
    }
    if (i.* < s.len and s[i.*] == '.') {
        i.* += 1;
        while (i.* < s.len and isDigit(s[i.*])) : (i.* += 1) {
            any = true; // la fraccion se trunca (segundos enteros)
        }
    }
    if (!any) return null;
    _ = start;
    return whole;
}

pub fn parseIso(raw: []const u8) Error!Dur {
    var s = std.mem.trim(u8, raw, " \t\r\n");
    if (s.len < 2) return error.DuracionInvalida;
    if (s[0] != 'P' and s[0] != 'p') return error.DuracionInvalida;
    s = s[1..];
    var months: i64 = 0;
    var secs: i64 = 0;
    var i: usize = 0;
    var in_time = false;
    var any = false;
    while (i < s.len) {
        if (s[i] == 'T' or s[i] == 't') {
            if (in_time) return error.DuracionInvalida;
            in_time = true;
            i += 1;
            continue;
        }
        const n = readNum(s, &i) orelse return error.DuracionInvalida;
        if (i >= s.len) return error.DuracionInvalida;
        const unit = s[i];
        i += 1;
        any = true;
        if (!in_time) {
            switch (unit) {
                'Y', 'y' => months += n * 12,
                'M', 'm' => months += n,
                'W', 'w' => secs += n * 7 * 86400,
                'D', 'd' => secs += n * 86400,
                else => return error.DuracionInvalida,
            }
        } else {
            switch (unit) {
                'H', 'h' => secs += n * 3600,
                'M', 'm' => secs += n * 60,
                'S', 's' => secs += n,
                else => return error.DuracionInvalida,
            }
        }
    }
    if (!any) return error.DuracionInvalida;
    return .{ .months = months, .secs = secs };
}

/// Acepta cualquiera de los dos formatos (ISO si empieza con P/p).
pub fn parse(raw: []const u8) Error!Dur {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len > 0 and (t[0] == 'P' or t[0] == 'p')) return parseIso(t);
    return parseEspanol(t);
}

/// Formatea a ISO-8601 (buf >= 64). Ej: P1Y2M3DT4H5M6S.
pub fn toIso(d: Dur, buf: []u8) []u8 {
    var w: std.Io.Writer = .fixed(buf);
    w.writeAll("P") catch return buf[0..0];
    const neg_total = d.months < 0 or d.secs < 0;
    const a_months: i64 = if (d.months < 0) -d.months else d.months;
    var a_secs: i64 = if (d.secs < 0) -d.secs else d.secs;
    if (neg_total) w.writeAll("-") catch return buf[0..0];
    const years: i64 = @divTrunc(a_months, 12);
    const mons: i64 = @mod(a_months, 12);
    const days: i64 = @divTrunc(a_secs, 86400);
    a_secs = @mod(a_secs, 86400);
    const hours: i64 = @divTrunc(a_secs, 3600);
    a_secs = @mod(a_secs, 3600);
    const mins: i64 = @divTrunc(a_secs, 60);
    const secs: i64 = @mod(a_secs, 60);
    if (years != 0) w.print("{d}Y", .{years}) catch return buf[0..0];
    if (mons != 0) w.print("{d}M", .{mons}) catch return buf[0..0];
    if (days != 0) w.print("{d}D", .{days}) catch return buf[0..0];
    if (hours != 0 or mins != 0 or secs != 0) {
        w.writeAll("T") catch return buf[0..0];
        if (hours != 0) w.print("{d}H", .{hours}) catch return buf[0..0];
        if (mins != 0) w.print("{d}M", .{mins}) catch return buf[0..0];
        if (secs != 0) w.print("{d}S", .{secs}) catch return buf[0..0];
    }
    if (d.isZero()) {
        // P0D es valido; evita "P" a secas.
        if (std.mem.endsWith(u8, w.buffered(), "P")) w.writeAll("0D") catch return buf[0..0];
    }
    return w.buffered();
}

// ---------- Tests ----------

test "dur: español" {
    const a = try parseEspanol("100 dias");
    try std.testing.expectEqual(@as(i64, 100 * 86400), a.secs);
    const b = try parseEspanol("-3 horas");
    try std.testing.expectEqual(@as(i64, -3 * 3600), b.secs);
    const c = try parseEspanol("1 año, 2 meses, 3 dias, 4 horas");
    try std.testing.expectEqual(@as(i64, 14), c.months);
    try std.testing.expectEqual(@as(i64, 3 * 86400 + 4 * 3600), c.secs);
    try std.testing.expectError(error.DuracionInvalida, parseEspanol("100 lustros"));
    try std.testing.expectError(error.DuracionInvalida, parseEspanol(""));
}

test "dur: ISO-8601 ida y vuelta" {
    const a = try parseIso("P1Y2M3DT4H5M6S");
    try std.testing.expectEqual(@as(i64, 14), a.months);
    try std.testing.expectEqual(@as(i64, 3 * 86400 + 4 * 3600 + 5 * 60 + 6), a.secs);
    try std.testing.expectEqual(@as(i64, 14 * 86400), (try parseIso("P2W")).secs);
    try std.testing.expectEqual(@as(i64, 90), (try parseIso("PT1M30S")).secs);
    try std.testing.expectEqual(@as(i64, 1), (try parseIso("PT1.5S")).secs); // fraccion truncada
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("P1Y2M3DT4H5M6S", toIso(a, &buf));
    const z = Dur{};
    try std.testing.expectEqualStrings("P0D", toIso(z, &buf));
    try std.testing.expectError(error.DuracionInvalida, parseIso("P1X"));
}

test "dur: parse elige formato" {
    try std.testing.expectEqual(@as(i64, 86400), (try parse("1 dia")).secs);
    try std.testing.expectEqual(@as(i64, 86400), (try parse("P1D")).secs);
}
