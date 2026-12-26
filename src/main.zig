const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const module = @import("module.zig");
const c_compiler = @import("c_compiler.zig");
const codegen_x64 = @import("codegen_x64.zig");
const codegen_spirv = @import("codegen_spirv.zig");
const types_mod = @import("types.zig");
const sema_mod = @import("sema.zig");
const bytecode = @import("bytecode.zig");
const vm_mod = @import("vm.zig");
const sandbox = @import("sandbox.zig");
const elf_sections = @import("elf_sections.zig");

const ns_per_s: u128 = std.time.ns_per_s;
const s_per_min: u128 = 60;
const s_per_hour: u128 = 60 * s_per_min;
const s_per_day: u128 = 24 * s_per_hour;

pub fn writeElapsed(w: *std.Io.Writer, ns_signed: i96) std.Io.Writer.Error!void {
    const ns_total: u128 = if (ns_signed > 0) @intCast(ns_signed) else 0;
    const total_secs = ns_total / ns_per_s;
    const rem_ns: u64 = @intCast(ns_total % ns_per_s);

    const days = total_secs / s_per_day;
    const hours = (total_secs % s_per_day) / s_per_hour;
    const minutes = (total_secs % s_per_hour) / s_per_min;
    const seconds = total_secs % s_per_min;

    if (days > 0) try w.print("{d}d ", .{days});
    if (days > 0 or hours > 0) try w.print("{d}h ", .{hours});
    if (days > 0 or hours > 0 or minutes > 0) try w.print("{d}m ", .{minutes});
    try w.print("{d}.{d:0>9}s", .{ seconds, rem_ns });
}

fn printDebugUsage(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\Usage:
        \\  hashed debug tokens <path>                Print lexer tokens
        \\  hashed debug ast <path>                   Print parsed AST
        \\  hashed debug inspect <file.elf|.so>       Inspect .hashed.meta and .hashed.bc sections
        \\
    );
    try w.flush();
}

fn printUsage(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\Usage:
        \\  hashed                                    Project Mode: compile /src in current Git repo to /bin
        \\  hashed <path> [-o <out>] [--static]       Path Mode: compile <path> to native binary (default)
        \\  hashed bytecode [<path>] [-o <out>]       Compile to architecture-independent bytecode ELF (binfmt_misc)
        \\  hashed native <bytecode.elf> [-o <out>] [--static]  Lower a bytecode ELF ahead-of-time to native x86_64 ELF64
        \\  hashed run [<path>] [-- <args>...]        Compile to bytecode and run immediately on the Hashed VM
        \\  hashed build [<path>]                     Run build { ... } blocks and compile
        \\  hashed spirv <path> [-o <out.spv>] --stage vertex|fragment|compute [--entry <proc>]
        \\  hashed c <file.c>                         Invoke built-in C23 compiler
        \\  hashed debug <subcommand> ...             Compiler debugging tools (tokens, ast, inspect)
        \\
    );
    try w.flush();
}

const CliMode = enum {
    project,
    compile,
    bytecode,
    native,
    run,
    build,
    tokens,
    ast,
    spirv,
    c,
    inspect,
    help,
    sharedlib,
};

fn defaultRunpath(io: std.Io, alloc: std.mem.Allocator) []const u8 {
    var exe_buf: [std.fs.max_path_bytes]u8 = undefined;
    const exe_len = std.Io.Dir.readLinkAbsolute(io, "/proc/self/exe", &exe_buf) catch return "$ORIGIN/../lib";
    const exe_path = exe_buf[0..exe_len];
    const bin_dir = std.fs.path.dirname(exe_path) orelse return "$ORIGIN/../lib";
    const prefix_dir = std.fs.path.dirname(bin_dir) orelse return "$ORIGIN/../lib";
    const lib_dir = std.fs.path.join(alloc, &.{ prefix_dir, "lib" }) catch return "$ORIGIN/../lib";
    return std.fmt.allocPrint(alloc, "$ORIGIN/../lib:{s}", .{lib_dir}) catch "$ORIGIN/../lib";
}

fn compileModuleToNativeElf64(
    io: ?std.Io,
    alloc: std.mem.Allocator,
    mod: *const module.Module,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    policy: sandbox.CapabilityPolicy,
    link_opts: codegen_x64.NativeLinkOptions,
) ![]u8 {
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var vm = vm_mod.Vm.init(alloc, &ts, policy);
    defer vm.deinit();
    vm.io = io;
    vm.stdout = stdout;
    vm.stderr = stderr;
    try mod.runBuildsVm(alloc, &ts, &vm);
    if (io) |live_io| {
        const mut_mod: *module.Module = @constCast(mod);
        try mut_mod.applyRegisteredModules(live_io, alloc, &vm);
    }

    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeModuleTree(mod);
    const bc_mod = try bytecode.lowerToBytecode(alloc, &ts, typed);
    const is_nostdlib = link_opts.nostdlib or (if (mod.program) |p| p.nostdlib else false);
    return try codegen_x64.compileBytecodeToElf64WithOptions(alloc, bc_mod, .{
        .is_static = link_opts.is_static,
        .nostdlib = is_nostdlib,
        .runpath = link_opts.runpath,
        .needed_libs = link_opts.needed_libs,
    });
}

fn compileModuleToBytecodeElf(io: ?std.Io, alloc: std.mem.Allocator, mod: *const module.Module) ![]u8 {
    const prog = mod.program orelse return error.NoSourceFile;
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    try mod.autoImportStdIfNeeded(io, alloc, &ts, &sema);
    const typed = try sema.analyzeProgram(prog);
    const bc_mod = try bytecode.lowerToBytecode(alloc, &ts, typed);
    const bc_bytes = try elf_sections.serializeBytecode(alloc, bc_mod, false);

    var exports: std.ArrayListUnmanaged(elf_sections.MetaExport) = .empty;
    for (typed.globals.items) |g| {
        try exports.append(alloc, .{
            .name = g.name,
            .type_id = g.type_id,
            .proc_id = g.proc_id orelse elf_sections.LIB_ENTRY_ID,
        });
    }
    const meta_bytes = try elf_sections.serializeMeta(alloc, .{
        .module_name = mod.name,
        .exports = try exports.toOwnedSlice(alloc),
    });
    return try elf_sections.emitBytecodeElf(alloc, bc_bytes, meta_bytes);
}

fn runBytecodeElf(io: std.Io, alloc: std.mem.Allocator, elf_bytes: []const u8, stdout: *std.Io.Writer, stderr: *std.Io.Writer) !void {
    const secs = try elf_sections.extractHashedSections(elf_bytes);
    const bc_bytes = secs.bc orelse return error.MissingBytecodeSection;
    const bc_mod = try elf_sections.deserializeBytecode(alloc, bc_bytes);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var vm = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer vm.deinit();
    vm.io = io;
    vm.stdout = stdout;
    vm.stderr = stderr;
    const res = try vm.runEntry(bc_mod);
    if (res != .unit) {
        switch (res) {
            .int_val => |v| try stdout.print("{d}\n", .{v}),
            .float_val => |v| try stdout.print("{d}\n", .{v}),
            .bool_val => |v| try stdout.print("{}\n", .{v}),
            .string_val => |s| try stdout.print("{s}\n", .{s}),
            else => {},
        }
        try stdout.flush();
    }
}

pub fn main(init: std.process.Init) !void {
    const start = std.Io.Timestamp.now(init.io, .awake);

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;

    var stderr_buffer: [1024]u8 = undefined;
    var stderr_writer: std.Io.File.Writer = .init(.stderr(), init.io, &stderr_buffer);
    const stderr = &stderr_writer.interface;

    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);

    if (args.len < 2 or (args.len == 2 and std.mem.eql(u8, args[1], "--static"))) {
        // Project Mode: compile `<git-root>/src` to `<git-root>/bin/<project-name>`
        const proj_static = args.len == 2 and std.mem.eql(u8, args[1], "--static");
        const proj = module.Module.loadProjectMode(init.io, alloc, ".") catch |err| {
            try stderr.print("Project mode error: {s}\n", .{@errorName(err)});
            try stderr.flush();
            try printUsage(stdout);
            return err;
        };
        std.Io.Dir.cwd().createDirPath(init.io, proj.bin_dir) catch {};
        const runpath = defaultRunpath(init.io, alloc);
        const elf = try compileModuleToNativeElf64(init.io, alloc, proj.mod, stdout, stderr, proj.policy, .{
            .is_static = proj_static,
            .runpath = runpath,
        });
        var out_file = try std.Io.Dir.cwd().createFile(init.io, proj.default_out, .{});
        defer out_file.close(init.io);
        try out_file.writeStreamingAll(init.io, elf);
        try out_file.setPermissions(init.io, .executable_file);
        try stdout.print("Compiled project {s} -> {s} ({d} bytes)\n", .{ proj.project_name, proj.default_out, elf.len });
        try stdout.flush();
    } else {
        var is_debug_sub = false;
        const mode: CliMode = if (std.mem.eql(u8, args[1], "-h") or std.mem.eql(u8, args[1], "--help"))
            .help
        else if (std.mem.eql(u8, args[1], "debug")) blk: {
            if (args.len < 3 or std.mem.eql(u8, args[2], "-h") or std.mem.eql(u8, args[2], "--help")) {
                try printDebugUsage(stdout);
                return;
            }
            is_debug_sub = true;
            if (std.mem.eql(u8, args[2], "tokens"))
                break :blk .tokens
            else if (std.mem.eql(u8, args[2], "ast"))
                break :blk .ast
            else if (std.mem.eql(u8, args[2], "inspect"))
                break :blk .inspect
            else {
                try stderr.print("Unknown debug subcommand: {s}\n", .{args[2]});
                try printDebugUsage(stderr);
                return error.UnknownDebugSubcommand;
            }
        } else if (std.mem.eql(u8, args[1], "bytecode"))
            .bytecode
        else if (std.mem.eql(u8, args[1], "native"))
            .native
        else if (std.mem.eql(u8, args[1], "run"))
            .run
        else if (std.mem.eql(u8, args[1], "build"))
            .build
        else if (std.mem.eql(u8, args[1], "spirv"))
            .spirv
        else if (std.mem.eql(u8, args[1], "c"))
            .c
        else if (std.mem.eql(u8, args[1], "sharedlib"))
            .sharedlib
        else
            .compile;

        if (mode == .help) {
            try printUsage(stdout);
            return;
        }

        // Parse optional path and flags
        const path_arg_idx: usize = if (mode == .compile) 1 else if (is_debug_sub) 3 else 2;
        var target_path_opt: ?[]const u8 = if (args.len > path_arg_idx and !std.mem.startsWith(u8, args[path_arg_idx], "-"))
            args[path_arg_idx]
        else
            null;

        var out_path_opt: ?[]const u8 = null;
        var is_static = false;
        var stage: codegen_spirv.Stage = .compute;
        var entry_name: []const u8 = "main";
        var arg_i: usize = if (target_path_opt != null) path_arg_idx + 1 else path_arg_idx;
        while (arg_i < args.len) : (arg_i += 1) {
            if (std.mem.eql(u8, args[arg_i], "--")) {
                break;
            } else if (std.mem.eql(u8, args[arg_i], "--static")) {
                is_static = true;
            } else if (std.mem.eql(u8, args[arg_i], "-o") and arg_i + 1 < args.len) {
                arg_i += 1;
                out_path_opt = args[arg_i];
            } else if (std.mem.eql(u8, args[arg_i], "--stage") and arg_i + 1 < args.len) {
                arg_i += 1;
                stage = codegen_spirv.Stage.parse(args[arg_i]) orelse .compute;
            } else if (std.mem.eql(u8, args[arg_i], "--entry") and arg_i + 1 < args.len) {
                arg_i += 1;
                entry_name = args[arg_i];
            }
        }

        // Auto-detect Hashed Bytecode ELF invoked directly via binfmt_misc!
        if (mode == .compile) {
            if (target_path_opt) |tp| {
                if (std.Io.Dir.cwd().readFileAlloc(init.io, tp, alloc, .unlimited)) |raw| {
                    if (elf_sections.isBytecodeElf(raw)) {
                        try runBytecodeElf(init.io, alloc, raw, stdout, stderr);
                        return;
                    }
                } else |_| {}
            }
        }

        if (mode == .inspect) {
            const tp = target_path_opt orelse {
                try printUsage(stderr);
                return error.MissingFileArgument;
            };
            const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, tp, alloc, .unlimited);
            try elf_sections.inspectElf(alloc, raw, stdout);
            try stdout.flush();
        } else if (mode == .native) {
            const tp = target_path_opt orelse {
                try printUsage(stderr);
                return error.MissingFileArgument;
            };
            const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, tp, alloc, .unlimited);
            const secs = try elf_sections.extractHashedSections(raw);
            const bc_bytes = secs.bc orelse return error.MissingBytecodeSection;
            const bc_mod = try elf_sections.deserializeBytecode(alloc, bc_bytes);
            const out_path = out_path_opt orelse "a.out";
            const runpath = defaultRunpath(init.io, alloc);
            const elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, bc_mod, .{
                .is_static = is_static,
                .runpath = runpath,
            });
            var out_file = try std.Io.Dir.cwd().createFile(init.io, out_path, .{});
            defer out_file.close(init.io);
            try out_file.writeStreamingAll(init.io, elf);
            try out_file.setPermissions(init.io, .executable_file);
            try stdout.print("Lowered native {s} ({d} bytes)\n", .{ out_path, elf.len });
            try stdout.flush();
        } else if (mode == .c) {
            const tp = target_path_opt orelse {
                try printUsage(stderr);
                return error.MissingFileArgument;
            };
            const c_src = try std.Io.Dir.cwd().readFileAlloc(init.io, tp, alloc, .unlimited);
            const result = c_compiler.compileC23WithDiagnostics(alloc, c_src) catch |err| {
                try stderr.print("C23 error: {s}\n", .{@errorName(err)});
                try stderr.flush();
                return err;
            };
            if (result.diagnostics.len > 0) {
                for (result.diagnostics) |d| {
                    try stderr.print("{s}:{d}: error: {s}\n", .{ tp, d.line, d.message });
                }
                try stderr.flush();
                return error.C23CompileError;
            }
            try result.unit.dump(stdout);
            try stdout.flush();
        } else {
            // Commands operating on a Hashed module (explicit path or Project Mode fallback).
            var active_policy: sandbox.CapabilityPolicy = .path_mode;
            const mod = if (target_path_opt) |tp|
                module.Module.load(init.io, alloc, tp) catch |err| {
                    try stderr.print("Load error: {s}\n", .{@errorName(err)});
                    try stderr.flush();
                    return err;
                }
            else blk: {
                const proj = try module.Module.loadProjectMode(init.io, alloc, ".");
                if (out_path_opt == null) out_path_opt = proj.default_out;
                active_policy = proj.policy;
                break :blk proj.mod;
            };
            _ = &target_path_opt;

            switch (mode) {
                .project, .help, .inspect, .native, .c => unreachable,
                .sharedlib => {
                    const out_path = out_path_opt orelse try std.fmt.allocPrint(alloc, "libhashed_{s}.so", .{mod.name});
                    var ts = try types_mod.TypeStore.init(alloc);
                    defer ts.deinit();
                    var sema = try sema_mod.Sema.init(alloc, &ts);
                    if (mod.program) |prog| {
                        _ = sema.analyzeProgram(prog) catch {};
                    }
                    for (mod.children) |ch| {
                        if (ch.module.program) |cprog| {
                            _ = sema.analyzeProgram(cprog) catch {};
                        }
                    }
                    const bc_mod = try bytecode.lowerToBytecode(alloc, &ts, &sema.module);
                    const bc_bytes = try elf_sections.serializeBytecode(alloc, bc_mod, true);
                    var exports: std.ArrayListUnmanaged(elf_sections.MetaExport) = .empty;
                    for (sema.module.globals.items) |g| {
                        try exports.append(alloc, .{
                            .name = g.name,
                            .type_id = g.type_id,
                            .proc_id = g.proc_id orelse elf_sections.LIB_ENTRY_ID,
                        });
                    }
                    var type_entries: std.ArrayListUnmanaged(elf_sections.MetaTypeEntry) = .empty;
                    for (ts.types.items) |t| {
                        if (t.name) |nm| {
                            try type_entries.append(alloc, .{
                                .id = t.id,
                                .name = nm,
                                .is_abstract = ts.isAbstract(t.id),
                                .supers = t.supers.items,
                            });
                        }
                    }
                    const export_slice = try exports.toOwnedSlice(alloc);
                    const meta_bytes = try elf_sections.serializeMeta(alloc, .{
                        .module_name = mod.name,
                        .exports = export_slice,
                        .types = try type_entries.toOwnedSlice(alloc),
                    });
                    var export_names: std.ArrayListUnmanaged([]const u8) = .empty;
                    var export_proc_ids: std.ArrayListUnmanaged(u32) = .empty;
                    for (export_slice) |ex| {
                        try export_names.append(alloc, ex.name);
                        try export_proc_ids.append(alloc, ex.proc_id);
                    }
                    const so_bytes = try codegen_x64.emitHashedSharedLibSoWithProcs(alloc, bc_mod, bc_bytes, meta_bytes, export_names.items, export_proc_ids.items);
                    var out_file = try std.Io.Dir.cwd().createFile(init.io, out_path, .{});
                    defer out_file.close(init.io);
                    try out_file.writeStreamingAll(init.io, so_bytes);
                    try out_file.setPermissions(init.io, .executable_file);
                    try stdout.print("Compiled shared library {s} ({d} bytes, non-SHF_ALLOC .hashed.bc/.meta)\n", .{ out_path, so_bytes.len });
                    try stdout.flush();
                },
                .bytecode => {
                    const out_path = out_path_opt orelse try std.fmt.allocPrint(alloc, "{s}.hbc", .{mod.name});
                    const elf = try compileModuleToBytecodeElf(init.io, alloc, mod);
                    var out_file = try std.Io.Dir.cwd().createFile(init.io, out_path, .{});
                    defer out_file.close(init.io);
                    try out_file.writeStreamingAll(init.io, elf);
                    try out_file.setPermissions(init.io, .executable_file);
                    try stdout.print("Compiled bytecode ELF {s} ({d} bytes)\n", .{ out_path, elf.len });
                    try stdout.flush();
                },
                .compile, .build => {
                    const out_path = out_path_opt orelse mod.name;
                    const runpath = defaultRunpath(init.io, alloc);
                    const elf = try compileModuleToNativeElf64(init.io, alloc, mod, stdout, stderr, active_policy, .{
                        .is_static = is_static,
                        .runpath = runpath,
                    });
                    var out_file = try std.Io.Dir.cwd().createFile(init.io, out_path, .{});
                    defer out_file.close(init.io);
                    try out_file.writeStreamingAll(init.io, elf);
                    try out_file.setPermissions(init.io, .executable_file);
                    try stdout.print("Compiled {s} ({d} bytes)\n", .{ out_path, elf.len });
                    try stdout.flush();
                },
                .tokens => {
                    const source = mod.source orelse {
                        try stderr.writeAll("No source file (module.hd) in directory module\n");
                        try stderr.flush();
                        return error.NoSourceFile;
                    };
                    const tokens = try lexer.Lexer.tokenizeAll(alloc, source);
                    for (tokens) |tok| {
                        try stdout.print("{d}:{d} {s} \"{s}\"\n", .{
                            tok.line,
                            tok.col,
                            @tagName(tok.tag),
                            tok.slice(source),
                        });
                    }
                    try stdout.flush();
                },
                .ast => {
                    try mod.dumpAst(stdout, 0);
                    try stdout.flush();
                },
                .spirv => {
                    const out_path = out_path_opt orelse try std.fmt.allocPrint(alloc, "{s}.spv", .{mod.name});
                    const spv = try codegen_spirv.compileToSpirv(alloc, mod, stage, entry_name);
                    var out_file = try std.Io.Dir.cwd().createFile(init.io, out_path, .{});
                    defer out_file.close(init.io);
                    try out_file.writeStreamingAll(init.io, spv);
                    try stdout.print("Compiled SPIR-V {s} ({d} bytes, {d} words, stage={s}, entry={s})\n", .{
                        out_path,
                        spv.len,
                        spv.len / 4,
                        @tagName(stage),
                        entry_name,
                    });
                    try stdout.flush();
                },
                .run => {
                    const prog = mod.program orelse return error.NoSourceFile;
                    var ts = try types_mod.TypeStore.init(alloc);
                    defer ts.deinit();
                    var sema = try sema_mod.Sema.init(alloc, &ts);
                    try mod.autoImportStdIfNeeded(init.io, alloc, &ts, &sema);
                    const typed = try sema.analyzeProgram(prog);
                    const bc_mod = try bytecode.lowerToBytecode(alloc, &ts, typed);
                    var vm = vm_mod.Vm.init(alloc, &ts, active_policy);
                    defer vm.deinit();
                    vm.io = init.io;
                    vm.stdout = stdout;
                    vm.stderr = stderr;
                    try mod.runBuildsVm(alloc, &ts, &vm);
                    try mod.applyRegisteredModules(init.io, alloc, &vm);
                    const vres = try vm.runEntry(bc_mod);
                    if (vres != .unit) {
                        switch (vres) {
                            .int_val => |v| try stdout.print("{d}\n", .{v}),
                            .float_val => |v| try stdout.print("{d}\n", .{v}),
                            .bool_val => |v| try stdout.print("{}\n", .{v}),
                            .string_val => |s| try stdout.print("{s}\n", .{s}),
                            else => {},
                        }
                        try stdout.flush();
                    }
                },
            }
        }
    }

    const finish = std.Io.Timestamp.now(init.io, .awake);
    const elapsed = start.durationTo(finish);

    try stdout.writeAll("Completed in ");
    try writeElapsed(stdout, elapsed.toNanoseconds());
    try stdout.writeAll("\n");
    try stdout.flush();
}

test {
    _ = lexer;
    _ = parser_mod;
    _ = types_mod;
    _ = sema_mod;
    _ = sandbox;
    _ = bytecode;
    _ = vm_mod;
    _ = elf_sections;
    _ = module;
    _ = c_compiler;
    _ = codegen_x64;
    _ = codegen_spirv;
    _ = @import("spec_tests.zig");
}

test "writeElapsed formats sub-minute, minute, hour, and day durations" {
    const cases = [_]struct { ns: i96, expected: []const u8 }{
        .{ .ns = -5, .expected = "0.000000000s" },
        .{ .ns = 0, .expected = "0.000000000s" },
        .{ .ns = 1_234_567_890, .expected = "1.234567890s" },
        .{ .ns = 59 * std.time.ns_per_s + 999_999_999, .expected = "59.999999999s" },
        .{ .ns = 60 * std.time.ns_per_s, .expected = "1m 0.000000000s" },
        .{ .ns = 65 * std.time.ns_per_s + 42, .expected = "1m 5.000000042s" },
        .{ .ns = 3600 * std.time.ns_per_s, .expected = "1h 0m 0.000000000s" },
        .{ .ns = 86400 * std.time.ns_per_s, .expected = "1d 0h 0m 0.000000000s" },
        .{
            .ns = @as(i96, 400 * 86400 + 3 * 3600 + 4 * 60 + 5) * std.time.ns_per_s + 6,
            .expected = "400d 3h 4m 5.000000006s",
        },
    };

    var buf: [64]u8 = undefined;
    for (cases) |tc| {
        var writer: std.Io.Writer = .fixed(&buf);
        try writeElapsed(&writer, tc.ns);
        try std.testing.expectEqualStrings(tc.expected, writer.buffered());
    }
}
