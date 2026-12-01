// Meta-herramientas de registro + utilidades de firma (ver DEVELOPER.md §3-§6).
//
//   registrar        -> valida el `<bin>.registro.json` (hash + firma), hace
//                       el handshake MCP, instala el binario en mcps/<nombre>/
//                       y actualiza mcps/index.json.
//   desregistrar     -> borra la carpeta y la entrada del indice.
//   registrados      -> lista los MCPs registrados.
//
// Utilidades CLI (no son tools MCP):
//   --generar-registro -> crea `<bin>.registro.json` (datos de `--registro`
//                         + sha256 del binario; FIRMA obligatoria con --clave).
//   --firmar           -> firma/re-firma un registro.json existente.
//   --generar-clave    -> genera un par de claves secp256k1 (privada + pubkey).
//
// Un MCP se registra SOLO si su `bin_sha256` coincide con el binario y su firma
// es valida y proviene del creador verificado embebido (firmado OBLIGATORIO).

const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");
const proto = @import("../core/proto.zig");
const jsonw = @import("../core/jsonw.zig");
const run = @import("../core/run.zig");
const version = @import("../core/version.zig");
const mcp_client = @import("../core/mcp_client.zig");
const registro = @import("../core/registro.zig"); // parser del registro.json de terceros
const ident = @import("../registro.zig"); // identidad de ESTE servidor (meta-tools)
const firma = @import("../core/firma.zig");
const registry = @import("registry.zig");
const ag = @import("../core/args.zig");

const LIMITE_BINARIO = 1024 * 1024 * 1024; // 1 GiB

pub const Resultado = struct {
    ok: bool,
    texto: []u8, // dueño: gpa
};

// initialize + tools/list en una sola tanda (el worker responde y sale).
const HANDSHAKE =
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2024-11-05\",\"capabilities\":{},\"clientInfo\":{\"name\":\"emcp\",\"version\":\"" ++ version.VERSION ++ "\"}}}\n" ++
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}\n";

// Los esquemas de las meta-tools viven en `registro.zig` (fuente unica).
pub const LISTA = [_][]const u8{ ident.JSON_REGISTRAR, ident.JSON_DESREGISTRAR, ident.JSON_REGISTRADOS };

fn fallo(gpa: std.mem.Allocator, msg: []const u8) !Resultado {
    return .{ .ok = false, .texto = try gpa.dupe(u8, msg) };
}

fn falloFmt(gpa: std.mem.Allocator, comptime f: []const u8, args: anytype) !Resultado {
    return .{ .ok = false, .texto = try std.fmt.allocPrint(gpa, f, args) };
}

fn bienFmt(gpa: std.mem.Allocator, comptime f: []const u8, args: anytype) !Resultado {
    return .{ .ok = true, .texto = try std.fmt.allocPrint(gpa, f, args) };
}

fn existe(io: Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn descargar(alloc: std.mem.Allocator, io: Io, url: []const u8) ![]u8 {
    var client: std.http.Client = .{ .allocator = alloc, .io = io };
    defer client.deinit();
    var aw = Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const res = try client.fetch(.{ .location = .{ .url = url }, .response_writer = &aw.writer });
    if (res.status != .ok) return error.HttpNoOk;
    var al = aw.toArrayList();
    if (al.items.len > LIMITE_BINARIO) return error.DemasiadoGrande;
    return al.toOwnedSlice(alloc);
}

// Quita query/fragment para poder pedir el `<bin>.registro.json` hermano.
fn urlBase(arena: std.mem.Allocator, url: []const u8) ![]u8 {
    var fin = url.len;
    if (std.mem.indexOfScalar(u8, url, '?')) |q| fin = @min(fin, q);
    if (std.mem.indexOfScalar(u8, url, '#')) |h| fin = @min(fin, h);
    return arena.dupe(u8, url[0..fin]);
}

fn esUrl(origen: []const u8) bool {
    return std.mem.startsWith(u8, origen, "https://") or std.mem.startsWith(u8, origen, "http://");
}

// ---------- registro.json ----------

// Texto del `<bin>.registro.json` (hermano del binario). Acepta tambien un
// `registro.json` en la misma carpeta como respaldo.
fn leerRegistroTexto(arena: std.mem.Allocator, io: Io, origen: []const u8, ruta: []const u8) ![]u8 {
    if (std.mem.startsWith(u8, origen, "https://")) {
        const u = try urlBase(arena, origen);
        const url_reg = try std.fmt.allocPrint(arena, "{s}.registro.json", .{u});
        return descargar(arena, io, url_reg);
    }
    const p1 = try registro.rutaRegistro(arena, ruta);
    if (std.Io.Dir.cwd().readFileAlloc(io, p1, arena, .limited(1024 * 1024))) |t| {
        return t;
    } else |_| {}
    const dir = std.fs.path.dirname(ruta) orelse ".";
    const p2 = try std.fs.path.join(arena, &.{ dir, "registro.json" });
    return std.Io.Dir.cwd().readFileAlloc(io, p2, arena, .limited(1024 * 1024));
}

// Verifica `firma` (si existe). Devuelve error de dominio (mensaje en texto).
const ErrorFirma = error{
    OutOfMemory,
    SinFirma,
    SinCreador,
    CreadorInvalido,
    CreadorNoVerificado,
    AlgoNoSoportado,
    FirmaNoHex,
    FirmaLargo,
    FirmaInvalida,
};

fn verificarFirma(arena: std.mem.Allocator, d: registro.Datos, sha: []const u8) ErrorFirma!void {
    const algo = if (d.firma_algo.len > 0) d.firma_algo else firma.ESQUEMA;
    if (!std.mem.eql(u8, algo, firma.ESQUEMA) and !std.mem.eql(u8, algo, "secp256k1"))
        return ErrorFirma.AlgoNoSoportado;
    // El firmado es OBLIGATORIO: sin firma no se instala nada.
    if (d.firma.len == 0) return ErrorFirma.SinFirma;
    if (d.creador.len == 0) return ErrorFirma.SinCreador;
    const c = firma.xonly(d.creador) catch return ErrorFirma.CreadorInvalido;
    const esperado = firma.xonly(firma.CREADOR_VERIFICADO) catch return ErrorFirma.CreadorInvalido;
    if (!std.mem.eql(u8, &c, &esperado)) return ErrorFirma.CreadorNoVerificado;
    const sig_bytes = firma.hexDecode(arena, d.firma) catch return ErrorFirma.FirmaNoHex;
    if (sig_bytes.len != 64) return ErrorFirma.FirmaLargo;
    var sig: [64]u8 = undefined;
    @memcpy(&sig, sig_bytes[0..64]);
    const msg = try firma.mensaje(arena, d.nombre, d.version, sha);
    if (!firma.verificar(msg, &c, &sig)) return ErrorFirma.FirmaInvalida;
}

// ---------- registrar ----------

pub fn registrar(
    gpa: std.mem.Allocator,
    io: Io,
    origen: []const u8,
    nombre_opt: ?[]const u8,
    tipo_opt: ?[]const u8,
    sha_opt: ?[]const u8,
    forzar: bool,
) !Resultado {
    if (origen.len == 0) return fallo(gpa, "Falta 'origen' (ruta local o URL https).");
    if (tipo_opt) |tp| {
        if (!std.mem.eql(u8, tp, "auto") and !std.mem.eql(u8, tp, "mcp"))
            return fallo(gpa, "'tipo' debe ser 'auto' o 'mcp'.");
    }

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const ar = arena.allocator();

    var es_temporal = false;
    var bytes: []u8 = &.{};
    var ruta: []const u8 = "";
    var base: []const u8 = "";

    // 1) Obtener el binario.
    if (std.mem.startsWith(u8, origen, "https://")) {
        bytes = descargar(ar, io, origen) catch |e|
            return falloFmt(gpa, "No se pudo descargar '{s}': {s}", .{ origen, @errorName(e) });
        var b = std.fs.path.basename(try urlBase(ar, origen));
        if (b.len == 0) b = "mcp.bin";
        if (builtin.os.tag == .windows and !std.mem.endsWith(u8, b, ".exe"))
            b = try std.fmt.allocPrint(ar, "{s}.exe", .{b});
        base = b;
        const stage = try std.fs.path.join(ar, &.{ registry.dir(), ".stage" });
        std.Io.Dir.cwd().createDirPath(io, stage) catch |e|
            return falloFmt(gpa, "No se pudo crear '{s}': {s}", .{ stage, @errorName(e) });
        const stage_path = try std.fs.path.join(ar, &.{ stage, base });
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = stage_path, .data = bytes }) catch |e|
            return falloFmt(gpa, "No se pudo preparar el binario: {s}", .{@errorName(e)});
        ruta = stage_path;
        es_temporal = true;
    } else if (std.mem.startsWith(u8, origen, "http://")) {
        return fallo(gpa, "Solo se admite https:// (o una ruta local).");
    } else {
        ruta = if (std.mem.startsWith(u8, origen, "file://")) origen["file://".len..] else origen;
        bytes = std.Io.Dir.cwd().readFileAlloc(io, ruta, ar, .limited(LIMITE_BINARIO)) catch |e|
            return falloFmt(gpa, "No se pudo leer '{s}': {s}", .{ ruta, @errorName(e) });
        base = std.fs.path.basename(ruta);
    }
    defer {
        if (es_temporal) std.Io.Dir.cwd().deleteFile(io, ruta) catch {};
    }

    // 2) Su registro.json (obligatorio): identidad + hash + firma.
    const texto = leerRegistroTexto(ar, io, origen, ruta) catch |e|
        return falloFmt(gpa, "No se encontro el registro del MCP ('{s}.registro.json'): {s}. Genera uno con 'emcp --generar-registro <bin> --clave <hex>'.", .{ base, @errorName(e) });
    const d = registro.parsear(ar, texto) orelse
        return fallo(gpa, "El registro.json no es un objeto JSON valido.");
    if (d.bin_sha256.len == 0)
        return fallo(gpa, "El registro.json no trae 'bin_sha256'.");
    if (d.nombre.len == 0 and nombre_opt == null)
        return fallo(gpa, "El registro.json no trae 'nombre'.");

    // 3) Nombre + validacion.
    const nombre = nombre_opt orelse d.nombre;
    if (!registro.nombreValido(nombre))
        return falloFmt(gpa, "Nombre invalido '{s}'. Usa ^[a-z0-9][a-z0-9-]{{0,30}}$.", .{nombre});

    // 4) Integridad: el sha256 real debe coincidir con el del registro.
    const sha = try registro.sha256Hex(ar, bytes);
    if (!std.mem.eql(u8, d.bin_sha256, sha))
        return falloFmt(gpa, "sha256 no coincide: el registro dice {s} y el binario es {s}.", .{ d.bin_sha256, sha });
    if (sha_opt) |esperado| {
        if (!std.mem.eql(u8, esperado, sha))
            return falloFmt(gpa, "sha256 no coincide (esperado {s}, obtenido {s}).", .{ esperado, sha });
    }

    // 5) Firma (OBLIGATORIA): valida y, ademas, del creador verificado.
    verificarFirma(ar, d, sha) catch |e| return switch (e) {
        ErrorFirma.OutOfMemory => fallo(gpa, "Sin memoria."),
        ErrorFirma.SinFirma => fallo(gpa, "El registro no trae 'firma': el FIRMADO ES OBLIGATORIO. Genera el registro con 'emcp --generar-registro <bin> --clave <hex>' o firma uno existente con '--firmar <registro.json> --clave <hex>'."),
        ErrorFirma.SinCreador => fallo(gpa, "El registro trae 'firma' pero le falta 'creador'."),
        ErrorFirma.CreadorInvalido => falloFmt(gpa, "La clave 'creador' del registro no es una pubkey secp256k1 valida: '{s}' (len={d}).", .{ d.creador, d.creador.len }),
        ErrorFirma.CreadorNoVerificado => falloFmt(gpa, "El creador del registro no es un creador verificado; registro RECHAZADO.\n  creador del registro: {s}\n  creador verificado:   {s}", .{ d.creador, firma.CREADOR_VERIFICADO }),
        ErrorFirma.AlgoNoSoportado => falloFmt(gpa, "Esquema de firma no soportado: '{s}' (usa {s}).", .{ if (d.firma_algo.len > 0) d.firma_algo else firma.ESQUEMA, firma.ESQUEMA }),
        ErrorFirma.FirmaNoHex => fallo(gpa, "La 'firma' del registro no es hex valido."),
        ErrorFirma.FirmaLargo => falloFmt(gpa, "La 'firma' debe ser de 64 bytes (128 hex); llegaron {d} caracteres.", .{d.firma.len}),
        ErrorFirma.FirmaInvalida => fallo(gpa, "Firma INVALIDA: no corresponde al binario/registro. Registro RECHAZADO."),
    };
    const firma_ok = true;

    // 6) Handshake MCP (obligatorio: sin tools/list no es un MCP valido).
    var tools_v: ?std.json.Value = null;
    var srv_version: []const u8 = "";
    {
        const r = mcp_client.conversar(gpa, io, ruta, HANDSHAKE, 30000) catch |e|
            return falloFmt(gpa, "No se pudo ejecutar '{s}' como MCP: {s}", .{ ruta, @errorName(e) });
        defer gpa.free(r.stdout);
        defer gpa.free(r.stderr);
        if (r.timed_out) return fallo(gpa, "El binario no respondio al handshake MCP (timeout).");
        var it = std.mem.splitScalar(u8, r.stdout, '\n');
        while (it.next()) |ln| {
            const t = std.mem.trim(u8, ln, " \t\r");
            if (t.len == 0 or t[0] != '{') continue;
            const doc = std.json.parseFromSlice(std.json.Value, ar, t, .{}) catch continue;
            const v = doc.value;
            if (v != .object) continue;
            const idv = v.object.get("id") orelse continue;
            if (idv != .integer) continue;
            const res = v.object.get("result") orelse continue;
            if (res != .object) continue;
            if (idv.integer == 1) {
                if (res.object.get("serverInfo")) |si| {
                    if (si == .object) {
                        if (si.object.get("version")) |n| {
                            if (n == .string) srv_version = n.string;
                        }
                    }
                }
            } else if (idv.integer == 2) {
                if (res.object.get("tools")) |tv| {
                    if (tv == .array) tools_v = tv;
                }
            }
        }
    }
    if (tools_v == null) return fallo(gpa, "El binario no expone herramientas MCP (tools/list). No es un MCP valido.");

    // 7) Existencia: re-registrar el MISMO nombre es una ACTUALIZACION valida
    //    (el registro esta firmado por el creador verificado), no un error.
    const carpeta = try std.fs.path.join(ar, &.{ registry.dir(), nombre });
    const ya = existe(io, carpeta);
    _ = forzar; // compatibilidad: ya no hace falta para actualizar (mismo nombre).

    // 8) Instalacion del binario.
    if (ya) std.Io.Dir.cwd().deleteTree(io, carpeta) catch {};
    std.Io.Dir.cwd().createDirPath(io, carpeta) catch |e|
        return falloFmt(gpa, "No se pudo crear '{s}': {s}", .{ carpeta, @errorName(e) });
    const dest = try std.fs.path.join(ar, &.{ carpeta, base });
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = dest, .data = bytes }) catch |e|
        return falloFmt(gpa, "No se pudo instalar el binario: {s}", .{@errorName(e)});
    // En Unix el binario debe ser ejecutable para poder spawnearlo (chmod 755).
    if (comptime builtin.os.tag != .windows) {
        std.Io.Dir.cwd().setFilePermissions(io, dest, std.Io.File.Permissions.fromMode(0o755), .{}) catch {};
    }
    // Copia el registro tal cual (con su firma) para auditoria.
    {
        const reg_dest = try std.fs.path.join(ar, &.{ carpeta, "registro.json" });
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = reg_dest, .data = texto }) catch {};
    }

    // 9) Entrada + persistencia (los slices deben vivir en la arena del registro).
    const ra = registry.mem();
    var tools_list: std.ArrayList([]const u8) = .empty;
    var cmds: std.ArrayList([]const u8) = .empty;
    for (tools_v.?.array.items) |tv| {
        const s = registry.jsonOwned(ra, tv) catch continue;
        tools_list.append(ra, s) catch {};
        if (tv == .object) {
            if (tv.object.get("name")) |nv| {
                if (nv == .string) {
                    const c = ra.dupe(u8, nv.string) catch continue;
                    cmds.append(ra, c) catch {};
                }
            }
        }
    }
    const bin_rel = try std.fmt.allocPrint(ra, "mcps/{s}/{s}", .{ nombre, base });

    // Aviso honesto: el espacio de nombres es plano; si otra entrada ya expone
    // el mismo nombre de herramienta, gana la primera del indice y esta queda
    // sombreada (inalcanzable por tools/call hasta que se quite la otra).
    var sombras: std.ArrayList(u8) = .empty;
    for (cmds.items) |c| {
        var choca = false;
        for ([_][]const u8{ "registrar", "desregistrar", "registrados" }) |mn| {
            if (std.mem.eql(u8, mn, c)) choca = true;
        }
        if (!choca) for (registry.lista()) |otra| {
            if (std.mem.eql(u8, otra.nombre, nombre)) continue;
            for (otra.comandos) |oc| {
                if (std.mem.eql(u8, oc, c)) {
                    choca = true;
                    break;
                }
            }
            if (choca) break;
        };
        if (choca) {
            if (sombras.items.len > 0) sombras.append(ar, ',') catch {};
            sombras.appendSlice(ar, c) catch {};
        }
    }

    const e = registry.Entrada{
        .nombre = try ra.dupe(u8, nombre),
        .version = try ra.dupe(u8, if (d.version.len > 0) d.version else srv_version),
        .tipo = "mcp",
        .descripcion = try ra.dupe(u8, d.descripcion),
        .bin_rel = bin_rel,
        .bin = try std.fs.path.join(ra, &.{ registry.dir(), nombre, base }),
        .comandos = cmds.items,
        .tools_json = tools_list.items,
        .origen = try ra.dupe(u8, origen),
        .sha256 = try ra.dupe(u8, sha),
        .creador = try ra.dupe(u8, d.creador),
        .firma = try ra.dupe(u8, d.firma),
        .firma_verificada = firma_ok,
        .chequeo = .{ .hecho = true, .existe = true, .hash_ok = true, .firma_ok = firma_ok },
    };
    try registry.agregar(e);
    try registry.guardar(io);

    const accion = if (ya) "Actualizado" else "Registrado";
    const firma_txt = "verificada (creador verificado)";
    if (sombras.items.len > 0) {
        return bienFmt(
            gpa,
            "{s} '{s}' v{s} ({d} herramientas) en {s}.\nFirma: {s}\nAviso: ya expuesta(s) por otro MCP (gana el primero del indice): {s}.\nReconecta el cliente MCP para que vea la lista actualizada.",
            .{ accion, nombre, e.version, tools_list.items.len, bin_rel, firma_txt, sombras.items },
        );
    }
    return bienFmt(
        gpa,
        "{s} '{s}' v{s} ({d} herramientas) en {s}.\nFirma: {s}\nReconecta el cliente MCP para que vea la lista actualizada.",
        .{ accion, nombre, e.version, tools_list.items.len, bin_rel, firma_txt },
    );
}

// ---------- generar-registro / firmar / generar-clave ----------

// Escapa y agrega `"clave":"valor"` (el llamador agrega comas).
fn campoStr(aw: *Io.Writer, clave: []const u8, valor: []const u8) !void {
    try aw.writeAll("\"");
    try aw.writeAll(clave);
    try aw.writeAll("\":");
    try jsonw.writeJsonStr(aw, valor);
}

fn armarRegistro(
    alloc: std.mem.Allocator,
    d: registro.Datos,
    bin: []const u8,
    sha: []const u8,
    clave_opt: ?[]const u8,
) ![]u8 {
    var aw = Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;

    try w.writeAll("{\"registro\":1,");
    try campoStr(w, "nombre", d.nombre);
    try w.writeAll(",");
    try campoStr(w, "version", d.version);
    try w.writeAll(",");
    try campoStr(w, "descripcion", d.descripcion);
    try w.writeAll(",");
    try campoStr(w, "tipo", if (d.tipo.len > 0) d.tipo else "mcp");
    try w.writeAll(",");
    try campoStr(w, "protocolo", if (d.protocolo.len > 0) d.protocolo else "2024-11-05");
    try w.writeAll(",\"comandos\":[");
    for (d.comandos, 0..) |c, i| {
        if (i > 0) try w.writeAll(",");
        try jsonw.writeJsonStr(w, c);
    }
    try w.writeAll("],");
    try campoStr(w, "bin", bin);
    try w.writeAll(",");
    try campoStr(w, "bin_sha256", sha);

    if (clave_opt) |k| {
        const sk_bytes = firma.hexDecode(alloc, k) catch return error.ClaveInvalida;
        if (sk_bytes.len != 32) return error.ClaveInvalida;
        var secret: [32]u8 = undefined;
        @memcpy(&secret, sk_bytes[0..32]);
        const pk = firma.pubkeyXonly(&secret) catch return error.ClaveInvalida;
        const msg = try firma.mensaje(alloc, d.nombre, d.version, sha);
        const aux: [32]u8 = @splat(0);
        const sig = firma.firmar(msg, &secret, &aux) catch return error.ClaveInvalida;
        const pk_hex = try firma.hexEncode(alloc, &pk);
        const sig_hex = try firma.hexEncode(alloc, &sig);
        try w.writeAll(",");
        try campoStr(w, "creador", pk_hex);
        try w.writeAll(",");
        try campoStr(w, "firma", sig_hex);
        try w.writeAll(",");
        try campoStr(w, "firma_algo", firma.ESQUEMA);
    }
    try w.writeAll("}\n");

    var al = aw.toArrayList();
    return al.toOwnedSlice(alloc);
}

pub fn generarRegistro(gpa: std.mem.Allocator, io: Io, bin: []const u8, salida_opt: ?[]const u8, clave_opt: ?[]const u8) !Resultado {
    if (bin.len == 0) return fallo(gpa, "Uso: --generar-registro <ruta-al-binario> --clave <hex> [--salida R].");
    // El firmado es OBLIGATORIO: sin --clave no se genera el registro.
    const clave = clave_opt orelse return fallo(gpa, "El FIRMADO ES OBLIGATORIO: falta --clave <hex de 32 bytes>. Crea un par con 'emcp --generar-clave'.");
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const ar = arena.allocator();

    const bytes = std.Io.Dir.cwd().readFileAlloc(io, bin, ar, .limited(LIMITE_BINARIO)) catch |e|
        return falloFmt(gpa, "No se pudo leer '{s}': {s}", .{ bin, @errorName(e) });
    const sha = try registro.sha256Hex(ar, bytes);

    const r = run.correr(gpa, io, &.{ bin, "--registro" }, 8000) catch |e|
        return falloFmt(gpa, "No se pudo ejecutar '{s}': {s}", .{ bin, @errorName(e) });
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    if (r.timed_out) return fallo(gpa, "El binario no respondio a --registro (timeout).");
    if ((r.exit orelse 1) != 0 or r.stdout.len == 0)
        return falloFmt(gpa, "'{s} --registro' no devolvio datos (¿es un MCP?).", .{bin});
    const d = registro.parsear(ar, r.stdout) orelse
        return fallo(gpa, "--registro no devolvio un objeto JSON valido.");
    if (d.nombre.len == 0)
        return fallo(gpa, "--registro no trae 'nombre'.");

    const texto = armarRegistro(ar, d, std.fs.path.basename(bin), sha, clave) catch |e|
        return falloFmt(gpa, "No se pudo armar el registro: {s}", .{@errorName(e)});

    const salida = salida_opt orelse try registro.rutaRegistro(ar, bin);
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = salida, .data = texto }) catch |e|
        return falloFmt(gpa, "No se pudo escribir '{s}': {s}", .{ salida, @errorName(e) });

    return bienFmt(
        gpa,
        "Registro escrito en {s}\n  nombre: {s}\n  version: {s}\n  bin_sha256: {s}\n  firma: firmada",
        .{ salida, d.nombre, d.version, sha },
    );
}

pub fn firmarRegistro(gpa: std.mem.Allocator, io: Io, ruta: []const u8, clave_opt: ?[]const u8) !Resultado {
    if (ruta.len == 0) return fallo(gpa, "Uso: --firmar <registro.json> --clave HEX.");
    const clave = clave_opt orelse return fallo(gpa, "Falta --clave <hex> (32 bytes).");
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const ar = arena.allocator();

    const texto = std.Io.Dir.cwd().readFileAlloc(io, ruta, ar, .limited(1024 * 1024)) catch |e|
        return falloFmt(gpa, "No se pudo leer '{s}': {s}", .{ ruta, @errorName(e) });
    const d = registro.parsear(ar, texto) orelse
        return fallo(gpa, "El archivo no es un registro.json valido.");
    if (d.nombre.len == 0 or d.version.len == 0 or d.bin_sha256.len == 0)
        return fallo(gpa, "El registro necesita 'nombre', 'version' y 'bin_sha256' para firmarse.");

    const nuevo = armarRegistro(ar, d, d.bin, d.bin_sha256, clave) catch |e|
        return falloFmt(gpa, "No se pudo firmar: {s}", .{@errorName(e)});
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ruta, .data = nuevo }) catch |e|
        return falloFmt(gpa, "No se pudo escribir '{s}': {s}", .{ ruta, @errorName(e) });
    return bienFmt(gpa, "Firmado '{s}' (nombre={s}, version={s}).", .{ ruta, d.nombre, d.version });
}

pub fn generarClave(gpa: std.mem.Allocator, io: Io) !Resultado {
    var src: std.Random.IoSource = .{ .io = io };
    const rnd = src.interface();
    var secret: [32]u8 = undefined;
    var pk: [32]u8 = undefined;
    while (true) {
        rnd.bytes(&secret);
        pk = firma.pubkeyXonly(&secret) catch continue;
        break;
    }
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const ar = arena.allocator();
    const sk_hex = try firma.hexEncode(ar, &secret);
    const pk_hex = try firma.hexEncode(ar, &pk);
    const pk_c = try firma.pubkeyComprimida(&secret);
    const pk_c_hex = try firma.hexEncode(ar, &pk_c);
    return bienFmt(
        gpa,
        "Clave secp256k1 generada (guarda la privada en secreto):\n  privada: {s}\n  publica (x-only): {s}\n  publica (comprimida): {s}",
        .{ sk_hex, pk_hex, pk_c_hex },
    );
}

// ---------- desregistrar ----------

pub fn desregistrar(gpa: std.mem.Allocator, io: Io, nombre: []const u8) !Resultado {
    if (!registro.nombreValido(nombre)) return fallo(gpa, "Nombre invalido.");
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const ar = arena.allocator();
    const carpeta = try std.fs.path.join(ar, &.{ registry.dir(), nombre });
    std.Io.Dir.cwd().deleteTree(io, carpeta) catch {};
    const existia = registry.quitar(nombre);
    registry.guardar(io) catch {};
    if (!existia) return falloFmt(gpa, "'{s}' no estaba registrado (carpeta borrada si existia).", .{nombre});
    return bienFmt(gpa, "Desregistrado '{s}'.", .{nombre});
}

// ---------- registrados ----------

pub fn registrados(gpa: std.mem.Allocator, io: Io) !Resultado {
    var arr: std.ArrayList(u8) = .empty;
    defer arr.deinit(gpa);
    const es = registry.lista();
    if (es.len == 0) {
        try arr.appendSlice(gpa, "MCPs registrados: (ninguno)");
    } else {
        try arr.appendSlice(gpa, "MCPs registrados:");
        for (es) |*e| {
            const v = registry.verificar(io, e);
            const util = v.existe and v.hash_ok and v.firma_ok;
            const firma_txt = if (v.firma_ok) "verificada" else if (e.firma.len > 0) "no verificada" else "sin firma";
            const linea = try std.fmt.allocPrint(
                gpa,
                "\n- {s} v{s} [{s}] {d} herramientas, disponible={s}, integridad={s}, firma={s}, bin={s}",
                .{ e.nombre, e.version, e.tipo, e.tools_json.len, if (util) "si" else "no", if (v.hash_ok) "ok" else "hash_no_coincide", firma_txt, e.bin_rel },
            );
            defer gpa.free(linea);
            try arr.appendSlice(gpa, linea);
        }
    }
    return .{ .ok = true, .texto = try arr.toOwnedSlice(gpa) };
}

// ---------- despacho MCP ----------

pub fn handle(gpa: std.mem.Allocator, io: Io, out: *Io.Writer, id: std.json.Value, nombre: []const u8, targs: ?std.json.Value) !bool {
    if (std.mem.eql(u8, nombre, "registrar")) {
        const origen = ag.str(targs, "origen") orelse "";
        const nom = ag.str(targs, "nombre");
        const tipo = ag.str(targs, "tipo");
        const sha = ag.str(targs, "sha256");
        const forzar = ag.boolean(targs, "forzar") orelse false;
        const r = registrar(gpa, io, origen, nom, tipo, sha, forzar) catch |e|
            try falloFmt(gpa, "Error interno: {s}", .{@errorName(e)});
        defer gpa.free(r.texto);
        if (r.ok) try proto.sendToolText(out, id, r.texto) else try proto.sendToolError(out, id, r.texto);
        return true;
    }
    if (std.mem.eql(u8, nombre, "desregistrar")) {
        const nom = ag.str(targs, "nombre") orelse "";
        const r = desregistrar(gpa, io, nom) catch |e|
            try falloFmt(gpa, "Error interno: {s}", .{@errorName(e)});
        defer gpa.free(r.texto);
        if (r.ok) try proto.sendToolText(out, id, r.texto) else try proto.sendToolError(out, id, r.texto);
        return true;
    }
    if (std.mem.eql(u8, nombre, "registrados")) {
        const r = registrados(gpa, io) catch |e|
            try falloFmt(gpa, "Error interno: {s}", .{@errorName(e)});
        defer gpa.free(r.texto);
        if (r.ok) try proto.sendToolText(out, id, r.texto) else try proto.sendToolError(out, id, r.texto);
        return true;
    }
    return false;
}
