const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const value = @import("value.zig");
const eval = @import("eval.zig");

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

fn readSource(io: std.Io, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited);
}

fn printUsage(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\Usage:
        \\  hashed <file.hd>         Run a Hashed source file (executes build & ! comptime)
        \\  hashed run <file.hd>     Run a Hashed source file
        \\  hashed build <file.hd>   Execute only global build { ... } blocks at compile time
        \\  hashed tokens <file.hd>  Print lexer tokens
        \\  hashed ast <file.hd>     Print parsed AST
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
        const mode: enum { run, build, tokens, ast } = if (std.mem.eql(u8, args[1], "run"))
            .run
        else if (std.mem.eql(u8, args[1], "build"))
            .build
        else if (std.mem.eql(u8, args[1], "tokens"))
            .tokens
        else if (std.mem.eql(u8, args[1], "ast"))
            .ast
        else
            .run;

        const file_path = if (mode == .run and !std.mem.eql(u8, args[1], "run"))
            args[1]
        else if (args.len >= 3)
            args[2]
        else {
            try printUsage(stderr);
            return error.MissingFileArgument;
        };

        const source = try readSource(init.io, alloc, file_path);
        const tokens = try lexer.Lexer.tokenizeAll(alloc, source);

        switch (mode) {
            .tokens => {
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
                var p = parser_mod.Parser.init(alloc, source, tokens);
                const prog = p.parseProgram() catch |err| {
                    try stderr.print("Parse error at {d}:{d}: {s}\n", .{
                        p.error_line,
                        p.error_col,
                        p.error_msg orelse @errorName(err),
                    });
                    try stderr.flush();
                    return err;
                };
                for (prog.build_blocks) |bb| {
                    try ast.dumpExpr(stdout, bb, 0);
                }
                for (prog.exprs) |expr| {
                    try ast.dumpExpr(stdout, expr, 0);
                }
                try stdout.flush();
            },
            .build => {
                var p = parser_mod.Parser.init(alloc, source, tokens);
                const prog = p.parseProgram() catch |err| {
                    try stderr.print("Parse error at {d}:{d}: {s}\n", .{
                        p.error_line,
                        p.error_col,
                        p.error_msg orelse @errorName(err),
                    });
                    try stderr.flush();
                    return err;
                };
                var ev = eval.Evaluator.init(alloc, stdout, stderr);
                const build_only: ast.Program = .{
                    .build_blocks = prog.build_blocks,
                    .exprs = &.{},
                };
                _ = try ev.runProgram(build_only);
            },
            .run => {
                var p = parser_mod.Parser.init(alloc, source, tokens);
                const prog = p.parseProgram() catch |err| {
                    try stderr.print("Parse error at {d}:{d}: {s}\n", .{
                        p.error_line,
                        p.error_col,
                        p.error_msg orelse @errorName(err),
                    });
                    try stderr.flush();
                    return err;
                };
                var ev = eval.Evaluator.init(alloc, stdout, stderr);
                const result = try ev.runProgram(prog);
                if (result != .unit) {
                    try result.format(stdout);
                    try stdout.writeByte('\n');
                    try stdout.flush();
                }
            },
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
