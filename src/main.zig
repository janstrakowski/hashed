const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const value = @import("value.zig");
const eval = @import("eval.zig");
const module = @import("module.zig");
const c_compiler = @import("c_compiler.zig");
const codegen_x64 = @import("codegen_x64.zig");
const codegen_spirv = @import("codegen_spirv.zig");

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

    if (days > 0) {
        try w.print("{d}d ", .{days});
    }
    if (days > 0 or hours > 0) {
        try w.print("{d}h ", .{hours});
    }
    if (days > 0 or hours > 0 or minutes > 0) {
        try w.print("{d}m ", .{minutes});
    }
    try w.print("{d}.{d:0>9}s", .{ seconds, rem_ns });
}

fn printUsage(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\Usage:
        \\  hashed <path> [-o <out>]  Compile a Hashed file or directory module to a Linux x86_64 binary
        \\  hashed build <path>       Execute global build { ... } blocks and compile
        \\  hashed run <path>         Run a Hashed file or directory module
        \\  hashed tokens <path>      Print lexer tokens (file or module.hd)
        \\  hashed ast <path>         Print parsed AST for file or module tree
        \\  hashed spirv <path> [-o <out.spv>] [--stage compute|vertex|fragment] [--entry <proc>]
        \\                            Compile a Hashed shader/module to SPIR-V 1.3
        \\  hashed c <file.c>         Invoke the built-in C23 compiler on a C source file
        \\
    );
    try w.flush();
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

    if (args.len < 2) {
        try printUsage(stdout);
    } else {
        const mode: enum { compile, run, build, tokens, ast, spirv, c } = if (std.mem.eql(u8, args[1], "run"))
            .run
        else if (std.mem.eql(u8, args[1], "build"))
            .build
        else if (std.mem.eql(u8, args[1], "tokens"))
            .tokens
        else if (std.mem.eql(u8, args[1], "ast"))
            .ast
        else if (std.mem.eql(u8, args[1], "spirv"))
            .spirv
        else if (std.mem.eql(u8, args[1], "c"))
            .c
        else
            .compile;

        const target_path = if (mode == .compile)
            args[1]
        else if (args.len >= 3)
            args[2]
        else {
            try printUsage(stderr);
            return error.MissingFileArgument;
        };

        var out_path_opt: ?[]const u8 = null;
        var stage: codegen_spirv.Stage = .compute;
        var entry_name: []const u8 = "main";
        var arg_i: usize = if (mode == .compile) 2 else 3;
        while (arg_i < args.len) : (arg_i += 1) {
            if (std.mem.eql(u8, args[arg_i], "-o") and arg_i + 1 < args.len) {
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

        if (mode == .c) {
            const c_src = try std.Io.Dir.cwd().readFileAlloc(init.io, target_path, alloc, .unlimited);
            const c_unit = try c_compiler.compileC23(alloc, c_src);
            try c_unit.dump(stdout);
            try stdout.flush();
        } else {
            const mod = module.Module.load(init.io, alloc, target_path) catch |err| {
                try stderr.print("Load error: {s}\n", .{@errorName(err)});
                try stderr.flush();
                return err;
            };

            switch (mode) {
                .c => unreachable,
                .compile, .build => {
                    const out_path = out_path_opt orelse mod.name;
                    const elf = try codegen_x64.compileModuleToElf64(alloc, mod, stdout, stderr);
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
                    var ev = eval.Evaluator.init(alloc, stdout, stderr);
                    const result = try mod.run(&ev);
                    if (result != .unit) {
                        try result.format(stdout);
                        try stdout.writeByte('\n');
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
    _ = eval;
    _ = module;
    _ = c_compiler;
    _ = codegen_x64;
    _ = codegen_spirv;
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
