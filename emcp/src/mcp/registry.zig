// Registro de MCPs externos (ver DEVELOPER.md §3-§6).
//
// emcp no tiene herramientas integradas: TODO lo que expone (salvo las
// meta-tools de registro) viene de los MCPs registrados. Los MCPs viven en
// <emcp>/mcps/<nombre>/ y su indice en <emcp>/mcps/index.json.
// Al arrancar, emcp lo lee y expone las herramientas registradas; las
// llamadas se reenvian por JSON-RPC al binario registrado.
//
// Convencion de `bin` en index.json: ruta relativa a emcp/ con '/'
// (ej. "mcps/world-time/world-time.exe"), para que el indice sea portable.

const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const run = @import("../core/run.zig");
const mcp_client = @import("../core/mcp_client.zig");
const pool = @import("../core/pool.zig");
const firma = @import("../core/firma.zig");
const registro = @import("../core/registro.zig");

const LIMITE_BINARIO = 1024 * 1024 * 1024; // 1 GiB

// Resultado (cacheado) de comprobar una entrada contra su binario real.
// Se calcula al VUELO (no en el arranque) para no penalizar la velocidad:
// solo se paga una vez por MCP usado y solo cuando se usa/list/verifica.
pub const Chequeo = struct {
    hecho: bool = false, // ya se computo (evita recomputar)
    existe: bool = false, // el binario esta en disco
    hash_ok: bool = false, // sha256 del binario == el del indice
    firma_ok: bool = false, // firma Schnorr valida del creador verificado
};

pub const Entrada = struct {
    nombre: []const u8 = "",
    version: []const u8 = "",
    tipo: []const u8 = "mcp",
    descripcion: []const u8 = "",
    bin_rel: []const u8 = "", // relativa a emcp/ (con '/')
    bin: []const u8 = "", // resuelta (dir/ + <nombre>/<bin>)
    comandos: []const []const u8 = &.{},
    tools_json: []const []const u8 = &.{}, // objetos de tools/list (crudos)
    origen: []const u8 = "",
    sha256: []const u8 = "", // sha256 del binario instalado
    creador: []const u8 = "", // clave publica del firmante (hex)
    firma: []const u8 = "", // firma BIP-340 (hex)
    firma_verificada: bool = false, // como quedo en el indice (informativo)
    chequeo: Chequeo = .{}, // integridad re-verificada en runtime
};

const Estado = struct {
    gpa: std.mem.Allocator = undefined,
    a: std.mem.Allocator = undefined,
    root: []const u8 = "", // carpeta que contiene a mcps/ (para bin_rel)
    dir: []const u8 = "", // carpeta mcps/
    timeout_ms: u32 = run.TIMEOUT_MS,
    carga_error: ?[]const u8 = null, // index.json ilegible/corrupto
    entradas: std.ArrayList(Entrada) = .empty,
};

var g_arena: std.heap.ArenaAllocator = undefined;
var g: Estado = .{};

pub const Opciones = struct {
    dir: ?[]const u8 = null, // carpeta mcps/ explicita (--mcps / env)
    timeout_ms: ?u32 = null, // timeout de reenvio (env)
};

pub fn init(gpa: std.mem.Allocator, io: Io, argv0: []const u8, opciones: Opciones) void {
    g_arena = std.heap.ArenaAllocator.init(gpa);
    g = .{ .gpa = gpa, .a = g_arena.allocator() };
    if (opciones.timeout_ms) |t| g.timeout_ms = t;

    const self_dir = std.fs.path.dirname(argv0) orelse ".";
    if (opciones.dir) |d| {
        // Ruta explicita: es la carpeta mcps/ tal cual.
        g.dir = d;
        g.root = std.fs.path.dirname(d) orelse ".";
    } else {
        // Se prefiere <exe>/mcps (instalacion autocontenida/reubicada); si no
        // existe, se asume el layout de desarrollo <proyecto>/zig-out/bin/ =>
        // ../../mcps. Documentado en README/USO.
        const local = std.fs.path.join(g.a, &.{ self_dir, "mcps" }) catch "mcps";
        const abuelo = std.fs.path.join(g.a, &.{ self_dir, "..", ".." }) catch ".";
        if (existeDir(io, local)) {
            g.dir = local;
            g.root = self_dir;
        } else {
            g.root = abuelo;
            g.dir = std.fs.path.join(g.a, &.{ abuelo, "mcps" }) catch "mcps";
        }
    }
    cargar(io);
}

fn existeDir(io: Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn aviso(io: Io, msg: []const u8) void {
    std.Io.File.stderr().writeStreamingAll(io, msg) catch {};
}

// Arena de vida-proceso donde deben vivir los slices guardados en Entrada.
pub fn mem() std.mem.Allocator {
    return g.a;
}

// Libera la arena global (vida: todo el proceso). Se llama al salir para que
// el DebugAllocator no reporte la memoria de las Entradas como fuga.
pub fn deinit() void {
    g_arena.deinit();
}

pub fn dir() []const u8 {
    return g.dir;
}

pub fn root() []const u8 {
    return g.root;
}

pub fn lista() []Entrada {
    return g.entradas.items;
}

// ---------- verificacion de integridad (una vez, al iniciar) ----------

// Comprueba que el binario existe, que su sha256 coincide con el del indice y
// que la firma es valida y del creador verificado. El resultado se cachea en la
// propia Entrada, de modo que el camino de ejecucion (tools/call) no hace I/O.
pub fn verificar(io: Io, e: *Entrada) Chequeo {
    if (e.chequeo.hecho) return e.chequeo;
    var c = Chequeo{ .hecho = true };
    var arena = std.heap.ArenaAllocator.init(g.gpa);
    defer arena.deinit();
    const a = arena.allocator();

    std.Io.Dir.cwd().access(io, e.bin, .{}) catch {
        e.chequeo = c;
        return c;
    };
    c.existe = true;

    // Integridad: sha256 real del binario vs. el que firmo el registro.
    c.hash_ok = true;
    if (e.sha256.len > 0) {
        c.hash_ok = false;
        if (std.Io.Dir.cwd().readFileAlloc(io, e.bin, a, .limited(LIMITE_BINARIO))) |bytes| {
            const h = registro.sha256Hex(a, bytes) catch "";
            c.hash_ok = std.mem.eql(u8, e.sha256, h);
        } else |_| {}
    }

    c.firma_ok = verificarFirma(a, e);
    e.chequeo = c;
    return c;
}

fn verificarFirma(a: std.mem.Allocator, e: *const Entrada) bool {
    if (e.firma.len == 0 or e.creador.len == 0 or e.sha256.len == 0) return false;
    const c = firma.xonly(e.creador) catch return false;
    const esp = firma.xonly(firma.CREADOR_VERIFICADO) catch return false;
    if (!std.mem.eql(u8, &c, &esp)) return false;
    const sig_bytes = firma.hexDecode(a, e.firma) catch return false;
    if (sig_bytes.len != 64) return false;
    var sig: [64]u8 = undefined;
    @memcpy(&sig, sig_bytes[0..64]);
    const msg = firma.mensaje(a, e.nombre, e.version, e.sha256) catch return false;
    return firma.verificar(msg, &c, &sig);
}

// Verifica TODAS las entradas de una vez. La llama main() al arrancar el
// servidor (no en cada llamada): asi la ejecucion queda libre de hashing.
pub fn verificarTodo(io: Io) void {
    for (g.entradas.items) |*e| _ = verificar(io, e);
}

fn campoTexto(o: std.json.ObjectMap, k: []const u8) ?[]const u8 {
    const v = o.get(k) orelse return null;
    if (v != .string) return null;
    return v.string;
}

fn campoBool(o: std.json.ObjectMap, k: []const u8) bool {
    const v = o.get(k) orelse return false;
    if (v != .bool) return false;
    return v.bool;
}

pub fn jsonOwned(alloc: std.mem.Allocator, v: std.json.Value) ![]u8 {
    var aw = Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    try std.json.Stringify.value(v, .{}, &aw.writer);
    var al = aw.toArrayList();
    return al.toOwnedSlice(alloc);
}

fn cargar(io: Io) void {
    const path = std.fs.path.join(g.a, &.{ g.dir, "index.json" }) catch return;
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, g.a, .limited(64 * 1024 * 1024)) catch |e| {
        if (e != error.FileNotFound) {
            const m = std.fmt.allocPrint(g.a, "emcp: no se pudo leer '{s}': {s} (usa --verificar)\n", .{ path, @errorName(e) }) catch "emcp: no se pudo leer mcps/index.json (usa --verificar)\n";
            g.carga_error = m;
            aviso(io, m);
        }
        return;
    };
    const parsed = std.json.parseFromSlice(std.json.Value, g.a, text, .{}) catch {
        const m = std.fmt.allocPrint(g.a, "emcp: '{s}' no es JSON valido; se ignora (revisa con --verificar)\n", .{path}) catch "emcp: mcps/index.json corrupto (revisa con --verificar)\n";
        g.carga_error = m;
        aviso(io, m);
        return;
    };
    const v = parsed.value;
    if (v != .object) {
        const m = std.fmt.allocPrint(g.a, "emcp: '{s}' no es un objeto JSON; se ignora (revisa con --verificar)\n", .{path}) catch "emcp: mcps/index.json corrupto (revisa con --verificar)\n";
        g.carga_error = m;
        aviso(io, m);
        return;
    }
    const arr = v.object.get("mcps") orelse return;
    if (arr != .array) return;
    for (arr.array.items) |item| {
        if (item != .object) continue;
        const o = item.object;
        const nombre = campoTexto(o, "nombre") orelse continue;

        var tools: std.ArrayList([]const u8) = .empty;
        if (o.get("tools")) |tv| {
            if (tv == .array) {
                for (tv.array.items) |tobj| {
                    const s = jsonOwned(g.a, tobj) catch continue;
                    tools.append(g.a, s) catch {};
                }
            }
        }
        var comandos: std.ArrayList([]const u8) = .empty;
        if (o.get("comandos")) |cv| {
            if (cv == .array) {
                for (cv.array.items) |c| {
                    if (c == .string) comandos.append(g.a, c.string) catch {};
                }
            }
        }

        const bin_rel = campoTexto(o, "bin") orelse "";
        const bin = resolverBin(g.a, g.dir, g.root, bin_rel) catch bin_rel;
        g.entradas.append(g.a, .{
            .nombre = nombre,
            .version = campoTexto(o, "version") orelse "",
            .tipo = campoTexto(o, "tipo") orelse "mcp",
            .descripcion = campoTexto(o, "descripcion") orelse "",
            .bin_rel = bin_rel,
            .bin = bin,
            .comandos = comandos.items,
            .tools_json = tools.items,
            .origen = campoTexto(o, "origen") orelse "",
            .sha256 = campoTexto(o, "sha256") orelse "",
            .creador = campoTexto(o, "creador") orelse "",
            .firma = campoTexto(o, "firma") orelse "",
            .firma_verificada = campoBool(o, "firma_verificada"),
        }) catch {};
    }
}

// Resuelve `bin_rel` ("mcps/<nombre>/<bin>") a una ruta real. Con una carpeta
// mcps/ explicita (`--mcps`/env) se reancla bajo esa carpeta; si no, queda
// relativa a la raiz del proyecto (g.root).
fn resolverBin(a: std.mem.Allocator, dir_mcps: []const u8, root_dir: []const u8, bin_rel: []const u8) ![]u8 {
    if (std.mem.startsWith(u8, bin_rel, "mcps/"))
        return std.fs.path.join(a, &.{ dir_mcps, bin_rel["mcps/".len..] });
    return std.fs.path.join(a, &.{ root_dir, bin_rel });
}

test "resolverBin reancla mcps/<n>/<bin> bajo la carpeta mcps" {
    const a = std.testing.allocator;
    const e1 = try std.fs.path.join(a, &.{ "X:/mcps", "foo/bar.exe" });
    defer a.free(e1);
    const r1 = try resolverBin(a, "X:/mcps", "X:/proj", "mcps/foo/bar.exe");
    defer a.free(r1);
    try std.testing.expectEqualStrings(e1, r1);

    const e2 = try std.fs.path.join(a, &.{ "X:/proj", "lib/x.exe" });
    defer a.free(e2);
    const r2 = try resolverBin(a, "X:/mcps", "X:/proj", "lib/x.exe");
    defer a.free(r2);
    try std.testing.expectEqualStrings(e2, r2);
}

// Reemplaza la entrada del mismo nombre o la agrega al final.
pub fn agregar(e: Entrada) !void {
    for (g.entradas.items, 0..) |*x, i| {
        if (std.mem.eql(u8, x.nombre, e.nombre)) {
            g.entradas.items[i] = e;
            return;
        }
    }
    try g.entradas.append(g.a, e);
}

pub fn quitar(nombre: []const u8) bool {
    for (g.entradas.items, 0..) |x, i| {
        if (std.mem.eql(u8, x.nombre, nombre)) {
            _ = g.entradas.orderedRemove(i);
            return true;
        }
    }
    return false;
}

// Busca la entrada que expone la herramienta `tool`.
pub fn buscar(tool: []const u8) ?*Entrada {
    for (g.entradas.items) |*e| {
        for (e.comandos) |c| {
            if (std.mem.eql(u8, c, tool)) return e;
        }
    }
    return null;
}

pub fn escribirHerramientas(out: *Io.Writer, n: *usize) !void {
    for (g.entradas.items) |e| {
        for (e.tools_json) |tj| {
            if (n.* > 0) try out.writeAll(",");
            try out.writeAll(tj);
            n.* += 1;
        }
    }
}

fn esc(arr: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try arr.append(alloc, '"');
    for (s) |c| switch (c) {
        '"' => try arr.appendSlice(alloc, "\\\""),
        '\\' => try arr.appendSlice(alloc, "\\\\"),
        '\n' => try arr.appendSlice(alloc, "\\n"),
        '\r' => try arr.appendSlice(alloc, "\\r"),
        '\t' => try arr.appendSlice(alloc, "\\t"),
        0x08 => try arr.appendSlice(alloc, "\\b"),
        0x0c => try arr.appendSlice(alloc, "\\f"),
        0...7, 0x0b, 0x0e...0x1f => {
            var ub: [6]u8 = undefined;
            const t = std.fmt.bufPrint(&ub, "\\u{x:0>4}", .{c}) catch "\\u0000";
            try arr.appendSlice(alloc, t);
        },
        else => try arr.append(alloc, c),
    };
    try arr.append(alloc, '"');
}

// JSON de una entrada (una linea, sin salto). Usa `g.a` como arena.
pub fn serializarEntrada(arr: *std.ArrayList(u8), e: Entrada) !void {
    const a = g.a;
    try arr.appendSlice(a, "{\"nombre\":");
    try esc(arr, a, e.nombre);
    try arr.appendSlice(a, ",\"version\":");
    try esc(arr, a, e.version);
    try arr.appendSlice(a, ",\"tipo\":");
    try esc(arr, a, e.tipo);
    try arr.appendSlice(a, ",\"descripcion\":");
    try esc(arr, a, e.descripcion);
    try arr.appendSlice(a, ",\"bin\":");
    try esc(arr, a, e.bin_rel);
    try arr.appendSlice(a, ",\"comandos\":[");
    for (e.comandos, 0..) |c, i| {
        if (i > 0) try arr.append(a, ',');
        try esc(arr, a, c);
    }
    try arr.appendSlice(a, "],\"tools\":[");
    for (e.tools_json, 0..) |tj, i| {
        if (i > 0) try arr.append(a, ',');
        try arr.appendSlice(a, tj);
    }
    try arr.appendSlice(a, "],\"origen\":");
    try esc(arr, a, e.origen);
    try arr.appendSlice(a, ",\"sha256\":");
    try esc(arr, a, e.sha256);
    try arr.appendSlice(a, ",\"creador\":");
    try esc(arr, a, e.creador);
    try arr.appendSlice(a, ",\"firma\":");
    try esc(arr, a, e.firma);
    try arr.appendSlice(a, ",\"firma_verificada\":");
    try arr.appendSlice(a, if (e.firma_verificada) "true" else "false");
    try arr.append(a, '}');
}

pub fn guardar(io: Io) !void {
    var arr: std.ArrayList(u8) = .empty;
    defer arr.deinit(g.a);
    try arr.appendSlice(g.a, "{\"version\":1,\"mcps\":[");
    for (g.entradas.items, 0..) |e, i| {
        if (i > 0) try arr.append(g.a, ',');
        try serializarEntrada(&arr, e);
    }
    try arr.appendSlice(g.a, "]}\n");
    const path = try std.fs.path.join(g.a, &.{ g.dir, "index.json" });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = arr.items });
}

// Reenvia `tools/call` al MCP registrado `e` y copia su `result` al cliente.
pub fn llamar(gpa: std.mem.Allocator, io: Io, out: *Io.Writer, id: std.json.Value, e: *Entrada, tool: []const u8, targs: ?std.json.Value) !void {
    // La integridad se comprobo UNA vez al iniciar el servidor: aqui solo se
    // lee el resultado cacheado (cero I/O). Camino de ejecucion al minimo.
    const chk = e.chequeo;
    if (chk.hecho) {
        if (!chk.existe) {
            var buf: [512]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "El MCP '{s}' no esta disponible: no se encontro su binario. Revisa con 'registrados' o re-registra.", .{e.nombre}) catch "El MCP no esta disponible.";
            try proto.sendToolError(out, id, m);
            return;
        }
        if (!chk.hash_ok) {
            var buf: [512]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "El MCP '{s}' no disponible: el sha256 del binario no coincide con el registrado (posible sustitucion). Re-registra el MCP.", .{e.nombre}) catch "El MCP no disponible: sha256 no coincide.";
            try proto.sendToolError(out, id, m);
            return;
        }
        if (!chk.firma_ok) {
            var buf: [512]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "El MCP '{s}' no disponible: la firma no se pudo verificar con el creador embebido.", .{e.nombre}) catch "El MCP no disponible: firma no verificada.";
            try proto.sendToolError(out, id, m);
            return;
        }
    }

    var req: std.ArrayList(u8) = .empty;
    defer req.deinit(gpa);
    try req.appendSlice(gpa, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":");
    try esc(&req, gpa, tool);
    try req.appendSlice(gpa, ",\"arguments\":");
    if (targs) |av| {
        var aw = Io.Writer.Allocating.init(gpa);
        defer aw.deinit();
        try std.json.Stringify.value(av, .{}, &aw.writer);
        var al = aw.toArrayList();
        defer al.deinit(gpa);
        try req.appendSlice(gpa, al.items);
    } else {
        try req.appendSlice(gpa, "{}");
    }
    try req.appendSlice(gpa, "}}\n");

    // Camino rapido: worker persistente (pool). Si la sesion falla, el pool
    // reintenta UNA vez con una sesion nueva (no hay modo efimero).
    const r = pool.llamar(gpa, io, e.bin, req.items, g.timeout_ms) catch |err| {
        var buf: [512]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "No se pudo ejecutar el MCP registrado '{s}': {s}", .{ e.nombre, @errorName(err) }) catch "No se pudo ejecutar el MCP registrado.";
        try proto.sendToolError(out, id, m);
        return;
    };
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    if (r.timed_out) {
        var buf: [512]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "El MCP '{s}' excedio el tiempo limite ({d} s) y fue detenido.", .{ e.nombre, g.timeout_ms / 1000 }) catch "El MCP registrado excedio el tiempo limite.";
        try proto.sendToolError(out, id, m);
        return;
    }

    var it = std.mem.splitScalar(u8, r.stdout, '\n');
    while (it.next()) |ln| {
        const t = std.mem.trim(u8, ln, " \t\r");
        if (t.len == 0 or t[0] != '{') continue;
        var doc = std.json.parseFromSlice(std.json.Value, gpa, t, .{}) catch continue;
        defer doc.deinit();
        const v = doc.value;
        if (v != .object) continue;
        const idv = v.object.get("id") orelse continue;
        if (idv != .integer or idv.integer != 1) continue;
        if (v.object.get("result")) |res| {
            var js: std.json.Stringify = .{ .writer = out, .options = .{} };
            try out.writeAll("{\"jsonrpc\":\"2.0\",\"id\":");
            try proto.writeId(out, id);
            try out.writeAll(",\"result\":");
            try js.write(res);
            try out.writeAll("}\n");
            try out.flush();
            return;
        }
        if (v.object.get("error")) |er| {
            var msg: []const u8 = "El MCP registrado devolvio un error.";
            if (er == .object) {
                if (er.object.get("message")) |mv| {
                    if (mv == .string) msg = mv.string;
                }
            }
            try proto.sendToolError(out, id, msg);
            return;
        }
    }
    // Sin respuesta util: incluir nombre, exit y stderr (saneado) para diagnosticar.
    var se_buf: [160]u8 = undefined;
    var sn: usize = 0;
    for (std.mem.trim(u8, r.stderr, " \t\r\n")) |ch| {
        if (sn >= se_buf.len) break;
        se_buf[sn] = if ((ch >= 0x20 and ch < 0x7f)) ch else if (ch == '\n' or ch == '\t') ' ' else '?';
        sn += 1;
    }
    const se_corto = se_buf[0..sn];
    const se_txt = if (se_corto.len == 0) "(vacio)" else se_corto;
    var buf: [512]u8 = undefined;
    const m = if (r.exit) |c|
        std.fmt.bufPrint(&buf, "El MCP '{s}' no devolvio respuesta (exit={d}). stderr: {s}", .{ e.nombre, c, se_txt }) catch "El MCP registrado no devolvio respuesta."
    else
        std.fmt.bufPrint(&buf, "El MCP '{s}' no devolvio respuesta. stderr: {s}", .{ e.nombre, se_txt }) catch "El MCP registrado no devolvio respuesta.";
    try proto.sendToolError(out, id, m);
}

// ---------- diagnostico ----------

pub const Informe = struct {
    texto: []u8, // dueño: gpa
    todo_ok: bool,
};

// Informe de integridad (comando `--verificar`): carpeta, estado del indice y,
// por MCP, si existen el binario, el sha256 y la firma.
pub fn informe(gpa: std.mem.Allocator, io: Io) !Informe {
    var arr: std.ArrayList(u8) = .empty;
    defer arr.deinit(gpa);
    var ok = true;

    {
        const l = try std.fmt.allocPrint(gpa, "emcp --verificar\n  carpeta mcps/: {s}\n", .{g.dir});
        defer gpa.free(l);
        try arr.appendSlice(gpa, l);
    }
    if (g.carga_error) |ce| {
        ok = false;
        const l = try std.fmt.allocPrint(gpa, "  AVISO: {s}", .{std.mem.trimEnd(u8, ce, "\n")});
        defer gpa.free(l);
        try arr.appendSlice(gpa, l);
        try arr.append(gpa, '\n');
    }

    const es = g.entradas.items;
    if (es.len == 0) {
        try arr.appendSlice(gpa, "  (sin MCPs registrados)\n");
    } else {
        var n_ok: usize = 0;
        for (es) |*e| {
            const v = verificar(io, e);
            const util = v.existe and v.hash_ok and v.firma_ok;
            if (util) n_ok += 1 else ok = false;
            const l = try std.fmt.allocPrint(
                gpa,
                "  - {s} v{s}: bin={s}, sha256={s}, firma={s}, disponible={s}\n",
                .{
                    e.nombre,
                    e.version,
                    if (v.existe) "ok" else "FALTA",
                    if (v.hash_ok) "ok" else "NO COINCIDE",
                    if (v.firma_ok) "verificada" else "NO VERIFICADA",
                    if (util) "si" else "no",
                },
            );
            defer gpa.free(l);
            try arr.appendSlice(gpa, l);
        }
        const l = try std.fmt.allocPrint(gpa, "  resumen: {d}/{d} disponibles\n", .{ n_ok, es.len });
        defer gpa.free(l);
        try arr.appendSlice(gpa, l);
    }
    return .{ .texto = try arr.toOwnedSlice(gpa), .todo_ok = ok };
}
