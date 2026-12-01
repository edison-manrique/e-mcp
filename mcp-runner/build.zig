const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Modo de optimizacion (por defecto: fast)") orelse .fast;

    const exe = b.addExecutable(.{
        .name = "mcp-runner",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = optimize != .debug,
        }),
    });
    const inst = b.addInstallArtifact(exe, .{ .pdb_dir = .disabled });
    b.getInstallStep().dependOn(&inst.step);
}
