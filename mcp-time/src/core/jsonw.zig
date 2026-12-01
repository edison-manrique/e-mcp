// Escritores JSON de resultados. Comparten primitivas (numero, offset, escape,
// ISO/human) y cada herramienta arma su objeto. Solo presentacion: la logica de
// fecha/zonas vive en `time/`.

const std = @import("std");
const Io = std.Io;
const tm = @import("../time/tmtool.zig");

const zona = tm.zona;
const fecha = tm.fecha;
const epoca = tm.epoca;
const strftime = tm.strftime;

pub const Error = Io.Writer.Error || error{PatronInvalido};

// ---------- Primitivas ----------

fn write2(out: *Io.Writer, v: u8) !void {
    try out.writeAll(&.{ '0' + v / 10, '0' + v % 10 });
}
fn write3(out: *Io.Writer, v: u16) !void {
    var b: [3]u8 = .{ '0' + @as(u8, @intCast(v / 100)), '0' + @as(u8, @intCast((v / 10) % 10)), '0' + @as(u8, @intCast(v % 10)) };
    try out.writeAll(&b);
}
fn write4(out: *Io.Writer, v: i64) !void {
    var b: [4]u8 = undefined;
    var x = v;
    var i: usize = 4;
    while (i > 0) {
        i -= 1;
        b[i] = '0' + @as(u8, @intCast(@mod(x, 10)));
        x = @divTrunc(x, 10);
    }
    try out.writeAll(&b);
}

fn writeOffset(out: *Io.Writer, off_min: i16) !void {
    const sign: u8 = if (off_min < 0) '-' else '+';
    const a: u16 = @intCast(if (off_min < 0) -@as(i32, off_min) else @as(i32, off_min));
    try out.writeAll(&.{sign});
    try write2(out, @intCast(a / 60));
    try out.writeAll(":");
    try write2(out, @intCast(a % 60));
}

pub fn esc(out: *Io.Writer, s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '"' => try out.writeAll("\\\""),
            '\\' => try out.writeAll("\\\\"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            '\t' => try out.writeAll("\\t"),
            else => try out.writeByte(c),
        }
    }
}

fn jsStr(out: *Io.Writer, s: []const u8) !void {
    try out.writeByte('"');
    try esc(out, s);
    try out.writeByte('"');
}

fn writeIso(out: *Io.Writer, p: tm.civil.Parts, off: i16, msp: u16) !void {
    try out.writeByte('"');
    try write4(out, p.y);
    try out.writeAll("-");
    try write2(out, p.mo);
    try out.writeAll("-");
    try write2(out, p.d);
    try out.writeAll("T");
    try write2(out, p.h);
    try out.writeAll(":");
    try write2(out, p.mi);
    try out.writeAll(":");
    try write2(out, p.s);
    try out.writeAll(".");
    try write3(out, msp);
    try writeOffset(out, off);
    try out.writeByte('"');
}

fn writeIsoMs(out: *Io.Writer, ms: i64, z: zona.Z) !void {
    const off = z.offsetAt(ms);
    const p = tm.civil.msToCivil(ms, off);
    try writeIso(out, p, off, @intCast(@mod(ms, 1000)));
}

fn writeHumanMs(out: *Io.Writer, ms: i64, z: zona.Z) !void {
    const off = z.offsetAt(ms);
    const p = tm.civil.msToCivil(ms, off);
    try out.writeByte('"');
    try write2(out, p.d);
    try out.writeAll(" de ");
    try out.writeAll(strftime.monthEs(p.mo));
    try out.writeAll(" de ");
    try write4(out, p.y);
    try out.writeAll(", ");
    try write2(out, p.h);
    try out.writeAll(":");
    try write2(out, p.mi);
    try out.writeAll(":");
    try write2(out, p.s);
    try out.writeAll(" (");
    try esc(out, z.city);
    try out.writeAll(")");
    try out.writeByte('"');
}

fn writeOffsetStr(out: *Io.Writer, off: i16) !void {
    try out.writeByte('"');
    try writeOffset(out, off);
    try out.writeByte('"');
}

fn writePatron(out: *Io.Writer, patron: []const u8, z: zona.Z, ms: i64) !void {
    var buf: [512]u8 = undefined;
    const s = try strftime.format(patron, z, ms, &buf);
    try out.writeAll(",\"format\":");
    try jsStr(out, s);
}

// ---------- time ----------

pub fn writeTime(out: *Io.Writer, t: tm.DateTime, z: zona.Z, format: []const u8, patron: ?[]const u8) !void {
    const off = z.offsetAt(t.unix_ms);
    const dst = off != z.std_min;
    if (std.mem.eql(u8, format, "unix")) {
        try out.print("{{\"unix_sec\":{d},\"unix_ms\":{d},\"timezone\":\"{s}\",\"utc_offset\":\"", .{ t.unix_sec, t.unix_ms, z.id });
        try writeOffset(out, off);
        try out.print("\",\"dst\":{s}}}", .{if (dst) "true" else "false"});
        return;
    }
    if (std.mem.eql(u8, format, "iso")) {
        try out.writeAll("{\"iso\":");
        try writeIso(out, .{ .y = t.year, .mo = t.month, .d = t.day, .h = t.hour, .mi = t.min, .s = t.sec }, off, t.ms);
        try out.print(",\"timezone\":\"{s}\",\"utc_offset\":\"", .{z.id});
        try writeOffset(out, off);
        try out.print("\",\"dst\":{s}}}", .{if (dst) "true" else "false"});
        return;
    }
    if (std.mem.eql(u8, format, "human")) {
        try out.writeAll("{\"human\":");
        try writeHumanMs(out, t.unix_ms, z);
        try out.writeAll(",\"weekday\":\"");
        try out.writeAll(strftime.weekdayEs(t.wday));
        try out.print("\",\"timezone\":\"{s}\",\"dst\":{s}}}", .{ z.id, if (dst) "true" else "false" });
        return;
    }
    // all
    try out.writeAll("{\"iso\":");
    try writeIso(out, .{ .y = t.year, .mo = t.month, .d = t.day, .h = t.hour, .mi = t.min, .s = t.sec }, off, t.ms);
    try out.writeAll(",\"human\":");
    try writeHumanMs(out, t.unix_ms, z);
    try out.writeAll(",\"weekday\":\"");
    try out.writeAll(strftime.weekdayEs(t.wday));
    try out.print("\",\"timezone\":\"{s}\",\"utc_offset\":\"", .{z.id});
    try writeOffset(out, off);
    try out.print("\",\"dst\":{s},\"unix_sec\":{d},\"unix_ms\":{d}", .{ if (dst) "true" else "false", t.unix_sec, t.unix_ms });
    if (patron) |p| try writePatron(out, p, z, t.unix_ms);
    try out.writeAll("}");
}

// ---------- fecha ----------

pub fn writeFecha(out: *Io.Writer, target: i64, base: i64, z: zona.Z, format: []const u8, suma_echo: []const u8, now: i64, patron: ?[]const u8) !void {
    var rel_buf: [64]u8 = undefined;
    const rel = fecha.relacion(now, target, &rel_buf);
    const off = z.offsetAt(target);
    const dst = off != z.std_min;
    const wd = z.weekday(target);
    const sec: i64 = @divFloor(target, 1000);
    if (std.mem.eql(u8, format, "unix")) {
        try out.print("{{\"unix_sec\":{d},\"unix_ms\":{d},\"timezone\":\"{s}\",\"utc_offset\":\"", .{ sec, target, z.id });
        try writeOffset(out, off);
        try out.writeAll("\",\"relacion\":");
        try jsStr(out, rel);
        try out.writeAll("}");
        return;
    }
    if (std.mem.eql(u8, format, "iso")) {
        try out.writeAll("{\"iso\":");
        try writeIsoMs(out, target, z);
        try out.print(",\"timezone\":\"{s}\",\"relacion\":", .{z.id});
        try jsStr(out, rel);
        try out.writeAll("}");
        return;
    }
    if (std.mem.eql(u8, format, "human")) {
        try out.writeAll("{\"human\":");
        try writeHumanMs(out, target, z);
        try out.writeAll(",\"weekday\":\"");
        try out.writeAll(strftime.weekdayEs(wd));
        try out.print("\",\"timezone\":\"{s}\",\"relacion\":", .{z.id});
        try jsStr(out, rel);
        try out.writeAll("}");
        return;
    }
    // all
    try out.writeAll("{\"base\":");
    try writeIsoMs(out, base, z);
    try out.writeAll(",\"iso\":");
    try writeIsoMs(out, target, z);
    try out.writeAll(",\"human\":");
    try writeHumanMs(out, target, z);
    try out.writeAll(",\"weekday\":\"");
    try out.writeAll(strftime.weekdayEs(wd));
    try out.print("\",\"timezone\":\"{s}\",\"utc_offset\":\"", .{z.id});
    try writeOffset(out, off);
    try out.print("\",\"dst\":{s},\"unix_sec\":{d},\"unix_ms\":{d},\"suma\":", .{ if (dst) "true" else "false", sec, target });
    try jsStr(out, suma_echo);
    try out.writeAll(",\"relacion\":");
    try jsStr(out, rel);
    if (patron) |p| try writePatron(out, p, z, target);
    try out.writeAll("}");
}

// ---------- dif ----------

pub fn writeDif(out: *Io.Writer, m_desde: i64, m_hasta: i64, z: zona.Z, en: []const u8, en_sec: i64, now: i64) !void {
    const diff_ms: i64 = m_hasta - m_desde;
    const diff_sec: i64 = @divTrunc(diff_ms, 1000);
    const adiff: i64 = if (diff_sec < 0) -diff_sec else diff_sec;
    const total: f64 = @as(f64, @floatFromInt(diff_sec)) / @as(f64, @floatFromInt(en_sec));
    var des_buf: [96]u8 = undefined;
    const des = fecha.desglose(adiff, &des_buf);
    var rel_buf1: [64]u8 = undefined;
    var rel_buf2: [64]u8 = undefined;
    const r1 = fecha.relacion(now, m_desde, &rel_buf1);
    const r2 = fecha.relacion(now, m_hasta, &rel_buf2);
    try out.writeAll("{\"desde\":");
    try writeIsoMs(out, m_desde, z);
    try out.writeAll(",\"hasta\":");
    try writeIsoMs(out, m_hasta, z);
    try out.print(",\"total\":{d},\"en\":\"{s}\",\"desglose\":", .{ total, en });
    try jsStr(out, des);
    try out.writeAll(",\"desde_rel\":");
    try jsStr(out, r1);
    try out.writeAll(",\"hasta_rel\":");
    try jsStr(out, r2);
    try out.writeAll("}");
}

// ---------- detalle ----------

pub fn writeDetalle(out: *Io.Writer, ms: i64, z: zona.Z) !void {
    const off = z.offsetAt(ms);
    const p = tm.civil.msToCivil(ms, off);
    const wd = z.weekday(ms);
    const doy = tm.civil.dayOfYear(p.y, p.mo, p.d);
    const iw = epoca.isoWeek(p.y, p.mo, p.d);
    const dst = off != z.std_min;
    try out.writeAll("{\"iso\":");
    try writeIsoMs(out, ms, z);
    try out.writeAll(",\"human\":");
    try writeHumanMs(out, ms, z);
    try out.writeAll(",\"weekday\":\"");
    try out.writeAll(strftime.weekdayEs(wd));
    try out.print("\",\"weekday_num\":{d},\"day_of_year\":{d},\"iso_week\":\"", .{ wd, doy });
    try write4(out, iw.year);
    try out.print("-W{d:0>2}-{d}", .{ iw.week, iw.weekday });
    try out.print("\",\"iso_year\":{d},\"iso_week_num\":{d},\"iso_weekday\":{d},\"quarter\":{d},\"month\":\"", .{ iw.year, iw.week, iw.weekday, epoca.trimestre(p.mo) });
    try out.writeAll(strftime.monthEs(p.mo));
    try out.print("\",\"month_num\":{d},\"days_in_month\":{d},\"is_leap\":{s},\"is_weekend\":{s},\"timezone\":\"{s}\",\"utc_offset\":\"", .{
        p.mo,
        tm.civil.dim(p.y, p.mo),
        if (tm.civil.isLeap(p.y)) "true" else "false",
        if (wd == 0 or wd == 6) "true" else "false",
        z.id,
    });
    try writeOffset(out, off);
    try out.print("\",\"dst\":{s},\"unix_sec\":{d},\"unix_ms\":{d}}}", .{ if (dst) "true" else "false", @divFloor(ms, 1000), ms });
}

// ---------- epoca ----------

pub fn writeEpoca(out: *Io.Writer, ms: i64, z: zona.Z) !void {
    const off = z.offsetAt(ms);
    const p = tm.civil.msToCivil(ms, off);
    const iw = epoca.isoWeek(p.y, p.mo, p.d);
    const doy = tm.civil.dayOfYear(p.y, p.mo, p.d);
    const us: i128 = @as(i128, ms) * 1000;
    const ns: i128 = @as(i128, ms) * 1000000;
    try out.writeAll("{\"iso\":");
    try writeIsoMs(out, ms, z);
    try out.writeAll(",\"rfc3339\":");
    try writeIsoMs(out, ms, z);
    try out.print(",\"unix_sec\":{d},\"unix_ms\":{d},\"unix_us\":{d},\"unix_ns\":{d},\"julian_day\":{d:.6},\"mjd\":{d:.6},\"excel_serial\":{d:.6},\"iso_ordinal\":\"", .{
        @divFloor(ms, 1000),
        ms,
        us,
        ns,
        epoca.julianDayFrac(p.y, p.mo, p.d, p.h, p.mi, p.s),
        epoca.mjd(p.y, p.mo, p.d),
        epoca.excelSerial(p.y, p.mo, p.d),
    });
    try write4(out, p.y);
    try out.print("-{d:0>3}", .{doy});
    try out.writeAll("\",\"iso_week\":\"");
    try write4(out, iw.year);
    try out.print("-W{d:0>2}-{d}", .{ iw.week, iw.weekday });
    try out.print("\",\"timezone\":\"{s}\",\"utc_offset\":\"", .{z.id});
    try writeOffset(out, off);
    try out.writeAll("\"}");
}

// ---------- laborable ----------

pub fn writeLabContar(out: *Io.Writer, desde: i64, hasta: i64, z: zona.Z, laborables: i64, naturales: i64, pais: []const u8) !void {
    try out.writeAll("{\"modo\":\"contar\",\"desde\":");
    try writeIsoMs(out, desde, z);
    try out.writeAll(",\"hasta\":");
    try writeIsoMs(out, hasta, z);
    try out.print(",\"laborables\":{d},\"dias_naturales\":{d},\"timezone\":\"{s}\",\"pais\":\"{s}\"}}", .{ laborables, naturales, z.id, pais });
}

pub fn writeLabSumar(out: *Io.Writer, desde: i64, dias: i64, res: i64, z: zona.Z, pais: []const u8) !void {
    const wd = z.weekday(res);
    try out.writeAll("{\"modo\":\"sumar\",\"desde\":");
    try writeIsoMs(out, desde, z);
    try out.print(",\"dias\":{d},\"resultado\":", .{dias});
    try writeIsoMs(out, res, z);
    try out.writeAll(",\"human\":");
    try writeHumanMs(out, res, z);
    try out.writeAll(",\"weekday\":\"");
    try out.writeAll(strftime.weekdayEs(wd));
    try out.print("\",\"timezone\":\"{s}\",\"pais\":\"{s}\"}}", .{ z.id, pais });
}

pub fn writeLabEs(out: *Io.Writer, ms: i64, z: zona.Z, es_lab: bool, motivo: []const u8, pais: []const u8) !void {
    try out.writeAll("{\"modo\":\"es\",\"fecha\":");
    try writeIsoMs(out, ms, z);
    try out.print(",\"laborable\":{s},\"motivo\":\"{s}\",\"timezone\":\"{s}\",\"pais\":\"{s}\"}}", .{ if (es_lab) "true" else "false", motivo, z.id, pais });
}

// ---------- formato ----------

pub fn writeFormato(out: *Io.Writer, patron: []const u8, ms: i64, z: zona.Z) !void {
    var buf: [512]u8 = undefined;
    const s = try strftime.format(patron, z, ms, &buf);
    try out.writeAll("{\"format\":");
    try jsStr(out, s);
    try out.writeAll(",\"iso\":");
    try writeIsoMs(out, ms, z);
    try out.print(",\"timezone\":\"{s}\"}}", .{z.id});
}
