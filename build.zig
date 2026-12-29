const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Tessera library module
    const lib_mod = b.addModule("tessera", .{
        .root_source_file = b.path("src/root.zig"),
        .link_libc = true, // The monotonic clock uses libc clock_gettime.
        .target = target,
        .optimize = optimize,
    });

    // Tessera CLI executable
    const exe = b.addExecutable(.{
        .name = "tessera",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "tessera", .module = lib_mod },
            },
        }),
    });
    b.installArtifact(exe);

    // Run CLI step
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
    const run_step = b.step("run", "Run the Tessera CLI");
    run_step.dependOn(&run_cmd.step);

    // Tessera Benchmark executable
    const bench_exe = b.addExecutable(.{
        .name = "tessera-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/bench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "tessera", .module = lib_mod },
            },
        }),
    });
    b.installArtifact(bench_exe);

    const run_bench_cmd = b.addRunArtifact(bench_exe);
    const bench_step = b.step("bench", "Run the performance benchmark suite");
    bench_step.dependOn(&run_bench_cmd.step);

    // Tessera Storage Inspector executable
    const inspect_exe = b.addExecutable(.{
        .name = "tessera-inspect",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/inspect.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "tessera", .module = lib_mod },
            },
        }),
    });
    b.installArtifact(inspect_exe);

    const run_inspect_cmd = b.addRunArtifact(inspect_exe);
    const inspect_step = b.step("inspect", "Run the storage inspector tool");
    inspect_step.dependOn(&run_inspect_cmd.step);

    // Standalone mathematical history fixture CLI (no production imports).
    const history_exe = b.addExecutable(.{
        .name = "tessera-history-study",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim/history_cli.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(history_exe);
    const history_tests = b.addTest(.{ .root_module = history_exe.root_module });
    const run_history_tests = b.addRunArtifact(history_tests);

    // Offline recorded byte-history diagnostic, distinct from abstract study.
    const recorded_exe = b.addExecutable(.{
        .name = "tessera-recorded-history",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim/recorded_history_cli.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(recorded_exe);
    const recorded_tests = b.addTest(.{ .root_module = recorded_exe.root_module });
    const run_recorded_tests = b.addRunArtifact(recorded_tests);

    // Tests for library module
    const lib_tests = b.addTest(.{
        .root_module = lib_mod,
    });
    const run_lib_tests = b.addRunArtifact(lib_tests);

    // Tests for CLI executable
    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const abstract_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim/abstract_history.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_abstract_tests = b.addRunArtifact(abstract_tests);

    const certificate_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim/history_certificate.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_certificate_tests = b.addRunArtifact(certificate_tests);

    const test_step = b.step("test", "Run all unit tests");
    test_step.dependOn(&run_abstract_tests.step);
    test_step.dependOn(&run_history_tests.step);
    test_step.dependOn(&run_recorded_tests.step);
    test_step.dependOn(&run_certificate_tests.step);
    test_step.dependOn(&run_lib_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}
