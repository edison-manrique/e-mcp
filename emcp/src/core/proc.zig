// Utilidades de procesos del SO para matar el arbol completo en timeout.
// Windows: Job Object (atomico) y Toolhelp (fallback).
// Unix: el hijo se lanza como lider de su propio grupo (pgid=0 en el
// spawn), asi matarArbol hace kill(-pid) y alcanza a todo el arbol.

const std = @import("std");
const builtin = @import("builtin");

// Solo se usa bajo `if (builtin.os.tag == .windows)`; en otros SO queda vacío.
const wos = if (builtin.os.tag == .windows) std.os.windows else struct {};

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
    extern "kernel32" fn SetInformationJobObject(hJob: HANDLE, infoClass: c_int, info: *const anyopaque, len: DWORD) callconv(.winapi) BOOL;

    // Estructuras de `SetInformationJobObject` (Win32).
    const LARGE = i64;
    const SIZE_T = usize;
    const ULONG_PTR = usize;
    const JOBOBJECT_BASIC_LIMIT_INFORMATION = extern struct {
        PerProcessUserTimeLimit: LARGE,
        PerJobUserTimeLimit: LARGE,
        LimitFlags: DWORD,
        MinimumWorkingSetSize: SIZE_T,
        MaximumWorkingSetSize: SIZE_T,
        ActiveProcessLimit: DWORD,
        Affinity: ULONG_PTR,
        PriorityClass: DWORD,
        SchedulingClass: DWORD,
    };
    const IO_COUNTERS = extern struct {
        ReadOperationCount: u64,
        WriteOperationCount: u64,
        OtherOperationCount: u64,
        ReadTransferCount: u64,
        WriteTransferCount: u64,
        OtherTransferCount: u64,
    };
    const JOBOBJECT_EXTENDED_LIMIT_INFORMATION = extern struct {
        BasicLimitInformation: JOBOBJECT_BASIC_LIMIT_INFORMATION,
        IoInfo: IO_COUNTERS,
        ProcessMemoryLimit: SIZE_T,
        JobMemoryLimit: SIZE_T,
        PeakProcessMemoryUsed: SIZE_T,
        PeakJobMemoryUsed: SIZE_T,
    };
    const JobObjectExtendedLimitInformation: c_int = 9;
    const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: DWORD = 0x2000;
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

// Mata el proceso y sus descendientes (best-effort).
pub fn matarArbol(pid: u32, prof: u8) bool {
    if (builtin.os.tag != .windows) {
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
                _ = matarArbol(pe.th32ProcessID, prof + 1);
            }
            if (win.Process32Next(snap, &pe) == 0) break;
        }
    }
    return matar(pid);
}

// ---------- Job Object (Windows): tree-kill atomico ----------
pub const Job = struct {
    h: ?*anyopaque = null,

    pub fn init() Job {
        if (builtin.os.tag != .windows) return .{};
        const h = win.CreateJobObjectW(null, null) orelse return .{};
        // KILL_ON_JOB_CLOSE: al morir el proceso (o al cerrar el handle, que es
        // lo que hace `deinit`) el SO mata TODO el arbol. Asi un nieto que
        // retiene los pipes heredados (node/python/powershell) no deja al
        // servidor esperando EOF indefinidamente.
        var info: win.JOBOBJECT_EXTENDED_LIMIT_INFORMATION = std.mem.zeroes(win.JOBOBJECT_EXTENDED_LIMIT_INFORMATION);
        info.BasicLimitInformation.LimitFlags = win.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (win.SetInformationJobObject(h, win.JobObjectExtendedLimitInformation, &info, @sizeOf(win.JOBOBJECT_EXTENDED_LIMIT_INFORMATION)) == 0) {
            _ = win.CloseHandle(h);
            return .{};
        }
        return .{ .h = h };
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
        }
        return false;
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

// ---------- Vigia anti-cuelgue (estilo mcp-runner) ----------
//
// Hilo que espera al hijo y, al vencer `timeout_ms`, termina TODO su arbol.
// Sirve para dos cosas que el bucle de lectura por deadline no cubre por si
// solo:
//   1. romper una escritura bloqueada en el stdin del hijo sin lector
//      (al morir el arbol el pipe se cierra y la escritura falla),
//   2. devolver el control en cuanto el hijo directo sale aunque un nieto
//      siga reteniendo los pipes (sin esto habria que agotar el deadline).
// En Windows se apoya en el handle del proceso + Job Object (atomico); en
// Unix no se usa (el hijo es lider de su grupo y el deadline absoluto del
// bucle de lectura acota la espera). Debe unirse ANTES de `child.wait`.
pub fn lanzarVigia(handle: ?*anyopaque, job: Job, timeout_ms: u32, killed: *std.atomic.Value(bool)) ?std.Thread {
    if (builtin.os.tag != .windows) return null;
    const h = handle orelse return null;
    return std.Thread.spawn(.{}, vigiaWindows, .{ h, job, timeout_ms, killed }) catch null;
}

pub fn unirVigia(t: ?std.Thread) void {
    if (t) |x| x.join();
}

fn vigiaWindows(handle: *anyopaque, job: Job, timeout_ms: u32, killed: *std.atomic.Value(bool)) void {
    // LARGE_INTEGER negativo = intervalo relativo en unidades de 100 ns.
    const interval: wos.LARGE_INTEGER = -@as(i64, @intCast(timeout_ms)) * 10_000;
    const status = wos.ntdll.NtWaitForSingleObject(handle, .FALSE, &interval);
    const expiro = status == wos.NTSTATUS.TIMEOUT;
    if (expiro) killed.store(true, .release);
    if (job.activo()) {
        // Termina el arbol completo: tambien cuando el hijo salio solo, para
        // reapear descendientes que mantienen los pipes abiertos.
        job.terminar();
    } else if (expiro) {
        _ = wos.ntdll.NtTerminateProcess(handle, @fromBackingInt(@intCast(1)));
    }
}

test "Job inactivo es no-op seguro (Unix y Windows)" {
    var j = Job.init();
    if (builtin.os.tag != .windows) {
        try std.testing.expect(!j.activo());
        try std.testing.expect(!j.asignar(1234));
    }
    j.terminar();
    j.deinit();
    try std.testing.expect(!j.activo());
}
