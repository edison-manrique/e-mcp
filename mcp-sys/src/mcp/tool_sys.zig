const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const fstool = @import("../fs/fstool.zig");
const systool = @import("../core/systool.zig");
const ayuda = @import("../ayuda.zig");
const jsonw = @import("../core/jsonw.zig");
const arg = @import("../core/args.zig");
const tools = @import("tools.zig");

// (movido de main.zig) Handlers `sys` (info/env/stat/fs) y `sys_help`.
pub fn runSys(gpa: std.mem.Allocator, ctx: proto.Ctx) Io.Writer.Error!void {
    const o = arg.sOpt(ctx.args, "op") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: op debe ser texto.");
    const op = o orelse
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta op (info|env_get|env_list|stat|mkdir|rm|mv|cp).");
    var ibuf: [12288]u8 = undefined;
    var jw: Io.Writer = .fixed(&ibuf);
    const j: *Io.Writer = &jw;
    if (std.mem.eql(u8, op, "info")) {
        j.writeAll("{\"os\":\"") catch return tools.errLarga(ctx);
        j.writeAll(systool.osName()) catch return tools.errLarga(ctx);
        j.writeAll("\",\"arch\":\"") catch return tools.errLarga(ctx);
        j.writeAll(systool.archName()) catch return tools.errLarga(ctx);
        j.writeAll("\",\"zig\":\"") catch return tools.errLarga(ctx);
        j.writeAll(systool.zigVersion()) catch return tools.errLarga(ctx);
        j.writeAll("\"}") catch return tools.errLarga(ctx);
    } else if (std.mem.eql(u8, op, "env_get")) {
        const n = arg.sOpt(ctx.args, "name") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: name debe ser texto.");
        const name = n orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta name. Ej: {\"op\":\"env_get\",\"name\":\"PATH\"}.");
        const v = systool.envGet(name) catch |e| {
            if (e == error.SinVariable) {
                var mbuf: [512]u8 = undefined;
                var mw: Io.Writer = .fixed(&mbuf);
                mw.writeAll("No existe la variable '") catch return tools.errLarga(ctx);
                mw.writeAll(name[0..@min(name.len, 100)]) catch return tools.errLarga(ctx);
                mw.writeAll("'.") catch return tools.errLarga(ctx);
                return proto.sendToolError(ctx.out, ctx.id, mw.buffered());
            }
            return proto.sendToolError(ctx.out, ctx.id, "Sin entorno.");
        };
        if (!fstool.esUtf8(v))
            return proto.sendToolError(ctx.out, ctx.id, "La variable no es UTF-8 válido.");
        j.writeAll("{\"name\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, name) catch return tools.errLarga(ctx);
        j.writeAll(",\"value\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, v) catch return tools.errLarga(ctx);
        j.writeAll("}") catch return tools.errLarga(ctx);
    } else if (std.mem.eql(u8, op, "env_list")) {
        const filter = proto.argStr(ctx.args, "filter", "");
        const el = systool.envList(gpa, filter) catch |e| {
            if (e == error.OutOfMemory)
                return proto.sendToolError(ctx.out, ctx.id, "Sin memoria.");
            return proto.sendToolError(ctx.out, ctx.id, "Sin entorno.");
        };
        defer gpa.free(el.pares);
        j.writeAll("{\"filter\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, filter) catch return tools.errLarga(ctx);
        j.print(",\"count\":{d},\"truncated\":", .{el.total}) catch return tools.errLarga(ctx);
        j.writeAll(if (el.truncado) "true,\"vars\":{" else "false,\"vars\":{") catch return tools.errLarga(ctx);
        var coma = false;
        for (el.pares) |kv| {
            if (!fstool.esUtf8(kv.k) or !fstool.esUtf8(kv.v)) continue;
            if (coma) j.writeAll(",") catch return tools.errLarga(ctx);
            coma = true;
            jsonw.writeJsonStr(j, kv.k) catch return tools.errLarga(ctx);
            j.writeAll(":") catch return tools.errLarga(ctx);
            jsonw.writeJsonStr(j, kv.v) catch return tools.errLarga(ctx);
        }
        j.writeAll("}}") catch return tools.errLarga(ctx);
    } else if (std.mem.eql(u8, op, "stat")) {
        const p = arg.sOpt(ctx.args, "path") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
        const path = p orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path.");
        const st = fstool.statUno(ctx.io, path) catch |e|
            return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
        j.writeAll("{\"path\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, path) catch return tools.errLarga(ctx);
        j.writeAll(",\"kind\":\"") catch return tools.errLarga(ctx);
        j.writeAll(jsonw.kindStr(st.kind)) catch return tools.errLarga(ctx);
        j.print("\",\"size\":{d}}}", .{st.size}) catch return tools.errLarga(ctx);
    } else if (std.mem.eql(u8, op, "mkdir")) {
        const p = arg.sOpt(ctx.args, "path") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
        const path = p orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path.");
        fstool.mkdirTodo(ctx.io, path) catch |e|
            return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
        j.writeAll("{\"op\":\"mkdir\",\"path\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, path) catch return tools.errLarga(ctx);
        j.writeAll("}") catch return tools.errLarga(ctx);
    } else if (std.mem.eql(u8, op, "rm")) {
        const p = arg.sOpt(ctx.args, "path") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
        const path = p orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path.");
        const pat_s = arg.sOpt(ctx.args, "pattern") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: pattern debe ser texto.");
        const glob_s = arg.sOpt(ctx.args, "glob") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: glob debe ser texto.");
        if (pat_s != null and glob_s != null)
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: usa pattern o glob, no ambos.");
        const patron = pat_s orelse glob_s orelse "";
        const rx = (arg.bOpt(ctx.args, "regex") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: regex debe ser true|false.")) orelse false;
        if (glob_s != null and rx)
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: glob no se combina con regex=true; usa pattern.");
        const dry = (arg.bOpt(ctx.args, "dry_run") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: dry_run debe ser true|false.")) orelse false;
        const m = arg.iOpt(ctx.args, "max") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max debe ser entero 1-1000.");
        const mv = m orelse 200;
        if (mv < 1 or mv > @as(i64, @intCast(fstool.MAX_LIST)))
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max debe ser entero 1-1000.");
        const max: usize = @intCast(mv);
        if (patron.len > 0 or rx) {
            var lote = fstool.borrarCoincidentes(gpa, ctx.io, .{
                .raiz = path,
                .patron = patron,
                .regex = rx,
                .max = max,
                .dry_run = dry,
            }) catch |e| return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            defer fstool.freeLote(gpa, &lote);
            escribirLote(j, "rm", path, &lote) catch return tools.errLarga(ctx);
        } else {
            if (dry) {
                _ = fstool.statUno(ctx.io, path) catch |e|
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            } else {
                fstool.borrarTodo(ctx.io, path) catch |e|
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            }
            j.writeAll("{\"op\":\"rm\",\"path\":") catch return tools.errLarga(ctx);
            jsonw.writeJsonStr(j, path) catch return tools.errLarga(ctx);
            if (dry) j.writeAll(",\"dry_run\":true") catch return tools.errLarga(ctx);
            j.writeAll("}") catch return tools.errLarga(ctx);
        }
    } else if (std.mem.eql(u8, op, "mv")) {
        const p = arg.sOpt(ctx.args, "path") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
        const desde = p orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path (origen).");
        const pat_s = arg.sOpt(ctx.args, "pattern") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: pattern debe ser texto.");
        const glob_s = arg.sOpt(ctx.args, "glob") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: glob debe ser texto.");
        if (pat_s != null and glob_s != null)
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: usa pattern o glob, no ambos.");
        const patron = pat_s orelse glob_s orelse "";
        const rx = (arg.bOpt(ctx.args, "regex") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: regex debe ser true|false.")) orelse false;
        if (glob_s != null and rx)
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: glob no se combina con regex=true; usa pattern.");
        const dry = (arg.bOpt(ctx.args, "dry_run") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: dry_run debe ser true|false.")) orelse false;
        const force = (arg.bOpt(ctx.args, "force") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: force debe ser true|false.")) orelse false;
        const subst = (arg.sOpt(ctx.args, "subst") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: subst debe ser texto.")) orelse "";
        const d = arg.sOpt(ctx.args, "dest") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: dest debe ser texto.");
        const m = arg.iOpt(ctx.args, "max") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max debe ser entero 1-1000.");
        const mv = m orelse 200;
        if (mv < 1 or mv > @as(i64, @intCast(fstool.MAX_LIST)))
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max debe ser entero 1-1000.");
        const max: usize = @intCast(mv);
        if (patron.len > 0 or subst.len > 0) {
            var lote = fstool.renombrarCoincidentes(gpa, ctx.io, .{
                .raiz = desde,
                .patron = patron,
                .regex = rx,
                .max = max,
                .dry_run = dry,
                .force = force,
                .destino = d orelse "",
                .subst = subst,
            }) catch |e| return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            defer fstool.freeLote(gpa, &lote);
            escribirLote(j, "mv", desde, &lote) catch return tools.errLarga(ctx);
        } else {
            const hasta = d orelse
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta dest.");
            if (dry) {
                fstool.verificarMover(ctx.io, desde, hasta, force) catch |e|
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            } else {
                fstool.mover(ctx.io, desde, hasta, force) catch |e|
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            }
            j.writeAll("{\"op\":\"mv\",\"from\":") catch return tools.errLarga(ctx);
            jsonw.writeJsonStr(j, desde) catch return tools.errLarga(ctx);
            j.writeAll(",\"to\":") catch return tools.errLarga(ctx);
            jsonw.writeJsonStr(j, hasta) catch return tools.errLarga(ctx);
            if (dry) j.writeAll(",\"dry_run\":true") catch return tools.errLarga(ctx);
            j.writeAll("}") catch return tools.errLarga(ctx);
        }
    } else if (std.mem.eql(u8, op, "cp")) {
        const p = arg.sOpt(ctx.args, "path") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
        const desde = p orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path (origen).");
        const d = arg.sOpt(ctx.args, "dest") catch
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: dest debe ser texto.");
        const hasta = d orelse
            return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta dest.");
        fstool.copiar(ctx.io, desde, hasta) catch |e|
            return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
        j.writeAll("{\"op\":\"cp\",\"from\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, desde) catch return tools.errLarga(ctx);
        j.writeAll(",\"to\":") catch return tools.errLarga(ctx);
        jsonw.writeJsonStr(j, hasta) catch return tools.errLarga(ctx);
        j.writeAll("}") catch return tools.errLarga(ctx);
    } else {
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: op debe ser info|env_get|env_list|stat|mkdir|rm|mv|cp.");
    }
    try proto.sendToolText(ctx.out, ctx.id, jw.buffered());
}

// JSON de respuesta para rm/mv en lote (con tope de ~9 KB de items).
fn escribirLote(j: *Io.Writer, op: []const u8, dir: []const u8, l: *const fstool.LoteOut) !void {
    try j.writeAll("{\"op\":\"");
    try j.writeAll(op);
    try j.writeAll("\",\"dir\":");
    try jsonw.writeJsonStr(j, dir);
    try j.print(",\"matched\":{d},\"done\":{d},\"skipped\":{d},\"dry_run\":{s}", .{
        l.total, l.hechos, l.omitidos, if (l.dry_run) "true" else "false",
    });
    var incl: usize = 0;
    var usado: usize = 0;
    for (l.items) |it| {
        const costo = 64 + it.nombre.len * 2 + (if (it.destino) |d| d.len * 2 else 0);
        if (usado + costo > 9000) break;
        usado += costo;
        incl += 1;
    }
    const trunc = l.truncado or incl < l.items.len;
    try j.writeAll(if (trunc) ",\"truncated\":true,\"items\":[" else ",\"truncated\":false,\"items\":[");
    for (l.items[0..incl], 0..) |it, i| {
        if (i > 0) try j.writeAll(",");
        try j.writeAll("{\"name\":");
        try jsonw.writeJsonStr(j, it.nombre);
        try j.writeAll(",\"action\":");
        try jsonw.writeJsonStr(j, it.accion);
        if (it.destino) |d| {
            try j.writeAll(",\"to\":");
            try jsonw.writeJsonStr(j, d);
        }
        try j.writeAll("}");
    }
    try j.writeAll("]}");
}

pub fn runSysHelp(_: std.mem.Allocator, ctx: proto.Ctx) Io.Writer.Error!void {
    const topic = proto.argStr(ctx.args, "topic", "all");
    const md = ayuda.topicMd(topic) orelse {
        try proto.sendToolError(ctx.out, ctx.id, "Invalid params: topic desconocido (all|exec|fs|sys o alias de herramienta).");
        return;
    };
    try proto.sendToolText(ctx.out, ctx.id, md);
}
