// Lectura/escritura de archivos: ventana por lineas y escritura con modos.
// Fase 3 (modularizacion): extraido de fstool.zig.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const fstool = @import("fstool.zig");
const fspath = @import("fspath.zig");
const fsraw = @import("fsraw.zig");

const WriteMode = fstool.WriteMode;
const MAX_WRITE_BYTES = fstool.MAX_WRITE_BYTES;
const MAX_READ_BYTES = fstool.MAX_READ_BYTES;

const MAX_PATH_LEN = fstool.MAX_PATH_LEN;

// Compartido con fspath.zig.
const checkPath = fspath.checkPath;
const openRO = fspath.openRO;
const statUno = fspath.statUno;
const esUtf8 = fspath.esUtf8;

// Lee el archivo completo (hasta `tope` bytes). El dueño libera con gpa.free.
pub fn readAll(gpa: std.mem.Allocator, io: Io, path: []const u8, tope: usize) ![]u8 {
    try checkPath(path);
    var f = try openRO(io, path);
    defer f.close(io);
    if ((try f.stat(io)).kind == .directory) return error.IsDir;
    var rbuf: [4096]u8 = undefined;
    var r = f.reader(io, &rbuf);
    return try r.interface.allocRemaining(gpa, Io.Limit.limited(tope));
}

pub const Window = struct {
    texto: []u8, // dueño: gpa (lineas offset..offset+limit, con '\n')
    total: usize, // lineas totales del archivo
    devueltas: usize, // lineas incluidas en texto
    truncado: bool, // hay mas datos tras lo devuelto
};

// Lee solo la ventana pedida (streaming: no carga archivos grandes
// enteros). `max_bytes` topa lo almacenado; el total se cuenta igual.
pub fn readWindow(
    gpa: std.mem.Allocator,
    io: Io,
    path: []const u8,
    offset: usize,
    limit: usize,
    max_bytes: usize,
    numbers: bool,
) !Window {
    try checkPath(path);
    var f = try openRO(io, path);
    defer f.close(io);
    if ((try f.stat(io)).kind == .directory) return error.IsDir;
    var rbuf: [65536]u8 = undefined;
    var r = f.reader(io, &rbuf);
    var in: *Io.Reader = &r.interface;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var idx: usize = 0;
    var devueltas: usize = 0;
    var truncado = false;
    while (true) {
        const chunk: ?[]u8 = in.takeDelimiter('\n') catch |e| {
            if (e == error.StreamTooLong) return error.LineaMuyLarga;
            return e;
        };
        if (chunk == null) break;
        var linea = chunk.?;
        // Archivos Windows terminan líneas en \r\n: el \r no es
        // contenido (y rompería copiar-pegar hacia edit).
        if (linea.len > 0 and linea[linea.len - 1] == '\r') linea = linea[0 .. linea.len - 1];
        if (std.mem.indexOfScalar(u8, linea, 0) != null) return error.EsBinario;
        if (idx >= offset and devueltas < limit) {
            // numbers: `N: texto` con N absoluta 1-based (igual que un
            // editor: sirve para `edit at/del` sin traducir).
            var pref: [24]u8 = undefined;
            const npref: []const u8 = if (numbers) std.fmt.bufPrint(&pref, "{d}: ", .{idx + 1}) catch "" else "";
            if (out.items.len + npref.len + linea.len + 1 > max_bytes) {
                truncado = true;
            } else {
                try out.appendSlice(gpa, npref);
                try out.appendSlice(gpa, linea);
                try out.append(gpa, '\n');
                devueltas += 1;
            }
        } else if (idx >= offset + limit) {
            truncado = true;
        }
        idx += 1;
    }
    if (!esUtf8(out.items)) return error.NoUtf8;
    return .{
        .texto = try out.toOwnedSlice(gpa),
        .total = idx,
        .devueltas = devueltas,
        .truncado = truncado,
    };
}

pub fn parseMode(s: []const u8) ?WriteMode {
    if (std.mem.eql(u8, s, "create")) return .create;
    if (std.mem.eql(u8, s, "overwrite")) return .overwrite;
    if (std.mem.eql(u8, s, "append")) return .append;
    return null;
}

// Escribe `data` segun `mode`. Crea carpetas padre solas.
// `create`/`overwrite` son ATOMICOS (temp + rename). `append` usa APPEND real
// del SO (O_APPEND/FILE_APPEND_DATA): el kernel anexa al EOF, sin lost updates
// ni siquiera frente a escritores externos. Devuelve los bytes escritos.
pub fn writeWhole(gpa: std.mem.Allocator, io: Io, path: []const u8, data: []const u8, mode: WriteMode) !usize {
    return (try writeWholeInfo(gpa, io, path, data, mode)).bytes;
}

// Como `writeWhole` pero informa la via usada, para que la capa de herramientas
// pueda AVISAR si `append` tuvo que DEGRADAR (p.ej. archivo de solo lectura: se
// reemplaza en vez de anexar -> via = .replace).
pub const Via = enum { atomic, append, replace };

pub const WriteOut = struct { bytes: usize, via: Via };

pub fn writeWholeInfo(gpa: std.mem.Allocator, io: Io, path: []const u8, data: []const u8, mode: WriteMode) !WriteOut {
    try checkPath(path);
    if (data.len > MAX_WRITE_BYTES) return error.MuyGrande;
    const cwd = Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |dir| {
        if (dir.len > 0 and !std.mem.eql(u8, dir, "."))
            cwd.createDirPath(io, dir) catch {};
    }
    switch (mode) {
        .create => {
            _ = try writeAtomicNew(io, path, data);
            return .{ .bytes = data.len, .via = .atomic };
        },
        .overwrite => {
            _ = try writeAtomic(io, path, data);
            return .{ .bytes = data.len, .via = .atomic };
        },
        .append => return appendWhole(io, gpa, path, data),
    }
}

// Escritura ATOMICA (temp + rename): el destino nunca queda a medias.
// Escribe en un temporal del MISMO directorio y lo renombra (`rename`
// reemplaza; `renamePreserve` NO reemplaza). Conserva los permisos del
// destino al reemplazar. No crea carpetas: el llamador las crea antes si
// hacen falta. Si algo falla, borra el temporal.
pub fn writeAtomic(io: Io, path: []const u8, data: []const u8) !usize {
    return writeAtomicImpl(io, path, data, .replace);
}

// Como writeAtomic pero SIN reemplazar: si el destino ya existe falla con
// `error.PathAlreadyExists` (garantia de `create`, sin perder atomicidad).
pub fn writeAtomicNew(io: Io, path: []const u8, data: []const u8) !usize {
    return writeAtomicImpl(io, path, data, .create);
}

const AtomicKind = enum { replace, create };

fn writeAtomicImpl(io: Io, path: []const u8, data: []const u8, kind: AtomicKind) !usize {
    try checkPath(path);
    if (data.len > MAX_WRITE_BYTES) return error.MuyGrande;
    const abs = std.fs.path.isAbsolute(path);
    const dir = std.fs.path.dirname(path);
    const base = std.fs.path.basename(path);

    // Nombre temporal unico junto al destino (mismo FS => rename barato).
    var rnd: [8]u8 = undefined;
    io.random(&rnd);
    var tbuf: [MAX_PATH_LEN + 64]u8 = undefined;
    const tmp = if (dir) |d|
        try std.fmt.bufPrint(&tbuf, "{s}{s}{s}.{x}.tmp", .{ d, std.fs.path.sep_str, base, std.mem.readInt(u64, &rnd, .little) })
    else
        try std.fmt.bufPrint(&tbuf, "{s}.{x}.tmp", .{ base, std.mem.readInt(u64, &rnd, .little) });

    var hecho = false;
    defer if (!hecho) borrarTmp(io, tmp, abs);

    // Permisos del destino actual (solo tiene sentido al reemplazar).
    const perm: ?Io.File.Permissions = if (kind == .replace) blk: {
        const st = statUno(io, path) catch break :blk null;
        break :blk st.permissions;
    } else null;
    {
        var f = if (abs)
            try Io.Dir.createFileAbsolute(io, tmp, .{ .exclusive = true })
        else
            try Io.Dir.cwd().createFile(io, tmp, .{ .exclusive = true });
        errdefer f.close(io);
        var wbuf: [4096]u8 = undefined;
        var w = f.writer(io, &wbuf);
        try w.interface.writeAll(data);
        try w.interface.flush();
        if (perm) |p| f.setPermissions(io, p) catch {};
        f.close(io); // en Windows hay que cerrar antes de renombrar
    }
    switch (kind) {
        .replace => {
            if (abs)
                try Io.Dir.renameAbsolute(tmp, path, io)
            else
                try Io.Dir.rename(Io.Dir.cwd(), tmp, Io.Dir.cwd(), path, io);
        },
        .create => {
            // rename que NO reemplaza: destino existente -> PathAlreadyExists.
            Io.Dir.renamePreserve(Io.Dir.cwd(), tmp, Io.Dir.cwd(), path, io) catch |e| switch (e) {
                // Destino ocupado (archivo o carpeta): exclusividad uniforme.
                error.PathAlreadyExists, error.IsDir => return error.PathAlreadyExists,
                // FS/SO sin rename no-reemplazante: fallback clasico (create
                // exclusivo del destino, no atomico) para no perder la op.
                error.OperationUnsupported, error.Unexpected => {
                    _ = try writeExclusive(io, path, data);
                    borrarTmp(io, tmp, abs);
                    hecho = true;
                    return data.len;
                },
                else => return e,
            };
        },
    }
    hecho = true;
    return data.len;
}

// Escritura NO atomica pero exclusiva (fallback de `create` cuando el FS no
// soporta rename no-reemplazante): crea el destino en exclusiva y escribe.
fn writeExclusive(io: Io, path: []const u8, data: []const u8) !usize {
    const abs = std.fs.path.isAbsolute(path);
    var f = if (abs)
        try Io.Dir.createFileAbsolute(io, path, .{ .exclusive = true })
    else
        try Io.Dir.cwd().createFile(io, path, .{ .exclusive = true });
    defer f.close(io);
    var wbuf: [4096]u8 = undefined;
    var w = f.writer(io, &wbuf);
    try w.interface.writeAll(data);
    try w.interface.flush();
    return data.len;
}

// append con APPEND REAL del SO (ver fsraw): el kernel anexa al EOF actual,
// asi que dos escritores -- nuestros o EXTERNOS -- no se pisan (no es un lock
// advisory). Verificamos el inodo antes y despues: si un overwrite/create
// renombro OTRO inodo sobre el mismo path, nuestro fd quedo en un huerfano ->
// reintentamos sobre el archivo nuevo.
fn appendWhole(io: Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8) !WriteOut {
    var intento: u8 = 0;
    while (intento < 8) : (intento += 1) {
        var f = fsraw.openAppend(path) catch |e| switch (e) {
            // Solo lectura: no se puede abrir para anexar. Reemplaza (temp +
            // rename) y lo REPORTAMOS (via = .replace).
            error.AccessDenied => return .{ .bytes = try appendRmR(io, gpa, path, data), .via = .replace },
            else => return e,
        };
        defer f.close(io);
        const st_h = try f.stat(io);
        const st_p = statUno(io, path) catch continue; // desaparecio: reintenta
        if (st_p.inode != st_h.inode) continue; // nos cambiaron el archivo
        if (st_h.size + data.len > MAX_WRITE_BYTES) return error.MuyGrande;
        _ = try fsraw.appendAll(f, io, data);
        const st_p2 = statUno(io, path) catch continue;
        if (st_p2.inode != st_h.inode) continue; // nuestro dato quedo huerfano
        return .{ .bytes = data.len, .via = .append };
    }
    return error.AppendInestable;
}

// Reemplazo para `append` cuando el archivo no se puede abrir para anexar
// (solo lectura): lee, concatena y reescribe con temp + rename. En Windows hay
// que quitar el atributo read-only para poder renombrar encima, y restaurarlo.
fn appendRmR(io: Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8) !usize {
    const ro = fsraw.esReadonly(path);
    if (ro) fsraw.setReadonly(path, false);
    defer if (ro) fsraw.setReadonly(path, true);
    const prev = readAll(gpa, io, path, MAX_WRITE_BYTES) catch |e| blk: {
        if (e == error.FileNotFound) break :blk try gpa.dupe(u8, "");
        return e;
    };
    defer gpa.free(prev);
    if (prev.len + data.len > MAX_WRITE_BYTES) return error.MuyGrande;
    var buf = try gpa.alloc(u8, prev.len + data.len);
    defer gpa.free(buf);
    @memcpy(buf[0..prev.len], prev);
    @memcpy(buf[prev.len..], data);
    _ = try writeAtomic(io, path, buf);
    return buf.len;
}

fn borrarTmp(io: Io, tmp: []const u8, abs: bool) void {
    if (abs) {
        Io.Dir.deleteFileAbsolute(io, tmp) catch {};
    } else {
        Io.Dir.cwd().deleteFile(io, tmp) catch {};
    }
}

// ---------- Tests (los corre `zig build test`) ----------

test "parseMode" {
    const t = std.testing;
    try t.expect(parseMode("create") == .create);
    try t.expect(parseMode("overwrite") == .overwrite);
    try t.expect(parseMode("append") == .append);
    try t.expect(parseMode("otro") == null);
}

test "fsio en disco: create/append/overwrite + readAll/readWindow (tmpdir)" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/a.txt", .{tmp.sub_path[0..]});

    _ = try writeWhole(gpa, io, path, "hola", .create);
    _ = try writeWhole(gpa, io, path, "-mas", .append);
    {
        const got = try readAll(gpa, io, path, MAX_READ_BYTES);
        defer gpa.free(got);
        try t.expectEqualStrings("hola-mas", got);
    }
    // create sobre algo existente: error (no pisa).
    try t.expectError(error.PathAlreadyExists, writeWhole(gpa, io, path, "x", .create));
    // overwrite reemplaza.
    _ = try writeWhole(gpa, io, path, "nuevo\n", .overwrite);
    {
        const got = try readAll(gpa, io, path, MAX_READ_BYTES);
        defer gpa.free(got);
        try t.expectEqualStrings("nuevo\n", got);
    }
    // readWindow con numeros: 1-based y EOL normalizado.
    const w = try readWindow(gpa, io, path, 0, 100, 4096, true);
    defer gpa.free(w.texto);
    try t.expectEqualStrings("1: nuevo\n", w.texto);
    try t.expect(w.total == 1 and w.devueltas == 1 and !w.truncado);
    // sobrescribir con CRLF y leer por ventana (el \r no es contenido).
    _ = try writeWhole(gpa, io, path, "a\r\nb\r\n", .overwrite);
    const w2 = try readWindow(gpa, io, path, 0, 100, 4096, true);
    defer gpa.free(w2.texto);
    try t.expectEqualStrings("1: a\n2: b\n", w2.texto);
    try t.expect(w2.total == 2);
    // append sobre archivo INEXISTENTE: crea (via temp+rename) sin fallar.
    var pbuf2: [512]u8 = undefined;
    const p3 = try std.fmt.bufPrint(&pbuf2, ".zig-cache/tmp/{s}/nuevo.txt", .{tmp.sub_path[0..]});
    _ = try writeWhole(gpa, io, p3, "xy", .append);
    {
        const got = try readAll(gpa, io, p3, MAX_READ_BYTES);
        defer gpa.free(got);
        try t.expectEqualStrings("xy", got);
    }
    // atomicidad: tras create/append/overwrite solo quedan los 2 archivos
    // reales; ningun '*.tmp' huerfano.
    {
        var it = tmp.dir.iterate();
        var n: usize = 0;
        while (try it.next(io)) |e| {
            n += 1;
            const real = std.mem.eql(u8, e.name, "a.txt") or std.mem.eql(u8, e.name, "nuevo.txt");
            try t.expect(real);
        }
        try t.expect(n == 2);
    }
}

test "writeAtomic en disco: reemplaza en sitio y no deja temporales (tmpdir)" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/w.txt", .{tmp.sub_path[0..]});

    _ = try writeWhole(gpa, io, path, "viejo", .overwrite);
    _ = try writeAtomic(io, path, "nuevo contenido\n");
    {
        const got = try readAll(gpa, io, path, MAX_READ_BYTES);
        defer gpa.free(got);
        try t.expectEqualStrings("nuevo contenido\n", got);
    }
    // writeAtomicNew NO reemplaza (create atomico): destino existente ->
    // PathAlreadyExists y el original queda intacto.
    try t.expectError(error.PathAlreadyExists, writeAtomicNew(io, path, "otra cosa"));
    {
        const got = try readAll(gpa, io, path, MAX_READ_BYTES);
        defer gpa.free(got);
        try t.expectEqualStrings("nuevo contenido\n", got);
    }
    // La carpeta debe contener SOLO w.txt: ningun '*.tmp' huerfano.
    {
        var it = tmp.dir.iterate();
        var n: usize = 0;
        while (try it.next(io)) |e| {
            n += 1;
            try t.expect(std.mem.eql(u8, e.name, "w.txt"));
        }
        try t.expect(n == 1);
    }
    // writeAtomic tambien sirve para crear (sin destino previo).
    const p2 = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/w2.txt", .{tmp.sub_path[0..]});
    _ = try writeAtomic(io, p2, "abc");
    const got2 = try readAll(gpa, io, p2, MAX_READ_BYTES);
    defer gpa.free(got2);
    try t.expectEqualStrings("abc", got2);
}

test "write create sobre carpeta existente -> PathAlreadyExists (tmpdir)" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const dirp = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/subdir", .{tmp.sub_path[0..]});
    try Io.Dir.cwd().createDirPath(io, dirp);
    // El error es uniforme (archivo o carpeta ocupada): "Ya existe".
    try t.expectError(error.PathAlreadyExists, writeWhole(gpa, io, dirp, "x", .create));
    // Y no quedo ningun temporal huerfano junto a la carpeta.
    var it = tmp.dir.iterate();
    var n: usize = 0;
    while (try it.next(io)) |e| {
        n += 1;
        try t.expectEqualStrings("subdir", e.name);
    }
    try t.expect(n == 1);
}

test "writeExclusive: exclusivo de verdad (fallback de create) (tmpdir)" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const p = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/e.txt", .{tmp.sub_path[0..]});
    _ = try writeExclusive(io, p, "uno");
    try t.expectError(error.PathAlreadyExists, writeExclusive(io, p, "dos"));
}

test "append: no trunca, respeta orden y soporta vacio (tmpdir)" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const p = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/ap.txt", .{tmp.sub_path[0..]});
    _ = try writeWhole(gpa, io, p, "123", .create);
    _ = try writeWhole(gpa, io, p, "", .append); // vacio: no cambia nada
    _ = try writeWhole(gpa, io, p, "456", .append);
    _ = try writeWhole(gpa, io, p, "789", .append);
    const got = try readAll(gpa, io, p, MAX_READ_BYTES);
    defer gpa.free(got);
    try t.expectEqualStrings("123456789", got);
}
