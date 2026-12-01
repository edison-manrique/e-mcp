// Motor de horario de verano (DST) por REGLAS, sin tzdata externa.
// Cada regla vale para un rango de años y define dos fronteras ("nth weekday of
// month" a una hora dada) en las que los relojes saltan adelante/atras. Fuera de
// los años modelados se usa la hora estandar (documentado en el README).
//
// Diseno: en vez de codificar fechas fijas por año, se describe el *patron*
// (p.ej. "2do domingo de marzo a las 02:00 hora estandar local") y se calcula
// el instante exacto (ms Unix) para el año pedido. Asi cubre 1970..2100 sin
// tablas gigantes. El delta es uniforme (+60 min); el offset absoluto lo aporta
// la zona (std_min).

const std = @import("std");
const civil = @import("civil.zig");

pub const Ref = enum {
    utc, // la hora de la frontera esta en UTC
    local_std, // la hora de la frontera esta en hora estandar local
};

pub const Nth = enum { first, second, third, fourth, last };

pub const Boundary = struct {
    month: u8, // 1..12
    weekday: u8, // 0=domingo..6=sabado
    nth: Nth,
    sec_of_day: i32, // segundos desde medianoche (de la referencia)
    ref: Ref,
};

pub const Regla = struct {
    from_year: i16, // primer año inclusive
    to_year: i16, // ultimo año inclusive (9999 = abierto)
    delta_min: i16, // minutos que se suman al std durante el DST (tipicamente 60)
    start: Boundary, // instante en que empieza el DST (relojes adelante)
    end: Boundary, // instante en que termina el DST (relojes atras)
};

fn nthDay(y: i64, mo: u8, weekday: u8, nth: Nth) u8 {
    const n: i32 = switch (nth) {
        .first => 1,
        .second => 2,
        .third => 3,
        .fourth => 4,
        .last => -1,
    };
    return civil.nthWeekdayOfMonth(y, mo, weekday, n);
}

/// Instante (ms Unix) de una frontera en el año `y`, segun su referencia.
pub fn boundaryMs(b: Boundary, y: i64, std_min: i16) !i64 {
    const d = nthDay(y, b.month, b.weekday, b.nth);
    const h: u8 = @intCast(@divFloor(b.sec_of_day, 3600));
    const mi: u8 = @intCast(@divFloor(@mod(b.sec_of_day, 3600), 60));
    const s: u8 = @intCast(@mod(b.sec_of_day, 60));
    const off: i16 = switch (b.ref) {
        .utc => 0,
        .local_std => std_min,
    };
    return civil.wallToMs(y, b.month, d, h, mi, s, off);
}

/// Offset efectivo (minutos al este) en el instante `ms`, aplicando las reglas.
/// Si ninguna regla cubre el año, devuelve `std_min`.
pub fn offsetAt(rules: []const Regla, std_min: i16, ms: i64) i16 {
    if (rules.len == 0) return std_min;
    const y = civil.msToCivil(ms, 0).y;
    for (rules) |r| {
        if (y < r.from_year or y > r.to_year) continue;
        const s = boundaryMs(r.start, y, std_min) catch continue;
        const e = boundaryMs(r.end, y, std_min) catch continue;
        if (s < e) {
            // Hemisferio norte: DST entre start y end.
            return if (ms >= s and ms < e) std_min + r.delta_min else std_min;
        } else {
            // Hemisferio sur: DST desde start hasta fin de año y desde inicio hasta end.
            return if (ms >= s or ms < e) std_min + r.delta_min else std_min;
        }
    }
    return std_min;
}

// ---------- Reglas conocidas ----------

// Estados Unidos (2007+): 2do domingo de marzo 02:00 std -> 1er domingo de noviembre 02:00.
pub const US_2007 = Regla{
    .from_year = 2007,
    .to_year = 9999,
    .delta_min = 60,
    .start = .{ .month = 3, .weekday = 0, .nth = .second, .sec_of_day = 2 * 3600, .ref = .local_std },
    .end = .{ .month = 11, .weekday = 0, .nth = .first, .sec_of_day = 1 * 3600, .ref = .local_std },
};
// Estados Unidos (1987-2006): 1er domingo de abril -> ultimo domingo de octubre.
pub const US_1987 = Regla{
    .from_year = 1987,
    .to_year = 2006,
    .delta_min = 60,
    .start = .{ .month = 4, .weekday = 0, .nth = .first, .sec_of_day = 2 * 3600, .ref = .local_std },
    .end = .{ .month = 10, .weekday = 0, .nth = .last, .sec_of_day = 1 * 3600, .ref = .local_std },
};

// Union Europea (1996+): ultimo domingo de marzo 01:00 UTC -> ultimo domingo de octubre 01:00 UTC.
pub const EU_1996 = Regla{
    .from_year = 1996,
    .to_year = 9999,
    .delta_min = 60,
    .start = .{ .month = 3, .weekday = 0, .nth = .last, .sec_of_day = 3600, .ref = .utc },
    .end = .{ .month = 10, .weekday = 0, .nth = .last, .sec_of_day = 3600, .ref = .utc },
};
// Union Europea (1981-1995): ultimo domingo de marzo -> ultimo domingo de septiembre (01:00 UTC).
pub const EU_1981 = Regla{
    .from_year = 1981,
    .to_year = 1995,
    .delta_min = 60,
    .start = .{ .month = 3, .weekday = 0, .nth = .last, .sec_of_day = 3600, .ref = .utc },
    .end = .{ .month = 9, .weekday = 0, .nth = .last, .sec_of_day = 3600, .ref = .utc },
};

// Australia/Sydney (2008+): 1er domingo de octubre 02:00 -> 1er domingo de abril 02:00 (austral).
pub const AU_2008 = Regla{
    .from_year = 2008,
    .to_year = 9999,
    .delta_min = 60,
    .start = .{ .month = 10, .weekday = 0, .nth = .first, .sec_of_day = 2 * 3600, .ref = .local_std },
    .end = .{ .month = 4, .weekday = 0, .nth = .first, .sec_of_day = 2 * 3600, .ref = .local_std },
};

// Nueva Zelanda (2007+): ultimo domingo de septiembre 02:00 -> 1er domingo de abril 02:00.
pub const NZ_2007 = Regla{
    .from_year = 2007,
    .to_year = 9999,
    .delta_min = 60,
    .start = .{ .month = 9, .weekday = 0, .nth = .last, .sec_of_day = 2 * 3600, .ref = .local_std },
    .end = .{ .month = 4, .weekday = 0, .nth = .first, .sec_of_day = 2 * 3600, .ref = .local_std },
};

// Chile (2016+): 1er domingo de septiembre 00:00 -> 1er domingo de abril 00:00.
pub const CL_2016 = Regla{
    .from_year = 2016,
    .to_year = 9999,
    .delta_min = 60,
    .start = .{ .month = 9, .weekday = 0, .nth = .first, .sec_of_day = 0, .ref = .local_std },
    .end = .{ .month = 4, .weekday = 0, .nth = .first, .sec_of_day = 0, .ref = .local_std },
};

// Egipto (2023+): ultimo viernes de abril 00:00 -> ultimo viernes de octubre 00:00.
pub const EG_2023 = Regla{
    .from_year = 2023,
    .to_year = 9999,
    .delta_min = 60,
    .start = .{ .month = 4, .weekday = 5, .nth = .last, .sec_of_day = 0, .ref = .local_std },
    .end = .{ .month = 10, .weekday = 5, .nth = .last, .sec_of_day = 0, .ref = .local_std },
};

const US_RULES = [_]Regla{ US_2007, US_1987 };
const EU_RULES = [_]Regla{ EU_1996, EU_1981 };
const AU_RULES = [_]Regla{AU_2008};
const NZ_RULES = [_]Regla{NZ_2007};
const CL_RULES = [_]Regla{CL_2016};
const EG_RULES = [_]Regla{EG_2023};

/// Reglas predefinidas (nombradas por familia) para las zonas de la tabla.
pub fn usRules() []const Regla {
    return &US_RULES;
}
pub fn euRules() []const Regla {
    return &EU_RULES;
}
pub fn auRules() []const Regla {
    return &AU_RULES;
}
pub fn nzRules() []const Regla {
    return &NZ_RULES;
}
pub fn clRules() []const Regla {
    return &CL_RULES;
}
pub fn egRules() []const Regla {
    return &EG_RULES;
}

// ---------- Tests ----------

test "dst: EEUU (invierno, verano y frontera)" {
    const us = usRules();
    const jul = try civil.wallToMs(2026, 7, 1, 12, 0, 0, -300);
    try std.testing.expectEqual(@as(i16, -240), offsetAt(us, -300, jul));
    const ene = try civil.wallToMs(2026, 1, 1, 12, 0, 0, -300);
    try std.testing.expectEqual(@as(i16, -300), offsetAt(us, -300, ene));
    // 2do domingo de marzo 2026 = 8; 02:00 std (07:00 UTC) salta a DST.
    const before = try civil.wallToMs(2026, 3, 8, 6, 59, 0, 0);
    const after = try civil.wallToMs(2026, 3, 8, 7, 1, 0, 0);
    try std.testing.expectEqual(@as(i16, -300), offsetAt(us, -300, before));
    try std.testing.expectEqual(@as(i16, -240), offsetAt(us, -300, after));
}

test "dst: UE (Madrid invierno/verano)" {
    const eu = euRules();
    const s = try civil.wallToMs(2026, 7, 15, 12, 0, 0, 60);
    try std.testing.expectEqual(@as(i16, 120), offsetAt(eu, 60, s));
    const w = try civil.wallToMs(2026, 1, 15, 12, 0, 0, 60);
    try std.testing.expectEqual(@as(i16, 60), offsetAt(eu, 60, w));
}

test "dst: hemisferio sur (Sydney)" {
    const au = auRules();
    const ene = try civil.wallToMs(2026, 1, 15, 12, 0, 0, 600);
    try std.testing.expectEqual(@as(i16, 660), offsetAt(au, 600, ene));
    const jul = try civil.wallToMs(2026, 7, 15, 12, 0, 0, 600);
    try std.testing.expectEqual(@as(i16, 600), offsetAt(au, 600, jul));
}

test "dst: fuera de rango cae a hora estandar" {
    const us = usRules();
    const y1800 = try civil.wallToMs(1850, 7, 1, 12, 0, 0, -300);
    try std.testing.expectEqual(@as(i16, -300), offsetAt(us, -300, y1800));
}
