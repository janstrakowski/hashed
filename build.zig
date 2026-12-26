const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    const exe = b.addExecutable(.{
        .name = "hashed",
        .root_module = exe_mod,
    });

    b.installArtifact(exe);
    b.installFile("binfmt/hashed.conf", "share/binfmt.d/hashed.conf");

    // Compile core zero-libc std directory module into zig-out/lib/libhashed_std.so (non-SHF_ALLOC .hashed.bc/.meta).
    const stdlib_cmd = b.addRunArtifact(exe);
    stdlib_cmd.addArg("sharedlib");
    stdlib_cmd.addDirectoryArg(b.path("std"));
    stdlib_cmd.addArg("-o");
    const stdlib_so = stdlib_cmd.addOutputFileArg("libhashed_std.so");
    const install_stdlib = b.addInstallFile(stdlib_so, "lib/libhashed_std.so");
    const stdlib_step = b.step("stdlib", "Build libhashed_std.so");
    stdlib_step.dependOn(&install_stdlib.step);
    b.getInstallStep().dependOn(&install_stdlib.step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    const exe_tests = b.addTest(.{
        .root_module = exe_mod,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_exe_tests.step);
}
