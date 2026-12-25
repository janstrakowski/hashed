const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const value = @import("value.zig");
const eval = @import("eval.zig");
const c_compiler = @import("c_compiler.zig");

pub const ChildModule = struct {
    name: []const u8,
    module: *Module,
};

pub const Module = struct {
    name: []const u8,
    path: []const u8,
    is_dir: bool,
    is_c: bool = false,
    source: ?[]const u8 = null,
    program: ?ast.Program = null,
    c_unit: ?c_compiler.CUnit = null,
    children: []const ChildModule = &.{},
    error_msg: ?[]const u8 = null,
    error_line: usize = 0,
    error_col: usize = 0,

    pub fn load(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
        if (stat.kind == .directory) {
            return loadDir(io, allocator, path);
        }
        if (std.mem.endsWith(u8, path, ".c")) {
            return loadCFile(io, allocator, path);
        }
        return loadFile(io, allocator, path);
    }

    pub fn loadCFile(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited);
        const mod = try allocator.create(Module);
        mod.* = .{
            .name = stemFromPath(path),
            .path = try allocator.dupe(u8, path),
            .is_dir = false,
            .is_c = true,
            .source = source,
            .c_unit = try c_compiler.compileC23(allocator, source),
        };
        return mod;
    }

    pub fn loadFile(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited);
        const mod = try allocator.create(Module);
        mod.* = .{
            .name = stemFromPath(path),
            .path = try allocator.dupe(u8, path),
            .is_dir = false,
            .source = source,
        };
        const tokens = try lexer.Lexer.tokenizeAll(allocator, source);
        var p = parser_mod.Parser.init(allocator, source, tokens);
        mod.program = p.parseProgram() catch |err| {
            mod.error_msg = p.error_msg;
            mod.error_line = p.error_line;
            mod.error_col = p.error_col;
            return err;
        };
        return mod;
    }

    pub fn loadDir(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        const mod = try allocator.create(Module);
        mod.* = .{
            .name = baseNameFromPath(path),
            .path = try allocator.dupe(u8, path),
            .is_dir = true,
        };

        var dir = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
        defer dir.close(io);

        var children: std.ArrayListUnmanaged(ChildModule) = .empty;
        var it = dir.iterate();
        while (try it.next(io)) |entry| {
            if (entry.name.len == 0 or entry.name[0] == '.') continue;
            const child_path = try std.fs.path.join(allocator, &.{ path, entry.name });

            if (entry.kind == .file) {
                if (std.mem.eql(u8, entry.name, "module.hd")) {
                    const source = try std.Io.Dir.cwd().readFileAlloc(io, child_path, allocator, .unlimited);
                    mod.source = source;
                    const tokens = try lexer.Lexer.tokenizeAll(allocator, source);
                    var p = parser_mod.Parser.init(allocator, source, tokens);
                    mod.program = p.parseProgram() catch |err| {
                        mod.error_msg = p.error_msg;
                        mod.error_line = p.error_line;
                        mod.error_col = p.error_col;
                        return err;
                    };
                } else if (std.mem.endsWith(u8, entry.name, ".hd")) {
                    const child = try loadFile(io, allocator, child_path);
                    try children.append(allocator, .{
                        .name = child.name,
                        .module = child,
                    });
                } else if (std.mem.endsWith(u8, entry.name, ".c")) {
                    const child = try loadCFile(io, allocator, child_path);
                    try children.append(allocator, .{
                        .name = child.name,
                        .module = child,
                    });
                }
            } else if (entry.kind == .directory) {
                const child = try loadDir(io, allocator, child_path);
                try children.append(allocator, .{
                    .name = child.name,
                    .module = child,
                });
            }
        }

        std.mem.sort(ChildModule, children.items, {}, struct {
            fn lessThan(_: void, a: ChildModule, b: ChildModule) bool {
                return std.mem.order(u8, a.name, b.name) == .lt;
            }
        }.lessThan);

        std.mem.sort(ChildModule, children.items, {}, struct {
            fn lessThan(_: void, a: ChildModule, b: ChildModule) bool {
                return std.mem.lessThan(u8, a.name, b.name);
            }
        }.lessThan);
        mod.children = try children.toOwnedSlice(allocator);
        return mod;
    }

    pub fn dumpAst(self: *const Module, w: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
        for (0..indent) |_| try w.writeByte(' ');
        try w.print("Module({s}{s}, path=\"{s}\")\n", .{
            self.name,
            if (self.is_dir) "/" else if (self.is_c) ".c" else "",
            self.path,
        });
        for (self.children) |child| {
            try child.module.dumpAst(w, indent + 2);
        }
        if (self.c_unit) |cu| {
            try cu.dump(w);
        }
        if (self.program) |prog| {
            for (prog.build_blocks) |bb| {
                try ast.dumpExpr(w, bb, indent + 2);
            }
            for (prog.exprs) |expr| {
                try ast.dumpExpr(w, expr, indent + 2);
            }
        }
    }

    /// Runs all build { ... } blocks in child modules, then in this module's own program (or module.hd).
    pub fn runBuilds(self: *const Module, ev: *eval.Evaluator) eval.EvalError!void {
        for (self.children) |child| {
            try child.module.runBuilds(ev);
        }
        if (self.program) |prog| {
            const build_only: ast.Program = .{
                .build_blocks = prog.build_blocks,
                .exprs = &.{},
            };
            _ = try ev.runProgram(build_only);
        }
    }

    /// Evaluates this module as a program and returns its final expression value.
    pub fn run(self: *const Module, ev: *eval.Evaluator) eval.EvalError!value.Value {
        const res = try self.evalInternal(ev);
        return res.last;
    }

    /// Evaluates this module and returns all its exported bindings (child submodules + top-level globals/procs) as a struct.
    pub fn evalAsStruct(self: *const Module, ev: *eval.Evaluator) eval.EvalError!value.Value {
        const res = try self.evalInternal(ev);
        return res.exports;
    }

    const ModuleEvalResult = struct {
        last: value.Value,
        exports: value.Value,
    };

    fn evalInternal(self: *const Module, ev: *eval.Evaluator) eval.EvalError!ModuleEvalResult {
        const allocator = ev.allocator;
        if (self.is_c) {
            const exports = if (self.c_unit) |cu| try cu.toHashedStruct(allocator) else value.Value.unit;
            return .{
                .last = exports,
                .exports = exports,
            };
        }
        const mod_env = try ev.allocEnv(null);
        try eval.Evaluator.initGlobals(mod_env);

        // Evaluate child submodules first and bind them into this module's namespace.
        for (self.children) |child| {
            const child_val = try child.module.evalAsStruct(ev);
            try mod_env.define(child.name, child_val, true, true);
        }

        // Evaluate this module's program (or directory's module.hd) into mod_env.
        var last: value.Value = .unit;
        if (self.program) |prog| {
            last = try ev.runProgramInEnv(prog, mod_env);
        }

        // Export all non-builtin bindings from mod_env as a struct value.
        var fields: std.ArrayListUnmanaged(value.StructField) = .empty;
        for (mod_env.bindings.items) |b| {
            if (!b.initialized) continue;
            if (b.val == .builtin) continue;
            try fields.append(allocator, .{ .name = b.name, .value = b.val });
        }

        return .{
            .last = last,
            .exports = .{ .struct_val = try fields.toOwnedSlice(allocator) },
        };
    }
};

fn baseNameFromPath(path: []const u8) []const u8 {
    var trimmed = path;
    while (trimmed.len > 1 and trimmed[trimmed.len - 1] == '/') {
        trimmed = trimmed[0 .. trimmed.len - 1];
    }
    return std.fs.path.basename(trimmed);
}

fn stemFromPath(path: []const u8) []const u8 {
    const base = baseNameFromPath(path);
    if (std.mem.endsWith(u8, base, ".hd")) {
        return base[0 .. base.len - 3];
    }
    if (std.mem.endsWith(u8, base, ".c")) {
        return base[0 .. base.len - 2];
    }
    return base;
}
