// `tools/list` de emcp.
//
// emcp NO tiene herramientas integradas: su lista es
//   meta-tools de registro  +  herramientas de los MCPs registrados
// (leidas de mcps/index.json, cacheadas del `tools/list` de cada MCP).
//
// Los esquemas de las herramientas registradas se copian VERBATIM del
// handshake de registro, asi que siempre coinciden con el binario expuesto.

const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const meta = @import("meta.zig");
const registry = @import("registry.zig");

pub fn sendToolsList(out: *Io.Writer, id: ?std.json.Value) !void {
    if (id == null) return;
    try out.writeAll("{\"jsonrpc\":\"2.0\",\"id\":");
    try proto.writeId(out, id);
    try out.writeAll(",\"result\":{\"tools\":[");
    var n: usize = 0;
    // Meta-herramientas de registro (siempre presentes).
    for (meta.LISTA) |lj| {
        if (n > 0) try out.writeAll(",");
        try out.writeAll(lj);
        n += 1;
    }
    // Herramientas de los MCP registrados (leidas de mcps/index.json).
    try registry.escribirHerramientas(out, &n);
    try out.writeAll("]}}\n");
    try out.flush();
}

test "las meta-tools traen nombre y schema" {
    const t = std.testing;
    try t.expect(meta.LISTA.len == 3);
    for (meta.LISTA) |lj| {
        try t.expect(std.mem.indexOf(u8, lj, "\"name\":") != null);
        try t.expect(std.mem.indexOf(u8, lj, "\"inputSchema\":") != null);
    }
}
