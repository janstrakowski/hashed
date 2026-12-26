const std = @import("std");

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    mod,
    eq,
    neq,
    lt,
    gt,
    lte,
    gte,
    @"or",
    @"and",
    xor,
};

pub const UnaryOp = enum {
    neg,
    pos,
    not,
};

pub const StringPart = union(enum) {
    text: []const u8,
    expr: *Expr,
};

pub const Field = struct {
    name: []const u8,
    value: *Expr,
};

pub const CallArg = struct {
    name: ?[]const u8 = null,
    value: *Expr,
};

pub const TypeExpr = union(enum) {
    ident: []const u8,
    ref: *TypeExpr,
    slice: *TypeExpr,
    multi_ptr: *TypeExpr,
    array: struct {
        elem: *TypeExpr,
        len: *Expr,
    },
    assoc: struct {
        target: *TypeExpr,
        name: []const u8,
    },
    apply: struct {
        callee: *TypeExpr,
        args: []const CallArg,
    },
    proc_type: struct {
        params: []const *TypeExpr,
        returns: []const ProcReturn,
    },
    comptime_type: *Expr,

    pub fn simpleName(self: *const TypeExpr) ?[]const u8 {
        return switch (self.*) {
            .ident => |n| n,
            else => null,
        };
    }

    pub fn format(self: *const TypeExpr, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self.*) {
            .ident => |n| try w.writeAll(n),
            .ref => |inner| {
                try w.writeByte('&');
                try inner.format(w);
            },
            .slice => |elem| {
                try elem.format(w);
                try w.writeAll("[]");
            },
            .multi_ptr => |elem| {
                try elem.format(w);
                try w.writeAll("[&]");
            },
            .array => |a| {
                try a.elem.format(w);
                try w.writeByte('[');
                switch (a.len.*) {
                    .int_lit => |v| try w.print("{d}", .{v}),
                    .ident => |n| try w.writeAll(n),
                    else => try w.writeAll("..."),
                }
                try w.writeByte(']');
            },
            .assoc => |a| {
                try a.target.format(w);
                try w.writeAll("::");
                try w.writeAll(a.name);
            },
            .apply => |a| {
                try a.callee.format(w);
                try w.writeByte('(');
                for (a.args, 0..) |arg, i| {
                    if (i > 0) try w.writeAll(", ");
                    if (arg.name) |n| try w.print("{s} = ", .{n});
                    try formatExprBrief(w, arg.value);
                }
                try w.writeByte(')');
            },
            .proc_type => |pt| {
                for (pt.params, 0..) |p, i| {
                    if (i > 0) try w.writeAll(", ");
                    try p.format(w);
                }
                try w.writeAll(" -> ");
                for (pt.returns, 0..) |r, i| {
                    if (i > 0) try w.writeAll(", ");
                    if (r.name) |rn| try w.print("{s}: ", .{rn});
                    try r.type_expr.format(w);
                }
            },
            .comptime_type => |e| {
                try w.writeByte('!');
                try formatExprBrief(w, e);
            },
        }
    }
};

fn formatExprBrief(w: *std.Io.Writer, expr: *const Expr) std.Io.Writer.Error!void {
    switch (expr.*) {
        .ident => |n| try w.writeAll(n),
        .int_lit => |v| try w.print("{d}", .{v}),
        .float_lit => |v| try w.print("{d}", .{v}),
        .bool_lit => |v| try w.writeAll(if (v) "true" else "false"),
        .call => |c| {
            try formatExprBrief(w, c.callee);
            try w.writeByte('(');
            for (c.args, 0..) |arg, i| {
                if (i > 0) try w.writeAll(", ");
                try formatExprBrief(w, arg.value);
            }
            try w.writeByte(')');
        },
        else => try w.writeAll("<expr>"),
    }
}

pub const ProcParam = struct {
    name: []const u8,
    type_expr: ?*TypeExpr = null,
    default: ?*Expr = null,
};

pub const ProcReturn = struct {
    name: ?[]const u8 = null,
    type_expr: *TypeExpr,
};

pub const ProcLit = struct {
    params: []const ProcParam,
    returns: []const ProcReturn,
    body: *Expr,
};

pub const BindTarget = struct {
    /// null represents the drop placeholder `_`.
    name: ?[]const u8 = null,
    type_expr: ?*TypeExpr = null,
};

pub const DeclKind = enum {
    @"const",
    @"var",
};

pub const Decl = struct {
    kind: DeclKind,
    targets: []const BindTarget,
    value: ?*Expr = null,
};

pub const AssignTarget = union(enum) {
    drop,
    expr: *Expr,
};

pub const Assign = struct {
    targets: []const AssignTarget,
    value: *Expr,
};

pub const IfExpr = struct {
    cond: *Expr,
    then_branch: *Expr,
    else_branch: ?*Expr = null,
};

pub const Jump = struct {
    level: usize = 0, // count of ^ modifiers
    value: ?*Expr = null,
};

pub const AssertExpr = struct {
    cond: *Expr,
    msg: ?*Expr = null,
};

pub const AssocAccess = struct {
    target: *Expr,
    name: []const u8,
    /// true for `v.:name`, false for `T::name`.
    is_val: bool,
};

pub const CastExpr = struct {
    expr: *Expr,
    target: *TypeExpr,
};

pub const Expr = union(enum) {
    int_lit: i128,
    float_lit: f64,
    bool_lit: bool,
    string: []const StringPart,
    ident: []const u8,
    unit,
    tuple: []const *Expr,
    struct_lit: []const Field,
    block: []const *Expr,
    decl: Decl,
    assign: Assign,
    proc_lit: ProcLit,
    binary: struct {
        op: BinaryOp,
        left: *Expr,
        right: *Expr,
    },
    unary: struct {
        op: UnaryOp,
        operand: *Expr,
    },
    comptime_expr: *Expr,
    build_block: *Expr,
    logic_expr: *Expr,
    check_expr: *Expr,
    fail_expr,
    assert_expr: AssertExpr,
    panic_expr: ?*Expr,
    cast_expr: CastExpr,
    assoc_access: AssocAccess,
    call: struct {
        callee: *Expr,
        args: []const CallArg,
        propagate: bool = false, // true for abc[...], false for abc(...)
    },
    field_access: struct {
        target: *Expr,
        field: []const u8,
    },
    ref_expr: *Expr,
    if_expr: IfExpr,
    loop_expr: *Expr,
    ret: []const *Expr, // 0 = unit, 1 = single value, >1 = multiple return values
    brk: Jump,
    cont: usize, // count of ^ modifiers
    escape: Jump,
};

pub const LibDirective = struct {
    spec: []const u8,
};

pub const Program = struct {
    nostdlib: bool = false,
    links: []const LibDirective = &.{},
    includes: []const LibDirective = &.{},
    build_blocks: []const *Expr,
    exprs: []const *Expr,
};

pub fn dumpExpr(w: *std.Io.Writer, expr: *const Expr, indent: usize) std.Io.Writer.Error!void {
    try writeIndent(w, indent);
    switch (expr.*) {
        .int_lit => |v| try w.print("Int({d})\n", .{v}),
        .float_lit => |v| try w.print("Float({d})\n", .{v}),
        .bool_lit => |v| try w.print("Bool({})\n", .{v}),
        .ident => |name| try w.print("Ident({s})\n", .{name}),
        .unit => try w.writeAll("Unit()\n"),
        .string => |parts| {
            try w.writeAll("String\n");
            for (parts) |p| switch (p) {
                .text => |t| {
                    try writeIndent(w, indent + 2);
                    try w.print("Text(\"{s}\")\n", .{t});
                },
                .expr => |e| try dumpExpr(w, e, indent + 2),
            };
        },
        .tuple => |items| {
            try w.writeAll("Tuple\n");
            for (items) |item| try dumpExpr(w, item, indent + 2);
        },
        .struct_lit => |fields| {
            try w.writeAll("Struct\n");
            for (fields) |f| {
                try writeIndent(w, indent + 2);
                try w.print("{s} =\n", .{f.name});
                try dumpExpr(w, f.value, indent + 4);
            }
        },
        .block => |items| {
            try w.writeAll("Block\n");
            for (items) |item| try dumpExpr(w, item, indent + 2);
        },
        .decl => |d| {
            try w.print("{s}(", .{if (d.kind == .@"const") "Const" else "Var"});
            for (d.targets, 0..) |t, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(t.name orelse "_");
                if (t.type_expr) |te| {
                    try w.writeAll(": ");
                    try te.format(w);
                }
            }
            try w.writeAll(")\n");
            if (d.value) |v| try dumpExpr(w, v, indent + 2);
        },
        .assign => |a| {
            try w.writeAll("Assign\n");
            for (a.targets) |t| switch (t) {
                .drop => {
                    try writeIndent(w, indent + 2);
                    try w.writeAll("Drop(_)\n");
                },
                .expr => |e| try dumpExpr(w, e, indent + 2),
            };
            try dumpExpr(w, a.value, indent + 2);
        },
        .proc_lit => |pl| {
            try w.writeAll("Proc(");
            for (pl.params, 0..) |p, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(p.name);
                if (p.type_expr) |te| {
                    try w.writeAll(": ");
                    try te.format(w);
                }
                if (p.default != null) {
                    try w.writeAll(" = <default>");
                }
            }
            try w.writeByte(')');
            if (pl.returns.len > 0) {
                try w.writeAll(" -> ");
                for (pl.returns, 0..) |r, i| {
                    if (i > 0) try w.writeAll(", ");
                    if (r.name) |rn| try w.print("{s}: ", .{rn});
                    try r.type_expr.format(w);
                }
            }
            try w.writeByte('\n');
            try dumpExpr(w, pl.body, indent + 2);
        },
        .binary => |b| {
            try w.print("Binary({s})\n", .{@tagName(b.op)});
            try dumpExpr(w, b.left, indent + 2);
            try dumpExpr(w, b.right, indent + 2);
        },
        .unary => |u| {
            try w.print("Unary({s})\n", .{@tagName(u.op)});
            try dumpExpr(w, u.operand, indent + 2);
        },
        .comptime_expr => |inner| {
            try w.writeAll("Comptime!\n");
            try dumpExpr(w, inner, indent + 2);
        },
        .build_block => |inner| {
            try w.writeAll("Build\n");
            try dumpExpr(w, inner, indent + 2);
        },
        .logic_expr => |inner| {
            try w.writeAll("Logic\n");
            try dumpExpr(w, inner, indent + 2);
        },
        .check_expr => |inner| {
            try w.writeAll("Check\n");
            try dumpExpr(w, inner, indent + 2);
        },
        .fail_expr => try w.writeAll("Fail\n"),
        .assert_expr => |ae| {
            try w.writeAll("Assert\n");
            try dumpExpr(w, ae.cond, indent + 2);
            if (ae.msg) |m| try dumpExpr(w, m, indent + 2);
        },
        .panic_expr => |opt| {
            try w.writeAll("Panic\n");
            if (opt) |m| try dumpExpr(w, m, indent + 2);
        },
        .cast_expr => |ce| {
            try w.writeAll("Cast(");
            try ce.target.format(w);
            try w.writeAll(")\n");
            try dumpExpr(w, ce.expr, indent + 2);
        },
        .assoc_access => |aa| {
            try w.print("Assoc({s}{s})\n", .{ if (aa.is_val) ".:" else "::", aa.name });
            try dumpExpr(w, aa.target, indent + 2);
        },
        .call => |c| {
            try w.writeAll(if (c.propagate) "Call[]\n" else "Call()\n");
            try dumpExpr(w, c.callee, indent + 2);
            for (c.args) |arg| {
                if (arg.name) |n| {
                    try writeIndent(w, indent + 2);
                    try w.print("Arg({s})\n", .{n});
                    try dumpExpr(w, arg.value, indent + 4);
                } else {
                    try dumpExpr(w, arg.value, indent + 2);
                }
            }
        },
        .field_access => |fa| {
            try w.print("Field(.{s})\n", .{fa.field});
            try dumpExpr(w, fa.target, indent + 2);
        },
        .ref_expr => |inner| {
            try w.writeAll("Ref\n");
            try dumpExpr(w, inner, indent + 2);
        },
        .if_expr => |ie| {
            try w.writeAll("If\n");
            try dumpExpr(w, ie.cond, indent + 2);
            try dumpExpr(w, ie.then_branch, indent + 2);
            if (ie.else_branch) |eb| try dumpExpr(w, eb, indent + 2);
        },
        .loop_expr => |body| {
            try w.writeAll("Loop\n");
            try dumpExpr(w, body, indent + 2);
        },
        .ret => |vals| {
            try w.writeAll("Return\n");
            for (vals) |v| try dumpExpr(w, v, indent + 2);
        },
        .brk => |j| {
            try w.print("Break(level={d})\n", .{j.level});
            if (j.value) |v| try dumpExpr(w, v, indent + 2);
        },
        .cont => |level| try w.print("Continue(level={d})\n", .{level}),
        .escape => |j| {
            try w.print("Escape(level={d})\n", .{j.level});
            if (j.value) |v| try dumpExpr(w, v, indent + 2);
        },
    }
}

fn writeIndent(w: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    for (0..indent) |_| try w.writeByte(' ');
}
