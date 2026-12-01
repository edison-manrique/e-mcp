const std = @import("std");
const Io = std.Io;
const proto = @import("core/proto.zig");
const jsonw = @import("core/jsonw.zig");
const registro = @import("registro.zig");
const ayuda = @import("ayuda.zig");
const tools = @import("mcp/tools.zig");
const registry = @import("mcp/registry.zig");
const meta = @import("mcp/meta.zig");
const pool = @import("core/pool.zig");

// ============================================================
//  Servidor MCP ("emcp") — orquestador 100% dinamico.
//
//  NO tiene herramientas integradas. Al arrancar lee `mcps/index.json` y
//  expone las herramientas de los MCPs registrados (mas 3 meta-tools de
//  registro). Para agregar un MCP: `emcp --registrar <bin>` (o la
//  tool `registrar`). Todo se resuelve en el registro, sin recompilar.
//
//  Cada `tools/call` de un MCP registrado se reenvia por JSON-RPC a su worker
//  persistente (pool: 1 proceso por MCP, reutilizado entre llamadas).
//
//  Modulos:
//    core/proto.zig      transporte stdio + respuestas JSON-RPC
//    core/jsonw.zig      escape JSON
//    core/args.zig       lectura tolerante de `arguments`
//    core/version.zig    version del servidor (alias de registro.zig)
//    core/registro.zig   parser del `registro.json` de terceros (FORMATO)
//    registro.zig        identidad de ESTE servidor (version/desc/meta-tools)
//    ayuda.zig           textos del CLI (`--help`)
//    core/firma.zig      firma/verificacion secp256k1 (Schnorr BIP-340)
//    core/mcp_client.zig cliente MCP (reenvio efimero de tools/call)
//    core/pool.zig       workers persistentes (1 proceso por MCP) + deadline
//    core/run.zig        ejecucion efimera (para --generar-registro)
//    core/proc.zig       utilidades de procesos (Job Object / kill grupo)
//    mcp/tools.zig       tools/list (meta + registrados)
//    mcp/registry.zig    MCPs registrados (mcps/index.json) + reenvio
//    mcp/meta.zig        registrar / desregistrar / registrados + firma
// ============================================================

const INIT_FALLBACK = "{\"protocolVersion\":\"" ++ registro.PROTOCOLO ++ "\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"" ++ registro.SERVIDOR ++ "\",\"version\":\"" ++ registro.VERSION ++ "\"}}";

// Versiones de protocolo MCP que reconocemos (solo se hace eco de estas).
const VERSIONES_SOPORTADAS = [_][]const u8{ "2024-11-05", "2025-03-26", "2025-06-18" };

fn versionSoportada(v: []const u8) bool {
    for (VERSIONES_SOPORTADAS) |x| {
        if (std.mem.eql(u8, x, v)) return true;
    }
    return false;
}

// Manifiesto de `--registro`: fuente unica en `registro.zig` (identidad estable).
const MANIFIESTO = registro.MANIFIESTO;

const AYUDA = ayuda.USAGE_CLI;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const argv0: []const u8 = if (args.len > 0) args[0] else "emcp";
    const cli: []const []const u8 = if (args.len > 1) args[1..] else args[0..0];
    // Carpeta mcps/ y timeout: argumentos explicitos o variables de entorno.
    const mcps_dir = argDe(cli, "--mcps") orelse init.environ_map.get("EMCP_MCPS");
    const timeout_ms = parseTimeout(init.environ_map.get("EMCP_TIMEOUT_MS"));
    // Pool de workers persistentes: unico camino de `tools/call`.
    registry.init(gpa, io, argv0, .{ .dir = mcps_dir, .timeout_ms = timeout_ms });

    // Modo CLI. Sin comando conocido: arranca el servidor.
    if (cli.len > 0) {
        if (try cliPrincipal(gpa, io, cli)) |code| {
            registry.deinit();
            if (code != 0) std.process.exit(code);
            return;
        }
    }

    // Arrancar como servidor: verificar la integridad UNA sola vez (aca), para
    // que `tools/call` no haga I/O de verificacion. Los comandos CLI no pagan
    // este coste (lo calculan solo si lo necesitan, p. ej. --verificar).
    registry.verificarTodo(io);
    pool.init(gpa, io);

    // 1MB por linea: cubre content de 100KB aun con escape \uXXXX (6x).
    var stdin_buf: [1048576]u8 = undefined;
    var stdin_reader: Io.File.Reader = .initStreaming(.stdin(), io, &stdin_buf);
    var in: *Io.Reader = &stdin_reader.interface;

    var stdout_buf: [65536]u8 = undefined;
    var stdout_writer: Io.File.Writer = .initStreaming(.stdout(), io, &stdout_buf);
    var out: *Io.Writer = &stdout_writer.interface;

    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(gpa);

    while (true) {
        const line = in.takeDelimiter('\n') catch |err| switch (err) {
            error.ReadFailed => break,
            error.StreamTooLong => {
                _ = in.discardDelimiterInclusive('\n') catch break;
                msg.clearRetainingCapacity();
                try proto.sendJsonError(out, null, -32700, "Parse error: linea excede 1MB.");
                continue;
            },
        };
        if (line == null) {
            if (msg.items.len > 0) {
                const t = std.mem.trim(u8, msg.items, " \t\r\n");
                if (t.len > 0) try dispatch(gpa, t, io, out);
            }
            break;
        }
        var l = line.?;
        if (l.len > 0 and l[l.len - 1] == '\r') l = l[0 .. l.len - 1];
        if (l.len == 0 and msg.items.len == 0) continue;
        try msg.appendSlice(gpa, l);
        try msg.append(gpa, '\n');
        const trimmed = std.mem.trim(u8, msg.items, " \t\r\n");
        if (trimmed.len == 0) {
            msg.clearRetainingCapacity();
            continue;
        }
        // JSON partido en varias lineas: espera a que cierren las llaves.
        if (!proto.bracesBalanced(trimmed)) {
            const solo = std.mem.trim(u8, l, " \t");
            if (solo.len > 0 and proto.parsesAsObject(solo, gpa)) {
                msg.clearRetainingCapacity();
                try dispatch(gpa, solo, io, out);
            }
            continue;
        }
        try dispatch(gpa, trimmed, io, out);
        msg.clearRetainingCapacity();
    }
    out.flush() catch {};
    pool.deinit();
    registry.deinit();
}

// ---------- CLI ----------

fn argDe(argv: []const []const u8, flag: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (i < argv.len) : (i += 1) {
        if (std.mem.eql(u8, argv[i], flag) and i + 1 < argv.len) return argv[i + 1];
    }
    return null;
}

fn primerPosicional(argv: []const u8) ?[]const u8 {
    if (argv.len == 0 or argv[0] == '-') return null;
    return argv;
}

// Devuelve el codigo de salida si `argv` es un comando CLI, o null para
// continuar como servidor MCP.
fn cliPrincipal(gpa: std.mem.Allocator, io: Io, argv: []const []const u8) !?u8 {
    var out_buf: [65536]u8 = undefined;
    var out_w: Io.File.Writer = .initStreaming(.stdout(), io, &out_buf);
    var out: *Io.Writer = &out_w.interface;
    const cmd = argv[0];

    // Modificador de carpeta: no es un comando, se aplica y arranca el servidor.
    if (std.mem.eql(u8, cmd, "--mcps")) return null;
    if (std.mem.eql(u8, cmd, "--version") or std.mem.eql(u8, cmd, "-V")) {
        try out.writeAll(registro.NOMBRE);
        try out.writeAll(" ");
        try out.writeAll(registro.VERSION);
        try out.writeAll("\n");
        try out.flush();
        return 0;
    }
    if (std.mem.eql(u8, cmd, "--verificar") or std.mem.eql(u8, cmd, "--diag")) {
        const r = try registry.informe(gpa, io);
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.flush();
        return if (r.todo_ok) 0 else 2;
    }

    if (std.mem.eql(u8, cmd, "--registro")) {
        try out.writeAll(MANIFIESTO);
        try out.writeAll("\n");
        try out.flush();
        return 0;
    }
    if (std.mem.eql(u8, cmd, "--help") or std.mem.eql(u8, cmd, "-h")) {
        try out.writeAll(AYUDA);
        try out.flush();
        return 0;
    }
    if (std.mem.eql(u8, cmd, "--registrados")) {
        const r = try meta.registrados(gpa, io);
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.writeAll("\n");
        try out.flush();
        return 0;
    }
    if (std.mem.eql(u8, cmd, "--desregistrar")) {
        if (argv.len < 2) {
            try out.writeAll("Uso: --desregistrar <nombre>\n");
            try out.flush();
            return 2;
        }
        const r = try meta.desregistrar(gpa, io, argv[1]);
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.writeAll("\n");
        try out.flush();
        return if (r.ok) 0 else 2;
    }
    if (std.mem.eql(u8, cmd, "--generar-clave")) {
        const r = try meta.generarClave(gpa, io);
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.writeAll("\n");
        try out.flush();
        return if (r.ok) 0 else 1;
    }
    if (std.mem.eql(u8, cmd, "--generar-registro")) {
        const bin = if (argv.len > 1 and argv[1].len > 0 and argv[1][0] != '-') argv[1] else "";
        if (bin.len == 0) {
            try out.writeAll("Uso: --generar-registro <ruta-al-binario> --clave HEX [--salida R]\n");
            try out.flush();
            return 2;
        }
        const salida = argDe(argv, "--salida");
        const clave = argDe(argv, "--clave");
        const r = try meta.generarRegistro(gpa, io, bin, salida, clave);
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.writeAll("\n");
        try out.flush();
        return if (r.ok) 0 else 1;
    }
    if (std.mem.eql(u8, cmd, "--firmar")) {
        const ruta = if (argv.len > 1 and argv[1].len > 0 and argv[1][0] != '-') argv[1] else "";
        if (ruta.len == 0) {
            try out.writeAll("Uso: --firmar <registro.json> --clave HEX\n");
            try out.flush();
            return 2;
        }
        const r = try meta.firmarRegistro(gpa, io, ruta, argDe(argv, "--clave"));
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.writeAll("\n");
        try out.flush();
        return if (r.ok) 0 else 1;
    }
    if (std.mem.eql(u8, cmd, "--registrar")) {
        var origen: []const u8 = "";
        var nombre: ?[]const u8 = null;
        var tipo: ?[]const u8 = null;
        var sha: ?[]const u8 = null;
        var forzar = false;
        var i: usize = 1;
        while (i < argv.len) : (i += 1) {
            const x = argv[i];
            if (std.mem.eql(u8, x, "--nombre") and i + 1 < argv.len) {
                i += 1;
                nombre = argv[i];
            } else if (std.mem.eql(u8, x, "--tipo") and i + 1 < argv.len) {
                i += 1;
                tipo = argv[i];
            } else if (std.mem.eql(u8, x, "--sha256") and i + 1 < argv.len) {
                i += 1;
                sha = argv[i];
            } else if (std.mem.eql(u8, x, "--forzar")) {
                forzar = true;
            } else if (primerPosicional(x) != null) {
                origen = x;
            } else {
                try out.writeAll("Opcion desconocida en --registrar (usa --help).\n");
                try out.flush();
                return 2;
            }
        }
        if (origen.len == 0) {
            try out.writeAll("Uso: --registrar <ruta|https://...> [--nombre N] [--tipo auto|mcp] [--sha256 H] [--forzar]\n");
            try out.flush();
            return 2;
        }
        const r = try meta.registrar(gpa, io, origen, nombre, tipo, sha, forzar);
        defer gpa.free(r.texto);
        try out.writeAll(r.texto);
        try out.writeAll("\n");
        try out.flush();
        return if (r.ok) 0 else 1;
    }
    // Bandera desconocida: mejor un error claro que arrancar el servidor.
    if (cmd.len > 0 and cmd[0] == '-') {
        try out.writeAll("Comando desconocido: ");
        try out.writeAll(cmd);
        try out.writeAll("\n\n");
        try out.writeAll(AYUDA);
        try out.flush();
        return 2;
    }
    return null;
}

// Timeout de reenvio desde el entorno (ms). Rango 1 s..1 h; invalido => default.
fn parseTimeout(s: ?[]const u8) ?u32 {
    const t = s orelse return null;
    const v = std.fmt.parseInt(u32, std.mem.trim(u8, t, " \t\r\n"), 10) catch return null;
    if (v < 1000 or v > 3_600_000) return null;
    return v;
}

// ---------- Dispatcher MCP ----------

fn sendInitialize(out: *Io.Writer, id: ?std.json.Value, pv: []const u8) !void {
    var buf: [512]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    const corto = pv[0..@min(pv.len, 64)];
    const ok = blk: {
        w.writeAll("{\"protocolVersion\":") catch break :blk false;
        jsonw.writeJsonStr(&w, corto) catch break :blk false;
        w.writeAll(",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"" ++ registro.SERVIDOR ++ "\",\"version\":\"" ++ registro.VERSION ++ "\"}}") catch break :blk false;
        break :blk true;
    };
    if (!ok) return proto.sendResult(out, id, INIT_FALLBACK);
    try proto.sendResult(out, id, w.buffered());
}

fn dispatch(gpa: std.mem.Allocator, raw: []const u8, io: Io, out: *Io.Writer) !void {
    var parsed = std.json.parseFromSlice(std.json.Value, gpa, raw, .{}) catch {
        try proto.sendJsonError(out, null, -32700, "Parse error");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        try proto.sendJsonError(out, null, -32700, "Parse error");
        return;
    }
    const obj = parsed.value.object;
    const id_opt = obj.get("id");
    const mm = obj.get("method");
    // method ausente/no-texto: -32600 si hay id (peticion), silencio si
    // no (notificacion). Nunca callar una peticion.
    if (mm == null or mm.? != .string) {
        if (id_opt != null) try proto.sendJsonError(out, id_opt, -32600, "Invalid Request");
        return;
    }
    const method = mm.?.string;
    if (std.mem.startsWith(u8, method, "notifications/")) return;

    if (std.mem.eql(u8, method, "initialize")) {
        // Si el cliente pide una version que no conocemos, respondemos la
        // nuestra (no hacemos eco de cualquier valor, p. ej. "1999-01-01").
        var pv: []const u8 = registro.PROTOCOLO;
        if (obj.get("params")) |p| {
            if (p == .object) {
                if (p.object.get("protocolVersion")) |v| {
                    if (v == .string and versionSoportada(v.string)) pv = v.string;
                }
            }
        }
        try sendInitialize(out, id_opt, pv);
        return;
    }
    if (std.mem.eql(u8, method, "ping")) {
        try proto.sendResult(out, id_opt, "{}");
        return;
    }
    if (std.mem.eql(u8, method, "tools/list")) {
        try tools.sendToolsList(out, id_opt);
        return;
    }
    if (std.mem.eql(u8, method, "tools/call")) {
        const id = id_opt orelse return;
        // Validacion de params ANTES de nada (-32602): evita reenviar al worker
        // (y spawnear un proceso) ante entradas claramente invalidas.
        const p = obj.get("params") orelse {
            try proto.sendJsonError(out, id, -32602, "Invalid params: falta 'params'.");
            return;
        };
        if (p != .object) {
            try proto.sendJsonError(out, id, -32602, "Invalid params: 'params' debe ser objeto.");
            return;
        }
        const nv = p.object.get("name") orelse {
            try proto.sendJsonError(out, id, -32602, "Invalid params: falta 'name'.");
            return;
        };
        if (nv != .string or nv.string.len == 0) {
            try proto.sendJsonError(out, id, -32602, "Invalid params: 'name' debe ser una cadena no vacia.");
            return;
        }
        const tool_name = nv.string;
        var targs: ?std.json.Value = null;
        if (p.object.get("arguments")) |av| {
            if (av == .object) {
                targs = av;
            } else if (av != .null) {
                try proto.sendJsonError(out, id, -32602, "Invalid params: 'arguments' debe ser un objeto.");
                return;
            }
        }
        // Meta-herramientas de registro (se ejecutan en proceso).
        if (try meta.handle(gpa, io, out, id, tool_name, targs)) return;
        // MCPs registrados: reenvia `tools/call` a su binario por JSON-RPC.
        if (registry.buscar(tool_name)) |e| {
            try registry.llamar(gpa, io, out, id, e, tool_name, targs);
            return;
        }
        try proto.sendToolError(out, id, "Herramienta desconocida. Registra un MCP con 'registrar' o revisa 'registrados'.");
        return;
    }
    try proto.sendJsonError(out, id_opt, -32601, "Method not found");
}

// ---------- tests ----------

test "parseTimeout acepta rangos y descarta invalidos" {
    try std.testing.expectEqual(@as(?u32, 125000), parseTimeout("125000"));
    try std.testing.expectEqual(@as(?u32, 1000), parseTimeout(" 1000 "));
    try std.testing.expectEqual(@as(?u32, 3_600_000), parseTimeout("3600000"));
    try std.testing.expectEqual(@as(?u32, null), parseTimeout(null));
    try std.testing.expectEqual(@as(?u32, null), parseTimeout("abc"));
    try std.testing.expectEqual(@as(?u32, null), parseTimeout("10"));
    try std.testing.expectEqual(@as(?u32, null), parseTimeout("4000000"));
}

test "versionSoportada solo reconoce versiones conocidas" {
    try std.testing.expect(versionSoportada("2024-11-05"));
    try std.testing.expect(versionSoportada("2025-06-18"));
    try std.testing.expect(!versionSoportada("1999-01-01"));
    try std.testing.expect(!versionSoportada(""));
}
