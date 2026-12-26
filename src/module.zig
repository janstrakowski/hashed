const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const parser_mod = @import("parser.zig");
const c_compiler = @import("c_compiler.zig");
const sandbox = @import("sandbox.zig");
const elf_sections = @import("elf_sections.zig");
const types_mod = @import("types.zig");
const sema_mod = @import("sema.zig");
const bytecode = @import("bytecode.zig");
const vm_mod = @import("vm.zig");
const codegen_spirv = @import("codegen_spirv.zig");

pub const ChildModule = struct {
    name: []const u8,
    module: *Module,
};

pub const Module = struct {
    name: []const u8,
    path: []const u8,
    is_dir: bool,
    is_c: bool = false,
    is_so: bool = false,
    is_spirv: bool = false,
    nostdlib: bool = false,
    source: ?[]const u8 = null,
    program: ?ast.Program = null,
    c_unit: ?c_compiler.CUnit = null,
    elf_meta: ?elf_sections.MetaData = null,
    elf_bc: ?[]const u8 = null,
    children: []const ChildModule = &.{},
    error_msg: ?[]const u8 = null,
    error_line: usize = 0,
    error_col: usize = 0,

    pub const ProjectInfo = struct {
        git_root: []const u8,
        project_name: []const u8,
        src_dir: []const u8,
        bin_dir: []const u8,
        default_out: []const u8,
        policy: sandbox.CapabilityPolicy,
        mod: *Module,
    };

    /// Project Mode discovery (spec §2.2):
    /// Requires being inside a Git repo; loads `<git-root>/src` with virtual `/` sandbox.
    pub fn loadProjectMode(io: std.Io, allocator: std.mem.Allocator, start_dir: []const u8) !ProjectInfo {
        const git_root = try sandbox.findGitRoot(io, allocator, start_dir);
        const project_name = baseNameFromPath(git_root);
        const src_dir = try std.fs.path.join(allocator, &.{ git_root, "src" });
        const bin_dir = try std.fs.path.join(allocator, &.{ git_root, "bin" });
        const default_out = try std.fs.path.join(allocator, &.{ bin_dir, project_name });
        const mod = try loadDirWithPolicy(io, allocator, src_dir, .c23_only);
        return .{
            .git_root = git_root,
            .project_name = project_name,
            .src_dir = src_dir,
            .bin_dir = bin_dir,
            .default_out = default_out,
            .policy = .{ .project_mode = .{ .git_root = git_root } },
            .mod = mod,
        };
    }

    pub fn load(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        return loadWithPolicy(io, allocator, path, .host_and_c23);
    }

    pub fn loadWithPolicy(io: std.Io, allocator: std.mem.Allocator, path: []const u8, header_policy: c_compiler.HeaderPolicy) !*Module {
        const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
        if (stat.kind == .directory) {
            return loadDirWithPolicy(io, allocator, path, header_policy);
        }
        if (std.mem.endsWith(u8, path, ".c")) {
            return loadCFileWithPolicy(io, allocator, path, header_policy);
        }
        if (std.mem.endsWith(u8, path, ".so")) {
            return loadFromElfSo(io, allocator, path);
        }
        return loadFile(io, allocator, path);
    }

    /// Loads a compiled Hashed shared library (`.so`) directly via `.hashed.meta` and `.hashed.bc` (spec §11.1, §13).
    pub fn loadFromElfSo(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        const elf_bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited);
        const secs = try elf_sections.extractHashedSections(elf_bytes);
        const meta = if (secs.meta) |mb| try elf_sections.deserializeMeta(allocator, mb) else null;
        const mod = try allocator.create(Module);
        mod.* = .{
            .name = if (meta) |m| m.module_name else stemFromPath(path),
            .path = try allocator.dupe(u8, path),
            .is_dir = false,
            .is_so = true,
            .elf_meta = meta,
            .elf_bc = secs.bc,
        };
        return mod;
    }

    pub fn loadCFile(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        return loadCFileWithPolicy(io, allocator, path, .host_and_c23);
    }

    pub fn loadCFileWithPolicy(io: std.Io, allocator: std.mem.Allocator, path: []const u8, header_policy: c_compiler.HeaderPolicy) !*Module {
        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited);
        const res = try c_compiler.compileC23WithPolicy(allocator, source, header_policy);
        if (res.diagnostics.len > 0) {
            return error.C23CompileError;
        }
        const mod = try allocator.create(Module);
        mod.* = .{
            .name = stemFromPath(path),
            .path = try allocator.dupe(u8, path),
            .is_dir = false,
            .is_c = true,
            .source = source,
            .c_unit = res.unit,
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
        mod.nostdlib = mod.program.?.nostdlib;
        return mod;
    }

    pub fn loadDir(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !*Module {
        return loadDirWithPolicy(io, allocator, path, .host_and_c23);
    }

    pub fn loadDirWithPolicy(io: std.Io, allocator: std.mem.Allocator, path: []const u8, header_policy: c_compiler.HeaderPolicy) !*Module {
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
                    mod.nostdlib = mod.program.?.nostdlib;
                } else if (std.mem.endsWith(u8, entry.name, ".hd")) {
                    const child = try loadFile(io, allocator, child_path);
                    try children.append(allocator, .{
                        .name = child.name,
                        .module = child,
                    });
                } else if (std.mem.endsWith(u8, entry.name, ".c")) {
                    const child = try loadCFileWithPolicy(io, allocator, child_path, header_policy);
                    try children.append(allocator, .{
                        .name = child.name,
                        .module = child,
                    });
                }
            } else if (entry.kind == .directory) {
                const child = try loadDirWithPolicy(io, allocator, child_path, header_policy);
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

    /// Runs all build { ... } blocks bottom-up on the Hashed VM (spec §2.1, §9.2),
    /// including `compile_spirv_file(src, out, stage, entry)` shader compilation via Hashed's SPIR-V backend.
    pub fn runBuildsVm(self: *const Module, allocator: std.mem.Allocator, ts: *types_mod.TypeStore, vm: *vm_mod.Vm) !void {
        for (self.children) |child| {
            try child.module.runBuildsVm(allocator, ts, vm);
        }
        const prog = self.program orelse return;
        const base_dir = if (self.is_dir) self.path else (std.fs.path.dirname(self.path) orelse ".");

        for (prog.build_blocks) |bb| {
            const body = if (bb.* == .build_block) bb.build_block else bb;
            const exprs: []const *ast.Expr = if (body.* == .block) body.block else &.{body};

            var non_builtin: std.ArrayListUnmanaged(*ast.Expr) = .empty;
            for (exprs) |e| {
                if (e.* == .call and e.call.callee.* == .ident and std.mem.eql(u8, e.call.callee.ident, "compile_spirv_file") and e.call.args.len >= 4) {
                    const src_name = extractPlainString(e.call.args[0].value) orelse continue;
                    const out_name = extractPlainString(e.call.args[1].value) orelse continue;
                    const stage_name = extractPlainString(e.call.args[2].value) orelse continue;
                    const entry_name = extractPlainString(e.call.args[3].value) orelse continue;
                    if (vm.io) |live_io| {
                        const src_path = try std.fs.path.join(allocator, &.{ base_dir, src_name });
                        const out_path = try std.fs.path.join(allocator, &.{ base_dir, out_name });
                        for (self.children) |child| {
                            if (std.mem.eql(u8, child.module.path, src_path)) {
                                child.module.is_spirv = true;
                            }
                        }
                        const stage = codegen_spirv.Stage.parse(stage_name) orelse .compute;
                        const shader_mod = try Module.load(live_io, allocator, src_path);
                        const spv = try codegen_spirv.compileToSpirv(allocator, shader_mod, stage, entry_name);
                        var out_file = try std.Io.Dir.cwd().createFile(live_io, out_path, .{});
                        defer out_file.close(live_io);
                        try out_file.writeStreamingAll(live_io, spv);
                        if (vm.stdout) |so| {
                            so.print("Compiled SPIR-V {s} ({d} bytes, stage={s}, entry={s})\n", .{
                                out_path, spv.len, @tagName(stage), entry_name,
                            }) catch {};
                            so.flush() catch {};
                        }
                    }
                } else if (e.* == .call and e.call.callee.* == .ident and (std.mem.eql(u8, e.call.callee.ident, "mod_add") or std.mem.eql(u8, e.call.callee.ident, "mod_add_so")) and e.call.args.len >= 2) {
                    const mod_name = extractPlainString(e.call.args[0].value) orelse continue;
                    const req_path = extractPlainString(e.call.args[1].value) orelse continue;
                    const resolved = try sandbox.resolvePath(vm.io, allocator, vm.policy, req_path);
                    try vm.registered_modules.append(vm.allocator, .{
                        .name = mod_name,
                        .resolved_path = resolved,
                    });
                } else {
                    try non_builtin.append(allocator, e);
                }
            }

            if (non_builtin.items.len > 0) {
                const build_prog: ast.Program = .{
                    .nostdlib = prog.nostdlib,
                    .build_blocks = &.{},
                    .exprs = non_builtin.items,
                };
                var sema = sema_mod.Sema.init(allocator, ts) catch continue;
                const typed = sema.analyzeProgram(build_prog) catch continue;
                const bc_mod = bytecode.lowerToBytecode(allocator, ts, typed) catch continue;
                _ = try vm.runEntry(bc_mod);
            }
        }
    }

    fn extractPlainString(expr: *const ast.Expr) ?[]const u8 {
        if (expr.* == .string and expr.string.len == 1 and expr.string[0] == .text) {
            return expr.string[0].text;
        }
        return null;
    }

    /// Attaches modules registered via `std.mod.add` / `std.mod.add_so` during `runBuildsVm`
    /// into this module's `children` list (spec §9.3, §13.3).
    pub fn applyRegisteredModules(self: *Module, io: std.Io, allocator: std.mem.Allocator, vm: *const vm_mod.Vm) !void {
        if (vm.registered_modules.items.len == 0) return;
        const header_policy: c_compiler.HeaderPolicy = switch (vm.policy) {
            .project_mode => .c23_only,
            .path_mode => .host_and_c23,
        };
        var list: std.ArrayListUnmanaged(ChildModule) = .empty;
        for (vm.registered_modules.items) |rm| {
            var exists = false;
            for (self.children) |ch| {
                if (std.mem.eql(u8, ch.name, rm.name)) {
                    exists = true;
                    break;
                }
            }
            if (!exists) {
                for (list.items) |ch| {
                    if (std.mem.eql(u8, ch.name, rm.name)) {
                        exists = true;
                        break;
                    }
                }
            }
            if (exists) continue;
            const child = try loadWithPolicy(io, allocator, rm.resolved_path, header_policy);
            try list.append(allocator, .{ .name = rm.name, .module = child });
        }
        try list.appendSlice(allocator, self.children);
        self.children = try list.toOwnedSlice(allocator);
    }

    /// Returns true if this module should auto-import `std` (spec §9.3).
    pub fn shouldAutoImportStd(self: *const Module) bool {
        return !self.nostdlib;
    }

    /// Auto-imports `std` into `sema` from `libhashed_std.so` when present (spec §9.3, §13).
    pub fn autoImportStdIfNeeded(self: *const Module, io: ?std.Io, allocator: std.mem.Allocator, ts: *types_mod.TypeStore, sema: *sema_mod.Sema) !void {
        if (!self.shouldAutoImportStd()) return;
        const live_io = io orelse return;
        const candidates = [_][]const u8{
            "zig-out/lib/libhashed_std.so",
            "/usr/lib/libhashed_std.so",
            "/usr/local/lib/libhashed_std.so",
        };
        for (candidates) |cand| {
            const std_mod = loadFromElfSo(live_io, allocator, cand) catch continue;
            try std_mod.importElfSoIntoSema(ts, sema);
            return;
        }
    }

    /// Imports exported symbols & types from a `.so` module into a `Sema` environment (spec §11.1, §13).
    pub fn importElfSoIntoSema(self: *const Module, ts: *types_mod.TypeStore, sema: *sema_mod.Sema) !void {
        const meta = self.elf_meta orelse return;
        for (meta.types) |mt| {
            if (mt.is_abstract) {
                if ((try ts.lookupByName(mt.name)) == null) {
                    _ = try ts.createAbstract(mt.name, &.{});
                }
            }
        }
        for (meta.exports) |ex| {
            const sc = sema.currentScope();
            if (sc.findExact(ex.name, ex.type_id) == null) {
                try sc.slots.append(sema.allocator, .{
                    .id = sema.next_slot_id,
                    .name = ex.name,
                    .type_id = ex.type_id,
                    .is_const = true,
                    .is_global = sc.is_global,
                    .proc_id = if (ex.proc_id != elf_sections.LIB_ENTRY_ID) ex.proc_id else null,
                });
                sema.next_slot_id += 1;
            }
        }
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
