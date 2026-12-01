const std = @import("std");

// Servidor MCP de sistema ("sys"): control del SO en Zig.
// Ver src/main.zig para el contrato worker (MCP por stdio sin
// args, CLI efimero con args) y src/*/ para la logica (core, cli,
// mcp, fs, exec, regex).
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Modo de optimizacion (por defecto: fast)") orelse .fast;

    const proto_mod = b.createModule(.{
        .root_source_file = b.path("../shared/proto.zig"),
        .target = target,
    });

    // Logica reutilizable como modulo (puerta: src/root.zig).
    const mod = b.addModule("mcp_sys", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .imports = &.{.{ .name = "proto", .module = proto_mod }},
    });

    // Ejecutable del servidor MCP (entrada: src/main.zig).
    const exe = b.addExecutable(.{
        // Nombre corto que usa el orquestador: `sys`.
        .name = "mcp-sys",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = optimize != .debug,
            .imports = &.{
                .{ .name = "mcp_sys", .module = mod },
                .{ .name = "proto", .module = proto_mod },
            },
        }),
    });

    const inst = b.addInstallArtifact(exe, .{ .pdb_dir = .disabled });
    b.getInstallStep().dependOn(&inst.step);

    const run_step = b.step("run", "Run the app");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);

    // Verificacion de compilacion cruzada a Linux (sin ejecutar): las
    // ramas Unix de proc/job solo se analizan con ese target, asi que sin
    // esto una regresion en Unix pasa desapercibida compilando en Windows.
    const linux_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .gnu,
    });
    const linux_mod = b.addModule("mcp_sys_linux", .{
        .root_source_file = b.path("src/root.zig"),
        .target = linux_target,
    });
    const linux_exe = b.addExecutable(.{
        .name = "mcp-sys",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = linux_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "mcp_sys", .module = linux_mod },
            },
        }),
    });
    const linux_tests = b.addTest(.{ .root_module = linux_mod });
    const linux_step = b.step("linux", "Compila (sin ejecutar) para x86_64-linux-gnu");
    linux_step.dependOn(&linux_exe.step);
    linux_step.dependOn(&linux_tests.step);

    // Cross-compila a x86_64-linux-musl (Alpine). Igual que linux: sin
    // esto, las ramas Unix solo se analizan al compilar para Linux.
    const musl_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .musl,
    });
    const musl_mod = b.addModule("mcp_sys_musl", .{
        .root_source_file = b.path("src/root.zig"),
        .target = musl_target,
    });
    const musl_exe = b.addExecutable(.{
        .name = "mcp-sys",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = musl_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "mcp_sys", .module = musl_mod },
            },
        }),
    });
    const musl_tests = b.addTest(.{ .root_module = musl_mod });
    const musl_step = b.step("musl", "Compila (sin ejecutar) para x86_64-linux-musl");
    musl_step.dependOn(&musl_exe.step);
    musl_step.dependOn(&musl_tests.step);

    // Pruebas Unix del CLI: en Windows via WSL (Alpine/musl) con el binario
    // musl; en Linux/macOS nativo. El harness vive en tests/unix.sh.
    const unix_step = b.step("unix", "Pruebas Unix del CLI (Alpine/musl en WSL, o nativo)");
    if (@import("builtin").os.tag == .windows) {
        const u = b.addSystemCommand(&.{ "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File" });
        u.addFileArg(b.path("tests/unix-wsl.ps1"));
        u.addArg("-Bin");
        u.addFileArg(musl_exe.getEmittedBin());
        u.step.dependOn(&musl_exe.step);
        unix_step.dependOn(&u.step);
    } else {
        const u = b.addSystemCommand(&.{"sh"});
        u.addFileArg(b.path("tests/unix.sh"));
        u.addFileArg(exe.getEmittedBin());
        u.step.dependOn(b.getInstallStep());
        unix_step.dependOn(&u.step);
    }

    // Pruebas end-to-end de la CLI contra el binario instalado.
    // Solo en Windows (el harness usa CIM, Job Objects, etc.).
    const e2e_step = b.step("e2e", "Pruebas end-to-end de la CLI (Windows)");
    if (@import("builtin").os.tag == .windows) {
        const e2e = b.addSystemCommand(&.{ "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File" });
        e2e.addFileArg(b.path("tests/e2e.ps1"));
        e2e.addArg("-Bin");
        e2e.addFileArg(exe.getEmittedBin());
        e2e.step.dependOn(b.getInstallStep());
        e2e_step.dependOn(&e2e.step);

        // Pruebas de concurrencia (muchos procesos `sys` a la vez).
        const conc = b.addSystemCommand(&.{ "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File" });
        conc.addFileArg(b.path("tests/concurrency.ps1"));
        conc.addArg("-Bin");
        conc.addFileArg(exe.getEmittedBin());
        conc.step.dependOn(b.getInstallStep());
        const conc_step = b.step("conc", "Pruebas de concurrencia de la CLI (Windows)");
        conc_step.dependOn(&conc.step);

        // Casos de uso reales (flujos de agente) + rutas de error/guards.
        const uc = b.addSystemCommand(&.{ "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File" });
        uc.addFileArg(b.path("tests/usecases.ps1"));
        uc.addArg("-Bin");
        uc.addFileArg(exe.getEmittedBin());
        uc.step.dependOn(b.getInstallStep());
        const uc_step = b.step("usecases", "Casos de uso reales de la CLI (Windows)");
        uc_step.dependOn(&uc.step);

        // Todo en uno: unit + e2e + concurrencia + casos de uso.
        const check_step = b.step("check", "Corre test + e2e + conc + usecases + compila Linux (Windows)");
        check_step.dependOn(&run_mod_tests.step);
        check_step.dependOn(&run_exe_tests.step);
        check_step.dependOn(&e2e.step);
        check_step.dependOn(&conc.step);
        check_step.dependOn(&uc.step);
        check_step.dependOn(&linux_exe.step);
        check_step.dependOn(&linux_tests.step);
        check_step.dependOn(&musl_exe.step);
        check_step.dependOn(&musl_tests.step);
    }
}
