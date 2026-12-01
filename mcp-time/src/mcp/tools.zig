// Enlace herramienta -> handler. El nombre y el schema viven en `registro.zig`
// (fuente unica); aqui solo se ata cada uno a su handler MCP.
// Agregar una herramienta = definicion en `registro.zig` + 1 linea en TOOLS.

const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const handlers = @import("handlers.zig");
const reg = @import("../registro.zig");

pub const Tool = struct {
    name: []const u8,
    list_json: []const u8,
    run: *const fn (proto.Ctx) Io.Writer.Error!void,
};

pub const TOOLS = [_]Tool{
    .{ .name = reg.TIME, .list_json = reg.JSON_TIME, .run = handlers.runTime },
    .{ .name = reg.FECHA, .list_json = reg.JSON_FECHA, .run = handlers.runFecha },
    .{ .name = reg.DIF, .list_json = reg.JSON_DIF, .run = handlers.runDif },
    .{ .name = reg.LABORABLE, .list_json = reg.JSON_LABORABLE, .run = handlers.runLaborable },
    .{ .name = reg.DETALLE, .list_json = reg.JSON_DETALLE, .run = handlers.runDetalle },
    .{ .name = reg.EPOCA, .list_json = reg.JSON_EPOCA, .run = handlers.runEpoca },
    .{ .name = reg.FORMATO, .list_json = reg.JSON_FORMATO, .run = handlers.runFormato },
    .{ .name = reg.AYUDA, .list_json = reg.JSON_AYUDA, .run = handlers.runHelp },
    .{ .name = reg.LIMA, .list_json = reg.JSON_LIMA, .run = handlers.runLimaAlias },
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
