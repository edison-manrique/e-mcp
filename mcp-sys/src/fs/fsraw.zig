// Apertura en modo APPEND REAL: O_APPEND (POSIX) / FILE_APPEND_DATA (Windows).
// El propio SO coloca cada escritura al final ACTUAL del archivo, asi que dos
// escritores concurrentes -- cooperen con nosotros o no -- no se pisan. Es la
// unica forma de evitar "lost updates" frente a procesos EXTERNOS (un lock
// normal solo protege a quien respeta el lock: es advisory).
//
// Aqui solo vive lo que la abstraccion `Io` no expone (el flag de append).
// La escritura en si usa `Io.File.writeStreamingAll` (que hace write()/
// WriteFile sin posicion explicita, por lo que respeta O_APPEND).

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

// Abre `path` para anexar, creandolo si no existe. Cerrar con `close(io)`.
pub fn openAppend(path: []const u8) !Io.File {
    if (builtin.os.tag == .windows) {
        return winimpl.openAppend(path);
    } else {
        const fd = try std.posix.openat(std.posix.AT.FDCWD, path, .{
            .ACCMODE = .WRONLY,
            .CREAT = true,
            .APPEND = true,
        }, 0o644);
        return .{ .handle = fd, .flags = .{ .nonblocking = false } };
    }
}

// Anexa `data` (cada write cae al EOF actual). Devuelve los bytes escritos.
pub fn appendAll(f: Io.File, io: Io, data: []const u8) !usize {
    if (data.len == 0) return 0;
    try f.writeStreamingAll(io, data);
    return data.len;
}

// Lee / limpia el atributo de solo-lectura de `path`.
// Windows: para poder reemplazar un archivo read-only via rename. Otros SO: no-op
// (POSIX permite reemplazar un archivo 0444 en carpeta escribible).
pub fn esReadonly(path: []const u8) bool {
    if (builtin.os.tag == .windows) {
        return winimpl.esReadonly(path);
    } else {
        return false;
    }
}

pub fn setReadonly(path: []const u8, ro: bool) void {
    if (builtin.os.tag == .windows) winimpl.setReadonly(path, ro);
}

// ---------- Windows ----------

const FILE_APPEND_DATA: u32 = 0x0004;
const FILE_ATTRIBUTE_READONLY: u32 = 0x0001;
const FILE_ATTRIBUTE_NORMAL: u32 = 0x00000080;
const FILE_SHARE_ALL: u32 = 0x0007; // READ | WRITE | DELETE
const OPEN_ALWAYS: u32 = 0x00000004;
const INVALID_FILE_ATTRIBUTES: u32 = 0xFFFFFFFF;

const winimpl = if (builtin.os.tag == .windows) struct {
    const w = std.os.windows;

    extern "kernel32" fn CreateFileW(
        lpFileName: [*:0]const u16,
        dwDesiredAccess: u32,
        dwShareMode: u32,
        lpSecurityAttributes: ?*anyopaque,
        dwCreationDisposition: u32,
        dwFlagsAndAttributes: u32,
        hTemplateFile: ?w.HANDLE,
    ) callconv(.winapi) w.HANDLE;

    extern "kernel32" fn GetFileAttributesW(lpFileName: [*:0]const u16) callconv(.winapi) u32;

    extern "kernel32" fn SetFileAttributesW(lpFileName: [*:0]const u16, dwFileAttributes: u32) callconv(.winapi) c_int;

    const WinOpenError = error{ AccessDenied, FileNotFound, FileBusy, NoSpaceLeft, Unexpected };

    fn mapWin(err: w.Win32Error) WinOpenError {
        return switch (err) {
            .ACCESS_DENIED => error.AccessDenied,
            .FILE_NOT_FOUND, .PATH_NOT_FOUND => error.FileNotFound,
            .SHARING_VIOLATION => error.FileBusy,
            .DISK_FULL, .HANDLE_DISK_FULL => error.NoSpaceLeft,
            else => error.Unexpected,
        };
    }

    // UTF-8 -> WTF-16LE con NUL final. Usa WTF-8 (permite surrogados sueltos).
    fn pathWide(path: []const u8, buf: *[w.PATH_MAX_WIDE]u16) ![:0]const u16 {
        const n = try std.unicode.wtf8ToWtf16Le(buf, path);
        buf[n] = 0;
        return buf[0..n :0];
    }

    fn openAppend(path: []const u8) !Io.File {
        var wbuf: [w.PATH_MAX_WIDE]u16 = undefined;
        const wz = try pathWide(path, &wbuf);
        // FILE_APPEND_DATA (sin FILE_WRITE_DATA => el write anexa, no pisa).
        const h = CreateFileW(
            wz.ptr,
            FILE_APPEND_DATA,
            FILE_SHARE_ALL,
            null,
            OPEN_ALWAYS,
            FILE_ATTRIBUTE_NORMAL,
            null,
        );
        if (h == w.INVALID_HANDLE_VALUE) return mapWin(w.GetLastError());
        return .{ .handle = h, .flags = .{ .nonblocking = false } };
    }

    fn attrs(path: []const u8) ?u32 {
        var wbuf: [w.PATH_MAX_WIDE]u16 = undefined;
        const wz = pathWide(path, &wbuf) catch return null;
        const a = GetFileAttributesW(wz.ptr);
        if (a == INVALID_FILE_ATTRIBUTES) return null;
        return a;
    }

    fn esReadonly(path: []const u8) bool {
        const a = attrs(path) orelse return false;
        return (a & FILE_ATTRIBUTE_READONLY) != 0;
    }

    fn setReadonly(path: []const u8, ro: bool) void {
        const a = attrs(path) orelse return;
        const na = if (ro) a | FILE_ATTRIBUTE_READONLY else a & ~FILE_ATTRIBUTE_READONLY;
        if (na == a) return;
        var wbuf: [w.PATH_MAX_WIDE]u16 = undefined;
        const wz = pathWide(path, &wbuf) catch return;
        _ = SetFileAttributesW(wz.ptr, na);
    }
} else struct {};

// ---------- Tests ----------

test "openAppend escribe al final (crea si no existe) (tmpdir)" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var pbuf: [512]u8 = undefined;
    const p = try std.fmt.bufPrint(&pbuf, ".zig-cache/tmp/{s}/ap.txt", .{tmp.sub_path[0..]});

    // Crea si no existe.
    {
        var f = try openAppend(p);
        defer f.close(io);
        _ = try appendAll(f, io, "uno");
    }
    // Anexa al final (no reescribe).
    {
        var f = try openAppend(p);
        defer f.close(io);
        _ = try appendAll(f, io, "-dos");
    }
    var buf: [64]u8 = undefined;
    var rf = try std.Io.Dir.cwd().openFile(io, p, .{});
    defer rf.close(io);
    const s = try rf.readPositionalAll(io, &buf, 0);
    try t.expectEqualStrings("uno-dos", buf[0..s]);

    // Varias aperturas acumulan, no pisan.
    var i: usize = 0;
    while (i < 5) : (i += 1) {
        var f = try openAppend(p);
        defer f.close(io);
        _ = try appendAll(f, io, "x");
    }
    var rf2 = try std.Io.Dir.cwd().openFile(io, p, .{});
    defer rf2.close(io);
    const s2 = try rf2.readPositionalAll(io, &buf, 0);
    try t.expectEqualStrings("uno-dosxxxxx", buf[0..s2]);
}
