// Ejecucion EFIMERA de un worker: se abre, se ejecuta y se cierra.
// Drena stdout+stderr en paralelo (MultiReader) y en timeout mata el
// arbol completo, devolviendo lo capturado. Sin shell: el argv se pasa
// directo al .exe del worker.

const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");
const proc = @import("proc.zig");

// Red de seguridad del reenvio de `tools/call`: 125 s = 120 s (maximo de
// `sys exec`) + 5 s de colchon para que el worker alcance a devolver su salida
// antes de que dispare el watchdog. Para mas, usa `job`.
// El handshake de registro usa 30 s aparte.
pub const TIMEOUT_MS: u32 = 125000;

pub const Result = struct {
    exit: ?u8, // null si timed_out
    stdout: []u8, // dueño: gpa (recortado)
    stderr: []u8, // dueño: gpa (recortado)
    timed_out: bool,
};

// Corre `argv` (argv[0] = ruta del worker) y devuelve su salida.
pub fn correr(gpa: std.mem.Allocator, io: Io, argv: []const []const u8, timeout_ms: u32) !Result {
    const is_win = builtin.os.tag == .windows;
    var child = try std.process.spawn(io, .{
        .argv = argv,
        // Unix: nuevo grupo de procesos (lider = hijo) para kill(-pid).
        .pgid = if (is_win) null else 0,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    });
    defer child.kill(io);
    // Job Object (Windows) con KILL_ON_JOB_CLOSE: matar TODO el arbol
    // (hijo + nietos) de forma atomica. Best-effort: si falla, se usa Toolhelp.
    var job = proc.Job.init();
    defer job.deinit();
    const pid = proc.pidDe(&child);
    const en_job = if (pid) |p| job.asignar(p) else false;
    // Vigia (Windows): termina el arbol al vencer el deadline y devuelve el
    // control en cuanto el hijo sale aunque un nieto retenga los pipes.
    var killed = std.atomic.Value(bool).init(false);
    const vigia = if (comptime builtin.os.tag == .windows)
        proc.lanzarVigia(child.id, job, timeout_ms, &killed)
    else
        null;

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
    const so = try gpa.dupe(u8, std.mem.trim(u8, raw_o, " \t\r\n"));
    errdefer gpa.free(so);
    const se = try gpa.dupe(u8, std.mem.trim(u8, raw_e, " \t\r\n"));
    return .{
        .exit = if (term) |t| exitDe(t) else null,
        .stdout = so,
        .stderr = se,
        .timed_out = timed_out,
    };
}

// Codigo de salida portable (POSIX: 128+señal).
fn exitDe(term: std.process.Child.Term) u8 {
    return switch (term) {
        .exited => |c| c,
        .signal => |s| @min(255, 128 + @backingInt(s)),
        .stopped => |s| @min(255, 128 + @backingInt(s)),
        .unknown => 127,
    };
}

test "correr ejecuta un exe trivial (host)" {
    // En Windows/Unix el argv es distinto; se prueba solo el camino
    // basico usando la shell del sistema para asegurar el drenaje.
    const t = std.testing;
    const is_win = builtin.os.tag == .windows;
    const argv: []const []const u8 = if (is_win) &.{ "cmd.exe", "/C", "echo hola" } else &.{ "/bin/sh", "-c", "echo hola" };
    const gpa = t.allocator;
    const r = try correr(gpa, t.io, argv, 5000);
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    try t.expect(!r.timed_out);
    try t.expectEqual(@as(?u8, 0), r.exit);
    try t.expect(std.mem.indexOf(u8, r.stdout, "hola") != null);
}

test "correr corta por timeout y mata el arbol (host)" {
    // Un comando que tarda mucho debe cortarse al vencer el timeout (matando
    // el arbol hijo+nietos), NO quedarse colgado ni esperar al final.
    const t = std.testing;
    const is_win = builtin.os.tag == .windows;
    // `ping -n 30` dura ~30 s; con timeout de 700 ms debe volver ya.
    const argv: []const []const u8 = if (is_win)
        &.{ "cmd.exe", "/C", "ping -n 30 127.0.0.1 >NUL" }
    else
        &.{ "/bin/sh", "-c", "sleep 30" };
    const gpa = t.allocator;
    const t0 = Io.Timestamp.now(t.io, .awake).toMilliseconds();
    const r = try correr(gpa, t.io, argv, 700);
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    const dt = Io.Timestamp.now(t.io, .awake).toMilliseconds() - t0;
    try t.expect(r.timed_out);
    try t.expect(dt < 15000); // no espero los ~30 s
    try t.expectEqual(@as(?u8, null), r.exit);
}
