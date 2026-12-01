// Feriados: presets por pais + feriados personalizados. Puro.
// Los presets incluyen las fiestas nacionales principales. NO se modelan los
// "traslados" (feriados movidos al lunes) ni feriados regionales/provinciales:
// son el caso mas comun y suficiente para calcular dias laborables.
// La Pascua se calcula con el algoritmo gregoriano anonimo (Meeus/Jones/Butcher).

const std = @import("std");
const civil = @import("civil.zig");

pub const Pais = enum { ninguno, pe, us, mx, es, cl, ar };

pub fn parsePais(s: []const u8) ?Pais {
    if (std.mem.eql(u8, s, "") or std.mem.eql(u8, s, "ninguno") or std.mem.eql(u8, s, "none")) return .ninguno;
    if (std.mem.eql(u8, s, "pe") or std.mem.eql(u8, s, "peru") or std.mem.eql(u8, s, "perú")) return .pe;
    if (std.mem.eql(u8, s, "us") or std.mem.eql(u8, s, "usa") or std.mem.eql(u8, s, "eeuu") or std.mem.eql(u8, s, "estados unidos")) return .us;
    if (std.mem.eql(u8, s, "mx") or std.mem.eql(u8, s, "mexico") or std.mem.eql(u8, s, "méxico")) return .mx;
    if (std.mem.eql(u8, s, "es") or std.mem.eql(u8, s, "espana") or std.mem.eql(u8, s, "españa")) return .es;
    if (std.mem.eql(u8, s, "cl") or std.mem.eql(u8, s, "chile")) return .cl;
    if (std.mem.eql(u8, s, "ar") or std.mem.eql(u8, s, "argentina")) return .ar;
    return null;
}

/// Configuracion de feriados: preset de pais + listas propias.
pub const Cfg = struct {
    pais: Pais = .ninguno,
    /// Fechas exactas, como (año, mes, dia).
    exactas: []const [3]i32 = &.{},
    /// Recurrentes anuales, como (mes, dia).
    anuales: []const [2]u8 = &.{},
};

pub fn esFeriado(y: i64, mo: u8, d: u8, cfg: Cfg) bool {
    for (cfg.exactas) |e| {
        if (e[0] == y and e[1] == mo and e[2] == d) return true;
    }
    for (cfg.anuales) |a| {
        if (a[0] == mo and a[1] == d) return true;
    }
    return pais(y, mo, d, cfg.pais);
}

// ---------- Pascua y offsets ----------

pub const Dia = struct { mo: u8, d: u8 };

/// Domingo de Pascua (gregoriano) del año `y`.
pub fn pascua(y: i64) Dia {
    const a = @mod(y, 19);
    const b = @divTrunc(y, 100);
    const c = @mod(y, 100);
    const dd = @divTrunc(b, 4);
    const e = @mod(b, 4);
    const f = @divTrunc(b + 8, 25);
    const g = @divTrunc(b - f + 1, 3);
    const h = @mod(19 * a + b - dd - g + 15, 30);
    const i = @divTrunc(c, 4);
    const k = @mod(c, 4);
    const l = @mod(32 + 2 * e + 2 * i - h - k, 7);
    const m = @divTrunc(a + 11 * h + 22 * l, 451);
    const v = h + l - 7 * m + 114;
    return .{ .mo = @intCast(@divTrunc(v, 31)), .d = @intCast(@mod(v, 31) + 1) };
}

/// Fecha de Pascua + `off` dias (negativo = antes), como (mes, dia).
pub fn pascuaOff(y: i64, off: i64) Dia {
    const p = pascua(y);
    const z = civil.daysFromCivil(y, p.mo, p.d) + off;
    const r = civil.civilFromDays(z);
    return .{ .mo = r.mo, .d = r.d };
}

fn nth(y: i64, mo: u8, wd: u8, n: i32) u8 {
    return civil.nthWeekdayOfMonth(y, mo, wd, n);
}

fn fixed(mo: u8, d: u8) Dia {
    return .{ .mo = mo, .d = d };
}

fn diaEs(d: Dia, mo: u8, dd: u8) bool {
    return d.mo == mo and d.d == dd;
}

/// Festivo de un pais (nominal; sin traslados).
pub fn pais(y: i64, mo: u8, d: u8, p: Pais) bool {
    switch (p) {
        .ninguno => return false,
        .us => {
            if (mo == 1 and d == 1) return true; // New Year
            if (mo == 7 and d == 4) return true; // Independence
            if (mo == 11 and d == 11) return true; // Veterans
            if (mo == 12 and d == 25) return true; // Christmas
            if (mo == 1 and d == nth(y, 1, 1, 3)) return true; // MLK (3rd Mon)
            if (mo == 2 and d == nth(y, 2, 1, 3)) return true; // Presidents
            if (mo == 5 and d == nth(y, 5, 1, -1)) return true; // Memorial (last Mon)
            if (mo == 9 and d == nth(y, 9, 1, 1)) return true; // Labor (1st Mon)
            if (mo == 10 and d == nth(y, 10, 1, 2)) return true; // Columbus (2nd Mon)
            if (mo == 11 and d == nth(y, 11, 4, 4)) return true; // Thanksgiving (4th Thu)
            return false;
        },
        .pe => {
            if (mo == 1 and d == 1) return true;
            if (mo == 5 and d == 1) return true;
            if (mo == 6 and d == 29) return true; // San Pedro y San Pablo
            if (mo == 7 and (d == 28 or d == 29)) return true; // Fiestas Patrias
            if (mo == 8 and d == 30) return true; // Santa Rosa
            if (mo == 10 and d == 8) return true; // Angamos
            if (mo == 11 and d == 1) return true;
            if (mo == 12 and (d == 8 or d == 25)) return true;
            if (diaEs(pascuaOff(y, -3), mo, d)) return true; // Jueves Santo
            if (diaEs(pascuaOff(y, -2), mo, d)) return true; // Viernes Santo
            return false;
        },
        .mx => {
            if (mo == 1 and d == 1) return true;
            if (mo == 5 and d == 1) return true;
            if (mo == 9 and d == 16) return true;
            if (mo == 12 and d == 25) return true;
            if (mo == 2 and d == nth(y, 2, 1, 1)) return true; // Constitucion (1st Mon)
            if (mo == 3 and d == nth(y, 3, 1, 3)) return true; // Juarez (3rd Mon)
            if (mo == 11 and d == nth(y, 11, 1, 3)) return true; // Revolucion (3rd Mon)
            return false;
        },
        .es => {
            if (mo == 1 and (d == 1 or d == 6)) return true;
            if (mo == 5 and d == 1) return true;
            if (mo == 8 and d == 15) return true;
            if (mo == 10 and d == 12) return true;
            if (mo == 11 and d == 1) return true;
            if (mo == 12 and (d == 6 or d == 8 or d == 25)) return true;
            if (diaEs(pascuaOff(y, -2), mo, d)) return true; // Viernes Santo
            return false;
        },
        .cl => {
            if (mo == 1 and d == 1) return true;
            if (mo == 5 and (d == 1 or d == 21)) return true;
            if (mo == 6 and d == 29) return true;
            if (mo == 7 and d == 16) return true; // Virgen del Carmen
            if (mo == 8 and d == 15) return true;
            if (mo == 9 and (d == 18 or d == 19)) return true;
            if (mo == 10 and (d == 12 or d == 31)) return true;
            if (mo == 11 and d == 1) return true;
            if (mo == 12 and (d == 8 or d == 25)) return true;
            if (diaEs(pascuaOff(y, -2), mo, d)) return true; // Viernes Santo
            if (diaEs(pascuaOff(y, -1), mo, d)) return true; // Sabado Santo
            return false;
        },
        .ar => {
            if (mo == 1 and d == 1) return true;
            if (mo == 3 and d == 24) return true;
            if (mo == 4 and d == 2) return true; // Malvinas
            if (mo == 5 and (d == 1 or d == 25)) return true;
            if (mo == 6 and d == 20) return true; // Belgrano
            if (mo == 7 and d == 9) return true;
            if (mo == 12 and (d == 8 or d == 25)) return true;
            if (diaEs(pascuaOff(y, -2), mo, d)) return true; // Viernes Santo
            if (diaEs(pascuaOff(y, -48), mo, d)) return true; // Carnaval lunes
            if (diaEs(pascuaOff(y, -47), mo, d)) return true; // Carnaval martes
            return false;
        },
    }
}

// ---------- Tests ----------

test "feriados: Pascua y derivados" {
    // Pascua 2026 = 5 de abril; 2024 = 31 de marzo.
    const p26 = pascua(2026);
    try std.testing.expect(p26.mo == 4 and p26.d == 5);
    const p24 = pascua(2024);
    try std.testing.expect(p24.mo == 3 and p24.d == 31);
    const vf = pascuaOff(2026, -2);
    try std.testing.expect(vf.mo == 4 and vf.d == 3); // Viernes Santo 2026
}

test "feriados: presets" {
    const us = Cfg{ .pais = .us };
    try std.testing.expect(esFeriado(2026, 7, 4, us));
    try std.testing.expect(esFeriado(2026, 11, 26, us)); // Thanksgiving 4to jue
    try std.testing.expect(!esFeriado(2026, 11, 25, us));
    const pe = Cfg{ .pais = .pe };
    try std.testing.expect(esFeriado(2026, 7, 28, pe));
    const cl = Cfg{ .pais = .cl };
    try std.testing.expect(esFeriado(2026, 9, 18, cl));
    try std.testing.expect(!esFeriado(2026, 9, 20, cl));
}

test "feriados: personalizados" {
    const exactas = [_][3]i32{.{ 2026, 6, 15 }};
    const anuales = [_][2]u8{.{ 3, 10 }};
    const cfg = Cfg{ .exactas = &exactas, .anuales = &anuales };
    try std.testing.expect(esFeriado(2026, 6, 15, cfg));
    try std.testing.expect(!esFeriado(2027, 6, 15, cfg)); // exacta: solo 2026
    try std.testing.expect(esFeriado(2030, 3, 10, cfg)); // anual: cualquier año
}
