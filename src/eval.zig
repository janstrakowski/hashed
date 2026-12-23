const std = @import("std");
const ast = @import("ast.zig");
const value = @import("value.zig");

const builtin_info = @import("builtin");

pub const Value = value.Value;

pub const EvalError = error{
    UndefinedVariable,
    ImmutableVariable,
    TypeError,
    DivisionByZero,
    NotCallable,
    InvalidArgument,
    MissingField,
    UninitializedVariable,
    Panic,
    UnsupportedPlatform,
    OutOfMemory,
};

const Binding = struct {
    name: []const u8,
    val: Value,
    is_const: bool,
    initialized: bool,
};

pub const Env = struct {
    allocator: std.mem.Allocator,
    parent: ?*Env = null,
    bindings: std.ArrayListUnmanaged(Binding) = .empty,

    pub fn init(allocator: std.mem.Allocator, parent: ?*Env) Env {
        return .{
            .allocator = allocator,
            .parent = parent,
        };
    }

    pub fn define(self: *Env, name: []const u8, val: Value, is_const: bool, initialized: bool) !void {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) {
                b.val = val;
                b.is_const = is_const;
                b.initialized = initialized;
                return;
            }
        }
        try self.bindings.append(self.allocator, .{
            .name = name,
            .val = val,
            .is_const = is_const,
            .initialized = initialized,
        });
    }

    pub fn get(self: *const Env, name: []const u8) EvalError!Value {
        for (self.bindings.items) |b| {
            if (std.mem.eql(u8, b.name, name)) {
                if (!b.initialized) return error.UninitializedVariable;
                return b.val;
            }
        }
        if (self.parent) |p| return p.get(name);
        return error.UndefinedVariable;
    }

    pub fn assign(self: *Env, name: []const u8, val: Value) EvalError!void {
        for (self.bindings.items) |*b| {
            if (std.mem.eql(u8, b.name, name)) {
                if (b.is_const) return error.ImmutableVariable;
                b.val = val;
                b.initialized = true;
                return;
            }
        }
        if (self.parent) |p| return p.assign(name, val);
        return error.UndefinedVariable;
    }

    pub fn cloneChain(self: *const Env, allocator: std.mem.Allocator) !Env {
        var copy = Env.init(allocator, self.parent);
        try copy.bindings.appendSlice(allocator, self.bindings.items);
        return copy;
    }
};

const Flow = union(enum) {
    none,
    ret: Value,
    brk: struct { level: usize, val: Value },
    cont: usize,
    escape: struct { level: usize, val: Value },
    fail: Value,
};

const EvalResult = struct {
    val: Value,
    flow: Flow = .none,
};

pub const Evaluator = struct {
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    /// Map from AST node pointer of a `! expr` to its evaluated compile-time Value.
    comptime_values: std.AutoHashMapUnmanaged(*const ast.Expr, Value) = .empty,
    build_logs: std.ArrayListUnmanaged([]const u8) = .empty,
    linked_libs: std.ArrayListUnmanaged(std.DynLib) = .empty,
    linked_lib_names: std.ArrayListUnmanaged([]const u8) = .empty,
    included_lib_names: std.ArrayListUnmanaged([]const u8) = .empty,

    pub fn init(allocator: std.mem.Allocator, stdout: *std.Io.Writer, stderr: *std.Io.Writer) Evaluator {
        return .{
            .allocator = allocator,
            .stdout = stdout,
            .stderr = stderr,
        };
    }

    pub fn initGlobals(env: *Env) !void {
        try env.define("print", .{ .builtin = .print }, true, true);
        try env.define("println", .{ .builtin = .println }, true, true);
        try env.define("len", .{ .builtin = .len }, true, true);
        try env.define("type_of", .{ .builtin = .type_of }, true, true);
        try env.define("log", .{ .builtin = .log }, true, true);
        try env.define("assert", .{ .builtin = .assert }, true, true);
        try env.define("panic", .{ .builtin = .panic }, true, true);
        try env.define("syscall", .{ .builtin = .syscall }, true, true);
        try env.define("vec2", .{ .builtin = .vec2 }, true, true);
        try env.define("vec3", .{ .builtin = .vec3 }, true, true);
        try env.define("vec4", .{ .builtin = .vec4 }, true, true);
        try env.define("mat2", .{ .builtin = .mat2 }, true, true);
        try env.define("mat3", .{ .builtin = .mat3 }, true, true);
        try env.define("mat4", .{ .builtin = .mat4 }, true, true);
        try env.define("compile_spirv", .{ .builtin = .compile_spirv }, true, true);
        try env.define("compile_x64", .{ .builtin = .compile_x64 }, true, true);
        try env.define("dispatch_compute", .{ .builtin = .dispatch_compute }, true, true);
        try env.define("link_lib", .{ .builtin = .link_lib }, true, true);
        try env.define("include_lib", .{ .builtin = .include_lib }, true, true);
        try env.define("dynlib_open", .{ .builtin = .dynlib_open }, true, true);
        try env.define("dynlib_sym", .{ .builtin = .dynlib_sym }, true, true);
        try env.define("dynlib_call", .{ .builtin = .dynlib_call }, true, true);
        try env.define("dynlib_close", .{ .builtin = .dynlib_close }, true, true);
        try env.define("alloc_buf", .{ .builtin = .alloc_buf }, true, true);
        try env.define("read_u8", .{ .builtin = .read_u8 }, true, true);
        try env.define("read_i32", .{ .builtin = .read_i32 }, true, true);
        try env.define("read_u32", .{ .builtin = .read_u32 }, true, true);
        try env.define("read_u64", .{ .builtin = .read_u64 }, true, true);
        try env.define("read_f32", .{ .builtin = .read_f32 }, true, true);
        try env.define("write_u8", .{ .builtin = .write_u8 }, true, true);
        try env.define("write_i32", .{ .builtin = .write_i32 }, true, true);
        try env.define("write_u32", .{ .builtin = .write_u32 }, true, true);
        try env.define("write_u64", .{ .builtin = .write_u64 }, true, true);
        try env.define("write_f32", .{ .builtin = .write_f32 }, true, true);
        try env.define("memcpy_raw", .{ .builtin = .memcpy_raw }, true, true);
        try env.define("read_stdin", .{ .builtin = .read_stdin }, true, true);
        try env.define("write_hex", .{ .builtin = .write_hex }, true, true);
        try env.define("proc_ptr", .{ .builtin = .proc_ptr }, true, true);
    }

    pub fn runProgram(self: *Evaluator, prog: ast.Program) EvalError!Value {
        const rt_env = try self.allocEnv(null);
        try initGlobals(rt_env);
        return self.runProgramInEnv(prog, rt_env);
    }

    pub fn runProgramInEnv(self: *Evaluator, prog: ast.Program, rt_env: *Env) EvalError!Value {
        // 0. Open top-level `link ...;` dynamic libraries and record `include ...;` static libraries
        for (prog.links) |l| {
            _ = try self.openAndRecordLink(l.spec);
        }
        for (prog.includes) |inc| {
            try self.included_lib_names.append(self.allocator, inc.spec);
        }

        // 1. Run global build { ... } blocks at compile time
        for (prog.build_blocks) |bb| {
            const build_env = try self.allocEnv(null);
            try initGlobals(build_env);
            const inner = bb.build_block;
            const res = try self.evalExpr(inner, build_env);
            if (res.flow == .fail) {
                try self.panicWith(res.flow.fail);
            }
        }

        // 2. Comptime pass: evaluate all `! expr` expressions respecting block inheritance.
        //    In a block, subsequent `!`s inherit bindings from previous `!`s in that same block.
        //    Inner expressions/blocks inherit from outer `!`s, but never leak back out.
        const root_ct_env = try self.allocEnv(null);
        try initGlobals(root_ct_env);
        for (prog.exprs) |expr| {
            try self.runComptimePass(expr, root_ct_env);
        }

        // 3. Runtime evaluation pass
        var last: Value = .unit;
        for (prog.exprs) |expr| {
            const res = try self.evalExpr(expr, rt_env);
            last = res.val;
            switch (res.flow) {
                .ret => |rv| return rv,
                .fail => |fv| try self.panicWith(fv),
                else => {},
            }
        }
        return last;
    }

    pub fn allocEnv(self: *Evaluator, parent: ?*Env) EvalError!*Env {
        const env = try self.allocator.create(Env);
        env.* = Env.init(self.allocator, parent);
        return env;
    }

    fn panicWith(self: *Evaluator, reason: Value) EvalError!noreturn {
        self.stderr.writeAll("panic: ") catch {};
        reason.format(self.stderr) catch {};
        self.stderr.writeByte('\n') catch {};
        self.stderr.flush() catch {};
        return error.Panic;
    }

    pub fn runComptimePass(self: *Evaluator, expr: *const ast.Expr, ct_env: *Env) EvalError!void {
        switch (expr.*) {
            .comptime_expr => |inner| {
                // Evaluate in the current comptime env so subsequent `!`s in the same block inherit variables.
                const res = try self.evalExpr(inner, ct_env);
                try self.comptime_values.put(self.allocator, expr, res.val);
            },
            .block => |items| {
                // Inner block inherits from outer ct_env, but bindings do NOT leak out.
                var block_ct = Env.init(self.allocator, ct_env);
                for (items) |item| {
                    try self.runComptimePass(item, &block_ct);
                }
            },
            .if_expr => |ie| {
                var cond_ct = Env.init(self.allocator, ct_env);
                try self.runComptimePass(ie.cond, &cond_ct);
                var then_ct = Env.init(self.allocator, ct_env);
                try self.runComptimePass(ie.then_branch, &then_ct);
                if (ie.else_branch) |eb| {
                    var else_ct = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(eb, &else_ct);
                }
            },
            .loop_expr => |body| {
                var loop_ct = Env.init(self.allocator, ct_env);
                try self.runComptimePass(body, &loop_ct);
            },
            .const_decl => |d| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(d.value, &child);
            },
            .multi_const_decl => |d| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(d.value, &child);
            },
            .var_decl => |d| {
                if (d.value) |v| {
                    var child = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(v, &child);
                }
            },
            .multi_var_decl => |d| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(d.value, &child);
            },
            .assign => |a| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(a.value, &child);
            },
            .multi_assign => |a| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(a.value, &child);
            },
            .proc_lit => |pl| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(pl.body, &child);
            },
            .logic_expr => |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
            },
            .check_expr => |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
            },
            .fail_expr => |inner| if (inner) |v| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(v, &child);
            },
            .binary => |b| {
                var l = Env.init(self.allocator, ct_env);
                try self.runComptimePass(b.left, &l);
                var r = Env.init(self.allocator, ct_env);
                try self.runComptimePass(b.right, &r);
            },
            .unary => |u| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(u.operand, &child);
            },
            .tuple => |items| {
                for (items) |item| {
                    var child = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(item, &child);
                }
            },
            .struct_lit => |fields| {
                for (fields) |f| {
                    var child = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(f.value, &child);
                }
            },
            .string => |parts| {
                for (parts) |p| switch (p) {
                    .text => {},
                    .expr => |e| {
                        var child = Env.init(self.allocator, ct_env);
                        try self.runComptimePass(e, &child);
                    },
                };
            },
            .call => |c| {
                var ce = Env.init(self.allocator, ct_env);
                try self.runComptimePass(c.callee, &ce);
                for (c.args) |arg| {
                    var ae = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(arg.value, &ae);
                }
            },
            .ref_expr => |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
            },
            .index_expr => |ix| {
                var t = Env.init(self.allocator, ct_env);
                try self.runComptimePass(ix.target, &t);
                var k = Env.init(self.allocator, ct_env);
                try self.runComptimePass(ix.key, &k);
            },
            .field_access => |fa| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(fa.target, &child);
            },
            .ret => |vals| {
                for (vals) |inner| {
                    var child = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(inner, &child);
                }
            },
            .brk => |j| if (j.value) |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
            },
            .escape => |j| if (j.value) |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
            },
            .build_block => |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
            },
            .int_lit, .float_lit, .bool_lit, .ident, .unit, .cont => {},
        }
    }

    pub fn evalExpr(self: *Evaluator, expr: *const ast.Expr, env: *Env) EvalError!EvalResult {
        switch (expr.*) {
            .int_lit => |v| return .{ .val = .{ .int = v } },
            .float_lit => |v| return .{ .val = .{ .float = v } },
            .bool_lit => |v| return .{ .val = .{ .bool = v } },
            .unit => return .{ .val = .unit },
            .ident => |name| return .{ .val = try env.get(name) },
            .comptime_expr => |inner| {
                if (self.comptime_values.get(expr)) |cached| {
                    return .{ .val = cached };
                }
                // Fallback if evaluated inside a build block or dynamic comptime context
                return self.evalExpr(inner, env);
            },
            .build_block => return .{ .val = .unit },
            .proc_lit => |pl| return .{ .val = .{ .proc = .{
                .params = pl.params,
                .returns = pl.returns,
                .body = pl.body,
                .closure = @ptrCast(env),
            } } },
            .logic_expr => |inner| {
                const res = try self.evalExpr(inner, env);
                return switch (res.flow) {
                    .none => .{ .val = .{ .bool = true } },
                    .fail => .{ .val = .{ .bool = false } },
                    else => res,
                };
            },
            .check_expr => |inner| {
                const res = try self.evalExpr(inner, env);
                if (res.flow != .none) return res;
                if (res.val == .bool) {
                    if (!res.val.bool) {
                        return .{ .val = .unit, .flow = .{ .fail = .{ .string = "check failed" } } };
                    }
                    return .{ .val = .{ .bool = true } };
                }
                return res;
            },
            .fail_expr => |inner| {
                if (inner) |v| {
                    const res = try self.evalExpr(v, env);
                    if (res.flow != .none) return res;
                    return .{ .val = .unit, .flow = .{ .fail = res.val } };
                }
                return .{ .val = .unit, .flow = .{ .fail = .{ .string = "failure" } } };
            },
            .string => |parts| {
                var buf: std.ArrayListUnmanaged(u8) = .empty;
                for (parts) |p| switch (p) {
                    .text => |t| try buf.appendSlice(self.allocator, t),
                    .expr => |e| {
                        const res = try self.evalExpr(e, env);
                        if (res.flow != .none) return res;
                        var aw: std.Io.Writer.Allocating = .init(self.allocator);
                        defer aw.deinit();
                        res.val.format(&aw.writer) catch return error.OutOfMemory;
                        try buf.appendSlice(self.allocator, aw.written());
                    },
                };
                return .{ .val = .{ .string = try buf.toOwnedSlice(self.allocator) } };
            },
            .tuple => |items| {
                const out = try self.allocator.alloc(Value, items.len);
                for (items, 0..) |item, i| {
                    const res = try self.evalExpr(item, env);
                    if (res.flow != .none) return res;
                    out[i] = res.val;
                }
                return .{ .val = .{ .tuple = out } };
            },
            .struct_lit => |fields| {
                const out = try self.allocator.alloc(value.StructField, fields.len);
                for (fields, 0..) |f, i| {
                    const res = try self.evalExpr(f.value, env);
                    if (res.flow != .none) return res;
                    out[i] = .{ .name = f.name, .value = res.val };
                }
                return .{ .val = .{ .struct_val = out } };
            },
            .block => |items| {
                const block_env = try self.allocEnv(env);
                var last: Value = .unit;
                for (items) |item| {
                    const res = try self.evalExpr(item, block_env);
                    switch (res.flow) {
                        .none => last = res.val,
                        .escape => |esc| {
                            if (esc.level == 0) {
                                return .{ .val = esc.val, .flow = .none };
                            }
                            return .{ .val = .unit, .flow = .{ .escape = .{
                                .level = esc.level - 1,
                                .val = esc.val,
                            } } };
                        },
                        else => return res,
                    }
                }
                return .{ .val = last };
            },
            .const_decl => |d| {
                const res = try self.evalExpr(d.value, env);
                if (res.flow != .none) return res;
                try env.define(d.name, res.val, true, true);
                return .{ .val = res.val };
            },
            .multi_const_decl => |d| {
                const res = try self.evalExpr(d.value, env);
                if (res.flow != .none) return res;
                try bindMultiple(env, d.names, res.val, true, true);
                return .{ .val = res.val };
            },
            .var_decl => |d| {
                if (d.value) |v| {
                    const res = try self.evalExpr(v, env);
                    if (res.flow != .none) return res;
                    try env.define(d.name, res.val, false, true);
                    return .{ .val = res.val };
                }
                try env.define(d.name, .unit, false, false);
                return .{ .val = .unit };
            },
            .multi_var_decl => |d| {
                const res = try self.evalExpr(d.value, env);
                if (res.flow != .none) return res;
                try bindMultiple(env, d.names, res.val, false, true);
                return .{ .val = res.val };
            },
            .assign => |a| {
                const res = try self.evalExpr(a.value, env);
                if (res.flow != .none) return res;
                try env.assign(a.name, res.val);
                return .{ .val = res.val };
            },
            .multi_assign => |a| {
                const res = try self.evalExpr(a.value, env);
                if (res.flow != .none) return res;
                try bindMultiple(env, a.names, res.val, false, false);
                return .{ .val = res.val };
            },
            .unary => |u| {
                const res = try self.evalExpr(u.operand, env);
                if (res.flow != .none) return res;
                return .{ .val = try evalUnary(u.op, res.val) };
            },
            .binary => |b| {
                const lres = try self.evalExpr(b.left, env);
                if (lres.flow != .none) return lres;
                // Short-circuit for boolean `and` / `or`
                if (b.op == .@"and" and lres.val == .bool and !lres.val.bool) {
                    return .{ .val = .{ .bool = false } };
                }
                if (b.op == .@"or" and lres.val == .bool and lres.val.bool) {
                    return .{ .val = .{ .bool = true } };
                }
                const rres = try self.evalExpr(b.right, env);
                if (rres.flow != .none) return rres;
                return self.evalBinary(b.op, lres.val, rres.val);
            },
            .if_expr => |ie| {
                // `if` is based on failure rather than bools:
                //   cond succeeds -> then_branch
                //   cond fails    -> else_branch (or unit)
                const cres = try self.evalExpr(ie.cond, env);
                return switch (cres.flow) {
                    .none => self.evalExpr(ie.then_branch, env),
                    .fail => if (ie.else_branch) |eb|
                        self.evalExpr(eb, env)
                    else
                        .{ .val = .unit },
                    else => cres,
                };
            },
            .loop_expr => |body| {
                while (true) {
                    const res = try self.evalExpr(body, env);
                    switch (res.flow) {
                        .none => {},
                        .brk => |b| {
                            if (b.level == 0) {
                                return .{ .val = b.val, .flow = .none };
                            }
                            return .{ .val = .unit, .flow = .{ .brk = .{
                                .level = b.level - 1,
                                .val = b.val,
                            } } };
                        },
                        .cont => |lvl| {
                            if (lvl == 0) {
                                continue;
                            }
                            return .{ .val = .unit, .flow = .{ .cont = lvl - 1 } };
                        },
                        .escape, .ret, .fail => return res,
                    }
                }
            },
            .ret => |vals| {
                if (vals.len == 0) {
                    return .{ .val = .unit, .flow = .{ .ret = .unit } };
                }
                if (vals.len == 1) {
                    const res = try self.evalExpr(vals[0], env);
                    if (res.flow != .none) return res;
                    return .{ .val = res.val, .flow = .{ .ret = res.val } };
                }
                const out = try self.allocator.alloc(Value, vals.len);
                for (vals, 0..) |item, i| {
                    const res = try self.evalExpr(item, env);
                    if (res.flow != .none) return res;
                    out[i] = res.val;
                }
                const tv: Value = .{ .tuple = out };
                return .{ .val = tv, .flow = .{ .ret = tv } };
            },
            .brk => |j| {
                if (j.value) |inner| {
                    const res = try self.evalExpr(inner, env);
                    if (res.flow != .none) return res;
                    return .{ .val = res.val, .flow = .{ .brk = .{ .level = j.level, .val = res.val } } };
                }
                return .{ .val = .unit, .flow = .{ .brk = .{ .level = j.level, .val = .unit } } };
            },
            .cont => |level| return .{ .val = .unit, .flow = .{ .cont = level } },
            .escape => |j| {
                if (j.value) |inner| {
                    const res = try self.evalExpr(inner, env);
                    if (res.flow != .none) return res;
                    return .{ .val = res.val, .flow = .{ .escape = .{ .level = j.level, .val = res.val } } };
                }
                return .{ .val = .unit, .flow = .{ .escape = .{ .level = j.level, .val = .unit } } };
            },
            .field_access => |fa| {
                const target = try self.evalExpr(fa.target, env);
                if (target.flow != .none) return target;
                if (target.val != .struct_val) return error.TypeError;
                for (target.val.struct_val) |f| {
                    if (std.mem.eql(u8, f.name, fa.field)) {
                        return .{ .val = f.value };
                    }
                }
                return error.MissingField;
            },
            .ref_expr => |inner| {
                const res = try self.evalExpr(inner, env);
                if (res.flow != .none) return res;
                const ptr = try self.allocator.create(Value);
                ptr.* = res.val;
                return .{ .val = .{ .ref = ptr } };
            },
            .index_expr => |ix| {
                const t = try self.evalExpr(ix.target, env);
                if (t.flow != .none) return t;
                const k = try self.evalExpr(ix.key, env);
                if (k.flow != .none) return k;
                return .{ .val = try self.evalIndex(t.val, k.val) };
            },
            .call => |c| {
                const callee_res = try self.evalExpr(c.callee, env);
                if (callee_res.flow != .none) return callee_res;

                // Disambiguate `a[key]` indexing vs `proc[arg]` propagating call:
                // When brackets hold a single positional arg and `callee` is NOT callable, treat as indexing with bounds check!
                if (c.propagate and c.args.len == 1 and c.args[0].name == null and
                    callee_res.val != .proc and callee_res.val != .builtin)
                {
                    const key_res = try self.evalExpr(c.args[0].value, env);
                    if (key_res.flow != .none) return key_res;
                    return .{ .val = try self.evalIndex(callee_res.val, key_res.val) };
                }

                const call_res = switch (callee_res.val) {
                    .builtin => |builtin| blk: {
                        const arg_vals = try self.resolveBuiltinArgs(builtin, c.args, env);
                        break :blk try self.callBuiltin(builtin, arg_vals);
                    },
                    .proc => |pv| try self.callProc(pv, c.args, env),
                    else => return error.NotCallable,
                };

                if (call_res.flow == .fail and !c.propagate) {
                    try self.panicWith(call_res.flow.fail);
                }
                return call_res;
            },
        }
    }

    fn callProc(self: *Evaluator, pv: value.ProcValue, args: []const ast.CallArg, caller_env: *Env) EvalError!EvalResult {
        const closure_env: *Env = @ptrCast(@alignCast(pv.closure));
        const proc_env = try self.allocEnv(closure_env);

        const resolved = try self.allocator.alloc(?Value, pv.params.len);
        @memset(resolved, null);

        // Bind named args first
        for (args) |arg| {
            if (arg.name) |name| {
                var idx: ?usize = null;
                for (pv.params, 0..) |p, i| {
                    if (std.mem.eql(u8, p.name, name)) {
                        idx = i;
                        break;
                    }
                }
                const target = idx orelse return error.InvalidArgument;
                const res = try self.evalExpr(arg.value, caller_env);
                if (res.flow != .none) return res;
                resolved[target] = res.val;
            }
        }

        // Fill remaining parameter slots with positional args in order
        var slot: usize = 0;
        for (args) |arg| {
            if (arg.name != null) continue;
            while (slot < resolved.len and resolved[slot] != null) : (slot += 1) {}
            if (slot >= resolved.len) return error.InvalidArgument;
            const res = try self.evalExpr(arg.value, caller_env);
            if (res.flow != .none) return res;
            resolved[slot] = res.val;
            slot += 1;
        }

        for (pv.params, 0..) |p, i| {
            const val = resolved[i] orelse return error.InvalidArgument;
            try proc_env.define(p.name, val, true, true);
        }

        const res = try self.evalExpr(pv.body, proc_env);
        const raw_val: Value = switch (res.flow) {
            .none => res.val,
            .ret => |rv| rv,
            .fail => return res,
            .escape => |esc| esc.val,
            else => return res,
        };

        // If the procedure declares named return values, wrap them into a struct with those field names.
        if (pv.returns.len > 1) {
            var all_named = true;
            for (pv.returns) |r| {
                if (r.name == null) {
                    all_named = false;
                    break;
                }
            }
            if (all_named and raw_val == .tuple and raw_val.tuple.len == pv.returns.len) {
                const fields = try self.allocator.alloc(value.StructField, pv.returns.len);
                for (pv.returns, 0..) |r, i| {
                    fields[i] = .{ .name = r.name.?, .value = raw_val.tuple[i] };
                }
                return .{ .val = .{ .struct_val = fields } };
            }
        }

        return .{ .val = raw_val };
    }

    fn resolveBuiltinArgs(
        self: *Evaluator,
        builtin: value.Builtin,
        args: []const ast.CallArg,
        env: *Env,
    ) EvalError![]const Value {
        const param_names: []const []const u8 = switch (builtin) {
            .print, .println, .len, .type_of => &.{"value"},
            .log => &.{"message"},
            .assert => &.{ "cond", "message" },
            .panic => &.{"message"},
            .syscall => &.{ "num", "a1", "a2", "a3", "a4", "a5", "a6" },
            .vec2 => &.{ "x", "y" },
            .vec3 => &.{ "x", "y", "z" },
            .vec4 => &.{ "x", "y", "z", "w" },
            .mat2 => &.{ "c0", "c1" },
            .mat3 => &.{ "c0", "c1", "c2" },
            .mat4 => &.{ "c0", "c1", "c2", "c3" },
            .compile_spirv => &.{ "proc", "stage" },
            .compile_x64 => &.{"target"},
            .dispatch_compute => &.{ "shader", "input" },
            .link_lib => &.{"name"},
            .include_lib => &.{"name"},
            .dynlib_open => &.{"path"},
            .dynlib_sym => &.{ "handle", "name" },
            .dynlib_call => &.{ "fn_ptr", "a0", "a1", "a2", "a3", "a4", "a5" },
            .dynlib_close => &.{"handle"},
            .alloc_buf => &.{"size"},
            .read_u8, .read_i32, .read_u32, .read_u64, .read_f32 => &.{"ptr"},
            .write_u8, .write_i32, .write_u32, .write_u64, .write_f32 => &.{ "ptr", "val" },
            .memcpy_raw => &.{ "dst", "src", "len" },
            .read_stdin => &.{"max_bytes"},
            .write_hex => &.{ "ptr", "len" },
            .proc_ptr => &.{"proc"},
        };

        const resolved = try self.allocator.alloc(?Value, @max(param_names.len, args.len));
        @memset(resolved, null);

        // Bind named args first
        for (args) |arg| {
            if (arg.name) |name| {
                var idx: ?usize = null;
                for (param_names, 0..) |pn, i| {
                    if (std.mem.eql(u8, pn, name)) {
                        idx = i;
                        break;
                    }
                }
                const target = idx orelse return error.InvalidArgument;
                const res = try self.evalExpr(arg.value, env);
                resolved[target] = res.val;
            }
        }

        // Fill remaining slots with positional args in order
        var slot: usize = 0;
        for (args) |arg| {
            if (arg.name != null) continue;
            while (slot < resolved.len and resolved[slot] != null) : (slot += 1) {}
            if (slot >= resolved.len) return error.InvalidArgument;
            const res = try self.evalExpr(arg.value, env);
            resolved[slot] = res.val;
            slot += 1;
        }

        var count: usize = 0;
        while (count < resolved.len and resolved[count] != null) : (count += 1) {}
        const out = try self.allocator.alloc(Value, count);
        for (0..count) |i| {
            out[i] = resolved[i].?;
        }
        return out;
    }

    fn callBuiltin(self: *Evaluator, builtin: value.Builtin, args: []const Value) EvalError!EvalResult {
        switch (builtin) {
            .print => {
                for (args) |a| {
                    a.format(self.stdout) catch return error.OutOfMemory;
                }
                self.stdout.flush() catch return error.OutOfMemory;
                return .{ .val = .unit };
            },
            .println => {
                for (args) |a| {
                    a.format(self.stdout) catch return error.OutOfMemory;
                }
                self.stdout.writeByte('\n') catch return error.OutOfMemory;
                self.stdout.flush() catch return error.OutOfMemory;
                return .{ .val = .unit };
            },
            .len => {
                if (args.len != 1) return error.InvalidArgument;
                return .{ .val = switch (args[0]) {
                    .string => |s| .{ .int = @intCast(s.len) },
                    .tuple => |t| .{ .int = @intCast(t.len) },
                    .struct_val => |f| .{ .int = @intCast(f.len) },
                    else => return error.TypeError,
                } };
            },
            .type_of => {
                if (args.len != 1) return error.InvalidArgument;
                return .{ .val = .{ .string = args[0].typeName() } };
            },
            .log => {
                if (args.len != 1) return error.InvalidArgument;
                var aw: std.Io.Writer.Allocating = .init(self.allocator);
                defer aw.deinit();
                args[0].format(&aw.writer) catch return error.OutOfMemory;
                const msg = try self.allocator.dupe(u8, aw.written());
                try self.build_logs.append(self.allocator, msg);
                self.stderr.print("[build] {s}\n", .{msg}) catch return error.OutOfMemory;
                self.stderr.flush() catch return error.OutOfMemory;
                return .{ .val = .unit };
            },
            .assert => {
                if (args.len < 1 or args.len > 2) return error.InvalidArgument;
                const ok = switch (args[0]) {
                    .bool => |b| b,
                    else => return error.TypeError,
                };
                if (!ok) {
                    const msg: Value = if (args.len == 2) args[1] else .{ .string = "assertion failed" };
                    return .{ .val = .unit, .flow = .{ .fail = msg } };
                }
                return .{ .val = .unit };
            },
            .panic => {
                const msg: Value = if (args.len >= 1) args[0] else .{ .string = "panic" };
                try self.panicWith(msg);
            },
            .syscall => {
                if (args.len < 1 or args.len > 7) return error.InvalidArgument;
                if (builtin_info.os.tag != .linux or builtin_info.cpu.arch != .x86_64) {
                    return error.UnsupportedPlatform;
                }
                var regs: [7]usize = .{ 0, 0, 0, 0, 0, 0, 0 };
                for (args, 0..) |a, i| {
                    regs[i] = switch (a) {
                        .int => |iv| @bitCast(@as(isize, @intCast(iv))),
                        .string => |s| @intFromPtr(s.ptr),
                        else => return error.TypeError,
                    };
                }
                const ret: isize = asm volatile ("syscall"
                    : [ret] "={rax}" (-> isize),
                    : [num] "{rax}" (regs[0]),
                      [a1] "{rdi}" (regs[1]),
                      [a2] "{rsi}" (regs[2]),
                      [a3] "{rdx}" (regs[3]),
                      [a4] "{r10}" (regs[4]),
                      [a5] "{r8}" (regs[5]),
                      [a6] "{r9}" (regs[6]),
                    : .{ .rcx = true, .r11 = true, .memory = true }
                );
                return .{ .val = .{ .int = @as(i128, ret) } };
            },
            .vec2, .vec3, .vec4 => {
                const expected: usize = switch (builtin) {
                    .vec2 => 2,
                    .vec3 => 3,
                    .vec4 => 4,
                    else => unreachable,
                };
                if (args.len != expected) return error.InvalidArgument;
                const items = try self.allocator.alloc(Value, expected);
                for (args, 0..) |a, i| items[i] = a;
                return .{ .val = .{ .tuple = items } };
            },
            .mat2, .mat3, .mat4 => {
                const expected: usize = switch (builtin) {
                    .mat2 => 2,
                    .mat3 => 3,
                    .mat4 => 4,
                    else => unreachable,
                };
                if (args.len != expected) return error.InvalidArgument;
                const cols = try self.allocator.alloc(Value, expected);
                for (args, 0..) |a, i| cols[i] = a;
                return .{ .val = .{ .tuple = cols } };
            },
            .compile_spirv => {
                const spirv = @import("codegen_spirv.zig");
                if (args.len < 1 or args.len > 2) return error.InvalidArgument;
                const stage_str = if (args.len == 2 and args[1] == .string) args[1].string else "compute";
                const stage = spirv.Stage.parse(stage_str) orelse return error.InvalidArgument;
                if (args[0] != .proc) return error.TypeError;
                const spv_bytes = spirv.compileProcToSpirv(self.allocator, "main", args[0].proc.body, stage) catch return error.OutOfMemory;
                const fields = try self.allocator.alloc(value.StructField, 5);
                fields[0] = .{ .name = "backend", .value = .{ .string = "spirv" } };
                fields[1] = .{ .name = "stage", .value = .{ .string = stage_str } };
                fields[2] = .{ .name = "word_count", .value = .{ .int = @intCast(spv_bytes.len / 4) } };
                fields[3] = .{ .name = "byte_len", .value = .{ .int = @intCast(spv_bytes.len) } };
                fields[4] = .{ .name = "proc", .value = args[0] };
                return .{ .val = .{ .struct_val = fields } };
            },
            .compile_x64 => {
                const target = if (args.len >= 1 and args[0] == .string) args[0].string else "main";
                const fields = try self.allocator.alloc(value.StructField, 3);
                fields[0] = .{ .name = "backend", .value = .{ .string = "x86_64-linux" } };
                fields[1] = .{ .name = "target", .value = .{ .string = target } };
                fields[2] = .{ .name = "format", .value = .{ .string = "elf64" } };
                return .{ .val = .{ .struct_val = fields } };
            },
            .dispatch_compute => {
                if (args.len != 2) return error.InvalidArgument;
                const shader_proc: value.ProcValue = switch (args[0]) {
                    .proc => |pv| pv,
                    .struct_val => |fields| blk: {
                        var found: ?value.ProcValue = null;
                        for (fields) |f| {
                            if (std.mem.eql(u8, f.name, "proc") and f.value == .proc) {
                                found = f.value.proc;
                                break;
                            }
                        }
                        break :blk found orelse return error.TypeError;
                    },
                    else => return error.TypeError,
                };
                const items: []const Value = switch (args[1]) {
                    .tuple, .slice, .multi_ptr => |xs| xs,
                    else => &.{args[1]},
                };
                const out = try self.allocator.alloc(Value, items.len);
                const closure_env: *Env = @ptrCast(@alignCast(shader_proc.closure));
                for (items, 0..) |item, i| {
                    const proc_env = try self.allocEnv(closure_env);
                    if (shader_proc.params.len >= 1) {
                        try proc_env.define(shader_proc.params[0].name, item, true, true);
                    }
                    const res = try self.evalExpr(shader_proc.body, proc_env);
                    out[i] = switch (res.flow) {
                        .none => res.val,
                        .ret => |rv| rv,
                        .escape => |esc| esc.val,
                        .fail => |fv| try self.panicWith(fv),
                        else => res.val,
                    };
                }
                return .{ .val = .{ .tuple = out } };
            },
            .link_lib => {
                if (args.len != 1 or args[0] != .string) return error.InvalidArgument;
                const handle = try self.openAndRecordLink(args[0].string);
                return .{ .val = .{ .int = @intCast(handle) } };
            },
            .include_lib => {
                if (args.len != 1 or args[0] != .string) return error.InvalidArgument;
                try self.included_lib_names.append(self.allocator, args[0].string);
                return .{ .val = .unit };
            },
            .dynlib_open => {
                if (args.len != 1 or args[0] != .string) return error.InvalidArgument;
                const handle = self.openAndRecordLink(args[0].string) catch {
                    return .{ .val = .unit, .flow = .{ .fail = .{ .string = "failed to open shared library" } } };
                };
                return .{ .val = .{ .int = @intCast(handle) } };
            },
            .dynlib_sym => {
                if (args.len != 2 or args[0] != .int or args[1] != .string) return error.InvalidArgument;
                const idx: usize = @intCast(args[0].int);
                if (idx >= self.linked_libs.items.len) return error.InvalidArgument;
                const name_z = try self.allocator.allocSentinel(u8, args[1].string.len, 0);
                @memcpy(name_z, args[1].string);
                const sym_ptr = self.linked_libs.items[idx].lookup(*anyopaque, name_z) orelse {
                    return .{ .val = .unit, .flow = .{ .fail = .{ .string = "symbol not found" } } };
                };
                return .{ .val = .{ .int = @intCast(@intFromPtr(sym_ptr)) } };
            },
            .dynlib_call => {
                if (args.len < 1 or args.len > 7 or args[0] != .int) return error.InvalidArgument;
                const fn_addr: usize = @intCast(args[0].int);
                var cargs: [6]usize = .{ 0, 0, 0, 0, 0, 0 };
                for (args[1..], 0..) |a, i| {
                    cargs[i] = switch (a) {
                        .int => |iv| @bitCast(@as(isize, @intCast(iv))),
                        .string => |s| @intFromPtr(s.ptr),
                        .bool => |b| @intFromBool(b),
                        .unit => 0,
                        else => return error.TypeError,
                    };
                }
                const Fn6 = *const fn (usize, usize, usize, usize, usize, usize) callconv(.c) isize;
                const func: Fn6 = @ptrFromInt(fn_addr);
                const ret = func(cargs[0], cargs[1], cargs[2], cargs[3], cargs[4], cargs[5]);
                return .{ .val = .{ .int = @as(i128, ret) } };
            },
            .dynlib_close => {
                if (args.len != 1 or args[0] != .int) return error.InvalidArgument;
                const idx: usize = @intCast(args[0].int);
                if (idx < self.linked_libs.items.len) {
                    self.linked_libs.items[idx].close();
                }
                return .{ .val = .unit };
            },
            .alloc_buf => {
                if (args.len != 1 or args[0] != .int or args[0].int < 0) return error.InvalidArgument;
                const buf = try self.allocator.alloc(u8, @intCast(args[0].int));
                @memset(buf, 0);
                return .{ .val = .{ .int = @intCast(@intFromPtr(buf.ptr)) } };
            },
            .read_u8 => {
                if (args.len != 1 or args[0] != .int) return error.InvalidArgument;
                const ptr: *const u8 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                return .{ .val = .{ .int = @as(i128, ptr.*) } };
            },
            .read_i32 => {
                if (args.len != 1 or args[0] != .int) return error.InvalidArgument;
                const ptr: *const i32 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                return .{ .val = .{ .int = @as(i128, ptr.*) } };
            },
            .read_u32 => {
                if (args.len != 1 or args[0] != .int) return error.InvalidArgument;
                const ptr: *const u32 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                return .{ .val = .{ .int = @as(i128, ptr.*) } };
            },
            .read_u64 => {
                if (args.len != 1 or args[0] != .int) return error.InvalidArgument;
                const ptr: *const u64 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                return .{ .val = .{ .int = @as(i128, ptr.*) } };
            },
            .read_f32 => {
                if (args.len != 1 or args[0] != .int) return error.InvalidArgument;
                const ptr: *const f32 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                return .{ .val = .{ .float = @floatCast(ptr.*) } };
            },
            .write_u8 => {
                if (args.len != 2 or args[0] != .int or args[1] != .int) return error.InvalidArgument;
                const ptr: *u8 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                ptr.* = @truncate(@as(u128, @bitCast(args[1].int)));
                return .{ .val = .unit };
            },
            .write_i32 => {
                if (args.len != 2 or args[0] != .int or args[1] != .int) return error.InvalidArgument;
                const ptr: *i32 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                ptr.* = @truncate(@as(i128, args[1].int));
                return .{ .val = .unit };
            },
            .write_u32 => {
                if (args.len != 2 or args[0] != .int or args[1] != .int) return error.InvalidArgument;
                const ptr: *u32 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                ptr.* = @truncate(@as(u128, @bitCast(args[1].int)));
                return .{ .val = .unit };
            },
            .write_u64 => {
                if (args.len != 2 or args[0] != .int or args[1] != .int) return error.InvalidArgument;
                const ptr: *u64 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                ptr.* = @truncate(@as(u128, @bitCast(args[1].int)));
                return .{ .val = .unit };
            },
            .write_f32 => {
                if (args.len != 2 or args[0] != .int) return error.InvalidArgument;
                const ptr: *f32 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                const fv: f32 = switch (args[1]) {
                    .float => |f| @floatCast(f),
                    .int => |iv| @floatFromInt(iv),
                    else => return error.TypeError,
                };
                ptr.* = fv;
                return .{ .val = .unit };
            },
            .memcpy_raw => {
                if (args.len != 3 or args[0] != .int or args[2] != .int or args[2].int < 0) return error.InvalidArgument;
                const dst: [*]u8 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                const n: usize = @intCast(args[2].int);
                const src: [*]const u8 = switch (args[1]) {
                    .int => |iv| @ptrFromInt(@as(usize, @intCast(iv))),
                    .string => |s| s.ptr,
                    else => return error.TypeError,
                };
                @memcpy(dst[0..n], src[0..n]);
                return .{ .val = .unit };
            },
            .proc_ptr => {
                return .{ .val = .{ .int = 0 } };
            },
            .read_stdin => {
                const max_bytes: usize = if (args.len >= 1 and args[0] == .int and args[0].int > 0)
                    @intCast(args[0].int)
                else
                    65536;
                const buf = try self.allocator.alloc(u8, max_bytes);
                var total: usize = 0;
                while (total < max_bytes) {
                    const n: isize = if (builtin_info.os.tag == .linux and builtin_info.cpu.arch == .x86_64)
                        asm volatile ("syscall"
                            : [ret] "={rax}" (-> isize),
                            : [num] "{rax}" (@as(usize, 0)), // sys_read
                              [a1] "{rdi}" (@as(usize, 0)), // stdin
                              [a2] "{rsi}" (@intFromPtr(buf.ptr + total)),
                              [a3] "{rdx}" (max_bytes - total),
                            : .{ .rcx = true, .r11 = true, .memory = true }
                        )
                    else
                        0;
                    if (n <= 0) break;
                    total += @intCast(n);
                }
                return .{ .val = .{ .string = buf[0..total] } };
            },
            .write_hex => {
                if (args.len != 2 or args[0] != .int or args[1] != .int or args[1].int < 0) return error.InvalidArgument;
                const ptr: [*]const u8 = @ptrFromInt(@as(usize, @intCast(args[0].int)));
                const n: usize = @intCast(args[1].int);
                const hex_chars = "0123456789abcdef";
                for (ptr[0..n]) |byte| {
                    const pair = [2]u8{ hex_chars[byte >> 4], hex_chars[byte & 0x0F] };
                    self.stdout.writeAll(&pair) catch return error.OutOfMemory;
                }
                self.stdout.writeByte('\n') catch return error.OutOfMemory;
                self.stdout.flush() catch return error.OutOfMemory;
                return .{ .val = .unit };
            },
        }
    }

    fn openAndRecordLink(self: *Evaluator, spec: []const u8) EvalError!usize {
        for (self.linked_lib_names.items, 0..) |existing, i| {
            if (std.mem.eql(u8, existing, spec)) return i;
        }
        var lib = std.DynLib.open(spec) catch blk: {
            const alt = try std.fmt.allocPrint(self.allocator, "lib{s}.so", .{spec});
            break :blk std.DynLib.open(alt) catch return error.InvalidArgument;
        };
        const idx = self.linked_libs.items.len;
        errdefer lib.close();
        try self.linked_libs.append(self.allocator, lib);
        try self.linked_lib_names.append(self.allocator, spec);
        return idx;
    }

    fn evalIndex(self: *Evaluator, target: Value, key: Value) EvalError!Value {
        switch (target) {
            .tuple, .slice, .multi_ptr => |items| {
                if (key != .int) return error.TypeError;
                if (key.int < 0 or key.int >= @as(i128, @intCast(items.len))) {
                    try self.panicWith(.{ .string = "index out of bounds" });
                }
                return items[@intCast(key.int)];
            },
            .string => |s| {
                if (key != .int) return error.TypeError;
                if (key.int < 0 or key.int >= @as(i128, @intCast(s.len))) {
                    try self.panicWith(.{ .string = "index out of bounds" });
                }
                return .{ .int = @as(i128, s[@intCast(key.int)]) };
            },
            .struct_val => |fields| {
                if (key == .string) {
                    for (fields) |f| {
                        if (std.mem.eql(u8, f.name, key.string)) return f.value;
                    }
                    try self.panicWith(.{ .string = "missing struct field" });
                }
                if (key == .int) {
                    if (key.int < 0 or key.int >= @as(i128, @intCast(fields.len))) {
                        try self.panicWith(.{ .string = "index out of bounds" });
                    }
                    return fields[@intCast(key.int)].value;
                }
                return error.TypeError;
            },
            else => return error.TypeError,
        }
    }

    fn evalUnary(op: ast.UnaryOp, operand: Value) EvalError!Value {
        return switch (op) {
            .neg => switch (operand) {
                .int => |v| .{ .int = -v },
                .float => |v| .{ .float = -v },
                else => error.TypeError,
            },
            .pos => switch (operand) {
                .int, .float => operand,
                else => error.TypeError,
            },
            .not => switch (operand) {
                .bool => |v| .{ .bool = !v },
                .int => |v| .{ .int = ~v },
                else => error.TypeError,
            },
        };
    }

    fn evalBinary(self: *Evaluator, op: ast.BinaryOp, left: Value, right: Value) EvalError!EvalResult {
        switch (op) {
            .eq => return .{ .val = .{ .bool = left.eql(right) } },
            .neq => return .{ .val = .{ .bool = !left.eql(right) } },
            .@"and" => {
                if (left == .bool and right == .bool) return .{ .val = .{ .bool = left.bool and right.bool } };
                if (left == .int and right == .int) return .{ .val = .{ .int = left.int & right.int } };
                return error.TypeError;
            },
            .@"or" => {
                if (left == .bool and right == .bool) return .{ .val = .{ .bool = left.bool or right.bool } };
                if (left == .int and right == .int) return .{ .val = .{ .int = left.int | right.int } };
                return error.TypeError;
            },
            .xor => {
                if (left == .bool and right == .bool) return .{ .val = .{ .bool = left.bool != right.bool } };
                if (left == .int and right == .int) return .{ .val = .{ .int = left.int ^ right.int } };
                return error.TypeError;
            },
            .add => {
                if (left == .string and right == .string) {
                    const out = try self.allocator.alloc(u8, left.string.len + right.string.len);
                    @memcpy(out[0..left.string.len], left.string);
                    @memcpy(out[left.string.len..], right.string);
                    return .{ .val = .{ .string = out } };
                }
                if (left == .int and right == .int) return .{ .val = .{ .int = left.int + right.int } };
                if (isNumber(left) and isNumber(right)) return .{ .val = .{ .float = toFloat(left) + toFloat(right) } };
                return error.TypeError;
            },
            .sub => {
                if (left == .int and right == .int) return .{ .val = .{ .int = left.int - right.int } };
                if (isNumber(left) and isNumber(right)) return .{ .val = .{ .float = toFloat(left) - toFloat(right) } };
                return error.TypeError;
            },
            .mul => {
                if (left == .int and right == .int) return .{ .val = .{ .int = left.int * right.int } };
                if (isNumber(left) and isNumber(right)) return .{ .val = .{ .float = toFloat(left) * toFloat(right) } };
                return error.TypeError;
            },
            .div => {
                if (left == .int and right == .int) {
                    if (right.int == 0) return .{ .val = .unit, .flow = .{ .fail = .{ .string = "division by zero" } } };
                    return .{ .val = .{ .int = @divTrunc(left.int, right.int) } };
                }
                if (isNumber(left) and isNumber(right)) {
                    const r = toFloat(right);
                    if (r == 0.0) return .{ .val = .unit, .flow = .{ .fail = .{ .string = "division by zero" } } };
                    return .{ .val = .{ .float = toFloat(left) / r } };
                }
                return error.TypeError;
            },
            .mod => {
                if (left == .int and right == .int) {
                    if (right.int == 0) return .{ .val = .unit, .flow = .{ .fail = .{ .string = "modulo by zero" } } };
                    return .{ .val = .{ .int = @rem(left.int, right.int) } };
                }
                return error.TypeError;
            },
            .lt, .gt, .lte, .gte => {
                if (!isNumber(left) or !isNumber(right)) return error.TypeError;
                const l = toFloat(left);
                const r = toFloat(right);
                return .{ .val = .{ .bool = switch (op) {
                    .lt => l < r,
                    .gt => l > r,
                    .lte => l <= r,
                    .gte => l >= r,
                    else => unreachable,
                } } };
            },
        }
    }
};

fn bindMultiple(env: *Env, names: []const []const u8, val: Value, is_const: bool, define_new: bool) EvalError!void {
    switch (val) {
        .tuple => |items| {
            if (items.len < names.len) return error.InvalidArgument;
            for (names, 0..) |name, i| {
                if (define_new) {
                    try env.define(name, items[i], is_const, true);
                } else {
                    try env.assign(name, items[i]);
                }
            }
        },
        .struct_val => |fields| {
            if (fields.len < names.len) return error.InvalidArgument;
            for (names, 0..) |name, i| {
                if (define_new) {
                    try env.define(name, fields[i].value, is_const, true);
                } else {
                    try env.assign(name, fields[i].value);
                }
            }
        },
        else => return error.TypeError,
    }
}

fn isNumber(v: Value) bool {
    return v == .int or v == .float;
}

fn toFloat(v: Value) f64 {
    return switch (v) {
        .int => |i| @floatFromInt(i),
        .float => |f| f,
        else => unreachable,
    };
}

test "eval arithmetic, bitwise/logical ops, string interpolation, structs" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\build { log("building"); }
        \\const bits = 0b1010 or 0b0101;
        \\const flag = (true and not false) xor false;
        \\const s = (x = bits, y = 0x1.8p3);
        \\println("bits=${s.x}, y=${s.y}, flag=${flag}");
        \\s.x
    ;

    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();

    var out_aw: std.Io.Writer.Allocating = .init(alloc);
    defer out_aw.deinit();
    var err_aw: std.Io.Writer.Allocating = .init(alloc);
    defer err_aw.deinit();

    var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
    const result = try ev.runProgram(prog);

    try std.testing.expectEqual(@as(i128, 15), result.int);
    try std.testing.expectEqualStrings("bits=15, y=12, flag=true\n", out_aw.written());
    try std.testing.expectEqualStrings("[build] building\n", err_aw.written());
}

test "eval break^, continue^, escape^, and comptime ! inheritance" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\const outer = {
        \\    ! const a = 10;
        \\    const inner = {
        \\        ! const a = a + 5;
        \\        escape ! a;
        \\    };
        \\    const from_outer = ! a;
        \\    (inner, from_outer)
        \\};
        \\const looped = loop {
        \\    loop {
        \\        break^ 77;
        \\    };
        \\    break 0;
        \\};
        \\(outer, looped)
    ;

    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();

    var out_aw: std.Io.Writer.Allocating = .init(alloc);
    defer out_aw.deinit();
    var err_aw: std.Io.Writer.Allocating = .init(alloc);
    defer err_aw.deinit();

    var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
    const result = try ev.runProgram(prog);

    // outer = (15, 10) — inner `!` inherited `a = 10`, shadowed it with `15`, did NOT leak back out!
    // looped = 77 — `break^` broke the outer loop directly!
    try std.testing.expectEqual(@as(i128, 15), result.tuple[0].tuple[0].int);
    try std.testing.expectEqual(@as(i128, 10), result.tuple[0].tuple[1].int);
    try std.testing.expectEqual(@as(i128, 77), result.tuple[1].int);
}

test "eval procedures, multi-returns, failure propagation, if/logic/check, assert" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\proc divmod(a: int, b: int) -> q: int, r: int {
        \\    return a / b, a % b;
        \\}
        \\const res = divmod[17, 5];
        \\assert res.q == 3, "expected q == 3";
        \\assert res.r == 2;
        \\const q, r = divmod[b = 4, 13];
        \\assert q == 3 and r == 1;
        \\const ok = logic divmod[10, 0];
        \\assert ok == false;
        \\const fallback = if divmod[10, 0] { 1 } else { 99 };
        \\assert fallback == 99;
        \\const checked = if check (1 == 1) { 7 } else { 8 };
        \\assert checked == 7;
        \\const lazy_proc = proc { return 123; };
        \\assert lazy_proc() == 123;
        \\(res.q, res.r, fallback, checked)
    ;

    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();

    var out_aw: std.Io.Writer.Allocating = .init(alloc);
    defer out_aw.deinit();
    var err_aw: std.Io.Writer.Allocating = .init(alloc);
    defer err_aw.deinit();

    var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
    const result = try ev.runProgram(prog);

    try std.testing.expectEqual(@as(i128, 3), result.tuple[0].int);
    try std.testing.expectEqual(@as(i128, 2), result.tuple[1].int);
    try std.testing.expectEqual(@as(i128, 99), result.tuple[2].int);
    try std.testing.expectEqual(@as(i128, 7), result.tuple[3].int);
}

test "eval abc() panics on failure and direct linux amd64 syscall" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // 1. abc() must panic on failure
    {
        const src =
            \\proc boom() -> int { return 1 / 0; }
            \\boom()
        ;
        const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
        var p = parser_mod.Parser.init(alloc, src, tokens);
        const prog = try p.parseProgram();
        var out_aw: std.Io.Writer.Allocating = .init(alloc);
        defer out_aw.deinit();
        var err_aw: std.Io.Writer.Allocating = .init(alloc);
        defer err_aw.deinit();
        var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
        try std.testing.expectError(error.Panic, ev.runProgram(prog));
        try std.testing.expectEqualStrings("panic: division by zero\n", err_aw.written());
    }

    // 2. Linux amd64 syscall: getpid (39)
    if (builtin_info.os.tag == .linux and builtin_info.cpu.arch == .x86_64) {
        const src = "syscall(39)";
        const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
        var p = parser_mod.Parser.init(alloc, src, tokens);
        const prog = try p.parseProgram();
        var out_aw: std.Io.Writer.Allocating = .init(alloc);
        defer out_aw.deinit();
        var err_aw: std.Io.Writer.Allocating = .init(alloc);
        defer err_aw.deinit();
        var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
        const pid = try ev.runProgram(prog);
        try std.testing.expect(pid.int > 0);
    }
}

test "eval indexing bounds checks, &ref, and panic" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Valid indexing & &ref
    {
        const src =
            \\const arr: int[] = (10, 20, 30);
            \\const s = (name = "Hashed", ver = 1);
            \\const r = &arr[1];
            \\(arr[2], s["ver"], r)
        ;
        const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
        var p = parser_mod.Parser.init(alloc, src, tokens);
        const prog = try p.parseProgram();
        var out_aw: std.Io.Writer.Allocating = .init(alloc);
        defer out_aw.deinit();
        var err_aw: std.Io.Writer.Allocating = .init(alloc);
        defer err_aw.deinit();
        var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
        const res = try ev.runProgram(prog);
        try std.testing.expectEqual(@as(i128, 30), res.tuple[0].int);
        try std.testing.expectEqual(@as(i128, 1), res.tuple[1].int);
        try std.testing.expectEqual(@as(i128, 20), res.tuple[2].ref.int);
    }

    // Out-of-bounds panic
    {
        const src =
            \\const arr: int[] = (10, 20);
            \\arr[5]
        ;
        const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
        var p = parser_mod.Parser.init(alloc, src, tokens);
        const prog = try p.parseProgram();
        var out_aw: std.Io.Writer.Allocating = .init(alloc);
        defer out_aw.deinit();
        var err_aw: std.Io.Writer.Allocating = .init(alloc);
        defer err_aw.deinit();
        var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
        try std.testing.expectError(error.Panic, ev.runProgram(prog));
        try std.testing.expectEqualStrings("panic: index out of bounds\n", err_aw.written());
    }

    // Explicit panic msg sugar
    {
        const src = "panic \"custom boom\"";
        const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
        var p = parser_mod.Parser.init(alloc, src, tokens);
        const prog = try p.parseProgram();
        var out_aw: std.Io.Writer.Allocating = .init(alloc);
        defer out_aw.deinit();
        var err_aw: std.Io.Writer.Allocating = .init(alloc);
        defer err_aw.deinit();
        var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
        try std.testing.expectError(error.Panic, ev.runProgram(prog));
        try std.testing.expectEqualStrings("panic: custom boom\n", err_aw.written());
    }
}

test "eval C-ABI memory read/write and memcpy_raw builtins" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\const b = alloc_buf(32);
        \\write_u8(b, 0xAB);
        \\write_i32(b + 4, -42);
        \\write_u32(b + 8, 123456);
        \\write_u64(b + 16, 9876543210);
        \\write_f32(b + 24, 3.5);
        \\const b2 = alloc_buf(32);
        \\memcpy_raw(b2, b, 32);
        \\(read_u8(b2), read_i32(b2 + 4), read_u32(b2 + 8), read_u64(b2 + 16), read_f32(b2 + 24))
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();
    var out_aw: std.Io.Writer.Allocating = .init(alloc);
    defer out_aw.deinit();
    var err_aw: std.Io.Writer.Allocating = .init(alloc);
    defer err_aw.deinit();
    var ev = Evaluator.init(alloc, &out_aw.writer, &err_aw.writer);
    const res = try ev.runProgram(prog);
    try std.testing.expectEqual(@as(i128, 0xAB), res.tuple[0].int);
    try std.testing.expectEqual(@as(i128, -42), res.tuple[1].int);
    try std.testing.expectEqual(@as(i128, 123456), res.tuple[2].int);
    try std.testing.expectEqual(@as(i128, 9876543210), res.tuple[3].int);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), res.tuple[4].float, 1e-6);
}
