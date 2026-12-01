// Pool de workers MCP persistentes: UN proceso por binario registrado, vivo
// entre llamadas. Evita pagar la creacion de proceso (~5-10 ms en Windows) en
// cada tools/call: una llamada pasa a ser "escribir una linea y leer una".
//
// Contrato con los workers (ver su src/main.zig): hacen flush tras CADA
// respuesta, asi que la linea de respuesta llega sin esperar al EOF.
//
// Anti-cuelgue (lo mas importante): cada lectura usa un deadline ABSOLUTO
// (Io.Timeout.toDeadline). Al vencer se mata el arbol completo (Job Object
// KILL_ON_JOB_CLOSE en Windows; kill(-pid) via pgid en Unix) y la sesion se
// descarta: la siguiente llamada la recrea. Nunca se bloquea sin limite.
//
// Si un worker muere, la escritura falla o la lectura ve EOF: se marca la
// sesion muerta, se reintenta UNA vez con una sesion nueva y, si vuelve a
// fallar, se devuelve el error. No se reintenta una lectura fallida (la
// peticion pudo ejecutarse) para no duplicar efectos.
//
// El pool es el UNICO camino de `tools/call`. El modo efimero (un proceso por
// llamada) se retiro: en ReleaseFast el allocator retiene memoria por cada
// arranque de proceso (medido ~2 KB/llamada, sin techo). `mcp_client.conversar`
// queda solo para el handshake puntual del registro (meta.zig).

const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");
const proc = @import("proc.zig");
const mcp_client = @import("mcp_client.zig");

// Misma forma que el camino efimero, para que el registro no cambie.
pub const Respuesta = mcp_client.Conversacion;

const MAX_LINEA = 1 << 20; // 1 MiB (cota del propio servidor)

const Sesion = struct {
    child: std.process.Child,
    stdin: ?Io.File,
    stdout: Io.File,
    job: proc.Job = .{},
    pid: ?u32 = null,
    mrb: Io.File.MultiReader.Buffer(1) = undefined,
    mr: Io.File.MultiReader = undefined,
    vivo: bool = false,

    fn matar(s: *Sesion, io: Io) void {
        if (!s.vivo) return;
        s.vivo = false;
        if (s.job.activo()) {
            s.job.terminar(); // arbol completo, atomico
        } else if (s.pid) |p| {
            _ = proc.matarArbol(p, 0);
        }
        s.child.kill(io);
        if (s.stdin) |f| {
            f.close(io);
            s.stdin = null;
        }
        s.mr.deinit();
        s.job.deinit();
    }
};

var g_gpa: std.mem.Allocator = undefined;
var g_io: Io = undefined;
var g_sesiones: std.StringHashMap(*Sesion) = undefined;

pub fn init(gpa: std.mem.Allocator, io: Io) void {
    g_gpa = gpa;
    g_io = io;
    g_sesiones = std.StringHashMap(*Sesion).init(gpa);
}

// Mata todas las sesiones vivas (al salir el servidor no queda ningun worker).
pub fn deinit() void {
    var it = g_sesiones.iterator();
    while (it.next()) |kv| {
        kv.value_ptr.*.matar(g_io);
        g_gpa.destroy(kv.value_ptr.*);
    }
    g_sesiones.deinit();
}

fn crear(bin: []const u8) !*Sesion {
    const is_win = builtin.os.tag == .windows;
    var child = try std.process.spawn(g_io, .{
        .argv = &.{bin},
        .pgid = if (is_win) null else 0,
        .stdin = .pipe,
        .stdout = .pipe,
        // stderr se hereda: no se mezcla con el protocolo (stdout) y el worker
        // no puede bloquearse por una tuberia de stderr sin lector.
    });
    errdefer child.kill(g_io);

    const s = try g_gpa.create(Sesion);
    errdefer g_gpa.destroy(s);
    s.* = .{
        .child = child,
        .stdin = child.stdin,
        .stdout = child.stdout.?,
    };
    s.job = proc.Job.init();
    s.pid = proc.pidDe(&s.child);
    if (s.pid) |p| _ = s.job.asignar(p);
    s.mr.init(g_gpa, g_io, s.mrb.toStreams(), &.{s.stdout});
    s.vivo = true;
    return s;
}

// Devuelve la sesion viva de `bin` (o la crea). `bin` vive en la arena del
// registro durante todo el proceso: se usa tal cual como clave (sin duplicar).
fn obtener(bin: []const u8) !*Sesion {
    if (g_sesiones.get(bin)) |s| {
        if (s.vivo) return s;
        _ = g_sesiones.remove(bin);
        s.matar(g_io);
        g_gpa.destroy(s);
    }
    const s = try crear(bin);
    try g_sesiones.put(bin, s);
    return s;
}

fn escribir(s: *Sesion, io: Io, entrada: []const u8) !void {
    var wbuf: [8192]u8 = undefined;
    var w = s.stdin.?.writer(io, &wbuf);
    try w.interface.writeAll(entrada);
    try w.interface.flush();
}

fn exitDe(term: std.process.Child.Term) u8 {
    return switch (term) {
        .exited => |c| c,
        .signal => |s| @min(255, 128 + @backingInt(s)),
        .stopped => |s| @min(255, 128 + @backingInt(s)),
        .unknown => 127,
    };
}

fn vacia(gpa: std.mem.Allocator, exit: ?u8, timed_out: bool) !Respuesta {
    return .{
        .stdout = try gpa.dupe(u8, ""),
        .stderr = try gpa.dupe(u8, ""),
        .exit = exit,
        .timed_out = timed_out,
    };
}

fn leerRespuesta(gpa: std.mem.Allocator, io: Io, s: *Sesion, timeout_ms: u32) !Respuesta {
    const to_rel: Io.Timeout = .{ .duration = .{ .raw = Io.Duration.fromMilliseconds(@as(i64, timeout_ms)), .clock = .awake } };
    const to = to_rel.toDeadline(io);
    // Acumula lineas hasta la respuesta (la que trae "id"), ignorando una
    // eventual notificacion/linea suelta previa. `toOwnedSlice` vacia `acc`,
    // asi que el `defer` solo libera en los caminos de error.
    var acc: std.ArrayList(u8) = .empty;
    defer acc.deinit(gpa);
    while (true) {
        const r = s.mr.reader(0);
        const buf = r.buffer[r.seek..r.end];
        if (std.mem.indexOfScalar(u8, buf, '\n')) |nl| {
            const n = nl + 1;
            try acc.appendSlice(gpa, buf[0..n]);
            r.seek += n; // consume la linea (equivalente a r.take)
            if (std.mem.indexOf(u8, buf[0..n], "\"id\"") != null) {
                const se = try gpa.dupe(u8, "");
                errdefer gpa.free(se);
                return .{
                    .stdout = try acc.toOwnedSlice(gpa),
                    .stderr = se,
                    .exit = null,
                    .timed_out = false,
                };
            }
            continue;
        }
        if (buf.len >= MAX_LINEA) {
            s.matar(io);
            return error.LineaDemasiadoLarga;
        }
        s.mr.fill(4096, to) catch |e| switch (e) {
            error.EndOfStream => {
                const term = s.child.wait(io) catch null;
                s.matar(io);
                return vacia(gpa, if (term) |t| exitDe(t) else null, false);
            },
            error.Timeout => {
                s.matar(io);
                return vacia(gpa, null, true);
            },
            else => |x| {
                s.matar(io);
                return x;
            },
        };
    }
}

// Reenvia `entrada` (una peticion JSON-RPC terminada en '\n') al worker de
// `bin` y devuelve su linea de respuesta (o el fallo, con la misma forma que
// el camino efimero).
pub fn llamar(gpa: std.mem.Allocator, io: Io, bin: []const u8, entrada: []const u8, timeout_ms: u32) !Respuesta {
    var reintentar = true;
    while (true) {
        const s = try obtener(bin);
        if (escribir(s, io, entrada)) |_| {
            return leerRespuesta(gpa, io, s, timeout_ms);
        } else |err| {
            // El worker murio entre llamadas (pipe roto): recrea y reintenta
            // UNA vez; la peticion no llego a ejecutarse, asi que es seguro.
            s.matar(io);
            if (reintentar) {
                reintentar = false;
                continue;
            }
            return err;
        }
    }
}

test "pool: init/deinit sin sesiones es seguro" {
    init(std.testing.allocator, undefined);
    deinit();
}
