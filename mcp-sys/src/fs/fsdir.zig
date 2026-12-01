// Listado de carpetas/arboles, busqueda por nombre y operaciones de archivo.
// Fase 3 (modularizacion): extraido de fstool.zig.

const std = @import("std");
const Io = std.Io;
const regex = @import("../regex/regex.zig");
const fstool = @import("fstool.zig");
const fssearch = @import("fssearch.zig");

// Compartido con el nucleo (fstool.zig).
const checkPath = fstool.checkPath;
const checkRmSafe = fstool.checkRmSafe;
const openRO = fstool.openRO;
const globMatch = fstool.globMatch;
const statUno = fstool.statUno;

// Compartido con el buscador (fssearch.zig).
const BuscarOpts = fssearch.BuscarOpts;
const esSaltoDir = fssearch.esSaltoDir;
const excluido = fssearch.excluido;
const esDirEnlace = fssearch.esDirEnlace;
const encuentra = fssearch.encuentra;
const MAX_PATRON = fssearch.MAX_PATRON;
const MAX_PROF = fssearch.MAX_PROF;

pub const Entrada = struct {
    nombre: []const u8, // dueño: gpa (liberar con freeList)
    kind: Io.File.Kind,
    tam: ?u64, // solo archivos; null si no se pudo stat
};

pub const ListOut = struct {
    entradas: []Entrada,
    total: usize, // matches totales (antes del tope max)
    truncado: bool,
};

pub fn freeList(gpa: std.mem.Allocator, l: *ListOut) void {
    for (l.entradas) |e| gpa.free(e.nombre);
    gpa.free(l.entradas);
    l.entradas = &.{};
}

// ¿El nombre casa con el patrón? `rx` (si existe) manda; si no, glob.
fn pasaPatron(rx: ?*regex.Regex, patron: []const u8, nombre: []const u8) bool {
    if (patron.len == 0) return true;
    if (rx) |r| return r.isMatch(nombre);
    return globMatch(patron, nombre);
}

pub fn listDir(gpa: std.mem.Allocator, io: Io, path: []const u8, patron: []const u8, regex_b: bool, max: usize) !ListOut {
    try checkPath(path);
    var rx: ?regex.Regex = null;
    if (regex_b and patron.len > 0) rx = try regex.compile(gpa, patron, .{ .ci = true });
    defer if (rx) |*r| r.deinit();
    const rxp: ?*regex.Regex = if (rx) |*r| r else null;
    var dir = if (std.fs.path.isAbsolute(path))
        try Io.Dir.openDirAbsolute(io, path, .{ .iterate = true })
    else
        try Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    var tmp: std.ArrayList(Entrada) = .empty;
    errdefer {
        for (tmp.items) |e| gpa.free(e.nombre);
        tmp.deinit(gpa);
    }
    var total: usize = 0;
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, ".") or std.mem.eql(u8, e.name, "..")) continue;
        if (patron.len > 0 and !pasaPatron(rxp, patron, e.name)) continue;
        total += 1;
        if (tmp.items.len < max) {
            const dup = try gpa.dupe(u8, e.name);
            errdefer gpa.free(dup);
            var tam: ?u64 = null;
            if (e.kind == .file) {
                if (dir.statFile(io, e.name, .{})) |st| tam = st.size else |_| {}
            }
            try tmp.append(gpa, .{ .nombre = dup, .kind = e.kind, .tam = tam });
        }
    }
    const truncado = total > tmp.items.len;
    std.mem.sort(Entrada, tmp.items, {}, struct {
        fn lt(_: void, a: Entrada, b: Entrada) bool {
            return std.mem.order(u8, a.nombre, b.nombre) == .lt;
        }
    }.lt);
    return .{ .entradas = try tmp.toOwnedSlice(gpa), .total = total, .truncado = truncado };
}

pub const MAX_PROF_LIST: u8 = 10;

pub const TreeOut = struct {
    entradas: []Entrada, // nombre = ruta relativa a la raíz, ordenada
    total: usize,
    truncado: bool,
};

// Lista el árbol hasta `prof_max` niveles (0 = solo la raíz).
// Reusa las reglas de omisión de search (ocultos + build-dirs).
pub fn listTree(gpa: std.mem.Allocator, io: Io, path: []const u8, patron: []const u8, regex_b: bool, excluir: []const u8, max: usize, prof_max: u8) !TreeOut {
    try checkPath(path);
    var rx: ?regex.Regex = null;
    if (regex_b and patron.len > 0) rx = try regex.compile(gpa, patron, .{ .ci = true });
    defer if (rx) |*r| r.deinit();
    const rxp: ?*regex.Regex = if (rx) |*r| r else null;
    var dir = if (std.fs.path.isAbsolute(path))
        try Io.Dir.openDirAbsolute(io, path, .{ .iterate = true })
    else
        try Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    var tmp: std.ArrayList(Entrada) = .empty;
    errdefer {
        for (tmp.items) |e| gpa.free(e.nombre);
        tmp.deinit(gpa);
    }
    var total: usize = 0;
    var truncado = false;
    var pila: std.ArrayList(struct { dir: Io.Dir, rel: []const u8, prof: u8, propio: bool }) = .empty;
    defer {
        for (pila.items) |p| {
            if (p.propio) p.dir.close(io);
            gpa.free(p.rel);
        }
        pila.deinit(gpa);
    }
    try pila.append(gpa, .{ .dir = dir, .rel = try gpa.dupe(u8, ""), .prof = 0, .propio = false });
    while (pila.items.len > 0) {
        var cur = pila.pop().?;
        defer if (cur.propio) cur.dir.close(io);
        defer gpa.free(cur.rel);
        var it = cur.dir.iterate();
        while (true) {
            const en = it.next(io) catch break; // error: se deja esa carpeta
            if (en == null) break;
            const e = en.?;
            if (e.name.len == 0 or e.name[0] == '.') continue;
            if (excluir.len > 0 and excluido(excluir, e.name)) continue;
            const rel2 = std.fmt.allocPrint(gpa, "{s}{s}{s}", .{ cur.rel, if (cur.rel.len == 0) "" else "/", e.name }) catch continue;
            errdefer gpa.free(rel2);
            const es_dir = e.kind == .directory or
                (e.kind == .sym_link and esDirEnlace(cur.dir, io, e.name));
            if (es_dir) {
                if (esSaltoDir(e.name)) {
                    gpa.free(rel2);
                    continue;
                }
                const pasa_glob = pasaPatron(rxp, patron, e.name);
                if (pasa_glob) {
                    total += 1;
                    if (tmp.items.len < max) {
                        const dup = gpa.dupe(u8, rel2) catch {
                            gpa.free(rel2);
                            continue;
                        };
                        tmp.append(gpa, .{ .nombre = dup, .kind = e.kind, .tam = null }) catch {
                            gpa.free(dup);
                            gpa.free(rel2);
                            continue;
                        };
                    }
                }
                if (cur.prof < prof_max) {
                    var sub = cur.dir.openDir(io, e.name, .{ .iterate = true }) catch {
                        gpa.free(rel2);
                        continue;
                    };
                    errdefer sub.close(io);
                    pila.append(gpa, .{ .dir = sub, .rel = rel2, .prof = cur.prof + 1, .propio = true }) catch {
                        sub.close(io);
                        gpa.free(rel2);
                        continue;
                    };
                } else {
                    gpa.free(rel2);
                }
                continue;
            }
            if (patron.len > 0 and !pasaPatron(rxp, patron, e.name)) {
                gpa.free(rel2);
                continue;
            }
            total += 1;
            if (tmp.items.len >= max) {
                gpa.free(rel2);
                truncado = true;
                continue;
            }
            const dup = gpa.dupe(u8, rel2) catch {
                gpa.free(rel2);
                continue;
            };
            errdefer gpa.free(dup);
            var tam: ?u64 = null;
            if (e.kind == .file) {
                if (cur.dir.statFile(io, e.name, .{})) |st| tam = st.size else |_| {}
            }
            tmp.append(gpa, .{ .nombre = dup, .kind = e.kind, .tam = tam }) catch {
                gpa.free(dup);
                gpa.free(rel2);
                continue;
            };
            gpa.free(rel2);
        }
    }
    if (total > tmp.items.len) truncado = true;
    std.mem.sort(Entrada, tmp.items, {}, struct {
        fn lt(_: void, a: Entrada, b: Entrada) bool {
            return std.mem.order(u8, a.nombre, b.nombre) == .lt;
        }
    }.lt);
    return .{ .entradas = try tmp.toOwnedSlice(gpa), .total = total, .truncado = truncado };
}

pub fn freeTree(gpa: std.mem.Allocator, t: *TreeOut) void {
    for (t.entradas) |e| gpa.free(e.nombre);
    gpa.free(t.entradas);
    t.entradas = &.{};
}

pub const NombresOut = struct {
    entradas: []Entrada, // nombre = ruta relativa a la raiz buscada
    total: usize,
    omitidos: usize,
    truncado: bool,
};

pub fn freeNombres(gpa: std.mem.Allocator, n: *NombresOut) void {
    for (n.entradas) |e| gpa.free(e.nombre);
    gpa.free(n.entradas);
    n.entradas = &.{};
}

const BuscaNom = struct {
    gpa: std.mem.Allocator,
    io: Io,
    patron: []const u8,
    sensible: bool,
    recursivo: bool,
    glob: []const u8,
    max: usize,
    excluir: []const u8,
    rx: ?regex.Regex,
    tmp: std.ArrayList(Entrada),
    total: usize,
    omitidos: usize,

    fn coincide(self: *BuscaNom, rel: []const u8) bool {
        if (self.rx) |*r| return r.isMatch(rel);
        return encuentra(rel, self.patron, self.sensible) != null;
    }

    fn camina(self: *BuscaNom, dir: Io.Dir, rel: []const u8, prof: u8) void {
        if (prof > MAX_PROF) {
            self.omitidos += 1;
            return;
        }
        var it = dir.iterate();
        while (it.next(self.io) catch {
            self.omitidos += 1;
            return;
        }) |e| {
            if (e.name.len == 0 or e.name[0] == '.') continue;
            if (self.excluir.len > 0 and excluido(self.excluir, e.name)) continue;
            const es_dir = e.kind == .directory or
                (e.kind == .sym_link and esDirEnlace(dir, self.io, e.name));
            if (es_dir and esSaltoDir(e.name)) continue;
            const rel2 = std.fmt.allocPrint(self.gpa, "{s}{s}{s}", .{ rel, if (rel.len == 0) "" else "/", e.name }) catch continue;
            defer self.gpa.free(rel2);
            const pasa_glob = self.glob.len == 0 or globMatch(self.glob, e.name);
            if (pasa_glob and (self.coincide(rel2) or self.coincide(e.name))) {
                self.total += 1;
                if (self.tmp.items.len < self.max) {
                    const dup = self.gpa.dupe(u8, rel2) catch continue;
                    var tam: ?u64 = null;
                    if (e.kind == .file) {
                        if (dir.statFile(self.io, e.name, .{})) |st| tam = st.size else |_| {}
                    }
                    self.tmp.append(self.gpa, .{ .nombre = dup, .kind = e.kind, .tam = tam }) catch {
                        self.gpa.free(dup);
                        continue;
                    };
                }
            }
            if (es_dir and self.recursivo) {
                var sub = dir.openDir(self.io, e.name, .{ .iterate = true }) catch {
                    self.omitidos += 1;
                    continue;
                };
                defer sub.close(self.io);
                self.camina(sub, rel2, prof + 1);
            }
        }
    }
};

// Busqueda por NOMBRES (archivos/carpetas): `patron` se compara con el nombre
// (basename) o con la ruta relativa a `raiz` (regex si o.regex; si no,
// substring). `glob` filtra por basename y `excluir` por nombre; respeta
// `recursivo` y `max`.
pub fn buscarNombres(gpa: std.mem.Allocator, io: Io, o: BuscarOpts) !NombresOut {
    if (o.patron.len == 0) return error.PatronVacio;
    if (o.patron.len > MAX_PATRON) return error.PatronLargo;
    try checkPath(o.raiz);
    var rx: ?regex.Regex = null;
    if (o.regex) rx = try regex.compile(gpa, o.patron, .{ .ci = !o.sensible });
    defer if (rx) |*r| r.deinit();
    var b: BuscaNom = .{
        .gpa = gpa,
        .io = io,
        .patron = o.patron,
        .sensible = o.sensible,
        .recursivo = o.recursivo,
        .glob = o.glob,
        .max = o.max,
        .excluir = o.excluir,
        .rx = rx,
        .tmp = .empty,
        .total = 0,
        .omitidos = 0,
    };
    errdefer {
        for (b.tmp.items) |e| gpa.free(e.nombre);
        b.tmp.deinit(gpa);
    }
    const st = statUno(io, o.raiz) catch |e| return e;
    if (st.kind != .directory) {
        const base0 = std.fs.path.basename(o.raiz);
        const nm = if (base0.len > 0) base0 else o.raiz;
        const pasa_glob = o.glob.len == 0 or globMatch(o.glob, nm);
        if (pasa_glob and b.coincide(nm)) {
            b.total = 1;
            if (b.max >= 1) {
                const dup = try gpa.dupe(u8, nm);
                try b.tmp.append(gpa, .{ .nombre = dup, .kind = st.kind, .tam = if (st.kind == .file) st.size else null });
            }
        }
    } else {
        var dir = if (std.fs.path.isAbsolute(o.raiz))
            try Io.Dir.openDirAbsolute(io, o.raiz, .{ .iterate = true })
        else
            try Io.Dir.cwd().openDir(io, o.raiz, .{ .iterate = true });
        defer dir.close(io);
        b.camina(dir, "", 0);
    }
    std.mem.sort(Entrada, b.tmp.items, {}, struct {
        fn lt(_: void, a: Entrada, c: Entrada) bool {
            return std.mem.order(u8, a.nombre, c.nombre) == .lt;
        }
    }.lt);
    const truncado = b.total > b.tmp.items.len;
    return .{ .entradas = try b.tmp.toOwnedSlice(gpa), .total = b.total, .omitidos = b.omitidos, .truncado = truncado };
}

pub fn mkdirTodo(io: Io, path: []const u8) !void {
    try checkPath(path);
    try Io.Dir.cwd().createDirPath(io, path);
}

pub fn borrarTodo(io: Io, path: []const u8) !void {
    try checkRmSafe(path);
    _ = try statUno(io, path); // existe? (deleteTree traga FileNotFound y taparía typos)
    try Io.Dir.cwd().deleteTree(io, path);
}

pub fn verificarMover(io: Io, desde: []const u8, hasta: []const u8, force: bool) !void {
    try checkPath(desde);
    try checkPath(hasta);
    const a_abs = std.fs.path.isAbsolute(desde);
    const b_abs = std.fs.path.isAbsolute(hasta);
    if (a_abs != b_abs) return error.MezclaAbsoluta;
    _ = try statUno(io, desde); // existe? (error claro en vez de rename opaco)
    if (!force) {
        if (statUno(io, hasta)) |_| return error.YaExiste else |e| {
            if (e != error.FileNotFound) return e;
        }
    }
}

pub fn mover(io: Io, desde: []const u8, hasta: []const u8, force: bool) !void {
    try verificarMover(io, desde, hasta, force);
    if (std.fs.path.isAbsolute(desde)) {
        try Io.Dir.renameAbsolute(desde, hasta, io);
    } else {
        const cwd = Io.Dir.cwd();
        try Io.Dir.rename(cwd, desde, cwd, hasta, io);
    }
}

pub fn copiar(io: Io, desde: []const u8, hasta: []const u8) !void {
    try checkPath(desde);
    try checkPath(hasta);
    // Solo archivos: una carpeta aquí es error accionable.
    const st = try statUno(io, desde);
    if (st.kind != .file) return error.EsCarpeta;
    const a_abs = std.fs.path.isAbsolute(desde);
    const b_abs = std.fs.path.isAbsolute(hasta);
    if (a_abs != b_abs) return error.MezclaAbsoluta;
    if (std.fs.path.dirname(hasta)) |dir| {
        if (dir.len > 0 and !std.mem.eql(u8, dir, "."))
            Io.Dir.cwd().createDirPath(io, dir) catch {};
    }
    if (a_abs) {
        try Io.Dir.copyFileAbsolute(desde, hasta, io, .{ .make_path = true });
    } else {
        const cwd = Io.Dir.cwd();
        try Io.Dir.copyFile(cwd, desde, cwd, hasta, io, .{ .make_path = true });
    }
}

// ---------- Lotes: rm/mv por glob o regex en UNA llamada ----------

pub const LoteOpts = struct {
    raiz: []const u8, // carpeta a enumerar
    patron: []const u8 = "", // glob (def.) o regex sobre el nombre
    regex: bool = false,
    max: usize = 200,
    dry_run: bool = false,
    force: bool = false,
    destino: []const u8 = "", // carpeta destino (mv en lote)
    subst: []const u8 = "", // reemplazo regex $0..$N (mv)
};

pub const ItemLote = struct {
    nombre: []const u8, // owned: nombre relativo a `raiz`
    accion: []const u8, // "delete" | "rename" | "error"
    destino: ?[]const u8 = null, // owned: ruta final (rename)
};

pub const LoteOut = struct {
    items: []ItemLote,
    total: usize, // coincidencias antes de `max`
    hechos: usize,
    omitidos: usize,
    truncado: bool,
    dry_run: bool,
};

pub fn freeLote(gpa: std.mem.Allocator, l: *LoteOut) void {
    for (l.items) |it| {
        gpa.free(it.nombre);
        if (it.destino) |d| gpa.free(d);
    }
    gpa.free(l.items);
    l.items = &.{};
}

// Borra en 1 llamada las entradas de `o.raiz` que casan con `o.patron`.
// `checkRmSafe` se aplica POR ARCHIVO (dentro de `borrarTodo`).
pub fn borrarCoincidentes(gpa: std.mem.Allocator, io: Io, o: LoteOpts) !LoteOut {
    if (o.patron.len == 0) return error.PatronVacio;
    var l = try listDir(gpa, io, o.raiz, o.patron, o.regex, o.max);
    defer freeList(gpa, &l);
    var items: std.ArrayList(ItemLote) = .empty;
    errdefer {
        for (items.items) |it| gpa.free(it.nombre);
        items.deinit(gpa);
    }
    var hechos: usize = 0;
    var omitidos: usize = 0;
    for (l.entradas) |e| {
        const full = std.fs.path.join(gpa, &.{ o.raiz, e.nombre }) catch {
            omitidos += 1;
            continue;
        };
        defer gpa.free(full);
        const nm = gpa.dupe(u8, e.nombre) catch {
            omitidos += 1;
            continue;
        };
        errdefer gpa.free(nm);
        if (!o.dry_run) {
            borrarTodo(io, full) catch {
                omitidos += 1;
                try items.append(gpa, .{ .nombre = nm, .accion = "error" });
                continue;
            };
            hechos += 1;
        }
        try items.append(gpa, .{ .nombre = nm, .accion = "delete" });
    }
    return .{
        .items = try items.toOwnedSlice(gpa),
        .total = l.total,
        .hechos = hechos,
        .omitidos = omitidos,
        .truncado = l.truncado,
        .dry_run = o.dry_run,
    };
}

// Renombra/mueve en 1 llamada las entradas de `o.raiz` que casan.
// - `destino`: carpeta existente (se conserva el nombre, o el de `subst`).
// - `subst`: reemplazo regex (`$0..$N`); exige `regex=true`.
// - `force`: permite pisar el destino; sin él, colisión = error (antes de mover).
pub fn renombrarCoincidentes(gpa: std.mem.Allocator, io: Io, o: LoteOpts) !LoteOut {
    if (o.patron.len == 0) return error.PatronVacio;
    if (o.subst.len > 0 and !o.regex) return error.SubstSinRegex;
    if (o.destino.len == 0 and o.subst.len == 0) return error.FaltaDestino;
    if (o.destino.len > 0) {
        const st = statUno(io, o.destino) catch |e| {
            if (e == error.FileNotFound) return error.DestNoExiste;
            return e;
        };
        if (st.kind != .directory) return error.DestNoEsCarpeta;
    }
    var l = try listDir(gpa, io, o.raiz, o.patron, o.regex, o.max);
    defer freeList(gpa, &l);
    var rx: ?regex.Regex = null;
    if (o.regex) rx = try regex.compile(gpa, o.patron, .{ .ci = true });
    defer if (rx) |*r| r.deinit();

    const Plan = struct { full: []u8, final: []u8, nombre: []u8 };
    var plans: std.ArrayList(Plan) = .empty;
    defer {
        for (plans.items) |p| {
            gpa.free(p.full);
            gpa.free(p.final);
            gpa.free(p.nombre);
        }
        plans.deinit(gpa);
    }
    for (l.entradas) |e| {
        const nuevo: []u8 = blk: {
            if (o.subst.len > 0) {
                const r = if (rx) |*x| x else return error.SubstSinRegex;
                const rep = try r.replaceAll(gpa, e.nombre, o.subst);
                if (rep.n == 0) {
                    gpa.free(rep.out);
                    continue;
                }
                break :blk rep.out;
            }
            break :blk try gpa.dupe(u8, e.nombre);
        };
        errdefer gpa.free(nuevo);
        const full = try std.fs.path.join(gpa, &.{ o.raiz, e.nombre });
        errdefer gpa.free(full);
        const final = if (o.destino.len > 0)
            try std.fs.path.join(gpa, &.{ o.destino, nuevo })
        else if (std.fs.path.dirname(full)) |d|
            try std.fs.path.join(gpa, &.{ d, nuevo })
        else
            try gpa.dupe(u8, nuevo);
        errdefer gpa.free(final);
        if (std.mem.eql(u8, full, final)) {
            gpa.free(nuevo);
            gpa.free(full);
            gpa.free(final);
            continue;
        }
        if (!o.force) {
            if (statUno(io, final)) |_| return error.YaExiste else |err| {
                if (err != error.FileNotFound) return err;
            }
        }
        const nm = try gpa.dupe(u8, e.nombre);
        errdefer gpa.free(nm);
        try plans.append(gpa, .{ .full = full, .final = final, .nombre = nm });
        gpa.free(nuevo);
    }

    var items: std.ArrayList(ItemLote) = .empty;
    errdefer {
        for (items.items) |it| {
            gpa.free(it.nombre);
            if (it.destino) |d| gpa.free(d);
        }
        items.deinit(gpa);
    }
    var hechos: usize = 0;
    var omitidos: usize = 0;
    for (plans.items) |p| {
        const nm = try gpa.dupe(u8, p.nombre);
        errdefer gpa.free(nm);
        const dst = try gpa.dupe(u8, p.final);
        errdefer gpa.free(dst);
        if (!o.dry_run) {
            mover(io, p.full, p.final, o.force) catch {
                omitidos += 1;
                try items.append(gpa, .{ .nombre = nm, .accion = "error", .destino = dst });
                continue;
            };
            hechos += 1;
        }
        try items.append(gpa, .{ .nombre = nm, .accion = "rename", .destino = dst });
    }
    return .{
        .items = try items.toOwnedSlice(gpa),
        .total = l.total,
        .hechos = hechos,
        .omitidos = omitidos,
        .truncado = l.truncado,
        .dry_run = o.dry_run,
    };
}

test "lote: rm por glob y regex, dry_run y guard (tmpdir)" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const base = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}", .{tmp.sub_path[0..]});
    var b1: [600]u8 = undefined;
    var b2: [600]u8 = undefined;
    var b3: [600]u8 = undefined;
    const f1 = try std.fmt.bufPrint(&b1, "{s}/a.tmp", .{base});
    const f2 = try std.fmt.bufPrint(&b2, "{s}/b.tmp", .{base});
    const f3 = try std.fmt.bufPrint(&b3, "{s}/keep.txt", .{base});
    _ = try fstool.writeWhole(gpa, io, f1, "a", .overwrite);
    _ = try fstool.writeWhole(gpa, io, f2, "b", .overwrite);
    _ = try fstool.writeWhole(gpa, io, f3, "k", .overwrite);

    {
        var l = try borrarCoincidentes(gpa, io, .{ .raiz = base, .patron = "*.tmp", .dry_run = true });
        defer freeLote(gpa, &l);
        try t.expectEqual(@as(usize, 2), l.total);
        try t.expectEqual(@as(usize, 0), l.hechos);
        try t.expectEqual(@as(usize, 2), l.items.len);
        try t.expectEqualStrings("a.tmp", l.items[0].nombre);
        _ = try statUno(io, f1); // dry_run no borra
    }
    {
        var l = try borrarCoincidentes(gpa, io, .{ .raiz = base, .patron = "^[ab]\\.tmp$", .regex = true });
        defer freeLote(gpa, &l);
        try t.expectEqual(@as(usize, 2), l.hechos);
    }
    try t.expectError(error.FileNotFound, statUno(io, f1));
    try t.expectError(error.FileNotFound, statUno(io, f2));
    _ = try statUno(io, f3); // no casaba: intacto
}

test "lote: mv por regex+subst, dry_run y colisión (tmpdir)" {
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const base = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}", .{tmp.sub_path[0..]});
    var b1: [600]u8 = undefined;
    var b2: [600]u8 = undefined;
    var b3: [600]u8 = undefined;
    var b4: [600]u8 = undefined;
    const f1 = try std.fmt.bufPrint(&b1, "{s}/img_01.jpg", .{base});
    const f2 = try std.fmt.bufPrint(&b2, "{s}/img_02.jpg", .{base});
    const n1 = try std.fmt.bufPrint(&b3, "{s}/01-photo.jpg", .{base});
    const n2 = try std.fmt.bufPrint(&b4, "{s}/02-photo.jpg", .{base});
    _ = try fstool.writeWhole(gpa, io, f1, "x", .overwrite);
    _ = try fstool.writeWhole(gpa, io, f2, "y", .overwrite);
    const opt = LoteOpts{
        .raiz = base,
        .patron = "^img_(\\d+)\\.jpg$",
        .regex = true,
        .subst = "$1-photo.jpg",
    };
    {
        var d = opt;
        d.dry_run = true;
        var l = try renombrarCoincidentes(gpa, io, d);
        defer freeLote(gpa, &l);
        try t.expectEqual(@as(usize, 2), l.total);
        try t.expectEqual(@as(usize, 0), l.hechos);
        _ = try statUno(io, f1); // dry_run no mueve
    }
    {
        var l = try renombrarCoincidentes(gpa, io, opt);
        defer freeLote(gpa, &l);
        try t.expectEqual(@as(usize, 2), l.hechos);
    }
    _ = try statUno(io, n1);
    _ = try statUno(io, n2);
    // Colisión: recrea img_02.jpg con 02-photo.jpg ya existente.
    _ = try fstool.writeWhole(gpa, io, f2, "y2", .overwrite);
    _ = try fstool.writeWhole(gpa, io, n2, "z", .overwrite);
    try t.expectError(error.YaExiste, renombrarCoincidentes(gpa, io, opt));
    var f = opt;
    f.force = true;
    var l3 = try renombrarCoincidentes(gpa, io, f);
    defer freeLote(gpa, &l3);
    try t.expectEqual(@as(usize, 1), l3.hechos);
}
