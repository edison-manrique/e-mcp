const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const tool_exec = @import("tool_exec.zig");
const tool_fs = @import("tool_fs.zig");
const tool_search = @import("tool_search.zig");
const tool_sys = @import("tool_sys.zig");
const reg = @import("../registro.zig");

// Enlace herramienta -> handler. El nombre y el schema viven en `registro.zig`
// (fuente unica); aqui solo se ata cada uno a su handler.
// Para agregar una tool: define nombre + JSON en `registro.zig`, escribe el
// handler `pub fn runX` en su modulo y agrega 1 linea en TOOLS.

pub const Tool = struct {
    name: []const u8,
    list_json: []const u8,
    run: *const fn (std.mem.Allocator, proto.Ctx) Io.Writer.Error!void,
};

pub const TOOLS = [_]Tool{
    .{ .name = reg.EXEC, .list_json = reg.JSON_EXEC, .run = tool_exec.runExec },
    .{ .name = reg.READ, .list_json = reg.JSON_READ, .run = tool_fs.runRead },
    .{ .name = reg.WRITE, .list_json = reg.JSON_WRITE, .run = tool_fs.runWrite },
    .{ .name = reg.EDIT, .list_json = reg.JSON_EDIT, .run = tool_fs.runEdit },
    .{ .name = reg.LIST, .list_json = reg.JSON_LIST, .run = tool_fs.runList },
    .{ .name = reg.SYS, .list_json = reg.JSON_SYS, .run = tool_sys.runSys },
    .{ .name = reg.SEARCH, .list_json = reg.JSON_SEARCH, .run = tool_search.runSearch },
    .{ .name = reg.JOB, .list_json = reg.JSON_JOB, .run = tool_exec.runJob },
    .{ .name = reg.AYUDA, .list_json = reg.JSON_AYUDA, .run = tool_sys.runSysHelp },
};

pub fn sendToolsList(out: *Io.Writer, id: ?std.json.Value) !void {
    if (id == null) return;
    try out.writeAll("{\"jsonrpc\":\"2.0\",\"id\":");
    try proto.writeId(out, id);
    try out.writeAll(",\"result\":{\"tools\":[");
    for (TOOLS, 0..) |t, i| {
        if (i > 0) try out.writeAll(",");
        try out.writeAll(t.list_json);
    }
    try out.writeAll("]}}\n");
    try out.flush();
}

// Error comun de "respuesta demasiado larga".
pub fn errLarga(ctx: proto.Ctx) Io.Writer.Error!void {
    try proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
}
