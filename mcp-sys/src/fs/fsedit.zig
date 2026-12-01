// Edicion quirurgica de archivos (sub/ins/del, con opcion regex).
// Fase 3 (modularizacion): extraido de fstool.zig.

const std = @import("std");
const Io = std.Io;
const regex = @import("../regex/regex.zig");
const fstool = @import("fstool.zig");
const fssearch = @import("fssearch.zig");

// Compartido con el nucleo (fstool.zig) y el buscador (fssearch.zig).
const readAll = fstool.readAll;
const writeWhole = fstool.writeWhole;
const writeAtomic = fstool.writeAtomic;
const checkPath = fstool.checkPath;
const MAX_WRITE_BYTES = fstool.MAX_WRITE_BYTES;
const MAX_PIECE = fstool.MAX_PIECE;
const MAX_PATRON = fssearch.MAX_PATRON;

pub const EditOut = struct { replaced: usize, total: usize, bytes: usize };

pub const EditMode = enum { sub, ins, del };

pub fn parseEditMode(s: []const u8) ?EditMode {
    if (std.mem.eql(u8, s, "sub")) return .sub;
    if (std.mem.eql(u8, s, "ins")) return .ins;
    if (std.mem.eql(u8, s, "del")) return .del;
    return null;
}

// Rango "N" o "A-B" (1-based, inclusivo) para del.
pub const Rango = struct { desde: usize, hasta: usize };

pub fn parseRango(s: []const u8) !Rango {
    const t = std.mem.trim(u8, s, " \t");
    if (t.len == 0 or t.len > 32) return error.FormatoRango;
    if (std.mem.indexOfScalar(u8, t, '-')) |guion| {
        const a = std.fmt.parseInt(usize, std.mem.trim(u8, t[0..guion], " \t"), 10) catch return error.FormatoRango;
        const b = std.fmt.parseInt(usize, std.mem.trim(u8, t[guion + 1 ..], " \t"), 10) catch return error.FormatoRango;
        if (a < 1 or b < a) return error.FormatoRango;
        return .{ .desde = a, .hasta = b };
    }
    const a = std.fmt.parseInt(usize, t, 10) catch return error.FormatoRango;
    if (a < 1) return error.FormatoRango;
    return .{ .desde = a, .hasta = a };
}

// Offset en bytes del inicio de la línea n (1-based; n=total+1 → fin).
fn lineaOff(src: []const u8, n: usize) usize {
    var off: usize = 0;
    var lin: usize = 1;
    while (lin < n) {
        if (std.mem.indexOfScalarPos(u8, src, off, '\n')) |i| {
            off = i + 1;
            lin += 1;
        } else return src.len;
    }
    return off;
}

fn contarLineas(src: []const u8) usize {
    if (src.len == 0) return 0;
    var n: usize = 1;
    for (src) |c| if (c == '\n') {
        n += 1;
    };
    if (src[src.len - 1] == '\n') n -= 1;
    return n;
}

// \n → \r\n (para heredar el estilo CRLF del archivo). Idempotente:
// no duplica el \r si la entrada ya venía con \r\n.
fn aCrlf(gpa: std.mem.Allocator, s: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var prev: u8 = 0;
    for (s) |c| {
        if (c == '\n' and prev != '\r') try out.append(gpa, '\r');
        try out.append(gpa, c);
        prev = c;
    }
    return out.toOwnedSlice(gpa);
}

fn cuenta(src: []const u8, old: []const u8) usize {
    if (old.len == 0) return 0; // aguja vacía: no cuenta (y evita bucle infinito)
    var total: usize = 0;
    var rest: []const u8 = src;
    while (std.mem.indexOf(u8, rest, old)) |i| {
        total += 1;
        rest = rest[i + old.len ..];
    }
    return total;
}

// Normaliza espacios de 1 línea para tolerar typos: trim, colapsa
// y elimina espacios junto a no-alfanuméricos (`a = b`→`a=b`,
// `f (x)`→`f(x)`), pero conserva `foo bar` (no confunde con `foobar`).
fn esAlnum(c: u8) bool {
    return (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_';
}

fn esEsp(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r';
}

fn normEsp(gpa: std.mem.Allocator, s: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (!esEsp(c)) {
            try out.append(gpa, c);
            i += 1;
            continue;
        }
        // Racha de espacios: se conserva 1 solo si va entre alfanuméricos.
        var j = i;
        while (j < s.len and esEsp(s[j])) j += 1;
        const prev_al = out.items.len > 0 and esAlnum(out.items[out.items.len - 1]);
        const next_al = j < s.len and esAlnum(s[j]);
        if (prev_al and next_al) try out.append(gpa, ' ');
        i = j;
    }
    return out.toOwnedSlice(gpa);
}

pub const FuzzyHit = struct { ini: usize, fin: usize, count: usize };

// Busca `old` (1 línea) ignorando espacios: devuelve el span crudo de
// la única línea que matchea, o el conteo si son varias/cero.
pub fn fuzzyLinea(gpa: std.mem.Allocator, src: []const u8, old: []const u8) !FuzzyHit {
    const no = try normEsp(gpa, old);
    defer gpa.free(no);
    var hit: FuzzyHit = .{ .ini = 0, .fin = 0, .count = 0 };
    var off: usize = 0;
    while (off <= src.len) {
        const fin = if (std.mem.indexOfScalarPos(u8, src, off, '\n')) |j| j else src.len;
        {
            const nl = try normEsp(gpa, src[off..fin]);
            defer gpa.free(nl);
            if (no.len > 0 and std.mem.indexOf(u8, nl, no) != null) {
                hit.count += 1;
                if (hit.count == 1) {
                    hit.ini = off;
                    hit.fin = fin;
                }
            }
        }
        if (fin >= src.len) break;
        off = fin + 1;
    }
    return hit;
}

// Reemplaza `old` por `new`: todos si replace_all, si no el occ-ésimo
// (1-based; occ<1 = primero). Escribe solo si hay match.
pub fn editReplace(gpa: std.mem.Allocator, io: Io, path: []const u8, old: []const u8, new: []const u8, replace_all: bool, occ: usize, unique: bool) !EditOut {
    try checkPath(path);
    if (old.len == 0) return error.OldVacio;
    if (old.len > MAX_PIECE or new.len > MAX_PIECE) return error.MuyGrande;
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    if (std.mem.indexOfScalar(u8, src, 0) != null) return error.EsBinario;
    var old_eff: []const u8 = old;
    var new_eff: []const u8 = new;
    var obuf: ?[]u8 = null;
    var nbuf: ?[]u8 = null;
    defer {
        if (obuf) |b| gpa.free(b);
        if (nbuf) |b| gpa.free(b);
    }
    var total: usize = cuenta(src, old_eff);
    // Tolerancia CRLF: read muestra líneas sin \r; si el archivo es
    // CRLF, el texto pegado desde read no matchea. Se reintenta con
    // \r\n (new hereda el estilo del archivo). Solo si old/new son
    // LF puros, para no deformar nada exótico.
    if (total == 0 and std.mem.indexOfScalar(u8, old, '\r') == null and
        std.mem.indexOfScalar(u8, new, '\r') == null and
        std.mem.indexOf(u8, src, "\r\n") != null)
    {
        obuf = try aCrlf(gpa, old);
        nbuf = try aCrlf(gpa, new);
        old_eff = obuf.?;
        new_eff = nbuf.?;
        total = cuenta(src, old_eff);
    }
    // Tolerancia tipográfica (solo old de 1 línea): si no hubo match
    // exacto, se busca ignorando indentación/espacios. Con 1 línea
    // que matchea se reemplaza LA LÍNEA COMPLETA por new; con varias
    // se pide precisar (FuzzyMultiple).
    if (total == 0 and std.mem.indexOfScalar(u8, old, '\n') == null) {
        const fz = try fuzzyLinea(gpa, src, old);
        if (fz.count == 1) {
            // Reemplaza el CONTENIDO (conserva indentación y EOL
            // originales): recorta el \r final y el prefijo blanco.
            var ini = fz.ini;
            var fin = fz.fin;
            if (fin > ini and src[fin - 1] == '\r') fin -= 1;
            while (ini < fin and (src[ini] == ' ' or src[ini] == '\t')) ini += 1;
            var out: std.ArrayList(u8) = .empty;
            errdefer out.deinit(gpa);
            try out.appendSlice(gpa, src[0..ini]);
            try out.appendSlice(gpa, new);
            try out.appendSlice(gpa, src[fin..]);
            _ = try writeAtomic(io, path, out.items);
            const bytes = out.items.len;
            out.deinit(gpa);
            return .{ .replaced = 1, .total = 1, .bytes = bytes };
        }
        if (fz.count > 1) return error.FuzzyMultiple;
    }
    if (total == 0) return error.NoCoincide;
    // unique exige exactamente 1 (ignora occ/replace_all): contra el
    // reemplazo silencioso del primero cuando hay varios.
    if (unique and total > 1) return error.NoUnico;
    const cual = if (replace_all) 0 else if (occ < 1) 1 else occ;
    if (cual > total) return error.OccFueraRango;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var rest: []const u8 = src;
    var hechos: usize = 0;
    var vistos: usize = 0;
    while (std.mem.indexOf(u8, rest, old_eff)) |i| {
        vistos += 1;
        const toca = replace_all or vistos == cual;
        if (toca) {
            try out.appendSlice(gpa, rest[0..i]);
            try out.appendSlice(gpa, new_eff);
            hechos += 1;
        } else {
            try out.appendSlice(gpa, rest[0 .. i + old_eff.len]);
        }
        rest = rest[i + old_eff.len ..];
    }
    try out.appendSlice(gpa, rest);
    _ = try writeAtomic(io, path, out.items);
    const bytes = out.items.len;
    out.deinit(gpa);
    return .{ .replaced = hechos, .total = total, .bytes = bytes };
}

// Igual que editReplace pero `patron` es regex y `rep` expande $0..$9/${n}/$$.
// '^'/'$' son anclas de linea (flag m); '.' no cruza '\n' salvo (?s).
// Sin tolerancias (CRLF/tipografica): el match es exacto.
pub fn editReplaceRegex(gpa: std.mem.Allocator, io: Io, path: []const u8, patron: []const u8, rep: []const u8, replace_all: bool, occ: usize, unique: bool) !EditOut {
    try checkPath(path);
    if (patron.len == 0) return error.OldVacio;
    if (patron.len > MAX_PATRON or rep.len > MAX_PIECE) return error.MuyGrande;
    var rx = try regex.compile(gpa, patron, .{ .multiline = true });
    defer rx.deinit();
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    if (std.mem.indexOfScalar(u8, src, 0) != null) return error.EsBinario;
    // Preserva el estilo de fin de linea del archivo: si es CRLF y el reemplazo
    // trae '\n' sueltos (sin '\r'), los pasamos a '\r\n' (igual que la edicion
    // literal, para no mezclar EOL en el archivo resultante).
    var rep_eff: []const u8 = rep;
    var rep_buf: ?[]u8 = null;
    if (std.mem.indexOf(u8, src, "\r\n") != null and
        std.mem.indexOfScalar(u8, rep, '\r') == null and
        std.mem.indexOfScalar(u8, rep, '\n') != null)
    {
        rep_buf = try aCrlf(gpa, rep);
        rep_eff = rep_buf.?;
    }
    defer if (rep_buf) |b| gpa.free(b);
    var total: usize = 0;
    {
        var pos: usize = 0;
        while (rx.findFrom(src, pos)) |m| {
            total += 1;
            if (m.fin > m.ini) {
                pos = m.fin;
            } else {
                if (m.fin >= src.len) break;
                pos = m.fin + 1;
            }
        }
    }
    if (total == 0) return error.NoCoincide;
    if (unique and total > 1) return error.NoUnico;
    const cual = if (replace_all) 0 else if (occ < 1) 1 else occ;
    if (!replace_all and cual > total) return error.OccFueraRango;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var pos: usize = 0;
    var vistos: usize = 0;
    var hechos: usize = 0;
    while (rx.findFrom(src, pos)) |m| {
        vistos += 1;
        try out.appendSlice(gpa, src[pos..m.ini]);
        if (replace_all or vistos == cual) {
            try regex.expande(gpa, &out, src, rep_eff, m, &rx);
            hechos += 1;
        } else {
            try out.appendSlice(gpa, src[m.ini..m.fin]);
        }
        if (m.fin > m.ini) {
            pos = m.fin;
        } else {
            if (m.fin >= src.len) {
                pos = m.fin;
                break;
            }
            try out.append(gpa, src[m.fin]);
            pos = m.fin + 1;
        }
    }
    try out.appendSlice(gpa, src[pos..]);
    _ = try writeAtomic(io, path, out.items);
    const bytes = out.items.len;
    out.deinit(gpa);
    return .{ .replaced = hechos, .total = total, .bytes = bytes };
}

// Despacho de `sub` (substring o regex) para el handler.
pub fn editSub(gpa: std.mem.Allocator, io: Io, path: []const u8, old: []const u8, new: []const u8, replace_all: bool, occ: usize, unique: bool, es_rx: bool) !EditOut {
    if (es_rx) return editReplaceRegex(gpa, io, path, old, new, replace_all, occ, unique);
    return editReplace(gpa, io, path, old, new, replace_all, occ, unique);
}

// Cuenta coincidencias (substring o regex) para mensajes de error.
pub fn contar(gpa: std.mem.Allocator, io: Io, path: []const u8, pat: []const u8, es_rx: bool) !usize {
    if (es_rx) return cuentaRegex(gpa, io, path, pat);
    return countOcc(gpa, io, path, pat);
}

pub fn cuentaRegex(gpa: std.mem.Allocator, io: Io, path: []const u8, patron: []const u8) !usize {
    var rx = try regex.compile(gpa, patron, .{ .multiline = true });
    defer rx.deinit();
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    var total: usize = 0;
    var pos: usize = 0;
    while (rx.findFrom(src, pos)) |m| {
        total += 1;
        if (m.fin > m.ini) {
            pos = m.fin;
        } else {
            if (m.fin >= src.len) break;
            pos = m.fin + 1;
        }
    }
    return total;
}

// Cuenta ocurrencias de `old` (para mensajes de error precisos).
pub fn countOcc(gpa: std.mem.Allocator, io: Io, path: []const u8, old: []const u8) !usize {
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    return cuenta(src, old);
}

// Cuenta líneas que matchean ignorando espacios (para FuzzyMultiple).
pub fn countFuzzy(gpa: std.mem.Allocator, io: Io, path: []const u8, old: []const u8) !usize {
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    return (try fuzzyLinea(gpa, src, old)).count;
}

// Inserta `new` como líneas completas antes de la línea `at`
// (1-based; at=total+1 agrega al final).
pub fn editInsert(gpa: std.mem.Allocator, io: Io, path: []const u8, at: usize, new: []const u8) !EditOut {
    try checkPath(path);
    if (new.len == 0) return error.InsertVacio;
    if (new.len > MAX_PIECE) return error.MuyGrande;
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    if (std.mem.indexOfScalar(u8, src, 0) != null) return error.EsBinario;
    const total = contarLineas(src);
    if (at < 1 or at > total + 1) return error.LineaFueraDeRango;
    // Hereda el EOL del archivo (si es CRLF, inserta \r\n, no \n pelado).
    const crlf = std.mem.indexOf(u8, src, "\r\n") != null and std.mem.indexOfScalar(u8, new, '\r') == null;
    const eol: []const u8 = if (crlf) "\r\n" else "\n";
    var nbuf: ?[]u8 = null;
    defer if (nbuf) |b| gpa.free(b);
    var new_eff: []const u8 = new;
    if (crlf) {
        nbuf = try aCrlf(gpa, new);
        new_eff = nbuf.?;
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const off = lineaOff(src, at);
    try out.appendSlice(gpa, src[0..off]);
    if (off > 0 and src[off - 1] != '\n') try out.appendSlice(gpa, eol);
    try out.appendSlice(gpa, new_eff);
    if (new_eff[new_eff.len - 1] != '\n') try out.appendSlice(gpa, eol);
    try out.appendSlice(gpa, src[off..]);
    _ = try writeAtomic(io, path, out.items);
    const bytes = out.items.len;
    out.deinit(gpa);
    return .{ .replaced = 1, .total = total, .bytes = bytes };
}

// Borra las líneas [desde,hasta] (1-based, inclusivo).
pub fn editDel(gpa: std.mem.Allocator, io: Io, path: []const u8, desde: usize, hasta: usize) !EditOut {
    try checkPath(path);
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    if (std.mem.indexOfScalar(u8, src, 0) != null) return error.EsBinario;
    const total = contarLineas(src);
    if (desde < 1 or hasta < desde or hasta > total) return error.LineaFueraDeRango;
    const ini = lineaOff(src, desde);
    const fin = if (hasta >= total) src.len else lineaOff(src, hasta + 1);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, src[0..ini]);
    try out.appendSlice(gpa, src[fin..]);
    _ = try writeAtomic(io, path, out.items);
    const bytes = out.items.len;
    out.deinit(gpa);
    return .{ .replaced = hasta - desde + 1, .total = total, .bytes = bytes };
}

// Borra las líneas cuyo contenido casa `patron` (regex, por línea). Cuenta
// `replaced` = líneas borradas. `total` = líneas originales.
pub fn editDelRegex(gpa: std.mem.Allocator, io: Io, path: []const u8, patron: []const u8) !EditOut {
    try checkPath(path);
    if (patron.len == 0) return error.OldVacio;
    if (patron.len > MAX_PATRON) return error.MuyGrande;
    var rx = try regex.compile(gpa, patron, .{ .multiline = true });
    defer rx.deinit();
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    if (std.mem.indexOfScalar(u8, src, 0) != null) return error.EsBinario;
    const total = contarLineas(src);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var borradas: usize = 0;
    var off: usize = 0;
    while (off < src.len) {
        const nl = std.mem.indexOfScalarPos(u8, src, off, '\n');
        const fin_linea: usize = if (nl) |i| i + 1 else src.len; // incluye el EOL
        const cfin: usize = if (nl) |i| i else src.len; // fin del contenido
        const cfin2 = if (cfin > off and src[cfin - 1] == '\r') cfin - 1 else cfin;
        if (rx.find(src[off..cfin2]) != null) {
            borradas += 1;
        } else {
            try out.appendSlice(gpa, src[off..fin_linea]);
        }
        off = fin_linea;
        if (nl == null) break;
    }
    _ = try writeAtomic(io, path, out.items);
    const bytes = out.items.len;
    out.deinit(gpa);
    return .{ .replaced = borradas, .total = total, .bytes = bytes };
}

// Inserta `new` como línea completa ANTES de cada línea que casa `patron`
// (regex, por línea). Cuenta `replaced` = inserciones.
pub fn editInsertRegex(gpa: std.mem.Allocator, io: Io, path: []const u8, patron: []const u8, new: []const u8) !EditOut {
    try checkPath(path);
    if (patron.len == 0) return error.OldVacio;
    if (new.len == 0) return error.InsertVacio;
    if (patron.len > MAX_PATRON or new.len > MAX_PIECE) return error.MuyGrande;
    var rx = try regex.compile(gpa, patron, .{ .multiline = true });
    defer rx.deinit();
    const src = try readAll(gpa, io, path, MAX_WRITE_BYTES);
    defer gpa.free(src);
    if (std.mem.indexOfScalar(u8, src, 0) != null) return error.EsBinario;
    const total = contarLineas(src);
    const crlf = std.mem.indexOf(u8, src, "\r\n") != null;
    const eol: []const u8 = if (crlf) "\r\n" else "\n";
    var nbuf: ?[]u8 = null;
    defer if (nbuf) |b| gpa.free(b);
    var new_eff: []const u8 = new;
    if (crlf and std.mem.indexOfScalar(u8, new, '\r') == null) {
        nbuf = try aCrlf(gpa, new);
        new_eff = nbuf.?;
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var ins: usize = 0;
    var off: usize = 0;
    while (off < src.len) {
        const nl = std.mem.indexOfScalarPos(u8, src, off, '\n');
        const fin_linea: usize = if (nl) |i| i + 1 else src.len;
        const cfin: usize = if (nl) |i| i else src.len;
        const cfin2 = if (cfin > off and src[cfin - 1] == '\r') cfin - 1 else cfin;
        if (rx.find(src[off..cfin2]) != null) {
            try out.appendSlice(gpa, new_eff);
            if (new_eff[new_eff.len - 1] != '\n') try out.appendSlice(gpa, eol);
            ins += 1;
        }
        try out.appendSlice(gpa, src[off..fin_linea]);
        off = fin_linea;
        if (nl == null) break;
    }
    _ = try writeAtomic(io, path, out.items);
    const bytes = out.items.len;
    out.deinit(gpa);
    return .{ .replaced = ins, .total = total, .bytes = bytes };
}

// ---------- Tests (los corre `zig build test`) ----------

test "parseRango" {
    const t = std.testing;
    const a = try parseRango("5");
    try t.expect(a.desde == 5 and a.hasta == 5);
    const b = try parseRango("2-8");
    try t.expect(b.desde == 2 and b.hasta == 8);
    try t.expectError(error.FormatoRango, parseRango(""));
    try t.expectError(error.FormatoRango, parseRango("8-2"));
    try t.expectError(error.FormatoRango, parseRango("0"));
    try t.expectError(error.FormatoRango, parseRango("x"));
}

test "contarLineas y lineaOff" {
    const t = std.testing;
    try t.expect(contarLineas("") == 0);
    try t.expect(contarLineas("a") == 1);
    try t.expect(contarLineas("a\nb\n") == 2);
    try t.expect(contarLineas("a\nb") == 2);
    try t.expect(lineaOff("a\nbb\nccc", 1) == 0);
    try t.expect(lineaOff("a\nbb\nccc", 2) == 2);
    try t.expect(lineaOff("a\nbb\nccc", 3) == 5);
}

test "parseEditMode" {
    const t = std.testing;
    try t.expect(parseEditMode("sub") == .sub);
    try t.expect(parseEditMode("ins") == .ins);
    try t.expect(parseEditMode("del") == .del);
    try t.expect(parseEditMode("x") == null);
}

test "normEsp" {
    const t = std.testing;
    const gpa = t.allocator;
    const casos = [_]struct { e: []const u8, q: []const u8 }{
        .{ .e = "  timeout = 5  ", .q = "timeout=5" },
        .{ .e = "f (x)", .q = "f(x)" },
        .{ .e = "foo  bar", .q = "foo bar" },
        .{ .e = "a=b", .q = "a=b" },
    };
    for (casos) |c| {
        const r = try normEsp(gpa, c.e);
        defer gpa.free(r);
        try t.expectEqualStrings(c.q, r);
    }
}

test "aCrlf: \\n -> \\r\\n e idempotente ante \\r\\n" {
    const t = std.testing;
    const gpa = t.allocator;
    const r1 = try aCrlf(gpa, "a\nb\nc");
    defer gpa.free(r1);
    try t.expectEqualStrings("a\r\nb\r\nc", r1);
    // entrada que ya trae CRLF no debe duplicar el \r
    const r2 = try aCrlf(gpa, "a\nb\r\nc");
    defer gpa.free(r2);
    try t.expectEqualStrings("a\r\nb\r\nc", r2);
}

test "cuenta: ocurrencias (y aguja vacía no cuelga)" {
    const t = std.testing;
    try t.expectEqual(@as(usize, 3), cuenta("aXbXcX", "X"));
    try t.expectEqual(@as(usize, 0), cuenta("abc", "z"));
    try t.expectEqual(@as(usize, 2), cuenta("aa", "a"));
    try t.expectEqual(@as(usize, 0), cuenta("abc", "")); // guarda anti-bucle
}

test "fuzzyLinea: ignora espacios y cuenta líneas" {
    const t = std.testing;
    const gpa = t.allocator;
    const src = "linea1\n  timeout = 5  \nlinea3\n";
    const h = try fuzzyLinea(gpa, src, "timeout=5");
    try t.expectEqual(@as(usize, 1), h.count);
    try t.expectEqual(@as(usize, 7), h.ini); // inicio de la 2.ª línea
    try t.expectEqual(@as(usize, 22), h.fin); // fin de esa línea (sin \n)
    const h2 = try fuzzyLinea(gpa, "x=1\nx = 1\n", "x=1");
    try t.expectEqual(@as(usize, 2), h2.count);
    const h3 = try fuzzyLinea(gpa, "abc\n", "zzz");
    try t.expectEqual(@as(usize, 0), h3.count);
}

// ---------- Tests en disco (tmpdir bajo .zig-cache/tmp) ----------

fn leerTmp(gpa: std.mem.Allocator, io: Io, path: []const u8) ![]u8 {
    return readAll(gpa, io, path, MAX_WRITE_BYTES);
}

test "fsedit en disco: sub/ins/del (literal y regex) sobre tmpdir" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/e.txt", .{tmp.sub_path[0..]});

    // --- sub literal (primera ocurrencia) ---
    _ = try writeWhole(gpa, io, path, "name=ana\nid=4501\nname=bob\n", .overwrite);
    var o = try editSub(gpa, io, path, "ana", "ANA", false, 1, false, false);
    try t.expect(o.replaced == 1 and o.total == 1);
    {
        const got = try leerTmp(gpa, io, path);
        defer gpa.free(got);
        try t.expectEqualStrings("name=ANA\nid=4501\nname=bob\n", got);
    }

    // --- errores: sin coincidencia y no unico ---
    try t.expectError(error.NoCoincide, editSub(gpa, io, path, "zzz", "x", false, 1, false, false));
    try t.expectError(error.NoUnico, editSub(gpa, io, path, "name", "N", true, 0, true, false));

    // --- sub regex: swap $2=$1 en todas ---
    _ = try writeWhole(gpa, io, path, "name=ana\nid=4501\n", .overwrite);
    o = try editSub(gpa, io, path, "(\\w+)=(\\w+)", "$2=$1", true, 0, false, true);
    try t.expect(o.replaced == 2);
    {
        const got = try leerTmp(gpa, io, path);
        defer gpa.free(got);
        try t.expectEqualStrings("ana=name\n4501=id\n", got);
    }

    // --- ins (antes de la linea 2) ---
    _ = try writeWhole(gpa, io, path, "a\nb\nc\n", .overwrite);
    o = try editInsert(gpa, io, path, 2, "X");
    try t.expect(o.replaced == 1 and o.total == 3);
    {
        const got = try leerTmp(gpa, io, path);
        defer gpa.free(got);
        try t.expectEqualStrings("a\nX\nb\nc\n", got);
    }

    // --- del (linea 1) ---
    o = try editDel(gpa, io, path, 1, 1);
    try t.expect(o.replaced == 1);
    {
        const got = try leerTmp(gpa, io, path);
        defer gpa.free(got);
        try t.expectEqualStrings("X\nb\nc\n", got);
    }

    // --- delRegex: borra lineas que casan ^b ---
    o = try editDelRegex(gpa, io, path, "^b");
    try t.expect(o.replaced == 1);
    {
        const got = try leerTmp(gpa, io, path);
        defer gpa.free(got);
        try t.expectEqualStrings("X\nc\n", got);
    }

    // --- insRegex: inserta '#' antes de la linea que casa ^c ---
    o = try editInsertRegex(gpa, io, path, "^c", "#");
    try t.expect(o.replaced == 1);
    {
        const got = try leerTmp(gpa, io, path);
        defer gpa.free(got);
        try t.expectEqualStrings("X\n#\nc\n", got);
    }
}

test "fsedit en disco: editReplaceRegex preserva el CRLF del archivo" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/crlf.txt", .{tmp.sub_path[0..]});

    _ = try writeWhole(gpa, io, path, "a=1\r\nb=2\r\n", .overwrite);
    const o = try editReplaceRegex(gpa, io, path, "=", "\n", true, 0, false);
    try t.expect(o.replaced == 2 and o.total == 2);
    const got = try leerTmp(gpa, io, path);
    defer gpa.free(got);
    try t.expectEqualStrings("a\r\n1\r\nb\r\n2\r\n", got);
}
