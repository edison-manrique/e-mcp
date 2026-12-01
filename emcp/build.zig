const std = @import("std");

// Servidor MCP "emcp": orquestador 100% dinamico. No tiene herramientas
// integradas: expone los MCPs registrados en mcps/index.json (mas 3 meta-tools
// de registro). Ver src/main.zig para el contrato y src/*/ para la logica.
//
// Para firmar/verificar el registro se usa la libreria secp256k1 del proyecto
// hermano mcp-crypto (raiz: ../mcp-crypto/secp256k1-fast/root.zig), importada
// como modulo `secp`. La clave del creador verificado se embebe en el binario
// (opcion de build `-Dcreador`).
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // ReleaseFast POR DEFECTO: `standardOptimizeOption(.{})` devuelve Debug
    // salvo `-Doptimize`/`--release`. El orquestador parsea JSON en cada
    // llamada, asi que la velocidad pesa mas que el tamano.
    //   zig build -> ReleaseFast | --release=small -> ReleaseSmall | -Doptimize=Debug -> Debug
    const release_opt: std.builtin.OptimizeMode = switch (b.release_mode) {
        .off, .any, .fast => .ReleaseFast,
        .safe => .ReleaseSafe,
        .small => .ReleaseSmall,
    };
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Modo de optimizacion (por defecto: ReleaseFast)") orelse release_opt;

    // Clave publica secp256k1 del creador verificado (x-only 64 hex o
    // comprimida 66 hex). Solo se registran MCPs cuya firma provenga de esta
    // clave. Se embebe en el binario; se puede cambiar sin tocar el codigo.
    const creador = b.option(
        []const u8,
        "creador",
        "Clave publica secp256k1 (hex) del creador de MCPs verificado",
    ) orelse "02ac39257cf4cc242c64b1fbf777082626abfd447dccd42010f209daec783cf9ff";
    const opts = b.addOptions();
    opts.addOption([]const u8, "creador_pubkey", creador);
    const opts_mod = opts.createModule();

    // Libreria secp256k1 (proyecto hermano mcp-crypto).
    const secp_mod = b.createModule(.{
        .root_source_file = b.path("../mcp-crypto/secp256k1-fast/root.zig"),
        .target = target,
    });

    // Logica reutilizable como modulo (puerta: src/root.zig).
    const mod = b.addModule("emcp", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
    });
    mod.addImport("secp", secp_mod);
    mod.addImport("build_opts", opts_mod);

    // Ejecutable del servidor MCP (entrada: src/main.zig).
    const exe = b.addExecutable(.{
        // Nombre que usa opencode en `command`: `emcp`.
        .name = "emcp",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "secp", .module = secp_mod },
                .{ .name = "build_opts", .module = opts_mod },
            },
        }),
    });

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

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
    // ramas Unix de run/proc solo se analizan con ese target.
    const linux_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .gnu,
    });
    const linux_secp = b.createModule(.{
        .root_source_file = b.path("../mcp-crypto/secp256k1-fast/root.zig"),
        .target = linux_target,
    });
    const linux_mod = b.addModule("emcp_linux", .{
        .root_source_file = b.path("src/root.zig"),
        .target = linux_target,
    });
    linux_mod.addImport("secp", linux_secp);
    linux_mod.addImport("build_opts", opts_mod);
    const linux_exe = b.addExecutable(.{
        .name = "emcp",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = linux_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "secp", .module = linux_secp },
                .{ .name = "build_opts", .module = opts_mod },
            },
        }),
    });
    const linux_tests = b.addTest(.{ .root_module = linux_mod });
    const linux_step = b.step("linux", "Compila (sin ejecutar) para x86_64-linux-gnu");
    linux_step.dependOn(&linux_exe.step);
    linux_step.dependOn(&linux_tests.step);

    // Cross-compila a x86_64-linux-musl (Alpine).
    const musl_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .musl,
    });
    const musl_secp = b.createModule(.{
        .root_source_file = b.path("../mcp-crypto/secp256k1-fast/root.zig"),
        .target = musl_target,
    });
    const musl_mod = b.addModule("emcp_musl", .{
        .root_source_file = b.path("src/root.zig"),
        .target = musl_target,
    });
    musl_mod.addImport("secp", musl_secp);
    musl_mod.addImport("build_opts", opts_mod);
    const musl_exe = b.addExecutable(.{
        .name = "emcp",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = musl_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "secp", .module = musl_secp },
                .{ .name = "build_opts", .module = opts_mod },
            },
        }),
    });
    const musl_tests = b.addTest(.{ .root_module = musl_mod });
    const musl_step = b.step("musl", "Compila (sin ejecutar) para x86_64-linux-musl");
    musl_step.dependOn(&musl_exe.step);
    musl_step.dependOn(&musl_tests.step);

    // Todo en uno.
    const check_step = b.step("check", "Corre test + compila Linux/musl");
    check_step.dependOn(&run_mod_tests.step);
    check_step.dependOn(&run_exe_tests.step);
    check_step.dependOn(&linux_exe.step);
    check_step.dependOn(&linux_tests.step);
    check_step.dependOn(&musl_exe.step);
    check_step.dependOn(&musl_tests.step);
}
