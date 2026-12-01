const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const proto = @import("protocol.zig");
const registro = @import("registro.zig");
const ayuda = @import("ayuda.zig");
const win = std.os.windows;

// Limite defensivo: el std de Zig 0.16 usa un buffer de pila fijo de 32767
// wchars en sliceToPrefixedFileW y no valida la longitud; un path mas largo
// desborda (UB en ReleaseFast, panic en Debug) antes de que podamos reaccionar.
const max_path_len = 4096;

fn readTextFile(io: Io, gpa: std.mem.Allocator, path: []const u8) ![]u8 {
    if (path.len == 0) return error.RutaVacia;
    if (path.len > max_path_len) return error.RutaDemasiadoLarga;
    return std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(4 * 1024 * 1024));
}

// --- Job Objects (kernel32) -------------------------------------------------
// Sin un Job Object no se puede matar el árbol de procesos: si un descendiente
// hereda los pipes de stdout/stderr, matar solo al hijo directo deja esos
// handles abiertos y la lectura de los pipes nunca ve EOF (el runner se cuelga).

/// `JOBOBJECT_BASIC_LIMIT_INFORMATION` (Win32).
const JobBasicLimitInfo = extern struct {
    PerProcessUserTimeLimit: win.LARGE_INTEGER,
    PerJobUserTimeLimit: win.LARGE_INTEGER,
    LimitFlags: win.DWORD,
    MinimumWorkingSetSize: win.SIZE_T,
    MaximumWorkingSetSize: win.SIZE_T,
    ActiveProcessLimit: win.DWORD,
    Affinity: win.ULONG_PTR,
    PriorityClass: win.DWORD,
    SchedulingClass: win.DWORD,
};

/// `IO_COUNTERS` (Win32).
const JobIoCounters = extern struct {
    ReadOperationCount: u64,
    WriteOperationCount: u64,
    OtherOperationCount: u64,
    ReadTransferCount: u64,
    WriteTransferCount: u64,
    OtherTransferCount: u64,
};

/// `JOBOBJECT_EXTENDED_LIMIT_INFORMATION` (Win32).
const JobExtendedLimitInfo = extern struct {
    BasicLimitInformation: JobBasicLimitInfo,
    IoInfo: JobIoCounters,
    ProcessMemoryLimit: win.SIZE_T,
    JobMemoryLimit: win.SIZE_T,
    PeakProcessMemoryUsed: win.SIZE_T,
    PeakJobMemoryUsed: win.SIZE_T,
};

const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: win.DWORD = 0x2000;
const JobObjectExtendedLimitInformation: i32 = 9;

extern "kernel32" fn CreateJobObjectW(attrs: ?*anyopaque, name: ?[*:0]const u16) callconv(.winapi) ?win.HANDLE;
extern "kernel32" fn SetInformationJobObject(job: win.HANDLE, class: i32, info: *const anyopaque, len: u32) callconv(.winapi) i32;
extern "kernel32" fn AssignProcessToJobObject(job: win.HANDLE, process: win.HANDLE) callconv(.winapi) i32;
extern "kernel32" fn TerminateJobObject(job: win.HANDLE, exit_code: u32) callconv(.winapi) i32;

/// Salida de un proceso ejecutado con límite de tiempo propio.
/// `stdout`/`stderr` son propiedad del llamador.
const ProcOut = struct {
    stdout: []u8,
    stderr: []u8,
    exit_code: i64,
    timed_out: bool,
    too_long: bool,
};

/// Crea un Job Object con `KILL_ON_JOB_CLOSE` y asigna `process` a él, para
/// poder terminar todo el árbol de procesos (hijo + descendientes). Devuelve
/// `null` si no se pudo crear/asignar (se sigue matando al hijo directo).
fn createKillOnCloseJob(process: win.HANDLE) ?win.HANDLE {
    const job = CreateJobObjectW(null, null) orelse return null;
    var info: JobExtendedLimitInfo = std.mem.zeroes(JobExtendedLimitInfo);
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info, @sizeOf(JobExtendedLimitInfo)) == 0) {
        win.CloseHandle(job);
        return null;
    }
    if (AssignProcessToJobObject(job, process) == 0) {
        win.CloseHandle(job);
        return null;
    }
    return job;
}

/// Watchdog de Windows: espera la señalización del handle del proceso con el
/// deadline pedido y después termina TODO el árbol (Job Object) o, si no hay
/// job, el proceso directo. Matar el árbol es imprescindible: cierra los pipes
/// heredados por los descendientes y así la lectura llega a EOF.
/// Usa solo ntdll/kernel32, sin `Io`.
/// Debe unirse (join) ANTES de `child.wait`, para no tocar el handle ya cerrado.
fn watchdogWindows(handle: win.HANDLE, job: ?win.HANDLE, timeout_ms: u32, killed: *std.atomic.Value(bool)) void {
    // LARGE_INTEGER negativo = intervalo relativo en unidades de 100 ns.
    const interval: win.LARGE_INTEGER = -@as(i64, @intCast(timeout_ms)) * 10_000;
    const status = win.ntdll.NtWaitForSingleObject(handle, .FALSE, &interval);
    const timed_out = status == win.NTSTATUS.TIMEOUT;
    if (timed_out) killed.store(true, .release);
    if (job) |j| {
        // Termina el árbol completo: también cuando el hijo salió solo, para
        // reapear descendientes que mantienen los pipes abiertos.
        _ = TerminateJobObject(j, 1);
    } else if (timed_out) {
        _ = win.ntdll.NtTerminateProcess(handle, @fromBackingInt(@intCast(1)));
    }
}

fn terminateWindows(handle: win.HANDLE) void {
    _ = win.ntdll.NtTerminateProcess(handle, @fromBackingInt(@intCast(1)));
}

fn emptySlice(gpa: std.mem.Allocator) ![]u8 {
    return gpa.alloc(u8, 0);
}

/// Ejecuta `argv` capturando stdout/stderr con un límite de bytes duro y un
/// timeout real (que mata el proceso). No usa `std.process.run` porque su
/// `timeout` no interrumpe la lectura bloqueante de pipes en Windows.
fn runProc(io: Io, gpa: std.mem.Allocator, argv: []const []const u8, timeout_ms: u32, hard_cap: usize) !ProcOut {
    const effective: u32 = if (timeout_ms == 0) 5000 else timeout_ms;

    if (builtin.os.tag != .windows) {
        const res = std.process.run(gpa, io, .{
            .argv = argv,
            .stdout_limit = .limited(hard_cap),
            .stderr_limit = .limited(hard_cap),
            .timeout = .{ .duration = .{
                .raw = .{ .nanoseconds = @as(i96, effective) * std.time.ns_per_ms },
                .clock = .awake,
            } },
        }) catch |e| return switch (e) {
            error.StreamTooLong => .{ .stdout = try emptySlice(gpa), .stderr = try emptySlice(gpa), .exit_code = -1, .timed_out = false, .too_long = true },
            error.Timeout => .{ .stdout = try emptySlice(gpa), .stderr = try emptySlice(gpa), .exit_code = -1, .timed_out = true, .too_long = false },
            else => e,
        };
        return .{
            .stdout = res.stdout,
            .stderr = res.stderr,
            .exit_code = if (res.term == .exited) res.term.exited else -1,
            .timed_out = false,
            .too_long = false,
        };
    }

    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
        .create_no_window = true,
    });

    // Job Object (KILL_ON_JOB_CLOSE) para poder terminar todo el árbol.
    var job: ?win.HANDLE = null;
    if (child.id) |h| job = createKillOnCloseJob(h);

    var killed = std.atomic.Value(bool).init(false);
    var watchdog: ?std.Thread = null;
    if (child.id) |h| {
        watchdog = std.Thread.spawn(.{}, watchdogWindows, .{ h, job, effective, &killed }) catch null;
    }

    var mr_buffer: Io.File.MultiReader.Buffer(2) = undefined;
    var mr: Io.File.MultiReader = undefined;
    Io.File.MultiReader.init(&mr, gpa, io, mr_buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });

    var too_long = false;
    var read_err: ?anyerror = null;
    while (mr.fill(64, .none)) |_| {
        if (mr.reader(0).buffered().len > hard_cap or mr.reader(1).buffered().len > hard_cap) {
            too_long = true;
            break;
        }
    } else |err| switch (err) {
        error.EndOfStream => {},
        else => |e| read_err = e,
    }

    if (too_long or read_err != null) {
        if (child.id) |h| terminateWindows(h);
    }

    if (watchdog) |t| t.join();

    var exit_code: i64 = -1;
    if (child.id != null) {
        const term = child.wait(io) catch std.process.Child.Term{ .unknown = 0 };
        if (term == .exited) exit_code = term.exited;
    }
    if (job) |j| win.CloseHandle(j);

    const stdout = mr.toOwnedSlice(0) catch |e| {
        mr.deinit();
        return e;
    };
    const stderr = mr.toOwnedSlice(1) catch |e| {
        gpa.free(stdout);
        mr.deinit();
        return e;
    };
    mr.deinit();

    if (read_err) |e| {
        gpa.free(stdout);
        gpa.free(stderr);
        return e;
    }

    return .{
        .stdout = stdout,
        .stderr = stderr,
        .exit_code = exit_code,
        .timed_out = killed.load(.acquire),
        .too_long = too_long,
    };
}

/// Compila ejecutando `argv`. Devuelve `null` si salió con 0; en caso contrario
/// devuelve un mensaje de error (propiedad del llamador).
fn runCompile(io: Io, gpa: std.mem.Allocator, argv: []const []const u8, timeout_ms: u32) ?[]u8 {
    const out = runProc(io, gpa, argv, timeout_ms, 1024 * 1024) catch |e| {
        return std.fmt.allocPrint(gpa, "spawn error: {s}", .{@errorName(e)}) catch null;
    };
    gpa.free(out.stdout);
    if (out.timed_out) {
        gpa.free(out.stderr);
        return std.fmt.allocPrint(gpa, "compile timed out after {d} ms", .{timeout_ms}) catch null;
    }
    if (out.too_long) {
        gpa.free(out.stderr);
        return std.fmt.allocPrint(gpa, "compiler output too large", .{}) catch null;
    }
    if (out.exit_code != 0) return out.stderr;
    gpa.free(out.stderr);
    return null;
}

/// Borra en `ramdisk` todos los archivos de una ejecución identificados por el
/// prefijo único `bin_<run_id>.` / `code_<run_id>.`. Incluye los binarios,
/// el código fuente y los archivos intermedios que dejan los compiladores
/// (p. ej. los `.pdb` y `.rcgu.o` de rustc), que de otro modo llenarían el disco.
fn cleanupRunFiles(io: Io, ramdisk: []const u8, run_id: []const u8) void {
    var dir = std.Io.Dir.openDirAbsolute(io, ramdisk, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var bin_prefix_buf: [80]u8 = undefined;
    var src_prefix_buf: [80]u8 = undefined;
    const bin_prefix = std.fmt.bufPrint(&bin_prefix_buf, "bin_{s}.", .{run_id}) catch return;
    const src_prefix = std.fmt.bufPrint(&src_prefix_buf, "code_{s}.", .{run_id}) catch return;
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != .file) continue;
        if (std.mem.startsWith(u8, entry.name, bin_prefix) or std.mem.startsWith(u8, entry.name, src_prefix)) {
            std.Io.Dir.deleteFile(dir, io, entry.name) catch {};
        }
    }
}

/// Recorta `s` a lo sumo `max` bytes sin partir una secuencia UTF-8 multibyte
/// (retrocede hasta el byte inicial de la secuencia).
fn truncateUtf8(s: []const u8, max: usize) []const u8 {
    if (max >= s.len) return s;
    var end = max;
    while (end > 0 and (s[end] & 0xC0) == 0x80) end -= 1;
    return s[0..end];
}

/// Escapa como cadena JSON. Además de las comillas/backslash y los saltos de
/// línea, escapa cualquier carácter de control (< 0x20) y cualquier byte que no
/// forme parte de una secuencia UTF-8 válida. Sin esto, la salida de un programa
/// (binaria o con control chars) genera JSON inválido.
fn escapeJson(s: []const u8, buf: *std.ArrayList(u8), gpa: std.mem.Allocator) !void {
    const hex = "0123456789abcdef";
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        switch (c) {
            '"' => {
                try buf.appendSlice(gpa, "\\\"");
                i += 1;
            },
            '\\' => {
                try buf.appendSlice(gpa, "\\\\");
                i += 1;
            },
            '\n' => {
                try buf.appendSlice(gpa, "\\n");
                i += 1;
            },
            '\r' => {
                try buf.appendSlice(gpa, "\\r");
                i += 1;
            },
            '\t' => {
                try buf.appendSlice(gpa, "\\t");
                i += 1;
            },
            0x08 => {
                try buf.appendSlice(gpa, "\\b");
                i += 1;
            },
            0x0c => {
                try buf.appendSlice(gpa, "\\f");
                i += 1;
            },
            0x00...0x07, 0x0b, 0x0e...0x1f => {
                try buf.appendSlice(gpa, "\\u00");
                try buf.append(gpa, hex[c >> 4]);
                try buf.append(gpa, hex[c & 0xf]);
                i += 1;
            },
            else => {
                if (c < 0x80) {
                    try buf.append(gpa, c);
                    i += 1;
                    continue;
                }
                const len = std.unicode.utf8ByteSequenceLength(c) catch 0;
                if (len != 0 and i + len <= s.len) {
                    if (std.unicode.utf8Decode(s[i .. i + len])) |_| {
                        try buf.appendSlice(gpa, s[i .. i + len]);
                        i += len;
                        continue;
                    } else |_| {}
                }
                // Byte no-UTF8: preservarlo como \u00XX (Latin-1).
                try buf.appendSlice(gpa, "\\u00");
                try buf.append(gpa, hex[c >> 4]);
                try buf.append(gpa, hex[c & 0xf]);
                i += 1;
            },
        }
    }
}

fn hasCompiler(io: Io, gpa: std.mem.Allocator, name: []const u8) bool {
    const argv: []const []const u8 = if (std.mem.eql(u8, name, "zig"))
        &.{ "zig", "version" }
    else if (builtin.os.tag == .windows)
        &.{ "where", name }
    else
        &.{ "which", name };
    const out = runProc(io, gpa, argv, 20000, 4096) catch return false;
    defer gpa.free(out.stdout);
    defer gpa.free(out.stderr);
    return !out.timed_out and out.exit_code == 0;
}

fn runCode(io: Io, gpa: std.mem.Allocator, code: []const u8, lang: []const u8, ramdisk: []const u8, src_override: ?[]const u8, max_bytes: usize, timeout_ms: u32) ![]u8 {
    const effective_timeout: u32 = if (timeout_ms == 0) 5000 else timeout_ms;
    // Compilar puede tardar más que ejecutar (p. ej. Zig tarda ~4 s en frío).
    // Damos un suelo al timeout de compilación para evitar fallos espurios;
    // la ejecución sí queda limitada por `effective_timeout`.
    const compile_timeout: u32 = @max(effective_timeout, 15000);

    // Normaliza el idioma (case-insensitive): "Rust" == "rust".
    var lang_buf: [24]u8 = undefined;
    const lang_lc: []const u8 = blk: {
        if (lang.len > lang_buf.len) break :blk lang;
        for (lang, 0..) |c, i| lang_buf[i] = std.ascii.toLower(c);
        break :blk lang_buf[0..lang.len];
    };

    std.Io.Dir.createDirAbsolute(io, ramdisk, .default_dir) catch |e| switch (e) {
        error.PathAlreadyExists => {},
        else => return e,
    };

    const ts = @as(u64, @intCast(std.Io.Clock.awake.now(io).toNanoseconds()));
    // id único por ejecución (timestamp + aleatorio) para evitar colisiones y
    // poder borrar también los archivos intermedios de los compiladores.
    var rnd_buf: [8]u8 = undefined;
    std.Io.random(io, &rnd_buf);
    const run_id = try std.fmt.allocPrint(gpa, "{d}_{x}", .{ ts, std.mem.readInt(u64, &rnd_buf, .little) });
    defer gpa.free(run_id);
    defer cleanupRunFiles(io, ramdisk, run_id);
    const ext = if (std.mem.eql(u8, lang_lc, "zig")) "zig" else if (std.mem.eql(u8, lang_lc, "rust")) "rs" else if (std.mem.eql(u8, lang_lc, "c")) "c" else if (std.mem.eql(u8, lang_lc, "cpp") or std.mem.eql(u8, lang_lc, "c++")) "cpp" else if (std.mem.eql(u8, lang_lc, "python") or std.mem.eql(u8, lang_lc, "py")) "py" else if (std.mem.eql(u8, lang_lc, "ts") or std.mem.eql(u8, lang_lc, "typescript")) "ts" else if (std.mem.eql(u8, lang_lc, "js") or std.mem.eql(u8, lang_lc, "javascript")) "js" else "txt";
    const src_name = try std.fmt.allocPrint(gpa, "code_{s}.{s}", .{ run_id, ext });
    defer gpa.free(src_name);
    const bin_name = try std.fmt.allocPrint(gpa, "bin_{s}.exe", .{run_id});
    defer gpa.free(bin_name);
    var src_path = try std.fs.path.join(gpa, &.{ ramdisk, src_name });
    defer gpa.free(src_path);
    const bin_path = try std.fs.path.join(gpa, &.{ ramdisk, bin_name });
    defer gpa.free(bin_path);

    if (src_override) |p| {
        gpa.free(src_path);
        src_path = try gpa.dupe(u8, p);
    } else {
        const f = try std.Io.Dir.cwd().createFile(io, src_path, .{});
        defer f.close(io);
        try f.writeStreamingAll(io, code);
    }

    const is_zig = std.mem.eql(u8, lang_lc, "zig");
    const is_rust = std.mem.eql(u8, lang_lc, "rust");
    const is_c = std.mem.eql(u8, lang_lc, "c");
    const is_cpp = std.mem.eql(u8, lang_lc, "cpp") or std.mem.eql(u8, lang_lc, "c++");
    const is_python = std.mem.eql(u8, lang_lc, "python") or std.mem.eql(u8, lang_lc, "py");
    const is_ts = std.mem.eql(u8, lang_lc, "ts") or std.mem.eql(u8, lang_lc, "typescript");
    const is_js = std.mem.eql(u8, lang_lc, "js") or std.mem.eql(u8, lang_lc, "javascript");

    var compile_ok = true;
    var compile_stderr: []u8 = try gpa.alloc(u8, 0);

    if (is_python) {
        if (!hasCompiler(io, gpa, "python")) {
            compile_ok = false;
            compile_stderr = try gpa.dupe(u8, "python not found");
        }
    } else if (is_ts or is_js) {
        if (!hasCompiler(io, gpa, "bun")) {
            compile_ok = false;
            compile_stderr = try gpa.dupe(u8, "bun not found");
        }
    } else if (is_zig) {
        if (!hasCompiler(io, gpa, "zig")) {
            compile_ok = false;
            compile_stderr = try gpa.dupe(u8, "zig not found");
        }
    } else if (is_rust) {
        if (!hasCompiler(io, gpa, "rustc")) {
            compile_ok = false;
            compile_stderr = try gpa.dupe(u8, "rustc not found");
        }
    } else if (is_c) {
        if (!hasCompiler(io, gpa, "gcc") and !hasCompiler(io, gpa, "clang")) {
            compile_ok = false;
            compile_stderr = try gpa.dupe(u8, "gcc/clang not found");
        }
    } else if (is_cpp) {
        if (!hasCompiler(io, gpa, "g++") and !hasCompiler(io, gpa, "clang++")) {
            compile_ok = false;
            compile_stderr = try gpa.dupe(u8, "g++/clang++ not found");
        }
    } else {
        compile_ok = false;
        compile_stderr = try gpa.dupe(u8, "unsupported lang");
    }

    if (!compile_ok) {
        const r = try buildResult(gpa, "", compile_stderr, -1);
        gpa.free(compile_stderr);
        return r;
    }

    if (is_zig) {
        const emit_arg = try std.fmt.allocPrint(gpa, "-femit-bin={s}", .{bin_path});
        defer gpa.free(emit_arg);
        const argv = [_][]const u8{ "zig", "build-exe", src_path, emit_arg, "-O", "ReleaseFast", "-fstrip" };
        if (runCompile(io, gpa, &argv, compile_timeout)) |msg| {
            compile_ok = false;
            compile_stderr = msg;
        }
    } else if (is_rust) {
        const argv = [_][]const u8{ "rustc", src_path, "-o", bin_path, "-C", "opt-level=3", "-C", "debuginfo=0", "-C", "strip=symbols" };
        if (runCompile(io, gpa, &argv, compile_timeout)) |msg| {
            compile_ok = false;
            compile_stderr = msg;
        }
    } else if (is_c) {
        const cc = if (hasCompiler(io, gpa, "gcc")) "gcc" else "clang";
        const argv = [_][]const u8{ cc, src_path, "-o", bin_path, "-O3" };
        if (runCompile(io, gpa, &argv, compile_timeout)) |msg| {
            compile_ok = false;
            compile_stderr = msg;
        }
    } else if (is_cpp) {
        const cxx = if (hasCompiler(io, gpa, "g++")) "g++" else "clang++";
        const argv = [_][]const u8{ cxx, src_path, "-o", bin_path, "-O3", "-std=c++17" };
        if (runCompile(io, gpa, &argv, compile_timeout)) |msg| {
            compile_ok = false;
            compile_stderr = msg;
        }
    }

    if (!compile_ok) {
        const r = try buildResult(gpa, "", compile_stderr, -1);
        gpa.free(compile_stderr);
        return r;
    }

    const run_argv: []const []const u8 = if (is_python)
        &.{ "python", src_path }
    else if (is_ts or is_js)
        &.{ "bun", "run", src_path }
    else
        &.{bin_path};

    const out = runProc(io, gpa, run_argv, effective_timeout, 1024 * 1024) catch |e| {
        const msg = try std.fmt.allocPrint(gpa, "run error: {s}", .{@errorName(e)});
        defer gpa.free(msg);
        const r = try buildResult(gpa, "", msg, -1);
        gpa.free(compile_stderr);
        return r;
    };

    if (out.timed_out or out.too_long) {
        gpa.free(out.stdout);
        gpa.free(out.stderr);
        const msg = if (out.timed_out) "run error: Timeout" else "run error: StreamTooLong";
        const r = try buildResult(gpa, "", msg, -1);
        gpa.free(compile_stderr);
        return r;
    }

    const out_slice = if (max_bytes > 0 and max_bytes < out.stdout.len) truncateUtf8(out.stdout, max_bytes) else out.stdout;
    const err_slice = if (max_bytes > 0 and max_bytes < out.stderr.len) truncateUtf8(out.stderr, max_bytes) else out.stderr;
    const r = try buildResult(gpa, out_slice, err_slice, out.exit_code);
    gpa.free(out.stdout);
    gpa.free(out.stderr);
    gpa.free(compile_stderr);
    return r;
}

fn buildResult(gpa: std.mem.Allocator, stdout: []const u8, stderr: []const u8, exit_code: i64) ![]u8 {
    var buf = std.ArrayList(u8).empty;
    errdefer buf.deinit(gpa);
    try buf.appendSlice(gpa, "{\"stdout\":\"");
    try escapeJson(stdout, &buf, gpa);
    try buf.appendSlice(gpa, "\",\"stderr\":\"");
    try escapeJson(stderr, &buf, gpa);
    try buf.appendSlice(gpa, "\",\"exit\":");
    var t: [64]u8 = undefined;
    const s = try std.fmt.bufPrint(&t, "{d}", .{exit_code});
    try buf.appendSlice(gpa, s);
    try buf.append(gpa, '}');
    return buf.toOwnedSlice(gpa);
}

// Manifiesto de `--registro`: fuente unica en `registro.zig` (ver DEVELOPER.md §3).
const MANIFIESTO = registro.MANIFIESTO;

const FLAGS = [_][]const u8{
    "--help", "--help-topic", "--version",    "--code", "--lang", "--ramdisk",
    "--file", "--max-bytes",  "--timeout-ms",
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    if (args.len > 1 and std.mem.eql(u8, args[1], "--registro")) {
        var rbuf: [1024]u8 = undefined;
        var rw: Io.File.Writer = .initStreaming(.stdout(), io, &rbuf);
        try rw.interface.writeAll(MANIFIESTO);
        try rw.interface.writeAll("\n");
        try rw.interface.flush();
        return;
    }
    if (args.len > 1) {
        var code: []const u8 = "";
        var lang: []const u8 = "rust";
        var ramdisk: []const u8 = "R:\\runner";
        var file_path: []const u8 = "";
        var max_bytes: usize = 0;
        var timeout_ms: u32 = 0;
        var do_help = false;
        var help_topic: ?[]const u8 = null;
        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            const a = args[i];
            if (std.mem.eql(u8, a, "--code")) {
                i += 1;
                if (i >= args.len) std.process.exit(2);
                code = args[i];
            } else if (std.mem.eql(u8, a, "--lang")) {
                i += 1;
                if (i >= args.len) std.process.exit(2);
                lang = args[i];
            } else if (std.mem.eql(u8, a, "--ramdisk")) {
                i += 1;
                if (i >= args.len) std.process.exit(2);
                ramdisk = args[i];
            } else if (std.mem.eql(u8, a, "--file")) {
                i += 1;
                if (i >= args.len) std.process.exit(2);
                file_path = args[i];
            } else if (std.mem.eql(u8, a, "--max-bytes")) {
                i += 1;
                if (i >= args.len) std.process.exit(2);
                max_bytes = std.fmt.parseUnsigned(usize, args[i], 10) catch {
                    std.process.exit(2);
                };
            } else if (std.mem.eql(u8, a, "--timeout-ms")) {
                i += 1;
                if (i >= args.len) std.process.exit(2);
                timeout_ms = std.fmt.parseUnsigned(u32, args[i], 10) catch {
                    std.process.exit(2);
                };
            } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h") or std.mem.eql(u8, a, "help")) {
                if (i + 1 < args.len and args[i + 1].len > 0 and args[i + 1][0] != '-') {
                    if (ayuda.topicMd(args[i + 1]) != null) {
                        help_topic = args[i + 1];
                        i += 1;
                        continue;
                    }
                }
                do_help = true;
            } else if (std.mem.eql(u8, a, "--version") or std.mem.eql(u8, a, "-V")) {
                var vbuf: [256]u8 = undefined;
                var vw: Io.File.Writer = .initStreaming(.stdout(), io, &vbuf);
                try vw.interface.print("{s} {s}\n", .{ registro.NOMBRE, registro.VERSION });
                try vw.interface.flush();
                return;
            } else if (std.mem.eql(u8, a, "--help-topic")) {
                i += 1;
                if (i >= args.len) {
                    var ebuf: [256]u8 = undefined;
                    var ew: Io.File.Writer = .initStreaming(.stderr(), io, &ebuf);
                    try ew.interface.writeAll("Error: falta valor para --help-topic\n");
                    try ew.interface.flush();
                    std.process.exit(2);
                }
                help_topic = args[i];
            } else {
                var ebuf: [512]u8 = undefined;
                var ew: Io.File.Writer = .initStreaming(.stderr(), io, &ebuf);
                try ew.interface.print("Error: argumento desconocido: {s}\n", .{a});
                if (ayuda.sugerir(a, FLAGS[0..])) |s| try ew.interface.print("¿Quisiste decir {s}?\n", .{s});
                try ew.interface.writeAll("Usa `mcp-runner --help` para ver las opciones.\n");
                try ew.interface.flush();
                std.process.exit(2);
            }
        }
        if (help_topic) |t| {
            const md = ayuda.topicMd(t) orelse {
                var ebuf: [512]u8 = undefined;
                var ew: Io.File.Writer = .initStreaming(.stderr(), io, &ebuf);
                try ew.interface.print("Error: tema desconocido: {s} (temas: {s})\n", .{ t, ayuda.TOPICS });
                try ew.interface.flush();
                std.process.exit(2);
            };
            var hbuf: [4096]u8 = undefined;
            var hw: Io.File.Writer = .initStreaming(.stdout(), io, &hbuf);
            try hw.interface.writeAll(md);
            try hw.interface.writeAll("\n");
            try hw.interface.flush();
            return;
        }
        if (do_help) {
            var hbuf: [4096]u8 = undefined;
            var hw: Io.File.Writer = .initStreaming(.stdout(), io, &hbuf);
            try hw.interface.writeAll(ayuda.USAGE_CLI);
            try hw.interface.writeAll("\n");
            try hw.interface.flush();
            return;
        }
        if (code.len == 0 and file_path.len > 0) {
            const content = readTextFile(io, gpa, file_path) catch |e| {
                var err_buf: [256]u8 = undefined;
                var err_w: Io.File.Writer = .initStreaming(.stderr(), io, &err_buf);
                try err_w.interface.print("Error: {s}\n", .{@errorName(e)});
                try err_w.interface.flush();
                std.process.exit(2);
            };
            code = content;
            // infer lang
            if (std.mem.eql(u8, lang, "rust") and (std.mem.endsWith(u8, file_path, ".zig") or std.mem.endsWith(u8, file_path, ".py") or std.mem.endsWith(u8, file_path, ".ts") or std.mem.endsWith(u8, file_path, ".js") or std.mem.endsWith(u8, file_path, ".c") or std.mem.endsWith(u8, file_path, ".cpp"))) {
                if (std.mem.endsWith(u8, file_path, ".zig")) lang = "zig" else if (std.mem.endsWith(u8, file_path, ".py")) lang = "python" else if (std.mem.endsWith(u8, file_path, ".ts")) lang = "ts" else if (std.mem.endsWith(u8, file_path, ".js")) lang = "js" else if (std.mem.endsWith(u8, file_path, ".c")) lang = "c" else if (std.mem.endsWith(u8, file_path, ".cpp")) lang = "cpp";
            }
        }
        if (code.len == 0) {
            var err_buf: [256]u8 = undefined;
            var err_w: Io.File.Writer = .initStreaming(.stderr(), io, &err_buf);
            try err_w.interface.writeAll("Error: --code or --file required\n");
            try err_w.interface.flush();
            std.process.exit(2);
        }
        const txt = runCode(io, gpa, code, lang, ramdisk, if (file_path.len > 0) file_path else null, max_bytes, timeout_ms) catch |e| {
            var err_buf: [256]u8 = undefined;
            var err_w: Io.File.Writer = .initStreaming(.stderr(), io, &err_buf);
            try err_w.interface.print("Error: {s}\n", .{@errorName(e)});
            try err_w.interface.flush();
            std.process.exit(2);
        };
        defer gpa.free(txt);
        var out_buf: [65536]u8 = undefined;
        var out_w: Io.File.Writer = .initStreaming(.stdout(), io, &out_buf);
        try out_w.interface.writeAll(txt);
        try out_w.interface.writeAll("\n");
        try out_w.interface.flush();
        return;
    }

    // MCP stdio
    var stdin_buf: [65536]u8 = undefined;
    var stdin_reader: Io.File.Reader = .initStreaming(.stdin(), io, &stdin_buf);
    const in: *Io.Reader = &stdin_reader.interface;
    var stdout_buf: [65536]u8 = undefined;
    var stdout_writer: Io.File.Writer = .initStreaming(.stdout(), io, &stdout_buf);
    var out: *Io.Writer = &stdout_writer.interface;

    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(gpa);
    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(gpa);
    while (true) {
        line.clearRetainingCapacity();
        const got = readLine(in, gpa, &line) catch break;
        if (!got) {
            if (msg.items.len > 0) {
                const t = std.mem.trim(u8, msg.items, " \t\r\n");
                if (t.len > 0) try dispatch(t, io, out, gpa);
            }
            break;
        }
        var l: []const u8 = line.items;
        if (l.len > 0 and l[l.len - 1] == '\r') l = l[0 .. l.len - 1];
        if (l.len == 0 and msg.items.len == 0) continue;
        try msg.appendSlice(gpa, l);
        try msg.append(gpa, '\n');
        const trimmed = std.mem.trim(u8, msg.items, " \t\r\n");
        if (trimmed.len == 0) {
            msg.clearRetainingCapacity();
            continue;
        }
        if (!proto.bracesBalanced(trimmed)) {
            const solo = std.mem.trim(u8, l, " \t");
            if (solo.len > 0 and proto.parsesAsObject(solo, gpa)) {
                msg.clearRetainingCapacity();
                try dispatch(solo, io, out, gpa);
            }
            continue;
        }
        try dispatch(trimmed, io, out, gpa);
        msg.clearRetainingCapacity();
    }
    out.flush() catch {};
}

/// Lee una línea completa (sin el '\n', que se descarta) en `out`, sin límite
/// de tamaño. Devuelve `false` sólo al llegar a EOF sin más datos. Soporta
/// mensajes MCP mayores que el buffer fijo del reader.
fn readLine(in: *Io.Reader, gpa: std.mem.Allocator, out: *std.ArrayList(u8)) !bool {
    var aw: std.Io.Writer.Allocating = .fromArrayList(gpa, out);
    defer out.* = aw.toArrayList();
    const n = in.streamDelimiterEnding(&aw.writer, '\n') catch |err| switch (err) {
        error.ReadFailed => return error.ReadFailed,
        error.WriteFailed => return error.OutOfMemory,
    };
    const buffered = in.buffered();
    if (buffered.len > 0 and buffered[0] == '\n') {
        in.toss(1);
        return true;
    }
    return n > 0;
}

fn dispatch(raw: []const u8, io: Io, out: *Io.Writer, gpa: std.mem.Allocator) !void {
    // Flush por respuesta: el pool persistente lee linea a linea sin EOF.
    defer out.flush() catch {};
    var parsed = std.json.parseFromSlice(std.json.Value, gpa, raw, .{}) catch {
        try proto.sendJsonError(out, null, -32700, "Parse error");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        try proto.sendJsonError(out, null, -32700, "Parse error");
        return;
    }
    const obj = parsed.value.object;
    const m = obj.get("method") orelse return;
    if (m != .string) return;
    const method = m.string;
    const id_opt = obj.get("id");
    if (method.len >= 14 and std.mem.eql(u8, method[0..@min(method.len, 14)], "notifications/")) return;
    if (std.mem.eql(u8, method, "initialize")) {
        // Contrato (DEVELOPER.md §2): eco de `params.protocolVersion`; si falta,
        // se responde la versión estándar.
        var pv: []const u8 = "2024-11-05";
        if (obj.get("params")) |p| {
            if (p == .object) {
                if (p.object.get("protocolVersion")) |v| {
                    if (v == .string and v.string.len > 0) pv = v.string;
                }
            }
        }
        var rbuf = std.ArrayList(u8).empty;
        defer rbuf.deinit(gpa);
        try rbuf.appendSlice(gpa, "{\"protocolVersion\":\"");
        try escapeJson(pv, &rbuf, gpa);
        try rbuf.appendSlice(gpa, "\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"" ++ registro.SERVIDOR ++ "\",\"version\":\"" ++ registro.VERSION ++ "\"}}");
        try proto.sendResult(out, id_opt, rbuf.items);
        return;
    }
    if (std.mem.eql(u8, method, "ping")) {
        try proto.sendResult(out, id_opt, "{}");
        return;
    }
    if (std.mem.eql(u8, method, "tools/list")) {
        try sendToolsList(out, id_opt);
        return;
    }
    if (std.mem.eql(u8, method, "tools/call")) {
        const id = id_opt orelse return;
        const params = obj.get("params");
        var tool_name: []const u8 = "";
        var args: ?std.json.Value = null;
        if (params != null and params.? == .object) {
            const p = params.?.object;
            if (p.get("name")) |n| if (n == .string) {
                tool_name = n.string;
            };
            if (p.get("arguments")) |a| if (a == .object) {
                args = a;
            };
        }
        if (std.mem.eql(u8, tool_name, "run_code")) {
            const code_arg = proto.argStr(args, "code", "");
            var lang = proto.argStr(args, "lang", "");
            const ramdisk = proto.argStr(args, "ramdisk", "R:\\runner");
            const file_path = proto.argStr(args, "file", "");
            var max_bytes: usize = 0;
            var timeout_ms: u32 = 0;
            if (args) |a| {
                if (a == .object) {
                    if (a.object.get("max_bytes")) |v| {
                        if (v == .integer and v.integer >= 0) max_bytes = @intCast(v.integer);
                    }
                    if (a.object.get("timeout_ms")) |v| {
                        if (v == .integer and v.integer >= 0) timeout_ms = @intCast(v.integer);
                    }
                }
            }
            var code: []const u8 = code_arg;
            var owned = false;
            if (code.len == 0 and file_path.len > 0) {
                const content = readTextFile(io, gpa, file_path) catch |e| {
                    try proto.sendToolError(out, id, @errorName(e));
                    return;
                };
                code = content;
                owned = true;
                if (lang.len == 0) {
                    if (std.mem.endsWith(u8, file_path, ".zig")) lang = "zig" else if (std.mem.endsWith(u8, file_path, ".rs")) lang = "rust" else if (std.mem.endsWith(u8, file_path, ".c")) lang = "c" else if (std.mem.endsWith(u8, file_path, ".cpp") or std.mem.endsWith(u8, file_path, ".cc")) lang = "cpp" else if (std.mem.endsWith(u8, file_path, ".py")) lang = "python" else if (std.mem.endsWith(u8, file_path, ".ts")) lang = "ts" else if (std.mem.endsWith(u8, file_path, ".js")) lang = "js" else lang = "rust";
                }
            }
            if (code.len == 0) {
                try proto.sendToolError(out, id, "Invalid params: code o file obligatorio.");
                return;
            }
            if (lang.len == 0) lang = "rust";
            const txt = runCode(io, gpa, code, lang, ramdisk, if (file_path.len > 0) file_path else null, max_bytes, timeout_ms) catch |e| {
                if (owned) gpa.free(code);
                try proto.sendToolError(out, id, @errorName(e));
                return;
            };
            if (owned) gpa.free(code);
            defer gpa.free(txt);
            try proto.sendToolText(out, id, txt);
            return;
        }
        if (std.mem.eql(u8, tool_name, registro.AYUDA)) {
            const topic = proto.argStr(args, "topic", "all");
            const md = ayuda.topicMd(topic) orelse {
                try proto.sendToolError(out, id, "Invalid params: topic debe ser all|run_code.");
                return;
            };
            try proto.sendToolText(out, id, md);
            return;
        }
        try proto.sendToolError(out, id, "Herramienta desconocida.");
        return;
    }
    try proto.sendJsonError(out, id_opt, -32601, "Method not found");
}

fn sendToolsList(out: *Io.Writer, id: ?std.json.Value) !void {
    if (id == null) return;
    try out.writeAll("{\"jsonrpc\":\"2.0\",\"id\":");
    try proto.writeId(out, id);
    try out.writeAll(",\"result\":{\"tools\":[");
    // Nombres y schemas: fuente unica en `registro.zig`.
    for (registro.HERRAMIENTAS, 0..) |h, i| {
        if (i > 0) try out.writeAll(",");
        try out.writeAll(h.json);
    }
    try out.writeAll("]}}\n");
    try out.flush();
}
