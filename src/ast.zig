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

pub const ProcParam = struct {
    name: []const u8,
    type_name: ?[]const u8 = null,
};

pub const ProcReturn = struct {
    name: ?[]const u8 = null,
    type_name: []const u8,
};

pub const ProcLit = struct {
    params: []const ProcParam,
    returns: []const ProcReturn,
    body: *Expr,
};

pub const ConstDecl = struct {
    name: []const u8,
    type_name: ?[]const u8 = null,
    value: *Expr,
};

pub const MultiConstDecl = struct {
    names: []const []const u8,
    value: *Expr,
};

pub const VarDecl = struct {
    name: []const u8,
    type_name: ?[]const u8 = null,
    value: ?*Expr = null,
};

pub const MultiVarDecl = struct {
    names: []const []const u8,
    value: *Expr,
};

pub const Assign = struct {
    name: []const u8,
    value: *Expr,
};

pub const MultiAssign = struct {
    names: []const []const u8,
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
    const_decl: ConstDecl,
    multi_const_decl: MultiConstDecl,
    var_decl: VarDecl,
    multi_var_decl: MultiVarDecl,
    assign: Assign,
    multi_assign: MultiAssign,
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
    fail_expr: ?*Expr,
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
    index_expr: struct {
        target: *Expr,
        key: *Expr,
    },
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
        .const_decl => |d| {
            try w.print("Const({s}", .{d.name});
            if (d.type_name) |tn| try w.print(": {s}", .{tn});
            try w.writeAll(")\n");
            try dumpExpr(w, d.value, indent + 2);
        },
        .multi_const_decl => |d| {
            try w.writeAll("MultiConst(");
            for (d.names, 0..) |n, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(n);
            }
            try w.writeAll(")\n");
            try dumpExpr(w, d.value, indent + 2);
        },
        .var_decl => |d| {
            try w.print("Var({s}", .{d.name});
            if (d.type_name) |tn| try w.print(": {s}", .{tn});
            try w.writeAll(")\n");
            if (d.value) |v| try dumpExpr(w, v, indent + 2);
        },
        .multi_var_decl => |d| {
            try w.writeAll("MultiVar(");
            for (d.names, 0..) |n, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(n);
            }
            try w.writeAll(")\n");
            try dumpExpr(w, d.value, indent + 2);
        },
        .assign => |a| {
            try w.print("Assign({s})\n", .{a.name});
            try dumpExpr(w, a.value, indent + 2);
        },
        .multi_assign => |a| {
            try w.writeAll("MultiAssign(");
            for (a.names, 0..) |n, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(n);
            }
            try w.writeAll(")\n");
            try dumpExpr(w, a.value, indent + 2);
        },
        .proc_lit => |pl| {
            try w.writeAll("Proc(");
            for (pl.params, 0..) |p, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(p.name);
                if (p.type_name) |tn| try w.print(": {s}", .{tn});
            }
            try w.writeAll(")");
            if (pl.returns.len > 0) {
                try w.writeAll(" -> ");
                for (pl.returns, 0..) |r, i| {
                    if (i > 0) try w.writeAll(", ");
                    if (r.name) |rn| try w.print("{s}: ", .{rn});
                    try w.writeAll(r.type_name);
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
        .fail_expr => |inner| {
            try w.writeAll("Fail\n");
            if (inner) |v| try dumpExpr(w, v, indent + 2);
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
        .index_expr => |ix| {
            try w.writeAll("Index\n");
            try dumpExpr(w, ix.target, indent + 2);
            try dumpExpr(w, ix.key, indent + 2);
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
