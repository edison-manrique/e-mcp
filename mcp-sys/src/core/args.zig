const std = @import("std");
const fstool = @import("../fs/fstool.zig");

// (movido de main.zig) Lectura/validacion de argumentos MCP (sOpt/iOpt/bOpt)
// y normalizacion de rutas (acepta '\' o '/' en cualquier SO).
// ---------- Lectura de argumentos (validar antes de ejecutar) ----------

pub fn sOpt(args: ?std.json.Value, key: []const u8) error{MalTipo}!?[]const u8 {
    if (args) |a| {
        if (a != .object) return null;
        const v = a.object.get(key) orelse return null;
        if (v == .null) return null;
        if (v == .string) return v.string;
        return error.MalTipo;
    }
    return null;
}

pub fn iOpt(args: ?std.json.Value, key: []const u8) error{MalTipo}!?i64 {
    if (args) |a| {
        if (a != .object) return null;
        const v = a.object.get(key) orelse return null;
        if (v == .null) return null;
        if (v == .integer) return v.integer;
        return error.MalTipo;
    }
    return null;
}

pub fn bOpt(args: ?std.json.Value, key: []const u8) error{MalTipo}!?bool {
    if (args) |a| {
        if (a != .object) return null;
        const v = a.object.get(key) orelse return null;
        if (v == .null) return null;
        if (v == .bool) return v.bool;
        return error.MalTipo;
    }
    return null;
}

// ---------- Rutas: acepta '\' o '/' en cualquier SO ----------

// Campos de los argumentos MCP que son RUTAS (no texto de contenido).
const CAMPOS_RUTA = [_][]const u8{ "path", "cwd", "dest" };

// Reescribe los campos ruta de `args` con separadores nativos. Las copias
// viven en `a` (arena del dispatcher). No toca `cmd`, `content`, `old`,
// `new` ni `pattern` (ahí '\' y '/' son texto literal).
pub fn normalizarArgs(a: std.mem.Allocator, args: ?std.json.Value) void {
    var av = args orelse return;
    if (av != .object) return;
    for (CAMPOS_RUTA) |k| {
        const slot = av.object.getPtr(k) orelse continue;
        if (slot.* != .string) continue;
        const n = fstool.normPath(a, slot.*.string) catch continue;
        slot.* = .{ .string = n };
    }
}

// normPath para un opcional (null-safe).
pub fn normOpt(a: std.mem.Allocator, p: ?[]const u8) ?[]const u8 {
    const s = p orelse return null;
    return fstool.normPath(a, s) catch s;
}
