const std = @import("std");
const ast = @import("ast.zig");
const value = @import("value.zig");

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

    pub fn init(allocator: std.mem.Allocator, stdout: *std.Io.Writer, stderr: *std.Io.Writer) Evaluator {
        return .{
            .allocator = allocator,
            .stdout = stdout,
            .stderr = stderr,
        };
    }

    fn initGlobals(env: *Env) !void {
        try env.define("print", .{ .builtin = .print }, true, true);
        try env.define("println", .{ .builtin = .println }, true, true);
        try env.define("len", .{ .builtin = .len }, true, true);
        try env.define("type_of", .{ .builtin = .type_of }, true, true);
        try env.define("log", .{ .builtin = .log }, true, true);
    }

    pub fn runProgram(self: *Evaluator, prog: ast.Program) EvalError!Value {
        // 1. Run global build { ... } blocks at compile time
        for (prog.build_blocks) |bb| {
            var build_env = Env.init(self.allocator, null);
            try initGlobals(&build_env);
            const inner = bb.build_block;
            _ = try self.evalExpr(inner, &build_env);
        }

        // 2. Comptime pass: evaluate all `! expr` expressions respecting block inheritance.
        //    In a block, subsequent `!`s inherit bindings from previous `!`s in that same block.
        //    Inner expressions/blocks inherit from outer `!`s, but never leak back out.
        var root_ct_env = Env.init(self.allocator, null);
        try initGlobals(&root_ct_env);
        for (prog.exprs) |expr| {
            try self.runComptimePass(expr, &root_ct_env);
        }

        // 3. Runtime evaluation pass
        var rt_env = Env.init(self.allocator, null);
        try initGlobals(&rt_env);
        var last: Value = .unit;
        for (prog.exprs) |expr| {
            const res = try self.evalExpr(expr, &rt_env);
            last = res.val;
            switch (res.flow) {
                .ret => |rv| return rv,
                else => {},
            }
        }
        return last;
    }

    fn runComptimePass(self: *Evaluator, expr: *const ast.Expr, ct_env: *Env) EvalError!void {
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
            .var_decl => |d| {
                if (d.value) |v| {
                    var child = Env.init(self.allocator, ct_env);
                    try self.runComptimePass(v, &child);
                }
            },
            .assign => |a| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(a.value, &child);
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
            .field_access => |fa| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(fa.target, &child);
            },
            .ret => |v| if (v) |inner| {
                var child = Env.init(self.allocator, ct_env);
                try self.runComptimePass(inner, &child);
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
                var block_env = Env.init(self.allocator, env);
                var last: Value = .unit;
                for (items) |item| {
                    const res = try self.evalExpr(item, &block_env);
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
            .assign => |a| {
                const res = try self.evalExpr(a.value, env);
                if (res.flow != .none) return res;
                try env.assign(a.name, res.val);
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
                return .{ .val = try self.evalBinary(b.op, lres.val, rres.val) };
            },
            .if_expr => |ie| {
                const cres = try self.evalExpr(ie.cond, env);
                if (cres.flow != .none) return cres;
                if (cres.val != .bool) return error.TypeError;
                if (cres.val.bool) {
                    return self.evalExpr(ie.then_branch, env);
                } else if (ie.else_branch) |eb| {
                    return self.evalExpr(eb, env);
                }
                return .{ .val = .unit };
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
                        .escape, .ret => return res,
                    }
                }
            },
            .ret => |v| {
                if (v) |inner| {
                    const res = try self.evalExpr(inner, env);
                    if (res.flow != .none) return res;
                    return .{ .val = res.val, .flow = .{ .ret = res.val } };
                }
                return .{ .val = .unit, .flow = .{ .ret = .unit } };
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
            .call => |c| {
                const callee_res = try self.evalExpr(c.callee, env);
                if (callee_res.flow != .none) return callee_res;
                if (callee_res.val != .builtin) return error.NotCallable;
                const builtin = callee_res.val.builtin;

                const arg_vals = try self.resolveBuiltinArgs(builtin, c.args, env);
                return .{ .val = try self.callBuiltin(builtin, arg_vals) };
            },
        }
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

    fn callBuiltin(self: *Evaluator, builtin: value.Builtin, args: []const Value) EvalError!Value {
        switch (builtin) {
            .print => {
                for (args) |a| {
                    a.format(self.stdout) catch return error.OutOfMemory;
                }
                self.stdout.flush() catch return error.OutOfMemory;
                return .unit;
            },
            .println => {
                for (args) |a| {
                    a.format(self.stdout) catch return error.OutOfMemory;
                }
                self.stdout.writeByte('\n') catch return error.OutOfMemory;
                self.stdout.flush() catch return error.OutOfMemory;
                return .unit;
            },
            .len => {
                if (args.len != 1) return error.InvalidArgument;
                return switch (args[0]) {
                    .string => |s| .{ .int = @intCast(s.len) },
                    .tuple => |t| .{ .int = @intCast(t.len) },
                    .struct_val => |f| .{ .int = @intCast(f.len) },
                    else => error.TypeError,
                };
            },
            .type_of => {
                if (args.len != 1) return error.InvalidArgument;
                return .{ .string = args[0].typeName() };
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
                return .unit;
            },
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

    fn evalBinary(self: *Evaluator, op: ast.BinaryOp, left: Value, right: Value) EvalError!Value {
        switch (op) {
            .eq => return .{ .bool = left.eql(right) },
            .neq => return .{ .bool = !left.eql(right) },
            .@"and" => {
                if (left == .bool and right == .bool) return .{ .bool = left.bool and right.bool };
                if (left == .int and right == .int) return .{ .int = left.int & right.int };
                return error.TypeError;
            },
            .@"or" => {
                if (left == .bool and right == .bool) return .{ .bool = left.bool or right.bool };
                if (left == .int and right == .int) return .{ .int = left.int | right.int };
                return error.TypeError;
            },
            .xor => {
                if (left == .bool and right == .bool) return .{ .bool = left.bool != right.bool };
                if (left == .int and right == .int) return .{ .int = left.int ^ right.int };
                return error.TypeError;
            },
            .add => {
                if (left == .string and right == .string) {
                    const out = try self.allocator.alloc(u8, left.string.len + right.string.len);
                    @memcpy(out[0..left.string.len], left.string);
                    @memcpy(out[left.string.len..], right.string);
                    return .{ .string = out };
                }
                if (left == .int and right == .int) return .{ .int = left.int + right.int };
                if (isNumber(left) and isNumber(right)) return .{ .float = toFloat(left) + toFloat(right) };
                return error.TypeError;
            },
            .sub => {
                if (left == .int and right == .int) return .{ .int = left.int - right.int };
                if (isNumber(left) and isNumber(right)) return .{ .float = toFloat(left) - toFloat(right) };
                return error.TypeError;
            },
            .mul => {
                if (left == .int and right == .int) return .{ .int = left.int * right.int };
                if (isNumber(left) and isNumber(right)) return .{ .float = toFloat(left) * toFloat(right) };
                return error.TypeError;
            },
            .div => {
                if (left == .int and right == .int) {
                    if (right.int == 0) return error.DivisionByZero;
                    return .{ .int = @divTrunc(left.int, right.int) };
                }
                if (isNumber(left) and isNumber(right)) {
                    const r = toFloat(right);
                    if (r == 0.0) return error.DivisionByZero;
                    return .{ .float = toFloat(left) / r };
                }
                return error.TypeError;
            },
            .mod => {
                if (left == .int and right == .int) {
                    if (right.int == 0) return error.DivisionByZero;
                    return .{ .int = @rem(left.int, right.int) };
                }
                return error.TypeError;
            },
            .lt, .gt, .lte, .gte => {
                if (!isNumber(left) or !isNumber(right)) return error.TypeError;
                const l = toFloat(left);
                const r = toFloat(right);
                return .{ .bool = switch (op) {
                    .lt => l < r,
                    .gt => l > r,
                    .lte => l <= r,
                    .gte => l >= r,
                    else => unreachable,
                } };
            },
        }
    }
};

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
