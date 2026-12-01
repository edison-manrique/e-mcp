const std = @import("std");
const Io = std.Io;
const proto = @import("core/proto.zig");
const systool = @import("core/systool.zig");
const registro = @import("registro.zig");
const exectool = @import("exec/exectool.zig");
const job = @import("exec/job.zig");
const tools = @import("mcp/tools.zig");
const arg = @import("core/args.zig");
const cli = @import("cli/cli.zig");

// ============================================================
//  Servidor MCP de Sistema ("sys" v1) — entrada delgada.
//  Transporte/dispatch aqui; el calculo vive en modulos:
//    proto.zig       transporte stdio + respuestas JSON-RPC
//    args.zig        lectura/validacion de argumentos + rutas
//    jsonw.zig       escritura JSON (escape, emisores)
//    tools.zig       enlace Tool/TOOLS + tools/list (schemas en registro.zig)
//    tool_exec.zig   exec + job
//    tool_fs.zig     read/write/edit/list
//    tool_search.zig search (contenido y files)
//    tool_sys.zig    sys + sys_help
//    cli.zig         CLI efimero (runCli); cli_util.zig sus helpers
//    fstool/exectool/systool/job/ayuda  = computo y textos
//  Sin argumentos: servidor MCP por stdio. Con args: CLI efimero.
//
//  COMO ESCALAR (agregar una herramienta nueva en 3 pasos):
//    1. Escribe `pub fn runMiTool(gpa, ctx)` en su tool_*.zig.
//    2. Agrega su descripcion JSON `JSON_*` en registro.zig.
//    3. Registra 1 linea en `TOOLS` (tools.zig). Listo: list + call
//       funcionan solos via el dispatcher, sin tocar mas codigo.
// ============================================================

// Manifiesto de `--registro`: fuente unica en `registro.zig` (ver DEVELOPER.md §3).
const MANIFIESTO = registro.MANIFIESTO;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    systool.setEnv(init.environ_map);
    exectool.setEnvSrc(init.environ_map);
    job.setEnvSrc(init.environ_map);

    // Modo CLI: si hay argumentos, ejecuta UNA vez, imprime y sale.
    // Sin argumentos: modo servidor MCP por stdio (persistente).
    const args = try init.minimal.args.toSlice(arena);
    if (args.len > 1 and std.mem.eql(u8, args[1], "--registro")) {
        var rbuf: [1024]u8 = undefined;
        var rw: Io.File.Writer = .initStreaming(.stdout(), io, &rbuf);
        try rw.interface.writeAll(MANIFIESTO);
        try rw.interface.writeAll("\n");
        try rw.interface.flush();
        return;
    }
    if (args.len > 1) {
        const code = cli.runCli(gpa, io, args[1..]) catch 1;
        if (code != 0) std.process.exit(code);
        return;
    }

    // 1MB por línea: cubre content de 100KB aun con escape \uXXXX (6x).
    // Líneas mayores → -32700 honesto (partir con create+append).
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
                try proto.sendJsonError(out, null, -32700, "Parse error: línea excede 1MB. Tip: parte content en create+appends.");
                out.flush() catch {};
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
}

// ---------- Dispatcher MCP (ver proto.zig para el wire) ----------

fn dispatch(gpa: std.mem.Allocator, raw: []const u8, io: Io, out: *Io.Writer) !void {
    // Flush por respuesta: el pool persistente lee linea a linea sin EOF.
    defer out.flush() catch {};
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
    // method ausente o no-texto: -32600 si hay id (petición),
    // silencio si no (notificación). Nunca colgar al cliente.
    if (mm == null or mm.? != .string) {
        if (id_opt != null) try proto.sendJsonError(out, id_opt, -32600, "Invalid Request");
        return;
    }
    const method = mm.?.string;

    if (method.len >= 14 and std.mem.eql(u8, method[0..@min(method.len, 14)], "notifications/")) return;

    if (std.mem.eql(u8, method, "initialize")) {
        try proto.sendResult(out, id_opt, "{\"protocolVersion\":\"" ++ registro.PROTOCOLO ++ "\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"" ++ registro.SERVIDOR ++ "\",\"version\":\"" ++ registro.VERSION ++ "\"}}");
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
        const params = obj.get("params");
        var tool_name: []const u8 = "";
        var args: ?std.json.Value = null;
        if (params != null and params.? == .object) {
            const p = params.?.object;
            if (p.get("name")) |n| {
                if (n == .string) tool_name = n.string;
            }
            if (p.get("arguments")) |a| {
                if (a == .object) args = a;
            }
        }
        // Acepta '\' o '/' en los campos ruta (path/cwd/dest).
        var narena = std.heap.ArenaAllocator.init(gpa);
        defer narena.deinit();
        arg.normalizarArgs(narena.allocator(), args);
        for (tools.TOOLS) |t| {
            if (std.mem.eql(u8, tool_name, t.name)) {
                try t.run(gpa, .{ .io = io, .out = out, .id = id, .args = args });
                return;
            }
        }
        try proto.sendToolError(out, id, "Herramienta desconocida. Usa 'sys_help' para ver la lista.");
        return;
    }
    try proto.sendJsonError(out, id_opt, -32601, "Method not found");
}
