// Cliente MCP minimo: habla JSON-RPC por stdio con un binario MCP.
//
// Uso 1: interrogar a un binario durante el registro (initialize +
// tools/list). Uso 2: reenviar `tools/call` a un MCP registrado.
//
// El binario se ejecuta SIN argumentos (modo servidor MCP). Se le envia
// la peticion completa por stdin y se cierra stdin: el worker responde y
// termina por EOF, de modo que no hace falta leer interactivamente.

const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");
const proc = @import("proc.zig");

pub const Conversacion = struct {
    stdout: []u8, // dueño: gpa
    stderr: []u8, // dueño: gpa (recortado)
    exit: ?u8, // null si timed_out
    timed_out: bool,
};

// Envia `entrada` (lineas JSON-RPC terminadas en '\n') al binario `bin` y
// devuelve su stdout completo.
pub fn conversar(gpa: std.mem.Allocator, io: Io, bin: []const u8, entrada: []const u8, timeout_ms: u32) !Conversacion {
    const is_win = builtin.os.tag == .windows;
    var child = try std.process.spawn(io, .{
        .argv = &.{bin},
        // Unix: nuevo grupo de procesos (lider = hijo) para kill(-pid).
        .pgid = if (is_win) null else 0,
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .pipe,
    });
    defer child.kill(io);
    // Job Object (Windows) con KILL_ON_JOB_CLOSE: matar TODO el arbol
    // (hijo + nietos) de forma atomica, incluso al cerrar el handle.
    var job = proc.Job.init();
    defer job.deinit();
    const pid = proc.pidDe(&child);
    const en_job = if (pid) |p| job.asignar(p) else false;

    // Vigia anti-cuelgue (Windows, estilo mcp-runner): al vencer el deadline
    // (o al salir el hijo) termina TODO el arbol. Desbloquea una escritura en
    // el stdin del hijo que se quedo sin lector (el pipe se rompe) y evita la
    // espera infinita por nietos que retienen los pipes. En Unix no hace
    // falta: el bucle de lectura usa deadline absoluto y el hijo es lider de
    // su propio grupo (kill(-pid)).
    var killed = std.atomic.Value(bool).init(false);
    const vigia = if (comptime builtin.os.tag == .windows)
        proc.lanzarVigia(child.id, job, timeout_ms, &killed)
    else
        null;

    // Envia la peticion y cierra stdin (senal de "no hay mas").
    {
        var wbuf: [8192]u8 = undefined;
        var w = child.stdin.?.writer(io, &wbuf);
        w.interface.writeAll(entrada) catch {};
        w.interface.flush() catch {};
        child.stdin.?.close(io);
        child.stdin = null;
    }

    // Deadline absoluto (no `.duration`, que es solo por inactividad).
    const to_rel: Io.Timeout = .{ .duration = .{ .raw = Io.Duration.fromMilliseconds(@as(i64, timeout_ms)), .clock = .awake } };
    const to: Io.Timeout = to_rel.toDeadline(io);
    const t0 = Io.Timestamp.now(io, .awake).toMilliseconds();

    var mrb: Io.File.MultiReader.Buffer(2) = undefined;
    var mr: Io.File.MultiReader = undefined;
    mr.init(gpa, io, mrb.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer mr.deinit();

    var timed_out = false;
    var term: ?std.process.Child.Term = null;
    while (true) {
        if (Io.Timestamp.now(io, .awake).toMilliseconds() - t0 >= @as(i64, timeout_ms)) {
            timed_out = true;
            break;
        }
        mr.fill(64, to) catch |e| switch (e) {
            error.EndOfStream => break,
            error.Timeout => {
                timed_out = true;
                break;
            },
            else => |x| return x,
        };
    }
    // Une el vigia ANTES de child.wait (en Windows el handle se cierra ahi).
    proc.unirVigia(vigia);
    if (killed.load(.acquire)) timed_out = true;
    if (timed_out) {
        if (en_job) {
            job.terminar();
        } else if (pid) |p| {
            _ = proc.matarArbol(p, 0);
        }
        child.kill(io);
    } else {
        try mr.checkAnyError();
        term = try child.wait(io);
    }

    const raw_o = try mr.toOwnedSlice(0);
    const raw_e = try mr.toOwnedSlice(1);
    defer gpa.free(raw_o);
    defer gpa.free(raw_e);
    const so = try gpa.dupe(u8, raw_o);
    errdefer gpa.free(so);
    const se = try gpa.dupe(u8, std.mem.trim(u8, raw_e, " \t\r\n"));
    return .{
        .stdout = so,
        .stderr = se,
        .exit = if (term) |t| exitDe(t) else null,
        .timed_out = timed_out,
    };
}

fn exitDe(term: std.process.Child.Term) u8 {
    return switch (term) {
        .exited => |c| c,
        .signal => |s| @min(255, 128 + @backingInt(s)),
        .stopped => |s| @min(255, 128 + @backingInt(s)),
        .unknown => 127,
    };
}
