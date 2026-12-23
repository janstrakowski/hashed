const std = @import("std");
const ast = @import("ast.zig");

pub const Builtin = enum {
    print,
    println,
    len,
    type_of,
    log,
    assert,
    panic,
    syscall,
    vec2,
    vec3,
    vec4,
    mat2,
    mat3,
    mat4,
    compile_spirv,
    compile_x64,
    dispatch_compute,
    link_lib,
    include_lib,
    dynlib_open,
    dynlib_sym,
    dynlib_call,
    dynlib_close,
    alloc_buf,
    read_u8,
    read_i32,
    read_u32,
    read_u64,
    read_f32,
    write_u8,
    write_i32,
    write_u32,
    write_u64,
    write_f32,
    memcpy_raw,
    read_stdin,
    write_hex,
    proc_ptr,
};

pub const ProcValue = struct {
    params: []const ast.ProcParam,
    returns: []const ast.ProcReturn,
    body: *const ast.Expr,
    /// Captured lexical environment (*eval.Env).
    closure: *anyopaque,
};

pub const StructField = struct {
    name: []const u8,
    value: Value,
};

pub const Value = union(enum) {
    unit,
    int: i128,
    float: f64,
    bool: bool,
    string: []const u8,
    tuple: []const Value,
    slice: []const Value,
    struct_val: []const StructField,
    ref: *const Value,
    multi_ptr: []const Value,
    builtin: Builtin,
    proc: ProcValue,

    pub fn typeName(self: Value) []const u8 {
        return switch (self) {
            .unit => "unit",
            .int => "int",
            .float => "float",
            .bool => "bool",
            .string => "string",
            .tuple => "tuple",
            .slice => "slice",
            .struct_val => "struct",
            .ref => "ref",
            .multi_ptr => "multi_ptr",
            .builtin => "builtin",
            .proc => "proc",
        };
    }

    pub fn format(self: Value, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .unit => try w.writeAll("()"),
            .int => |v| try w.print("{d}", .{v}),
            .float => |v| try w.print("{d}", .{v}),
            .bool => |v| try w.writeAll(if (v) "true" else "false"),
            .string => |s| try w.writeAll(s),
            .tuple, .slice, .multi_ptr => |items| {
                try w.writeByte('(');
                for (items, 0..) |item, i| {
                    if (i > 0) try w.writeAll(", ");
                    try item.format(w);
                }
                try w.writeByte(')');
            },
            .ref => |ptr| {
                try w.writeByte('&');
                try ptr.format(w);
            },
            .struct_val => |fields| {
                try w.writeByte('(');
                for (fields, 0..) |f, i| {
                    if (i > 0) try w.writeAll(", ");
                    try w.print("{s} = ", .{f.name});
                    try f.value.format(w);
                }
                try w.writeByte(')');
            },
            .builtin => |b| try w.print("<builtin:{s}>", .{@tagName(b)}),
            .proc => try w.writeAll("<proc>"),
        }
    }

    pub fn eql(a: Value, b: Value) bool {
        if (@as(std.meta.Tag(Value), a) != @as(std.meta.Tag(Value), b)) return false;
        return switch (a) {
            .unit => true,
            .int => |v| v == b.int,
            .float => |v| v == b.float,
            .bool => |v| v == b.bool,
            .string => |s| std.mem.eql(u8, s, b.string),
            .tuple, .slice, .multi_ptr => |items| blk: {
                const other_items = switch (b) {
                    .tuple, .slice, .multi_ptr => |oi| oi,
                    else => break :blk false,
                };
                if (items.len != other_items.len) break :blk false;
                for (items, other_items) |x, y| {
                    if (!x.eql(y)) break :blk false;
                }
                break :blk true;
            },
            .ref => |ptr| ptr.eql(b.ref.*),
            .struct_val => |fields| blk: {
                if (fields.len != b.struct_val.len) break :blk false;
                for (fields, b.struct_val) |x, y| {
                    if (!std.mem.eql(u8, x.name, y.name) or !x.value.eql(y.value)) break :blk false;
                }
                break :blk true;
            },
            .builtin => |bi| bi == b.builtin,
            .proc => |p| p.body == b.proc.body and p.closure == b.proc.closure,
        };
    }
};
