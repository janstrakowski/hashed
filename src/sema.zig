const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const lexer = @import("lexer.zig");
const parser_mod = @import("parser.zig");

pub const TypeId = types_mod.TypeId;
pub const SlotId = u32;
pub const ProcId = u32;

pub const SemaError = error{
    UndefinedVariable,
    DuplicateDeclaration,
    AmbiguousReference,
    WriteToConst,
    MissingCapability,
    NotCondType,
    InvalidJumpDepth,
    UnknownType,
    TypeMismatch,
    InheritanceCycle,
    AmbiguousAssociatedConst,
    AmbiguousImplicitCast,
    MissingAbstractAssocConst,
    InvalidBitWidth,
    InvalidFloatWidth,
    OutOfMemory,
};

pub const SlotInfo = struct {
    id: SlotId,
    name: []const u8,
    type_id: TypeId,
    is_const: bool,
    is_global: bool = false,
    needs_init: bool = false,
    proc_id: ?ProcId = null,
};

pub const Scope = struct {
    parent: ?*Scope,
    is_global: bool,
    /// All bindings keyed by (name, type_id).
    slots: std.ArrayListUnmanaged(SlotInfo) = .empty,

    pub fn deinit(self: *Scope, allocator: std.mem.Allocator) void {
        self.slots.deinit(allocator);
    }

    pub fn findExact(self: *Scope, name: []const u8, ty: TypeId) ?*SlotInfo {
        for (self.slots.items) |*s| {
            if (s.type_id == ty and std.mem.eql(u8, s.name, name)) return s;
        }
        return null;
    }
};

pub const TypedExprKind = union(enum) {
    unit,
    int_lit: i128,
    float_lit: f64,
    bool_lit: bool,
    string_lit: []const u8,
    string_interp: []const TypedStringPart,
    slot_ref: struct {
        slot: SlotId,
        is_global: bool,
        is_const: bool,
        proc_id: ?ProcId = null,
    },
    assoc_const: struct {
        owner: TypeId,
        name: []const u8,
        is_val: bool,
    },
    field_get: struct {
        target: *TypedExpr,
        field: []const u8,
        field_idx: u32,
        is_const_ref: bool,
    },
    ref_expr: struct {
        inner: *TypedExpr,
        is_const_ref: bool,
    },
    cast: struct {
        expr: *TypedExpr,
        steps: []const types_mod.CastStep,
    },
    tuple: []const *TypedExpr,
    struct_lit: []const TypedField,
    block: []const *TypedExpr,
    decl: struct {
        slot: SlotId,
        is_const: bool,
        is_global: bool,
        reused_slot: bool,
        needs_init_call: bool,
        value: ?*TypedExpr,
    },
    multi_decl: struct {
        slots: []const SlotId,
        is_consts: []const bool,
        value: *TypedExpr,
    },
    assign: struct {
        target: TypedAssignTarget,
        value: *TypedExpr,
    },
    multi_assign: struct {
        targets: []const TypedAssignTarget,
        value: *TypedExpr,
    },
    binary: struct {
        op: ast.BinaryOp,
        left: *TypedExpr,
        right: *TypedExpr,
    },
    unary: struct {
        op: ast.UnaryOp,
        operand: *TypedExpr,
    },
    call: struct {
        callee: *TypedExpr,
        args: []const *TypedExpr,
        propagate: bool,
        resolved_proc: ?ProcId = null,
    },
    if_expr: struct {
        cond: *TypedExpr,
        /// true if typeof(cond) <: Cond (failure propagates past `if`).
        /// false if failure-based branching (failure caught -> else branch).
        is_cond: bool,
        then_branch: *TypedExpr,
        else_branch: ?*TypedExpr,
    },
    loop_expr: *TypedExpr,
    check_expr: *TypedExpr,
    logic_expr: *TypedExpr,
    fail_expr,
    assert_expr: struct {
        cond: *TypedExpr,
        msg: ?*TypedExpr,
    },
    panic_expr: ?*TypedExpr,
    ret: []const *TypedExpr,
    brk: struct {
        level: usize,
        value: ?*TypedExpr,
    },
    cont: usize,
    escape: struct {
        level: usize,
        value: ?*TypedExpr,
    },
    proc_ref: ProcId,
    builtin_call: struct {
        name: []const u8,
        args: []const *TypedExpr,
    },
};

pub const TypedStringPart = union(enum) {
    text: []const u8,
    expr: *TypedExpr,
};

pub const TypedField = struct {
    name: []const u8,
    value: *TypedExpr,
};

pub const TypedAssignTarget = union(enum) {
    drop,
    slot: SlotId,
    field: struct {
        target: *TypedExpr,
        field: []const u8,
    },
    call_ref: struct {
        callee: *TypedExpr,
        args: []const *TypedExpr,
    },
};

pub const TypedExpr = struct {
    ty: TypeId,
    kind: TypedExprKind,
};

pub const TypedParam = struct {
    name: []const u8,
    type_id: TypeId,
    slot: SlotId,
};

pub const TypedProc = struct {
    id: ProcId,
    name: []const u8,
    params: []const TypedParam,
    defaults: []const ?*const ast.Expr = &.{},
    returns: []const TypeId,
    body: *TypedExpr,
    slot_count: u32,
    is_specialized: bool = false,
    origin_proc_id: ?ProcId = null,
    /// Original AST for on-demand specialization of abstract-parameter procs.
    ast_lit: ?ast.ProcLit = null,
};

pub const SpecKey = struct {
    generic_id: ProcId,
    arg_types: []const TypeId,
};

pub const TypedModule = struct {
    procs: std.ArrayListUnmanaged(TypedProc) = .empty,
    top_exprs: std.ArrayListUnmanaged(*TypedExpr) = .empty,
    globals: std.ArrayListUnmanaged(SlotInfo) = .empty,
    spec_cache: std.ArrayListUnmanaged(struct {
        key: SpecKey,
        proc_id: ProcId,
    }) = .empty,
    links: std.ArrayListUnmanaged(ast.LibDirective) = .empty,
    nostdlib: bool = false,
};

pub const Sema = struct {
    allocator: std.mem.Allocator,
    types: *types_mod.TypeStore,
    module: TypedModule = .{},
    next_slot_id: SlotId = 0,
    loop_depth: usize = 0,
    block_depth: usize = 0,
    scopes: std.ArrayListUnmanaged(*Scope) = .empty,
    proc_map: std.ArrayListUnmanaged(struct {
        name: []const u8,
        proc_id: ProcId,
        type_id: TypeId,
        is_generic: bool,
    }) = .empty,

    pub fn init(allocator: std.mem.Allocator, types: *types_mod.TypeStore) SemaError!Sema {
        var s: Sema = .{
            .allocator = allocator,
            .types = types,
        };
        const global = try allocator.create(Scope);
        global.* = .{ .parent = null, .is_global = true };
        try s.scopes.append(allocator, global);
        return s;
    }

    pub fn currentScope(self: *Sema) *Scope {
        return self.scopes.items[self.scopes.items.len - 1];
    }

    fn pushScope(self: *Sema) SemaError!*Scope {
        const sc = try self.allocator.create(Scope);
        sc.* = .{ .parent = self.currentScope(), .is_global = false };
        try self.scopes.append(self.allocator, sc);
        return sc;
    }

    fn popScope(self: *Sema) void {
        _ = self.scopes.pop();
    }

    fn allocExpr(self: *Sema, ty: TypeId, kind: TypedExprKind) SemaError!*TypedExpr {
        const e = try self.allocator.create(TypedExpr);
        e.* = .{ .ty = ty, .kind = kind };
        return e;
    }

    pub fn analyzeProgram(self: *Sema, prog: ast.Program) SemaError!*TypedModule {
        if (prog.nostdlib) self.module.nostdlib = true;
        for (prog.links) |l| {
            var dup = false;
            for (self.module.links.items) |existing| {
                if (std.mem.eql(u8, existing.spec, l.spec)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) try self.module.links.append(self.allocator, l);
        }
        for (prog.exprs) |expr| {
            const te = try self.analyzeExpr(expr, null);
            try self.module.top_exprs.append(self.allocator, te);
        }
        return &self.module;
    }

    /// Flatten a module tree (`*const module.Module`) in post-order dependency order
    /// (children before parent), collecting `link` directives into `self.module.links`.
    pub fn analyzeModuleTree(self: *Sema, root: anytype) SemaError!*TypedModule {
        try self.flattenModuleRecursive(root);
        return &self.module;
    }

    fn flattenModuleRecursive(self: *Sema, mod: anytype) SemaError!void {
        for (mod.children) |child| {
            if (child.module.is_c or child.module.is_so or child.module.is_spirv) continue;
            try self.flattenModuleRecursive(child.module);
        }
        if (mod.program) |prog| {
            _ = try self.analyzeProgram(prog);
        }
    }

    pub fn resolveTypeExpr(self: *Sema, te: *const ast.TypeExpr) SemaError!TypeId {
        return switch (te.*) {
            .ident => |name| (try self.types.lookupByName(name)) orelse return error.UnknownType,
            .ref => |inner| try self.types.getRef(try self.resolveTypeExpr(inner)),
            .slice => |elem| try self.types.getSlice(try self.resolveTypeExpr(elem)),
            .multi_ptr => |elem| try self.types.getMultiPtr(try self.resolveTypeExpr(elem)),
            .array => |a| blk: {
                const elem_t = try self.resolveTypeExpr(a.elem);
                const len: u64 = switch (a.len.*) {
                    .int_lit => |v| if (v >= 0) @intCast(v) else return error.TypeMismatch,
                    else => 0,
                };
                break :blk try self.types.getArray(elem_t, len);
            },
            .proc_type => |pt| blk: {
                const params = try self.allocator.alloc(TypeId, pt.params.len);
                for (pt.params, 0..) |p, i| params[i] = try self.resolveTypeExpr(p);
                const rets = try self.allocator.alloc(TypeId, pt.returns.len);
                for (pt.returns, 0..) |r, i| rets[i] = try self.resolveTypeExpr(r.type_expr);
                break :blk try self.types.getProc(params, rets);
            },
            .assoc, .apply, .comptime_type => self.types.t_any,
        };
    }

    /// Resolves `(name, expected_type)` across lexical scopes (spec §7.1).
    /// Direct match wins; otherwise unique unambiguous ImplicitCast match wins.
    pub fn resolveBinding(self: *Sema, name: []const u8, expected: ?TypeId) SemaError!SlotInfo {
        var cur: ?*Scope = self.currentScope();
        while (cur) |sc| : (cur = sc.parent) {
            var exact_matches: std.ArrayListUnmanaged(SlotInfo) = .empty;
            defer exact_matches.deinit(self.allocator);
            var cast_matches: std.ArrayListUnmanaged(SlotInfo) = .empty;
            defer cast_matches.deinit(self.allocator);

            for (sc.slots.items) |slot| {
                if (!std.mem.eql(u8, slot.name, name)) continue;
                if (expected == null) {
                    try exact_matches.append(self.allocator, slot);
                } else if (slot.type_id == expected.? or self.types.isSubtype(slot.type_id, expected.?)) {
                    try exact_matches.append(self.allocator, slot);
                } else if (try self.types.findImplicitCastChain(self.allocator, slot.type_id, expected.?)) |_| {
                    try cast_matches.append(self.allocator, slot);
                }
            }

            if (exact_matches.items.len == 1) return exact_matches.items[0];
            if (exact_matches.items.len > 1) return error.AmbiguousReference;
            if (cast_matches.items.len == 1) return cast_matches.items[0];
            if (cast_matches.items.len > 1) return error.AmbiguousReference;
        }
        return error.UndefinedVariable;
    }

    fn declareSlot(self: *Sema, name: []const u8, ty: TypeId, is_const: bool) SemaError!struct { slot: SlotInfo, reused: bool } {
        const sc = self.currentScope();
        if (sc.findExact(name, ty)) |existing| {
            if (sc.is_global) {
                // Global / module scope: redeclaring same (name, type) is an error (spec §7.3).
                return error.DuplicateDeclaration;
            }
            // Local scope: reuse existing memory slot and update read-only protection!
            existing.is_const = is_const;
            existing.needs_init = true;
            return .{ .slot = existing.*, .reused = true };
        }
        const id = self.next_slot_id;
        self.next_slot_id += 1;
        const info: SlotInfo = .{
            .id = id,
            .name = name,
            .type_id = ty,
            .is_const = is_const,
            .is_global = sc.is_global,
            .needs_init = true,
        };
        try sc.slots.append(self.allocator, info);
        if (sc.is_global) {
            try self.module.globals.append(self.allocator, info);
        }
        return .{ .slot = info, .reused = false };
    }

    pub fn coerce(self: *Sema, expr: *TypedExpr, target: TypeId) SemaError!*TypedExpr {
        if (expr.ty == target or target == self.types.t_any) return expr;
        if (self.types.isSubtype(expr.ty, target)) return expr;
        // IntLit / FloatLit check
        if (expr.ty == self.types.t_int_lit and (self.types.isUInt(target) or self.types.isSInt(target))) {
            return self.allocExpr(target, .{ .cast = .{ .expr = expr, .steps = &.{} } });
        }
        if (expr.ty == self.types.t_float_lit and self.types.isFloat(target)) {
            return self.allocExpr(target, .{ .cast = .{ .expr = expr, .steps = &.{} } });
        }
        if (try self.types.findImplicitCastChain(self.allocator, expr.ty, target)) |chain| {
            if (chain.len == 0) return expr;
            return self.allocExpr(target, .{ .cast = .{ .expr = expr, .steps = chain } });
        }
        return error.TypeMismatch;
    }

    pub fn analyzeExpr(self: *Sema, expr: *const ast.Expr, expected: ?TypeId) SemaError!*TypedExpr {
        return switch (expr.*) {
            .unit => self.allocExpr(self.types.t_unit, .unit),
            .int_lit => |v| self.allocExpr(
                if (expected != null and (self.types.isUInt(expected.?) or self.types.isSInt(expected.?))) expected.? else self.types.t_int_lit,
                .{ .int_lit = v },
            ),
            .float_lit => |v| self.allocExpr(
                if (expected != null and self.types.isFloat(expected.?)) expected.? else self.types.t_float_lit,
                .{ .float_lit = v },
            ),
            .bool_lit => |v| self.allocExpr(self.types.t_bool, .{ .bool_lit = v }),
            .string => |parts| blk: {
                if (parts.len == 0) break :blk try self.allocExpr(self.types.t_string, .{ .string_lit = "" });
                if (parts.len == 1 and parts[0] == .text) {
                    break :blk try self.allocExpr(self.types.t_string, .{ .string_lit = parts[0].text });
                }
                const tparts = try self.allocator.alloc(TypedStringPart, parts.len);
                for (parts, 0..) |p, i| {
                    tparts[i] = switch (p) {
                        .text => |t| .{ .text = t },
                        .expr => |e| blk_interp: {
                            const te = try self.analyzeExpr(e, null);
                            if (te.ty == self.types.t_string) {
                                break :blk_interp .{ .expr = te };
                            }
                            if (try self.types.lookupAssoc(te.ty, "format", null)) |am| {
                                if (!am.assoc.is_abstract and am.assoc.proc_id != null) {
                                    const ac_expr = try self.allocExpr(am.assoc.val_type, .{ .assoc_const = .{
                                        .owner = am.owner,
                                        .name = "format",
                                        .is_val = true,
                                    } });
                                    const args = try self.allocator.alloc(*TypedExpr, 1);
                                    args[0] = te;
                                    break :blk_interp .{ .expr = try self.allocExpr(self.types.t_string, .{ .call = .{
                                        .callee = ac_expr,
                                        .args = args,
                                        .propagate = false,
                                        .resolved_proc = am.assoc.proc_id,
                                    } }) };
                                }
                            }
                            if (try self.types.findImplicitCastChain(self.allocator, te.ty, self.types.t_string)) |chain| {
                                if (chain.len > 0) {
                                    break :blk_interp .{ .expr = try self.allocExpr(self.types.t_string, .{ .cast = .{
                                        .expr = te,
                                        .steps = chain,
                                    } }) };
                                }
                            }
                            break :blk_interp .{ .expr = te };
                        },
                    };
                }
                break :blk try self.allocExpr(self.types.t_string, .{ .string_interp = tparts });
            },
            .ident => |name| blk: {
                const slot = try self.resolveBinding(name, expected);
                const ref = try self.allocExpr(slot.type_id, .{ .slot_ref = .{
                    .slot = slot.id,
                    .is_global = slot.is_global,
                    .is_const = slot.is_const,
                    .proc_id = slot.proc_id,
                } });
                if (expected) |exp| break :blk try self.coerce(ref, exp);
                break :blk ref;
            },
            .cast_expr => |ce| blk: {
                const target_ty = try self.resolveTypeExpr(ce.target);
                const inner = self.analyzeExpr(ce.expr, target_ty) catch |err| switch (err) {
                    error.UndefinedVariable => try self.analyzeExpr(ce.expr, null),
                    else => return err,
                };
                if (inner.ty != target_ty and
                    (self.types.isUInt(inner.ty) or self.types.isSInt(inner.ty) or self.types.isFloat(inner.ty)) and
                    (self.types.isUInt(target_ty) or self.types.isSInt(target_ty) or self.types.isFloat(target_ty)))
                {
                    break :blk try self.allocExpr(target_ty, .{ .cast = .{ .expr = inner, .steps = &.{} } });
                }
                break :blk try self.coerce(inner, target_ty);
            },
            .assoc_access => |aa| blk: {
                const owner_ty: TypeId = if (!aa.is_val and aa.target.* == .ident)
                    (try self.types.lookupByName(aa.target.ident)) orelse (try self.analyzeExpr(aa.target, null)).ty
                else
                    (try self.analyzeExpr(aa.target, null)).ty;
                const match = (try self.types.lookupAssoc(owner_ty, aa.name, expected)) orelse return error.UndefinedVariable;
                break :blk try self.allocExpr(match.assoc.val_type, .{ .assoc_const = .{
                    .owner = match.owner,
                    .name = aa.name,
                    .is_val = aa.is_val,
                } });
            },
            .field_access => |fa| blk: {
                const target = try self.analyzeExpr(fa.target, null);
                const is_const_ref = target.kind == .slot_ref and target.kind.slot_ref.is_const;
                var field_ty: TypeId = self.types.t_any;
                var field_idx: u32 = 0;
                const info = self.types.get(target.ty);
                if (info.kind == .struct_t) {
                    for (info.kind.struct_t.fields, 0..) |f, i| {
                        if (std.mem.eql(u8, f.name, fa.field)) {
                            field_ty = f.type_id;
                            field_idx = @intCast(i);
                            break;
                        }
                    }
                }
                break :blk try self.allocExpr(field_ty, .{ .field_get = .{
                    .target = target,
                    .field = fa.field,
                    .field_idx = field_idx,
                    .is_const_ref = is_const_ref,
                } });
            },
            .ref_expr => |inner| blk: {
                const ti = try self.analyzeExpr(inner, null);
                const is_const_ref = ti.kind == .slot_ref and ti.kind.slot_ref.is_const;
                const ref_ty = try self.types.getRef(ti.ty);
                break :blk try self.allocExpr(ref_ty, .{ .ref_expr = .{
                    .inner = ti,
                    .is_const_ref = is_const_ref,
                } });
            },
            .tuple => |items| blk: {
                const t_items = try self.allocator.alloc(*TypedExpr, items.len);
                const elem_tys = try self.allocator.alloc(TypeId, items.len);
                for (items, 0..) |it, i| {
                    t_items[i] = try self.analyzeExpr(it, null);
                    elem_tys[i] = t_items[i].ty;
                }
                const tup_ty = try self.types.getTuple(elem_tys);
                break :blk try self.allocExpr(tup_ty, .{ .tuple = t_items });
            },
            .struct_lit => |fields| blk: {
                const tfields = try self.allocator.alloc(TypedField, fields.len);
                const sfields = try self.allocator.alloc(types_mod.StructField, fields.len);
                for (fields, 0..) |f, i| {
                    const v = try self.analyzeExpr(f.value, null);
                    tfields[i] = .{ .name = f.name, .value = v };
                    sfields[i] = .{ .name = f.name, .type_id = v.ty };
                }
                const sty = try self.types.createStruct(null, sfields, &.{});
                break :blk try self.allocExpr(sty, .{ .struct_lit = tfields });
            },
            .block => |items| blk: {
                _ = try self.pushScope();
                defer self.popScope();
                self.block_depth += 1;
                defer self.block_depth -= 1;
                const titems = try self.allocator.alloc(*TypedExpr, items.len);
                var last_ty: TypeId = self.types.t_unit;
                for (items, 0..) |it, i| {
                    const exp = if (i + 1 == items.len) expected else null;
                    titems[i] = try self.analyzeExpr(it, exp);
                    last_ty = titems[i].ty;
                }
                break :blk try self.allocExpr(last_ty, .{ .block = titems });
            },
            .decl => |d| try self.analyzeDecl(d),
            .assign => |a| try self.analyzeAssign(a),
            .proc_lit => |pl| blk: {
                const pid = try self.registerProc("", pl);
                const pty = self.module.procs.items[pid].params;
                const p_tys = try self.allocator.alloc(TypeId, pty.len);
                for (pty, 0..) |p, i| p_tys[i] = p.type_id;
                const proc_ty = try self.types.getProc(p_tys, self.module.procs.items[pid].returns);
                break :blk try self.allocExpr(proc_ty, .{ .proc_ref = pid });
            },
            .binary => |b| blk: {
                const left = try self.analyzeExpr(b.left, null);
                const right = try self.analyzeExpr(b.right, null);
                // Spec §6.3: desugar operator protocols for user-defined types.
                const proto_info: ?struct { super: TypeId, method: []const u8 } = switch (b.op) {
                    .add => .{ .super = self.types.t_Add, .method = "add" },
                    .sub => .{ .super = self.types.t_Sub, .method = "sub" },
                    .mul => .{ .super = self.types.t_Mul, .method = "mul" },
                    .div => .{ .super = self.types.t_Div, .method = "div" },
                    .mod => .{ .super = self.types.t_Rem, .method = "rem" },
                    .eq => .{ .super = self.types.t_Eq, .method = "eq" },
                    .neq => .{ .super = self.types.t_Ne, .method = "ne" },
                    .lt => .{ .super = self.types.t_Lt, .method = "lt" },
                    .lte => .{ .super = self.types.t_Le, .method = "le" },
                    .gt => .{ .super = self.types.t_Gt, .method = "gt" },
                    .gte => .{ .super = self.types.t_Ge, .method = "ge" },
                    .@"and" => .{ .super = self.types.t_And, .method = "and" },
                    .@"or" => .{ .super = self.types.t_Or, .method = "or" },
                    .xor => .{ .super = self.types.t_Xor, .method = "xor" },
                };
                const is_builtin_scalar = switch (self.types.get(left.ty).kind) {
                    .bool, .uint, .sint, .float, .int_lit, .float_lit, .string, .ptr => true,
                    else => false,
                };
                if (!is_builtin_scalar) {
                    if (proto_info) |pi| {
                        if (self.types.isSubtype(left.ty, pi.super)) {
                            if (try self.types.lookupAssoc(left.ty, pi.method, null)) |am| {
                                const ac_expr = try self.allocExpr(am.assoc.val_type, .{ .assoc_const = .{
                                    .owner = am.owner,
                                    .name = pi.method,
                                    .is_val = true,
                                } });
                                const ret_ty: TypeId = if (self.types.get(am.assoc.val_type).kind == .proc_t) blk_r: {
                                    const rets = self.types.get(am.assoc.val_type).kind.proc_t.returns;
                                    break :blk_r if (rets.len > 0) rets[0] else self.types.t_unit;
                                } else self.types.t_unit;
                                const args = try self.allocator.alloc(*TypedExpr, 2);
                                args[0] = left;
                                args[1] = right;
                                break :blk try self.allocExpr(ret_ty, .{ .call = .{
                                    .callee = ac_expr,
                                    .args = args,
                                    .propagate = false,
                                } });
                            }
                        }
                    }
                }
                const res_ty: TypeId = switch (b.op) {
                    .eq, .neq, .lt, .gt, .lte, .gte => self.types.t_bool,
                    .@"and", .@"or", .xor => if (left.ty == self.types.t_bool) self.types.t_bool else left.ty,
                    else => if (left.ty == self.types.t_int_lit and right.ty != self.types.t_int_lit) right.ty else left.ty,
                };
                break :blk try self.allocExpr(res_ty, .{ .binary = .{
                    .op = b.op,
                    .left = left,
                    .right = right,
                } });
            },
            .unary => |u| blk: {
                const opd = try self.analyzeExpr(u.operand, expected);
                const is_builtin_scalar = switch (self.types.get(opd.ty).kind) {
                    .bool, .uint, .sint, .float, .int_lit, .float_lit, .string, .ptr => true,
                    else => false,
                };
                if (!is_builtin_scalar) {
                    const proto_info: ?struct { super: TypeId, method: []const u8 } = switch (u.op) {
                        .neg => .{ .super = self.types.t_Neg, .method = "neg" },
                        .pos => .{ .super = self.types.t_Pos, .method = "pos" },
                        .not => .{ .super = self.types.t_Not, .method = "not" },
                    };
                    if (proto_info) |pi| {
                        if (self.types.isSubtype(opd.ty, pi.super)) {
                            if (try self.types.lookupAssoc(opd.ty, pi.method, null)) |am| {
                                const ac_expr = try self.allocExpr(am.assoc.val_type, .{ .assoc_const = .{
                                    .owner = am.owner,
                                    .name = pi.method,
                                    .is_val = true,
                                } });
                                const ret_ty: TypeId = if (self.types.get(am.assoc.val_type).kind == .proc_t) blk_r: {
                                    const rets = self.types.get(am.assoc.val_type).kind.proc_t.returns;
                                    break :blk_r if (rets.len > 0) rets[0] else self.types.t_unit;
                                } else opd.ty;
                                const args = try self.allocator.alloc(*TypedExpr, 1);
                                args[0] = opd;
                                break :blk try self.allocExpr(ret_ty, .{ .call = .{
                                    .callee = ac_expr,
                                    .args = args,
                                    .propagate = false,
                                } });
                            }
                        }
                    }
                }
                const res_ty = if (u.op == .not and opd.ty == self.types.t_bool) self.types.t_bool else opd.ty;
                break :blk try self.allocExpr(res_ty, .{ .unary = .{ .op = u.op, .operand = opd } });
            },
            .call => |c| blk: {
                // Recognize low-level host/FFI/memory builtins unless shadowed by a local/global binding.
                if (c.callee.* == .ident and isBuiltinName(c.callee.ident)) {
                    const bname = c.callee.ident;
                    const is_shadowed = if (self.resolveBinding(bname, null)) |_| true else |_| false;
                    if (!is_shadowed) {
                        const bargs = try self.allocator.alloc(*TypedExpr, c.args.len);
                        if (std.mem.eql(u8, bname, "proc_ptr") and c.args.len == 1 and c.args[0].value.* == .ident) {
                            const target_name = c.args[0].value.ident;
                            var found_pid: ?ProcId = null;
                            if (self.resolveBinding(target_name, null)) |slot| {
                                found_pid = slot.proc_id;
                            } else |_| {}
                            if (found_pid == null) {
                                for (self.proc_map.items) |pm| {
                                    if (std.mem.eql(u8, pm.name, target_name)) {
                                        found_pid = pm.proc_id;
                                        break;
                                    }
                                }
                            }
                            if (found_pid) |pid| {
                                bargs[0] = try self.allocExpr(self.types.t_u64, .{ .proc_ref = pid });
                            } else {
                                bargs[0] = try self.analyzeExpr(c.args[0].value, null);
                            }
                        } else {
                            for (c.args, 0..) |a, i| bargs[i] = try self.analyzeExpr(a.value, null);
                        }
                        const rty = self.builtinReturnType(bname);
                        break :blk try self.allocExpr(rty, .{ .builtin_call = .{
                            .name = bname,
                            .args = bargs,
                        } });
                    }
                }
                // Uniform method access desugaring (spec §6.2):
                //   v.m(a1, ...)  -> (v.:m)(v, a1, ...)
                //   v.m[a1, ...]  -> (v.:m)[v, a1, ...]
                if (c.callee.* == .field_access) {
                    const fa = c.callee.field_access;
                    const receiver = try self.analyzeExpr(fa.target, null);
                    if (try self.types.lookupAssoc(receiver.ty, fa.field, null)) |am| {
                        const all_args = try self.allocator.alloc(*TypedExpr, c.args.len + 1);
                        all_args[0] = receiver;
                        for (c.args, 0..) |a, i| all_args[i + 1] = try self.analyzeExpr(a.value, null);
                        const ac_expr = try self.allocExpr(am.assoc.val_type, .{ .assoc_const = .{
                            .owner = am.owner,
                            .name = fa.field,
                            .is_val = true,
                        } });
                        const ret_ty: TypeId = if (self.types.get(am.assoc.val_type).kind == .proc_t) blk_r: {
                            const pt = self.types.get(am.assoc.val_type).kind.proc_t;
                            break :blk_r if (pt.returns.len == 1) pt.returns[0] else if (pt.returns.len == 0) self.types.t_unit else try self.types.getTuple(pt.returns);
                        } else self.types.t_any;
                        break :blk try self.allocExpr(ret_ty, .{ .call = .{
                            .callee = ac_expr,
                            .args = all_args,
                            .propagate = c.propagate,
                            .resolved_proc = am.assoc.proc_id,
                        } });
                    }
                }

                const callee = try self.analyzeExpr(c.callee, null);
                var ret_ty: TypeId = self.types.t_any;
                var resolved_proc: ?ProcId = null;
                const direct_pid: ?ProcId = switch (callee.kind) {
                    .proc_ref => |p| p,
                    .slot_ref => |sr| sr.proc_id,
                    else => null,
                };

                // Resolve named arguments and fill default parameter values (spec §4, §8).
                const args = if (direct_pid) |pid| blk_args: {
                    const p = &self.module.procs.items[pid];
                    const count = @max(p.params.len, c.args.len);
                    const slots = try self.allocator.alloc(?*TypedExpr, count);
                    @memset(slots, null);
                    var next_pos: usize = 0;
                    for (c.args) |a| {
                        const val = try self.analyzeExpr(a.value, null);
                        if (a.name) |aname| {
                            var found = false;
                            for (p.params, 0..) |pr, pi| {
                                if (std.mem.eql(u8, pr.name, aname)) {
                                    slots[pi] = val;
                                    found = true;
                                    break;
                                }
                            }
                            if (!found and next_pos < slots.len) {
                                slots[next_pos] = val;
                                next_pos += 1;
                            }
                        } else {
                            while (next_pos < slots.len and slots[next_pos] != null) next_pos += 1;
                            if (next_pos < slots.len) {
                                slots[next_pos] = val;
                                next_pos += 1;
                            }
                        }
                    }
                    // Fill defaults for omitted params.
                    const out = try self.allocator.alloc(*TypedExpr, p.params.len);
                    for (0..p.params.len) |i| {
                        if (slots[i]) |s| {
                            out[i] = s;
                        } else if (i < p.defaults.len and p.defaults[i] != null) {
                            out[i] = try self.analyzeExpr(p.defaults[i].?, p.params[i].type_id);
                        } else {
                            out[i] = try self.allocExpr(self.types.t_unit, .unit);
                        }
                    }
                    break :blk_args out;
                } else blk_args: {
                    const out = try self.allocator.alloc(*TypedExpr, c.args.len);
                    for (c.args, 0..) |a, i| out[i] = try self.analyzeExpr(a.value, null);
                    break :blk_args out;
                };

                const arg_tys = try self.allocator.alloc(TypeId, args.len);
                for (args, 0..) |a, i| arg_tys[i] = a.ty;

                if (direct_pid) |pid| {
                    const p = &self.module.procs.items[pid];
                    // If proc has abstract parameter types, specialize on demand (§5.4)!
                    var has_abstract = false;
                    for (p.params) |pr| {
                        if (self.types.isAbstract(pr.type_id)) {
                            has_abstract = true;
                            break;
                        }
                    }
                    if (has_abstract and p.ast_lit != null) {
                        resolved_proc = try self.specializeProc(pid, arg_tys);
                    } else {
                        resolved_proc = pid;
                    }
                    const sp = &self.module.procs.items[resolved_proc.?];
                    if (sp.returns.len == 1) ret_ty = sp.returns[0] else if (sp.returns.len == 0) ret_ty = self.types.t_unit else ret_ty = try self.types.getTuple(sp.returns);
                } else if (self.types.get(callee.ty).kind == .proc_t) {
                    const pt = self.types.get(callee.ty).kind.proc_t;
                    if (pt.returns.len == 1) ret_ty = pt.returns[0] else if (pt.returns.len == 0) ret_ty = self.types.t_unit else ret_ty = try self.types.getTuple(pt.returns);
                } else switch (self.types.get(callee.ty).kind) {
                    .slice => |elem| ret_ty = try self.types.getElemRef(elem),
                    .multi_ptr => |elem| ret_ty = try self.types.getElemRef(elem),
                    .array => |arr| ret_ty = try self.types.getElemRef(arr.elem),
                    .string => ret_ty = self.types.t_u8,
                    else => {},
                }
                break :blk try self.allocExpr(ret_ty, .{ .call = .{
                    .callee = callee,
                    .args = args,
                    .propagate = c.propagate,
                    .resolved_proc = resolved_proc,
                } });
            },
            .if_expr => |ie| blk: {
                const cond = try self.analyzeExpr(ie.cond, null);
                // Spec §8.2 rule 4: Cond-aware `if`!
                const is_cond = self.types.isSubtype(cond.ty, self.types.t_Cond);
                const then_b = try self.analyzeExpr(ie.then_branch, expected);
                const else_b = if (ie.else_branch) |eb| try self.analyzeExpr(eb, expected) else null;
                const res_ty = if (else_b != null) then_b.ty else self.types.t_unit;
                break :blk try self.allocExpr(res_ty, .{ .if_expr = .{
                    .cond = cond,
                    .is_cond = is_cond,
                    .then_branch = then_b,
                    .else_branch = else_b,
                } });
            },
            .loop_expr => |body| blk: {
                self.loop_depth += 1;
                defer self.loop_depth -= 1;
                const tbody = try self.analyzeExpr(body, null);
                break :blk try self.allocExpr(expected orelse self.types.t_unit, .{ .loop_expr = tbody });
            },
            .check_expr => |inner| blk: {
                const ti = try self.analyzeExpr(inner, null);
                if (!self.types.isSubtype(ti.ty, self.types.t_Cond)) {
                    return error.NotCondType;
                }
                break :blk try self.allocExpr(self.types.t_unit, .{ .check_expr = ti });
            },
            .logic_expr => |inner| blk: {
                const ti = try self.analyzeExpr(inner, null);
                break :blk try self.allocExpr(self.types.t_bool, .{ .logic_expr = ti });
            },
            .fail_expr => self.allocExpr(self.types.t_unit, .fail_expr),
            .assert_expr => |ae| blk: {
                const cond = try self.analyzeExpr(ae.cond, null);
                if (!self.types.isSubtype(cond.ty, self.types.t_Cond)) {
                    return error.NotCondType;
                }
                const msg = if (ae.msg) |m| try self.analyzeExpr(m, self.types.t_string) else null;
                break :blk try self.allocExpr(self.types.t_unit, .{ .assert_expr = .{ .cond = cond, .msg = msg } });
            },
            .panic_expr => |opt| blk: {
                const msg = if (opt) |m| try self.analyzeExpr(m, self.types.t_string) else null;
                break :blk try self.allocExpr(self.types.t_unit, .{ .panic_expr = msg });
            },
            .ret => |vals| blk: {
                const tvals = try self.allocator.alloc(*TypedExpr, vals.len);
                for (vals, 0..) |v, i| tvals[i] = try self.analyzeExpr(v, null);
                break :blk try self.allocExpr(self.types.t_unit, .{ .ret = tvals });
            },
            .brk => |j| blk: {
                if (j.level >= self.loop_depth) return error.InvalidJumpDepth;
                const val = if (j.value) |v| try self.analyzeExpr(v, null) else null;
                break :blk try self.allocExpr(self.types.t_unit, .{ .brk = .{ .level = j.level, .value = val } });
            },
            .cont => |level| blk: {
                if (level >= self.loop_depth) return error.InvalidJumpDepth;
                break :blk try self.allocExpr(self.types.t_unit, .{ .cont = level });
            },
            .escape => |j| blk: {
                if (j.level >= self.block_depth) return error.InvalidJumpDepth;
                const val = if (j.value) |v| try self.analyzeExpr(v, null) else null;
                break :blk try self.allocExpr(self.types.t_unit, .{ .escape = .{ .level = j.level, .value = val } });
            },
            .comptime_expr => |inner| self.analyzeExpr(inner, expected),
            .build_block => |inner| self.analyzeExpr(inner, null),
        };
    }

    fn analyzeDecl(self: *Sema, d: ast.Decl) SemaError!*TypedExpr {
        const is_const = d.kind == .@"const";
        if (d.targets.len == 1) {
            const tgt = d.targets[0];
            const ann_ty: ?TypeId = if (tgt.type_expr) |te| try self.resolveTypeExpr(te) else null;
            // Named proc declaration: `proc name(...) { ... }`
            if (is_const and d.value != null and d.value.?.* == .proc_lit and tgt.name != null) {
                const pl = d.value.?.proc_lit;
                const pid = try self.registerProc(tgt.name.?, pl);
                const p = &self.module.procs.items[pid];
                const p_tys = try self.allocator.alloc(TypeId, p.params.len);
                var is_generic = false;
                for (p.params, 0..) |pr, i| {
                    p_tys[i] = pr.type_id;
                    if (self.types.isAbstract(pr.type_id)) is_generic = true;
                }
                const proc_ty = try self.types.getProc(p_tys, p.returns);
                const decl_res = try self.declareSlot(tgt.name.?, proc_ty, true);
                // Record proc_id on the slot so calls resolve directly to static specialization!
                const sc = self.currentScope();
                for (sc.slots.items) |*s| {
                    if (s.id == decl_res.slot.id) s.proc_id = pid;
                }
                if (sc.is_global) {
                    for (self.module.globals.items) |*g| {
                        if (g.id == decl_res.slot.id) g.proc_id = pid;
                    }
                }
                try self.proc_map.append(self.allocator, .{
                    .name = tgt.name.?,
                    .proc_id = pid,
                    .type_id = proc_ty,
                    .is_generic = is_generic,
                });
                const pref = try self.allocExpr(proc_ty, .{ .proc_ref = pid });
                return self.allocExpr(proc_ty, .{ .decl = .{
                    .slot = decl_res.slot.id,
                    .is_const = true,
                    .is_global = decl_res.slot.is_global,
                    .reused_slot = decl_res.reused,
                    .needs_init_call = false,
                    .value = pref,
                } });
            }

            const val_opt: ?*TypedExpr = if (d.value) |v| try self.analyzeExpr(v, ann_ty) else null;
            const final_ty: TypeId = ann_ty orelse (if (val_opt) |v| v.ty else self.types.t_unit);
            const coerced_val: ?*TypedExpr = if (val_opt) |v| try self.coerce(v, final_ty) else null;
            const needs_init_call = coerced_val == null and self.types.isSubtype(final_ty, self.types.t_Init);

            if (tgt.name) |name| {
                const decl_res = try self.declareSlot(name, final_ty, is_const);
                return self.allocExpr(final_ty, .{ .decl = .{
                    .slot = decl_res.slot.id,
                    .is_const = is_const,
                    .is_global = decl_res.slot.is_global,
                    .reused_slot = decl_res.reused,
                    .needs_init_call = needs_init_call,
                    .value = coerced_val,
                } });
            }
            // Drop placeholder `_`: evaluate RHS for side effects and discard.
            return coerced_val orelse try self.allocExpr(self.types.t_unit, .unit);
        }

        // Destructuring declaration
        const val = try self.analyzeExpr(d.value.?, null);
        const slot_ids = try self.allocator.alloc(SlotId, d.targets.len);
        const is_consts = try self.allocator.alloc(bool, d.targets.len);
        for (d.targets, 0..) |t, i| {
            const ty = if (t.type_expr) |te| try self.resolveTypeExpr(te) else self.types.t_any;
            if (t.name) |name| {
                const dr = try self.declareSlot(name, ty, is_const);
                slot_ids[i] = dr.slot.id;
            } else {
                slot_ids[i] = std.math.maxInt(SlotId);
            }
            is_consts[i] = is_const;
        }
        return self.allocExpr(val.ty, .{ .multi_decl = .{
            .slots = slot_ids,
            .is_consts = is_consts,
            .value = val,
        } });
    }

    fn analyzeAssignTarget(self: *Sema, t: ast.AssignTarget) SemaError!TypedAssignTarget {
        return switch (t) {
            .drop => .drop,
            .expr => |e| switch (e.*) {
                .ident => |name| blk: {
                    const slot = try self.resolveBinding(name, null);
                    // Spec §7.4 rule 1: Direct write to a `const` binding is a compile-time error!
                    if (slot.is_const) return error.WriteToConst;
                    break :blk .{ .slot = slot.id };
                },
                .field_access => |fa| .{ .field = .{
                    .target = try self.analyzeExpr(fa.target, null),
                    .field = fa.field,
                } },
                .call => |c| blk: {
                    const callee = try self.analyzeExpr(c.callee, null);
                    const args = try self.allocator.alloc(*TypedExpr, c.args.len);
                    for (c.args, 0..) |a, i| args[i] = try self.analyzeExpr(a.value, null);
                    break :blk .{ .call_ref = .{ .callee = callee, .args = args } };
                },
                else => .drop,
            },
        };
    }

    fn analyzeAssign(self: *Sema, a: ast.Assign) SemaError!*TypedExpr {
        const val = try self.analyzeExpr(a.value, null);
        if (a.targets.len == 1) {
            const tgt = try self.analyzeAssignTarget(a.targets[0]);
            return self.allocExpr(val.ty, .{ .assign = .{ .target = tgt, .value = val } });
        }
        const tgts = try self.allocator.alloc(TypedAssignTarget, a.targets.len);
        for (a.targets, 0..) |t, i| tgts[i] = try self.analyzeAssignTarget(t);
        return self.allocExpr(val.ty, .{ .multi_assign = .{ .targets = tgts, .value = val } });
    }

    fn registerProc(self: *Sema, name: []const u8, pl: ast.ProcLit) SemaError!ProcId {
        const pid: ProcId = @intCast(self.module.procs.items.len);
        const ret_tys = try self.allocator.alloc(TypeId, pl.returns.len);
        for (pl.returns, 0..) |r, i| ret_tys[i] = try self.resolveTypeExpr(r.type_expr);

        const params = try self.allocator.alloc(TypedParam, pl.params.len);
        const defaults = try self.allocator.alloc(?*const ast.Expr, pl.params.len);
        var has_abstract = false;
        for (pl.params, 0..) |p, i| {
            const pty = if (p.type_expr) |te| try self.resolveTypeExpr(te) else self.types.t_any;
            if (self.types.isAbstract(pty)) has_abstract = true;
            params[i] = .{ .name = p.name, .type_id = pty, .slot = 0 };
            defaults[i] = p.default;
        }

        // Placeholder entry before analyzing body (enables recursion).
        try self.module.procs.append(self.allocator, .{
            .id = pid,
            .name = name,
            .params = params,
            .defaults = defaults,
            .returns = ret_tys,
            .body = try self.allocExpr(self.types.t_unit, .unit),
            .slot_count = 0,
            .ast_lit = pl,
        });

        if (!has_abstract) {
            _ = try self.pushScope();
            defer self.popScope();
            const saved_slot = self.next_slot_id;
            for (params) |*p| {
                const dr = try self.declareSlot(p.name, p.type_id, false);
                p.slot = dr.slot.id;
            }
            const body = try self.analyzeExpr(pl.body, if (ret_tys.len == 1) ret_tys[0] else null);
            self.module.procs.items[pid].body = body;
            self.module.procs.items[pid].slot_count = self.next_slot_id - saved_slot;
        }
        return pid;
    }

    fn builtinReturnType(self: *Sema, name: []const u8) TypeId {
        if (std.mem.eql(u8, name, "read_f32") or
            std.mem.eql(u8, name, "read_f64") or
            std.mem.eql(u8, name, "dynlib_call_f64") or
            std.mem.eql(u8, name, "to_float") or
            std.mem.eql(u8, name, "i64_to_f64") or
            std.mem.eql(u8, name, "bits_to_f32") or
            std.mem.eql(u8, name, "bits_to_f64"))
            return self.types.t_f64;
        if (std.mem.eql(u8, name, "write_u8") or
            std.mem.eql(u8, name, "write_u16") or
            std.mem.eql(u8, name, "write_i16") or
            std.mem.eql(u8, name, "write_u32") or
            std.mem.eql(u8, name, "write_i32") or
            std.mem.eql(u8, name, "write_u64") or
            std.mem.eql(u8, name, "write_i64") or
            std.mem.eql(u8, name, "write_f32") or
            std.mem.eql(u8, name, "write_f64") or
            std.mem.eql(u8, name, "memcpy_raw") or
            std.mem.eql(u8, name, "mem_copy") or
            std.mem.eql(u8, name, "mem_zero") or
            std.mem.eql(u8, name, "print") or
            std.mem.eql(u8, name, "println") or
            std.mem.eql(u8, name, "eprint") or
            std.mem.eql(u8, name, "eprintln") or
            std.mem.eql(u8, name, "write_hex"))
            return self.types.t_unit;
        if (std.mem.eql(u8, name, "sext32") or
            std.mem.eql(u8, name, "read_i16") or
            std.mem.eql(u8, name, "read_i32") or
            std.mem.eql(u8, name, "read_i64") or
            std.mem.eql(u8, name, "to_int") or
            std.mem.eql(u8, name, "f64_to_i64") or
            std.mem.eql(u8, name, "syscall"))
            return self.types.t_i64;
        if (std.mem.eql(u8, name, "str_concat") or std.mem.eql(u8, name, "fs_read_all"))
            return self.types.t_string;
        if (std.mem.eql(u8, name, "fs_exists"))
            return self.types.t_bool;
        return self.types.t_u64;
    }

    /// Static specialization / monomorphization (spec §5.4).
    /// Instantiates a proc taking abstract supertype param(s) with concrete arg types
    /// and enforces `Stack` / `Heap` allocation capability rules.
    pub fn specializeProc(self: *Sema, generic_id: ProcId, arg_types: []const TypeId) SemaError!ProcId {
        for (self.module.spec_cache.items) |entry| {
            if (entry.key.generic_id == generic_id and std.mem.eql(TypeId, entry.key.arg_types, arg_types)) {
                return entry.proc_id;
            }
        }
        const gen = self.module.procs.items[generic_id];
        const pl = gen.ast_lit orelse return error.MissingCapability;
        if (arg_types.len != gen.params.len) return error.TypeMismatch;

        // Enforce supertype matching and Stack/Heap capabilities (§5.4).
        for (gen.params, arg_types) |gp, ct| {
            if (!self.types.isSubtype(ct, gp.type_id)) return error.TypeMismatch;
            if (!self.types.isSubtype(ct, self.types.t_Stack)) {
                return error.MissingCapability;
            }
            if (!self.types.isSubtype(ct, self.types.t_Heap)) {
                return error.MissingCapability;
            }
        }

        const spec_id: ProcId = @intCast(self.module.procs.items.len);
        const owned_args = try self.allocator.dupe(TypeId, arg_types);
        try self.module.spec_cache.append(self.allocator, .{
            .key = .{ .generic_id = generic_id, .arg_types = owned_args },
            .proc_id = spec_id,
        });

        const sparams = try self.allocator.alloc(TypedParam, gen.params.len);
        _ = try self.pushScope();
        defer self.popScope();
        const saved_slot = self.next_slot_id;
        for (gen.params, arg_types, 0..) |gp, ct, i| {
            const dr = try self.declareSlot(gp.name, ct, false);
            sparams[i] = .{ .name = gp.name, .type_id = ct, .slot = dr.slot.id };
        }
        try self.module.procs.append(self.allocator, .{
            .id = spec_id,
            .name = gen.name,
            .params = sparams,
            .returns = gen.returns,
            .body = try self.allocExpr(self.types.t_unit, .unit),
            .slot_count = 0,
            .is_specialized = true,
            .origin_proc_id = generic_id,
        });
        const body = try self.analyzeExpr(pl.body, null);
        self.module.procs.items[spec_id].body = body;
        self.module.procs.items[spec_id].slot_count = self.next_slot_id - saved_slot;
        return spec_id;
    }
};

pub fn isBuiltinName(name: []const u8) bool {
    const builtins = [_][]const u8{
        "alloc_buf",
        "read_u8",
        "read_u16",
        "read_i16",
        "read_u32",
        "read_i32",
        "read_u64",
        "read_i64",
        "read_f32",
        "read_f64",
        "write_u8",
        "write_u16",
        "write_i16",
        "write_u32",
        "write_i32",
        "write_u64",
        "write_i64",
        "write_f32",
        "write_f64",
        "memcpy_raw",
        "mem_copy",
        "mem_zero",
        "sext32",
        "to_int",
        "to_float",
        "f64_to_i64",
        "i64_to_f64",
        "f32_to_bits",
        "bits_to_f32",
        "f64_to_bits",
        "bits_to_f64",
        "str_ptr",
        "str_len",
        "len",
        "str_concat",
        "print",
        "println",
        "eprint",
        "eprintln",
        "dynlib_open",
        "dynlib_sym",
        "dynlib_close",
        "dynlib_call",
        "dynlib_call_f64",
        "proc_ptr",
        "syscall",
        "monotonic_ns",
        "realtime_ns",
        "rand_u64",
        "fs_exists",
        "fs_read_all",
        "fs_write_all",
        "read_stdin",
        "write_hex",
    };
    for (builtins) |b| {
        if (std.mem.eql(u8, name, b)) return true;
    }
    return false;
}

fn parseForTest(alloc: std.mem.Allocator, src: []const u8) !ast.Program {
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    return try p.parseProgram();
}

test "sema: (name, type) overloading and global duplicate rejection" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try Sema.init(alloc, &ts);

    const prog = try parseForTest(alloc,
        \\const x: i32 = 10;
        \\const x: f64 = 3.14;
        \\const a: i32 = x;
        \\const b = x : f64;
    );
    const mod = try sema.analyzeProgram(prog);
    try std.testing.expectEqual(@as(usize, 4), mod.top_exprs.items.len);
    try std.testing.expectEqual(ts.t_i32, mod.top_exprs.items[2].ty);
    try std.testing.expectEqual(ts.t_f64, mod.top_exprs.items[3].ty);

    // Duplicate (name, type) in global scope must error!
    const bad = try parseForTest(alloc, "const x: i32 = 99;");
    try std.testing.expectError(error.DuplicateDeclaration, sema.analyzeProgram(bad));
}

test "sema: local const<->var redeclaration reuses slot; direct const write rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try Sema.init(alloc, &ts);

    const prog = try parseForTest(alloc,
        \\{
        \\    const v: i32 = 1;
        \\    var v: i32 = 2;
        \\    v = 3;
        \\    const v: i32 = 4;
        \\}
    );
    const mod = try sema.analyzeProgram(prog);
    const blk = mod.top_exprs.items[0].kind.block;
    try std.testing.expectEqual(blk[0].kind.decl.slot, blk[1].kind.decl.slot);
    try std.testing.expect(blk[1].kind.decl.reused_slot);
    try std.testing.expect(!blk[1].kind.decl.is_const);
    try std.testing.expect(blk[3].kind.decl.reused_slot);
    try std.testing.expect(blk[3].kind.decl.is_const);

    // Direct write to const must fail statically!
    const bad = try parseForTest(alloc,
        \\{
        \\    const c: i32 = 1;
        \\    c = 2;
        \\}
    );
    try std.testing.expectError(error.WriteToConst, sema.analyzeProgram(bad));
}

test "sema: Cond-aware if, check, and static specialization capability enforcement" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try Sema.init(alloc, &ts);

    const prog = try parseForTest(alloc,
        \\proc id(x: Int) -> i32 { return 1; }
        \\const r1 = if true { 1 } else { 2 };
        \\const r2 = if 42 { 1 } else { 2 };
        \\const r3 = id(10 : i32);
    );
    const mod = try sema.analyzeProgram(prog);
    try std.testing.expect(mod.top_exprs.items[1].kind.decl.value.?.kind.if_expr.is_cond);
    try std.testing.expect(!mod.top_exprs.items[2].kind.decl.value.?.kind.if_expr.is_cond);
    try std.testing.expect(mod.top_exprs.items[3].kind.decl.value.?.kind.call.resolved_proc != null);

    // Non-Cond in `check` must fail!
    const bad_check = try parseForTest(alloc, "check 123;");
    try std.testing.expectError(error.NotCondType, sema.analyzeProgram(bad_check));

    // Specializing with an abstract (non-Stack) type must fail MissingCapability!
    try std.testing.expectError(error.MissingCapability, sema.specializeProc(0, &.{ts.t_Int}));
}
