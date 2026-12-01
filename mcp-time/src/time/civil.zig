// Calendario gregoriano proleptico (puro, sin IO ni zona horaria).
// Fuente unica de la aritmetica de dias/segundos: todo lo demas construye
// encima. Algoritmos de Howard Hinnant (days_from_civil / civil_from_days).
// Años validos 1..9999.

const std = @import("std");

pub const MAX_YEAR: i64 = 9999;

pub const Parts = struct {
    y: i64,
    mo: u8,
    d: u8,
    h: u8,
    mi: u8,
    s: u8,
};

pub fn isLeap(y: i64) bool {
    return @mod(y, 4) == 0 and (@mod(y, 100) != 0 or @mod(y, 400) == 0);
}

pub fn dim(y: i64, mo: u8) u8 {
    return switch (mo) {
        1, 3, 5, 7, 8, 10, 12 => 31,
        4, 6, 9, 11 => 30,
        else => if (isLeap(y)) 29 else 28,
    };
}

/// Dias desde 1970-01-01 (negativos antes de 1970).
pub fn daysFromCivil(y: i64, mo: u8, d: u8) i64 {
    var yy = y;
    const m: i64 = mo;
    yy -= if (m <= 2) 1 else 0;
    const era: i64 = @divFloor(yy, 400);
    const yoe: i64 = yy - era * 400;
    const mp: i64 = @mod(m + 9, 12);
    const doy: i64 = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe: i64 = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

pub fn civilFromDays(z: i64) Parts {
    const zz = z + 719468;
    const era: i64 = @divFloor(zz, 146097);
    const doe: i64 = zz - era * 146097;
    const yoe: i64 = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    var y: i64 = yoe + era * 400;
    const doy: i64 = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp: i64 = @divFloor(5 * doy + 2, 153);
    const d: i64 = doy - @divFloor(153 * mp + 2, 5) + 1;
    var m: i64 = mp + 3;
    if (m > 12) {
        m -= 12;
        y += 1;
    }
    return .{ .y = y, .mo = @intCast(m), .d = @intCast(d), .h = 0, .mi = 0, .s = 0 };
}

pub fn validYmd(y: i64, mo: u8, d: u8) bool {
    return y >= 1 and y <= MAX_YEAR and mo >= 1 and mo <= 12 and d >= 1 and d <= dim(y, mo);
}

/// Hora "de pared" (local, ya desplazada) -> ms Unix. off = minutos al este.
pub fn wallToMs(y: i64, mo: u8, d: u8, h: u8, mi: u8, s: u8, off_min: i16) !i64 {
    if (y < 1 or y > MAX_YEAR) return error.Rango;
    if (mo < 1 or mo > 12 or d < 1 or d > dim(y, mo)) return error.FechaInvalida;
    if (h > 23 or mi > 59 or s > 59) return error.FechaInvalida;
    const days = daysFromCivil(y, mo, d);
    const sec: i64 = days * 86400 + @as(i64, h) * 3600 + @as(i64, mi) * 60 + s - @as(i64, off_min) * 60;
    return sec * 1000;
}

/// ms Unix -> hora de pared con offset fijo (off minutos al este).
pub fn msToCivil(ms: i64, off_min: i16) Parts {
    const sec: i64 = @divFloor(ms, 1000) + @as(i64, off_min) * 60;
    const days: i64 = @divFloor(sec, 86400);
    const sod: i64 = @mod(sec, 86400);
    var p = civilFromDays(days);
    p.h = @intCast(@divFloor(sod, 3600));
    p.mi = @intCast(@divFloor(@mod(sod, 3600), 60));
    p.s = @intCast(@mod(sod, 60));
    return p;
}

/// 0=domingo..6=sabado (dia civil segun off).
pub fn weekday(ms: i64, off_min: i16) u8 {
    const sec: i64 = @divFloor(ms, 1000) + @as(i64, off_min) * 60;
    const days: i64 = @divFloor(sec, 86400);
    return @intCast(@mod(days + 4, 7));
}

/// 0=domingo..6=sabado para una fecha del calendario.
pub fn weekdayYmd(y: i64, mo: u8, d: u8) u8 {
    return @intCast(@mod(daysFromCivil(y, mo, d) + 4, 7));
}

/// Dia del año 1..366.
pub fn dayOfYear(y: i64, mo: u8, d: u8) u16 {
    return @intCast(daysFromCivil(y, mo, d) - daysFromCivil(y, 1, 1) + 1);
}

/// N-esimo (o ultimo, nth=-1) dia de la semana del mes. weekday 0=domingo.
pub fn nthWeekdayOfMonth(y: i64, mo: u8, weekday_w: u8, nth: i32) u8 {
    const first_dow: i32 = @intCast(@mod(daysFromCivil(y, mo, 1) + 4, 7));
    var day: i32 = 1 + @mod(@as(i32, weekday_w) - first_dow + 7, 7);
    if (nth < 0) {
        const last = dim(y, mo);
        while (day + 7 <= last) day += 7;
        return @intCast(day);
    }
    day += (nth - 1) * 7;
    return @intCast(day);
}

// ---------- Tests ----------

test "civil: ida y vuelta de dias" {
    try std.testing.expect(daysFromCivil(1970, 1, 1) == 0);
    const z = daysFromCivil(2026, 10, 16);
    const p0 = civilFromDays(z);
    try std.testing.expect(p0.y == 2026 and p0.mo == 10 and p0.d == 16);
    try std.testing.expect(daysFromCivil(p0.y, p0.mo, p0.d) == z);
    try std.testing.expect(isLeap(2024) and !isLeap(2026) and dim(2024, 2) == 29);
    try std.testing.expect(!isLeap(1900) and isLeap(2000));
}

test "civil: dia del año y n-esimo dia de la semana" {
    try std.testing.expectEqual(@as(u16, 1), dayOfYear(2026, 1, 1));
    try std.testing.expectEqual(@as(u16, 60), dayOfYear(2026, 3, 1)); // no bisiesto
    try std.testing.expectEqual(@as(u16, 61), dayOfYear(2024, 3, 1)); // bisiesto
    // 2do domingo de marzo 2026 = 8; ultimo domingo de octubre 2026 = 25.
    try std.testing.expectEqual(@as(u8, 8), nthWeekdayOfMonth(2026, 3, 0, 2));
    try std.testing.expectEqual(@as(u8, 25), nthWeekdayOfMonth(2026, 10, 0, -1));
    // 4to jueves de noviembre 2026 = 26.
    try std.testing.expectEqual(@as(u8, 26), nthWeekdayOfMonth(2026, 11, 4, 4));
}
