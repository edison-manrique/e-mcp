// Enlace herramienta -> handler. El nombre y el schema viven en `registro.zig`
// (fuente unica); aqui solo se ata cada uno a su handler MCP.
// Agregar una = definicion en `registro.zig` + 1 linea en TOOLS.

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
    .{ .name = reg.DERIVAR, .list_json = reg.JSON_DERIVAR, .run = handlers.runDerivar },
    .{ .name = reg.GENERAR, .list_json = reg.JSON_GENERAR, .run = handlers.runGenerar },
    .{ .name = reg.MNEMONICO, .list_json = reg.JSON_MNEMONICO, .run = handlers.runMnemonico },
    .{ .name = reg.FIRMAR, .list_json = reg.JSON_FIRMAR, .run = handlers.runFirmar },
    .{ .name = reg.VERIFICAR, .list_json = reg.JSON_VERIFICAR, .run = handlers.runVerificar },
    .{ .name = reg.VANITY, .list_json = reg.JSON_VANITY, .run = handlers.runVanity },
    .{ .name = reg.PUZZLE, .list_json = reg.JSON_PUZZLE, .run = handlers.runPuzzle },
    .{ .name = reg.ENTROPIA, .list_json = reg.JSON_ENTROPIA, .run = handlers.runEntropia },
    .{ .name = reg.CIFRAR, .list_json = reg.JSON_CIFRAR, .run = handlers.runCifrar },
    .{ .name = reg.DESCIFRAR, .list_json = reg.JSON_DESCIFRAR, .run = handlers.runDescifrar },
    .{ .name = reg.POLY1305, .list_json = reg.JSON_POLY1305, .run = handlers.runPoly1305 },
    .{ .name = reg.PUNTO_MUL, .list_json = reg.JSON_PUNTO_MUL, .run = handlers.runPuntoMul },
    .{ .name = reg.PUNTO_ADD, .list_json = reg.JSON_PUNTO_ADD, .run = handlers.runPuntoAdd },
    .{ .name = reg.PUNTO_NEG, .list_json = reg.JSON_PUNTO_NEG, .run = handlers.runPuntoNeg },
    .{ .name = reg.PUNTO_SUB, .list_json = reg.JSON_PUNTO_SUB, .run = handlers.runPuntoSub },
    .{ .name = reg.PUNTO_DIV, .list_json = reg.JSON_PUNTO_DIV, .run = handlers.runPuntoDiv },
    .{ .name = reg.HEXAGONO, .list_json = reg.JSON_HEXAGONO, .run = handlers.runHexagono },
    .{ .name = reg.AYUDA, .list_json = reg.JSON_AYUDA, .run = handlers.runHelp },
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
