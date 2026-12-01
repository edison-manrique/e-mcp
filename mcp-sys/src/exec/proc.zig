// Utilidades de procesos del SO (compartidas por exec y job).
// Windows: árbol completo vía Job Object (atómico) y Toolhelp (fallback).
// Unix: el hijo se lanza como líder de su propio grupo (pgid=0 en el
// spawn), así matarArbol hace kill(-pid) y alcanza a todo el árbol.

const std = @import("std");
const builtin = @import("builtin");

const win = if (builtin.os.tag == .windows) struct {
    const HANDLE = std.os.windows.HANDLE;
    const DWORD = u32;
    const BOOL = c_int;
    const PROCESS_TERMINATE: DWORD = 0x0001;
    const PROCESS_SET_QUOTA: DWORD = 0x0100;
    const TH32CS_SNAPPROCESS: DWORD = 0x00000002;
    const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(std.math.maxInt(usize));
    const PROCESSENTRY32 = extern struct {
        dwSize: DWORD,
        cntUsage: DWORD,
        th32ProcessID: DWORD,
        th32DefaultHeapID: usize,
        th32ModuleID: DWORD,
        cntThreads: DWORD,
        th32ParentProcessID: DWORD,
        pcPriClassBase: c_long,
        dwFlags: DWORD,
        szExeFile: [260]u8,
    };
    extern "kernel32" fn GetProcessId(hProcess: HANDLE) callconv(.winapi) DWORD;
    extern "kernel32" fn OpenProcess(dwDesiredAccess: DWORD, bInheritHandle: BOOL, dwProcessId: DWORD) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn TerminateProcess(hProcess: HANDLE, uExitCode: c_uint) callconv(.winapi) BOOL;
    extern "kernel32" fn CloseHandle(hObject: HANDLE) callconv(.winapi) BOOL;
    extern "kernel32" fn CreateToolhelp32Snapshot(dwFlags: DWORD, th32ProcessID: DWORD) callconv(.winapi) HANDLE;
    extern "kernel32" fn Process32First(hSnapshot: HANDLE, lppe: *PROCESSENTRY32) callconv(.winapi) BOOL;
    extern "kernel32" fn Process32Next(hSnapshot: HANDLE, lppe: *PROCESSENTRY32) callconv(.winapi) BOOL;
    extern "kernel32" fn CreateJobObjectW(lpJobAttributes: ?*anyopaque, lpName: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn AssignProcessToJobObject(hJob: HANDLE, hProcess: HANDLE) callconv(.winapi) BOOL;
    extern "kernel32" fn TerminateJobObject(hJob: HANDLE, uExitCode: c_uint) callconv(.winapi) BOOL;
} else struct {};

// pid del proceso hijo (Windows: del handle; Unix: del id).
pub fn pidDe(child: *std.process.Child) ?u32 {
    if (builtin.os.tag == .windows) {
        const h = child.id orelse return null;
        const pid = win.GetProcessId(h);
        if (pid == 0) return null;
        return pid;
    }
    const pid: std.posix.pid_t = child.id orelse return null;
    if (pid <= 0) return null;
    return @intCast(pid);
}

pub fn matar(pid: u32) bool {
    if (builtin.os.tag == .windows) {
        const h = win.OpenProcess(win.PROCESS_TERMINATE, 0, pid) orelse return false;
        defer _ = win.CloseHandle(h);
        return win.TerminateProcess(h, 1) != 0;
    }
    std.posix.kill(@intCast(pid), std.posix.SIG.KILL) catch return false;
    return true;
}

// Mata el proceso y sus descendientes. Windows: Job Object (atómico) o
// Toolhelp (recursivo sin tope: mata cada hijo al recorrer el snapshot;
// un array fijo dejaría vivos a los hijos 65+). Unix: el hijo es líder
// de su grupo (pgid=0 en el spawn), así kill(-pid) mata todo el árbol.
// OJO (Windows): reuso de PID entre el chequeo y el kill podría alcanzar
// a otro proceso (ventana mínima; como taskkill).
pub fn matarArbol(pid: u32, prof: u8) bool {
    if (builtin.os.tag != .windows) {
        // kill(-pid) alcanza a sh + todos sus descendientes. Si el grupo
        // no existe (p.ej. el hijo ya murió), cae al kill directo.
        const p: i32 = @intCast(pid);
        std.posix.kill(-p, std.posix.SIG.KILL) catch {
            std.posix.kill(p, std.posix.SIG.KILL) catch return false;
        };
        return true;
    }
    if (prof > 16) return matar(pid);
    const snap = win.CreateToolhelp32Snapshot(win.TH32CS_SNAPPROCESS, 0);
    if (snap == win.INVALID_HANDLE_VALUE) return matar(pid);
    defer _ = win.CloseHandle(snap);
    var pe: win.PROCESSENTRY32 = undefined;
    pe.dwSize = @sizeOf(win.PROCESSENTRY32);
    if (win.Process32First(snap, &pe) != 0) {
        while (true) {
            if (pe.th32ParentProcessID == pid and pe.th32ProcessID != pid) {
                _ = matarArbol(pe.th32ProcessID, prof + 1); // best-effort
            }
            if (win.Process32Next(snap, &pe) == 0) break;
        }
    }
    return matar(pid);
}

// ---------- Job Object (Windows): tree-kill atómico ----------
// Más fiable que Toolhelp: el SO mata TODO el grupo sin ventana de
// reuso de PID. `exec` lo crea, asigna el hijo y, solo en timeout,
// llama `terminar()`. Si `asignar()` falla (p.ej. el server ya corre
// dentro de un job sin breakaway), el llamador cae a `matarArbol`.
pub const Job = struct {
    h: ?*anyopaque = null,

    pub fn init() Job {
        if (builtin.os.tag != .windows) return .{};
        return .{ .h = win.CreateJobObjectW(null, null) };
    }

    pub fn activo(self: Job) bool {
        return self.h != null;
    }

    pub fn asignar(self: Job, pid: u32) bool {
        if (builtin.os.tag == .windows) {
            const j = self.h orelse return false;
            const hp = win.OpenProcess(win.PROCESS_SET_QUOTA | win.PROCESS_TERMINATE, 0, pid) orelse return false;
            defer _ = win.CloseHandle(hp);
            return win.AssignProcessToJobObject(j, hp) != 0;
        } else {
            return false;
        }
    }

    pub fn terminar(self: Job) void {
        if (builtin.os.tag == .windows) {
            if (self.h) |j| _ = win.TerminateJobObject(j, 1);
        }
    }

    pub fn deinit(self: *Job) void {
        if (builtin.os.tag == .windows) {
            if (self.h) |j| _ = win.CloseHandle(j);
        }
        self.h = null;
    }
};

test "matarArbol no revienta con pid inexistente" {
    // No requiere Windows real: en Unix delega en kill(-pid) y kill(pid).
    // pid en rango i32 (pid_t) e inexistente, para no desbordar el cast.
    _ = matarArbol(0x7FFF_FFFE, 0);
}

test "Job inactivo es no-op seguro (Unix y Windows)" {
    var j = Job.init();
    if (builtin.os.tag != .windows) {
        try std.testing.expect(!j.activo());
        try std.testing.expect(!j.asignar(1234));
    }
    j.terminar(); // no debe reventar
    j.deinit();
    try std.testing.expect(!j.activo());
}
