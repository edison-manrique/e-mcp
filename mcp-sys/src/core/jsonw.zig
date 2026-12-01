const std = @import("std");
const Io = std.Io;

// (movido de main.zig) Escritura JSON sin dependencias: escape propio (UTF-8
// estricto), emisores de resultados y helpers de tiempo/recorte.
// ---------- Escritura JSON (escape propio, sin dependencias) ----------

pub fn writeJsonStr(out: *Io.Writer, s: []const u8) !void {
    try out.writeAll("\"");
    // B2: jamás emitir UTF-8 inválido (Stringify lo convertiría en
    // array y violaría el esquema). Secuencia mala → U+FFFD.
    // Los handlers validan antes para errores accionables; esto es red.
    var k: usize = 0;
    while (k < s.len) {
        const c = s[k];
        switch (c) {
            '"' => {
                try out.writeAll("\\\"");
                k += 1;
            },
            '\\' => {
                try out.writeAll("\\\\");
                k += 1;
            },
            '\n' => {
                try out.writeAll("\\n");
                k += 1;
            },
            '\r' => {
                try out.writeAll("\\r");
                k += 1;
            },
            '\t' => {
                try out.writeAll("\\t");
                k += 1;
            },
            0x08 => {
                try out.writeAll("\\b");
                k += 1;
            },
            0x0C => {
                try out.writeAll("\\f");
                k += 1;
            },
            else => {
                if (c < 0x20) {
                    try out.writeAll("\\u00");
                    const hi: u8 = c >> 4;
                    const lo: u8 = c & 0xF;
                    try out.writeAll(&[_]u8{ hexDe(hi), hexDe(lo) });
                    k += 1;
                } else if (c < 0x80) {
                    try out.writeAll(&[_]u8{c});
                    k += 1;
                } else {
                    const n = secUtf8(s[k..]);
                    if (n == 0) {
                        try out.writeAll("\\ufffd");
                        k += 1;
                    } else {
                        try out.writeAll(s[k .. k + n]);
                        k += n;
                    }
                }
            },
        }
    }
    try out.writeAll("\"");
}

// Longitud de la secuencia UTF-8 en s[0] (0 = inválida). Estricto:
// sin overlongs, sin subrogados, ≤ U+10FFFF.
pub fn secUtf8(s: []const u8) usize {
    if (s.len == 0) return 0;
    const c = s[0];
    if (c < 0x80) return 1;
    if (c < 0xC2) return 0;
    const cont = struct {
        fn ok(x: u8) bool {
            return (x & 0xC0) == 0x80;
        }
    }.ok;
    if (c < 0xE0) {
        if (s.len < 2 or !cont(s[1])) return 0;
        return 2;
    }
    if (c < 0xF0) {
        if (s.len < 3 or !cont(s[1]) or !cont(s[2])) return 0;
        if (c == 0xE0 and s[1] < 0xA0) return 0;
        if (c == 0xED and s[1] > 0x9F) return 0;
        return 3;
    }
    if (c < 0xF5) {
        if (s.len < 4 or !cont(s[1]) or !cont(s[2]) or !cont(s[3])) return 0;
        if (c == 0xF0 and s[1] < 0x90) return 0;
        if (c == 0xF4 and s[1] > 0x8F) return 0;
        return 4;
    }
    return 0;
}

pub fn hexDe(n: u8) u8 {
    return if (n < 10) '0' + n else 'a' + (n - 10);
}

pub fn ahoraMs(io: Io) i64 {
    return Io.Timestamp.now(io, .awake).toMilliseconds();
}

// Escribe un bloque unido con \n como elementos de un arreglo JSON
// (los corchetes los pone el llamador; bloque vacío → nada).
pub fn writeStrLines(out: *Io.Writer, bloque: []const u8) !void {
    var primera = true;
    var resto = bloque;
    while (resto.len > 0) {
        const fin = std.mem.indexOfScalar(u8, resto, '\n') orelse resto.len;
        if (!primera) try out.writeAll(",");
        primera = false;
        try writeJsonStr(out, resto[0..fin]);
        resto = if (fin < resto.len) resto[fin + 1 ..] else resto[fin..];
    }
}

pub fn kindStr(k: Io.File.Kind) []const u8 {
    return switch (k) {
        .file => "file",
        .directory => "dir",
        else => "otro",
    };
}

// Presupuesto combinado del wire (~7KB): stdout manda, stderr se recorta.
pub fn recorta(so: []const u8, se: []const u8) struct { a: []const u8, b: []const u8, cortado: bool } {
    const TOPE: usize = 7168;
    if (so.len + se.len <= TOPE) return .{ .a = so, .b = se, .cortado = false };
    if (so.len > TOPE) return .{ .a = so[0..TOPE], .b = se[0..0], .cortado = true };
    return .{ .a = so, .b = se[0 .. TOPE - so.len], .cortado = true };
}

pub fn emitExec(j: *Io.Writer, exit: ?u8, so: []const u8, se: []const u8, cortado: bool, t_out: bool, enc: []const u8) !void {
    try j.writeAll("{\"exit\":");
    if (exit) |x| {
        try j.print("{d}", .{x});
    } else {
        try j.writeAll("null");
    }
    try j.writeAll(",\"stdout\":");
    try writeJsonStr(j, so);
    try j.writeAll(",\"stderr\":");
    try writeJsonStr(j, se);
    try j.writeAll(",\"truncated\":");
    try j.writeAll(if (cortado) "true" else "false");
    try j.writeAll(",\"timed_out\":");
    try j.writeAll(if (t_out) "true" else "false");
    try j.writeAll(",\"encoding\":\"");
    try j.writeAll(enc);
    try j.writeAll("\"}");
}

pub fn emitRead(j: *Io.Writer, path: []const u8, offset: usize, limit: usize, total: usize, dev: usize, trunc: bool, texto: []const u8) !void {
    try j.writeAll("{\"path\":");
    try writeJsonStr(j, path);
    try j.print(",\"offset\":{d},\"limit\":{d},\"total\":{d},\"returned\":{d},\"truncated\":", .{ offset, limit, total, dev });
    try j.writeAll(if (trunc) "true,\"text\":" else "false,\"text\":");
    try writeJsonStr(j, texto);
    try j.writeAll("}");
}

pub fn emitWrite(j: *Io.Writer, path: []const u8, bytes: usize, mode: []const u8, via: ?[]const u8) !void {
    try j.writeAll("{\"path\":");
    try writeJsonStr(j, path);
    try j.print(",\"bytes\":{d},\"mode\":", .{bytes});
    try writeJsonStr(j, mode);
    // `via` solo se incluye cuando aporta (append): "append" = anexo real,
    // "replace" = hubo que reemplazar (archivo de solo lectura).
    if (via) |v| {
        try j.writeAll(",\"via\":");
        try writeJsonStr(j, v);
    }
    try j.writeAll("}");
}

pub fn emitEdit(j: *Io.Writer, path: []const u8, replaced: usize, total: usize, bytes: usize) !void {
    try j.writeAll("{\"path\":");
    try writeJsonStr(j, path);
    try j.print(",\"replaced\":{d},\"total\":{d},\"bytes\":{d}}}", .{ replaced, total, bytes });
}
