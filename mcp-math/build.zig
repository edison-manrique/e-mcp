const std = @import("std");

// Aunque esta funcion parece imperativa, no compila directamente.
// Lo que hace es describir el grafo de compilacion (`b`), que luego
// ejecuta un corredor externo. Las funciones de `std.Build` forman un
// lenguaje para declarar pasos y dependencias entre ellos: asi el
// corredor puede paralelizar el trabajo y la cache sabe cuando un
// paso no necesita repetirse.
pub fn build(b: *std.Build) void {
    // Plataforma destino. Quien ejecute `zig build` puede elegirla con
    // `-Dtarget=...`. Aqui no restringimos nada: se acepta cualquier
    // plataforma y por defecto se compila para la maquina actual.
    const target = b.standardTargetOptions(.{});
    // ReleaseFast POR DEFECTO (motor de calculo: la velocidad manda).
    // `standardOptimizeOption` daria Debug salvo `-Doptimize`/`--release`.
    //   zig build -> ReleaseFast | --release=safe -> ReleaseSafe | -Doptimize=Debug -> Debug
    const release_opt: std.builtin.OptimizeMode = switch (b.release_mode) {
        .off, .any, .fast => .ReleaseFast,
        .safe => .ReleaseSafe,
        .small => .ReleaseSmall,
    };
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Modo de optimizacion (por defecto: ReleaseFast)") orelse release_opt;
    // Tambien puedes definir tus propias opciones con `b.option()`.
    // Todas se listan con `zig build --help`.

    // Modulo con la logica reutilizable (puerta: `src/root.zig`).
    // Mas abajo se usa en un ejecutable de pruebas, y para eso
    // necesita tener una plataforma definida.
    const mod = b.addModule("mcp_math", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
    });

    // Ejecutable del motor MCP. Necesita un modulo raiz con `main`;
    // separamos la logica (modulo de arriba) de la entrada del
    // programa (main.zig).
    const exe = b.addExecutable(.{
        // Nombre del comando final: `math` (o `math.exe` en Windows).
        .name = "math",
        .root_module = b.createModule(.{
            // Modulo privado del paquete (no se expone a consumidores).
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                // Nombre para `@import("mcp_math")` en el codigo.
                .{ .name = "mcp_math", .module = mod },
            },
        }),
    });

    // Instala el ejecutable en el prefijo (`zig-out/`, cambiable con
    // `--prefix` o `-p`) al correr `zig build`.
    b.installArtifact(exe);

    // Paso superior "run" (`zig build run`): ejecuta el binario.
    const run_step = b.step("run", "Run the app");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    // Corre desde la carpeta instalada, no desde la cache interna.
    run_cmd.step.dependOn(b.getInstallStep());

    // Permite `zig build run -- arg1 arg2 etc`.
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    // Suites de pruebas de ambos modulos (`zig build test`).
    // Cada binario de pruebas cubre un solo modulo, por eso hay dos.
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
}
