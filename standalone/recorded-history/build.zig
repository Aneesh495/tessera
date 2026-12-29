const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const cli = b.createModule(.{
        .root_source_file = b.path("src/sim/recorded_history_cli.zig"),
        .target = target,
        .optimize = optimize,
    });
    const exe = b.addExecutable(.{ .name = "tessera-recorded-history", .root_module = cli });
    b.installArtifact(exe);
    const tests = b.step("test", "Verify the standalone recorded byte-history diagnostic");
    for ([_][]const u8{
        "src/sim/abstract_history.zig",
        "src/sim/linearizability.zig",
        "src/sim/recorded_history_cli.zig",
    }) |path| {
        const test_exe = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(path), .target = target, .optimize = optimize,
        }) });
        const run = b.addRunArtifact(test_exe);
        tests.dependOn(&run.step);
    }
}
