const std = @import("std");
const Io = std.Io;
const proto = @import("../core/proto.zig");
const fstool = @import("../fs/fstool.zig");
const jsonw = @import("../core/jsonw.zig");
const arg = @import("../core/args.zig");
const tools = @import("tools.zig");

// (movido de main.zig) Handlers de archivos: read, write, edit, list.
pub fn runRead(gpa: std.mem.Allocator, ctx: proto.Ctx) Io.Writer.Error!void {
    const p = arg.sOpt(ctx.args, "path") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
    const path = p orelse "";
    if (path.len == 0)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path. Ej: {\"path\":\"nota.txt\"}.");
    const o = arg.iOpt(ctx.args, "offset") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: offset debe ser entero >= 0.");
    const off: usize = @intCast(o orelse 0);
    if (o != null and o.? < 0)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: offset debe ser entero >= 0.");
    const l = arg.iOpt(ctx.args, "limit") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: limit debe ser entero 1-1000.");
    const lim: usize = @intCast(l orelse 100);
    if (lim < 1 or lim > fstool.MAX_LIST)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: limit debe ser entero 1-1000. Tip: pagina con offset.");
    const mb = arg.iOpt(ctx.args, "max_bytes") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max_bytes debe ser entero 512-8192.");
    const max: usize = @intCast(mb orelse 4096);
    if (max < 512 or max > fstool.MAX_READ_BYTES)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max_bytes debe ser entero 512-8192.");
    const num = arg.bOpt(ctx.args, "numbers") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: numbers debe ser true|false.");

    var w = fstool.readWindow(gpa, ctx.io, path, off, lim, max, num orelse true) catch |e|
        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
    defer gpa.free(w.texto);
    // Tope del wire: recorta por linea para no pasar ~7KB.
    var texto = w.texto;
    if (texto.len > 7168) {
        var corte: usize = 7168;
        while (corte > 0 and texto[corte] != '\n') corte -= 1;
        texto = texto[0..corte];
        w.truncado = true;
    }
    var ibuf: [24576]u8 = undefined;
    var jw: Io.Writer = .fixed(&ibuf);
    jsonw.emitRead(&jw, path, off, lim, w.total, w.devueltas, w.truncado, texto) catch
        return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga. Tip: baja limit o max_bytes.");
    try proto.sendToolText(ctx.out, ctx.id, jw.buffered());
}
pub fn runWrite(gpa: std.mem.Allocator, ctx: proto.Ctx) Io.Writer.Error!void {
    const p = arg.sOpt(ctx.args, "path") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
    const path = p orelse "";
    if (path.len == 0)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path.");
    const c = arg.sOpt(ctx.args, "content") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: content debe ser texto.");
    const content = c orelse
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta content (texto, puede ser \"\").");
    const modo_s = proto.argStr(ctx.args, "mode", "overwrite");
    const modo = fstool.parseMode(modo_s) orelse
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: mode debe ser create|overwrite|append.");
    const out = fstool.writeWholeInfo(gpa, ctx.io, path, content, modo) catch |e|
        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
    var ibuf: [4096]u8 = undefined;
    var jw: Io.Writer = .fixed(&ibuf);
    const via: ?[]const u8 = if (modo == .append) @tagName(out.via) else null;
    jsonw.emitWrite(&jw, path, out.bytes, modo_s, via) catch
        return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
    try proto.sendToolText(ctx.out, ctx.id, jw.buffered());
}
pub fn runEdit(gpa: std.mem.Allocator, ctx: proto.Ctx) Io.Writer.Error!void {
    const p = arg.sOpt(ctx.args, "path") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: path debe ser texto.");
    const path = p orelse "";
    if (path.len == 0)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta path.");
    const modo_s = proto.argStr(ctx.args, "mode", "sub");
    const modo = fstool.parseEditMode(modo_s) orelse
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: mode debe ser sub|ins|del. Tip: sub=reemplaza, ins=inserta en línea at, del=borra líneas del.");
    var ibuf: [4096]u8 = undefined;
    var jw: Io.Writer = .fixed(&ibuf);
    switch (modo) {
        .sub => {
            const o = arg.sOpt(ctx.args, "old") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: old debe ser texto.");
            const old = o orelse
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta old (texto a buscar).");
            const n = arg.sOpt(ctx.args, "new") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: new debe ser texto.");
            const new = n orelse
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta new (puede ser \"\" para borrar).");
            const all = arg.bOpt(ctx.args, "replace_all") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: replace_all debe ser true|false.");
            const oc = arg.iOpt(ctx.args, "occ") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: occ debe ser entero >= 1.");
            if (oc != null and oc.? < 1)
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: occ debe ser entero >= 1.");
            const un = arg.bOpt(ctx.args, "unique") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: unique debe ser true|false.");
            const rg2 = arg.bOpt(ctx.args, "regex") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: regex debe ser true|false.");
            const es_rx = rg2 orelse false;
            const r = fstool.editSub(gpa, ctx.io, path, old, new, all orelse false, @intCast(oc orelse 1), un orelse false, es_rx) catch |e| {
                if (e == error.OccFueraRango) {
                    const hay = fstool.contar(gpa, ctx.io, path, old, es_rx) catch
                        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                    var mbuf: [256]u8 = undefined;
                    var mw: Io.Writer = .fixed(&mbuf);
                    mw.print("occ fuera de rango (solo hay {d}). Tip: usa replace_all=true.", .{hay}) catch
                        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                    return proto.sendToolError(ctx.out, ctx.id, mw.buffered());
                }
                if (e == error.FuzzyMultiple) {
                    const hay = fstool.countFuzzy(gpa, ctx.io, path, old) catch
                        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                    var mbuf: [256]u8 = undefined;
                    var mw: Io.Writer = .fixed(&mbuf);
                    mw.print("coincide en {d} líneas ignorando espacios. Tip: precisa old (mira el número de línea en read).", .{hay}) catch
                        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                    return proto.sendToolError(ctx.out, ctx.id, mw.buffered());
                }
                return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
            };
            jsonw.emitEdit(&jw, path, r.replaced, r.total, r.bytes) catch
                return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
        },
        .ins => {
            const n = arg.sOpt(ctx.args, "new") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: new debe ser texto.");
            const new = n orelse
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta new (texto a insertar).");
            const rx2 = arg.bOpt(ctx.args, "regex") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: regex debe ser true|false.");
            if (rx2 orelse false) {
                const o = arg.sOpt(ctx.args, "old") catch
                    return proto.sendToolError(ctx.out, ctx.id, "Invalid params: old debe ser texto.");
                const pat = o orelse
                    return proto.sendToolError(ctx.out, ctx.id, "Invalid params: con regex=true, ins usa old como patrón (inserta new antes de cada línea que casa).");
                const r = fstool.editInsertRegex(gpa, ctx.io, path, pat, new) catch |e|
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                jsonw.emitEdit(&jw, path, r.replaced, r.total, r.bytes) catch
                    return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
            } else {
                const at = arg.iOpt(ctx.args, "at") catch
                    return proto.sendToolError(ctx.out, ctx.id, "Invalid params: at debe ser entero >= 1 (línea donde insertar).");
                const l = at orelse
                    return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta at (línea 1-based; total+1 agrega al final).");
                if (l < 1)
                    return proto.sendToolError(ctx.out, ctx.id, "Invalid params: at debe ser entero >= 1.");
                const r = fstool.editInsert(gpa, ctx.io, path, @intCast(l), new) catch |e| {
                    if (e == error.LineaFueraDeRango) return rangoError(gpa, ctx, path);
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                };
                jsonw.emitEdit(&jw, path, r.replaced, r.total, r.bytes) catch
                    return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
            }
        },
        .del => {
            const d = arg.sOpt(ctx.args, "del") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: del debe ser texto (N, A-B o patrón).");
            const ds = d orelse
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: falta del (ej. \"5\", \"2-8\" o patrón con regex=true).");
            const rx3 = arg.bOpt(ctx.args, "regex") catch
                return proto.sendToolError(ctx.out, ctx.id, "Invalid params: regex debe ser true|false.");
            if (rx3 orelse false) {
                const r = fstool.editDelRegex(gpa, ctx.io, path, ds) catch |e|
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                jsonw.emitEdit(&jw, path, r.replaced, r.total, r.bytes) catch
                    return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
            } else {
                const r = fstool.parseRango(ds) catch
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(error.FormatoRango));
                const q = fstool.editDel(gpa, ctx.io, path, r.desde, r.hasta) catch |e| {
                    if (e == error.LineaFueraDeRango) return rangoError(gpa, ctx, path);
                    return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
                };
                jsonw.emitEdit(&jw, path, q.replaced, q.total, q.bytes) catch
                    return proto.sendToolError(ctx.out, ctx.id, "Respuesta demasiado larga.");
            }
        },
    }
    try proto.sendToolText(ctx.out, ctx.id, jw.buffered());
}
// Error de rango con el total real (lee ventana mínima: solo cuenta).
pub fn rangoError(gpa: std.mem.Allocator, ctx: proto.Ctx, path: []const u8) Io.Writer.Error!void {
    const w = fstool.readWindow(gpa, ctx.io, path, 0, 1, 512, false) catch
        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(error.LineaFueraDeRango));
    defer gpa.free(w.texto);
    var mbuf: [256]u8 = undefined;
    var mw: Io.Writer = .fixed(&mbuf);
    mw.print("línea fuera de rango (1-{d}). Tip: lee con read para ver el archivo.", .{w.total}) catch
        return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(error.LineaFueraDeRango));
    return proto.sendToolError(ctx.out, ctx.id, mw.buffered());
}
pub fn runList(gpa: std.mem.Allocator, ctx: proto.Ctx) Io.Writer.Error!void {
    const path = proto.argStr(ctx.args, "path", ".");
    const patron = proto.argStr(ctx.args, "pattern", "");
    const m = arg.iOpt(ctx.args, "max") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max debe ser entero 1-1000.");
    const max: usize = @intCast(m orelse 50);
    if (max < 1 or max > fstool.MAX_LIST)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: max debe ser entero 1-1000.");
    const rec = arg.bOpt(ctx.args, "recursive") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: recursive debe ser true|false.");
    const dp = arg.iOpt(ctx.args, "depth") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: depth debe ser entero 0-10.");
    const depth: usize = @intCast(dp orelse 3);
    if (depth > fstool.MAX_PROF_LIST)
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: depth debe ser entero 0-10.");
    const excl = proto.argStr(ctx.args, "exclude", "");
    const rx = (arg.bOpt(ctx.args, "regex") catch
        return proto.sendToolError(ctx.out, ctx.id, "Invalid params: regex debe ser true|false.")) orelse false;
    if (rec orelse false) {
        var t = fstool.listTree(gpa, ctx.io, path, patron, rx, excl, max, @intCast(depth)) catch |e|
            return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
        defer fstool.freeTree(gpa, &t);
        try emitirLista(ctx.out, ctx.id, path, t.entradas, t.total, t.truncado);
    } else {
        var l = fstool.listDir(gpa, ctx.io, path, patron, rx, max) catch |e|
            return proto.sendToolError(ctx.out, ctx.id, fstool.msgDe(e));
        defer fstool.freeList(gpa, &l);
        try emitirLista(ctx.out, ctx.id, path, l.entradas, l.total, l.truncado);
    }
}
pub fn emitirLista(out: *Io.Writer, id: std.json.Value, path: []const u8, entradas: []fstool.Entrada, total: usize, truncado: bool) Io.Writer.Error!void {
    var incl = entradas.len;
    var usado: usize = 0;
    for (entradas, 0..) |e, i| {
        const costo = 64 + e.nombre.len * 2;
        if (usado + costo > 7168) {
            incl = i;
            break;
        }
        usado += costo;
    }
    const trunc = truncado or incl < entradas.len;
    var ibuf: [12288]u8 = undefined;
    var jw: Io.Writer = .fixed(&ibuf);
    const j: *Io.Writer = &jw;
    j.writeAll("{\"path\":") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
    jsonw.writeJsonStr(j, path) catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
    j.print(",\"total\":{d},\"truncated\":", .{total}) catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
    j.writeAll(if (trunc) "true,\"entries\":[" else "false,\"entries\":[") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
    for (entradas[0..incl], 0..) |e, i| {
        if (i > 0) {
            j.writeAll(",") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        }
        j.writeAll("{\"name\":") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        jsonw.writeJsonStr(j, e.nombre) catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        j.writeAll(",\"kind\":\"") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        j.writeAll(jsonw.kindStr(e.kind)) catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        j.writeAll("\",\"size\":") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        if (e.tam) |s| {
            j.print("{d}", .{s}) catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        } else {
            j.writeAll("null") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
        }
        j.writeAll("}") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
    }
    j.writeAll("]}") catch return proto.sendToolError(out, id, "Respuesta demasiado larga.");
    try proto.sendToolText(out, id, jw.buffered());
}
