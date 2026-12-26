const std = @import("std");

pub const TypeId = u32;
pub const invalid_type: TypeId = std.math.maxInt(TypeId);

pub const StructField = struct {
    name: []const u8,
    type_id: TypeId,
    offset: u64 = 0,
};

pub const ProcType = struct {
    params: []const TypeId,
    returns: []const TypeId,
};

pub const TypeKind = union(enum) {
    unit,
    bool,
    string,
    ptr,
    type_t,
    int_lit,
    float_lit,
    any,
    uint: u32, // arbitrary bit width N >= 1
    sint: u32, // arbitrary bit width N >= 1
    float: u16, // 16, 32, 64, 128
    ref: TypeId,
    slice: TypeId,
    multi_ptr: TypeId,
    elem_ref: TypeId,
    array: struct {
        elem: TypeId,
        len: u64,
    },
    tuple: []const TypeId,
    struct_t: struct {
        name: ?[]const u8 = null,
        fields: []const StructField,
    },
    proc_t: ProcType,
    abstract: []const u8,
};

pub const AssocConst = struct {
    name: []const u8,
    val_type: TypeId,
    is_abstract: bool = false,
    proc_id: ?u32 = null,
    const_val_idx: ?u32 = null,
};

pub const ImplicitCastEdge = struct {
    from: TypeId,
    to: TypeId,
    proc_id: ?u32 = null,
};

pub const CastStep = struct {
    from: TypeId,
    to: TypeId,
    proc_id: ?u32 = null,
};

pub const TypeError = error{
    InheritanceCycle,
    AmbiguousAssociatedConst,
    AmbiguousImplicitCast,
    MissingAbstractAssocConst,
    InvalidBitWidth,
    InvalidFloatWidth,
    OutOfMemory,
};

pub const TypeInfo = struct {
    id: TypeId,
    kind: TypeKind,
    name: ?[]const u8 = null,
    supers: std.ArrayListUnmanaged(TypeId) = .empty,
    assocs: std.ArrayListUnmanaged(AssocConst) = .empty,
};

pub const TypeStore = struct {
    allocator: std.mem.Allocator,
    types: std.ArrayListUnmanaged(TypeInfo) = .empty,
    cast_edges: std.ArrayListUnmanaged(ImplicitCastEdge) = .empty,

    // Pre-interned built-in concrete types
    t_unit: TypeId = invalid_type,
    t_bool: TypeId = invalid_type,
    t_string: TypeId = invalid_type,
    t_ptr: TypeId = invalid_type,
    t_type: TypeId = invalid_type,
    t_int_lit: TypeId = invalid_type,
    t_float_lit: TypeId = invalid_type,
    t_any: TypeId = invalid_type,

    t_u8: TypeId = invalid_type,
    t_u16: TypeId = invalid_type,
    t_u32: TypeId = invalid_type,
    t_u64: TypeId = invalid_type,
    t_i8: TypeId = invalid_type,
    t_i16: TypeId = invalid_type,
    t_i32: TypeId = invalid_type,
    t_i64: TypeId = invalid_type,
    t_f16: TypeId = invalid_type,
    t_f32: TypeId = invalid_type,
    t_f64: TypeId = invalid_type,
    t_f128: TypeId = invalid_type,

    // Pre-interned core abstract supertypes (spec §13.1)
    t_Int: TypeId = invalid_type,
    t_UInt: TypeId = invalid_type,
    t_SInt: TypeId = invalid_type,
    t_Float: TypeId = invalid_type,
    t_Stack: TypeId = invalid_type,
    t_Heap: TypeId = invalid_type,
    t_Init: TypeId = invalid_type,
    t_Cond: TypeId = invalid_type,
    t_Format: TypeId = invalid_type,

    // Operator protocol supertypes (spec §6.3)
    t_Call: TypeId = invalid_type,
    t_Assign: TypeId = invalid_type,
    t_ImplicitCast: TypeId = invalid_type,
    t_Add: TypeId = invalid_type,
    t_Sub: TypeId = invalid_type,
    t_Mul: TypeId = invalid_type,
    t_Div: TypeId = invalid_type,
    t_Rem: TypeId = invalid_type,
    t_Neg: TypeId = invalid_type,
    t_Pos: TypeId = invalid_type,
    t_Eq: TypeId = invalid_type,
    t_Ne: TypeId = invalid_type,
    t_Lt: TypeId = invalid_type,
    t_Le: TypeId = invalid_type,
    t_Gt: TypeId = invalid_type,
    t_Ge: TypeId = invalid_type,
    t_And: TypeId = invalid_type,
    t_Or: TypeId = invalid_type,
    t_Xor: TypeId = invalid_type,
    t_Not: TypeId = invalid_type,

    uint_cache: std.AutoHashMapUnmanaged(u32, TypeId) = .empty,
    sint_cache: std.AutoHashMapUnmanaged(u32, TypeId) = .empty,
    ref_cache: std.AutoHashMapUnmanaged(TypeId, TypeId) = .empty,
    slice_cache: std.AutoHashMapUnmanaged(TypeId, TypeId) = .empty,
    multi_ptr_cache: std.AutoHashMapUnmanaged(TypeId, TypeId) = .empty,
    elem_ref_cache: std.AutoHashMapUnmanaged(TypeId, TypeId) = .empty,
    named_types: std.StringHashMapUnmanaged(TypeId) = .empty,

    pub fn init(allocator: std.mem.Allocator) TypeError!TypeStore {
        var s: TypeStore = .{ .allocator = allocator };

        // Core abstract supertypes
        s.t_Int = try s.createAbstract("Int", &.{});
        s.t_UInt = try s.createAbstract("UInt", &.{s.t_Int});
        s.t_SInt = try s.createAbstract("SInt", &.{s.t_Int});
        s.t_Float = try s.createAbstract("Float", &.{});
        s.t_Stack = try s.createAbstract("Stack", &.{});
        s.t_Heap = try s.createAbstract("Heap", &.{});
        s.t_Init = try s.createAbstract("Init", &.{});
        s.t_Cond = try s.createAbstract("Cond", &.{});
        s.t_Format = try s.createAbstract("Format", &.{});

        // Protocol supertypes
        s.t_Call = try s.createAbstract("Call", &.{});
        s.t_Assign = try s.createAbstract("Assign", &.{});
        s.t_ImplicitCast = try s.createAbstract("ImplicitCast", &.{});
        s.t_Add = try s.createAbstract("Add", &.{});
        s.t_Sub = try s.createAbstract("Sub", &.{});
        s.t_Mul = try s.createAbstract("Mul", &.{});
        s.t_Div = try s.createAbstract("Div", &.{});
        s.t_Rem = try s.createAbstract("Rem", &.{});
        s.t_Neg = try s.createAbstract("Neg", &.{});
        s.t_Pos = try s.createAbstract("Pos", &.{});
        s.t_Eq = try s.createAbstract("Eq", &.{});
        s.t_Ne = try s.createAbstract("Ne", &.{});
        s.t_Lt = try s.createAbstract("Lt", &.{});
        s.t_Le = try s.createAbstract("Le", &.{});
        s.t_Gt = try s.createAbstract("Gt", &.{});
        s.t_Ge = try s.createAbstract("Ge", &.{});
        s.t_And = try s.createAbstract("And", &.{});
        s.t_Or = try s.createAbstract("Or", &.{});
        s.t_Xor = try s.createAbstract("Xor", &.{});
        s.t_Not = try s.createAbstract("Not", &.{});

        // Concrete primitive types
        s.t_unit = try s.internRaw(.unit, "unit");
        try s.addSupers(s.t_unit, &.{ s.t_Stack, s.t_Heap, s.t_Eq, s.t_Ne });

        s.t_bool = try s.internRaw(.bool, "bool");
        try s.addSupers(s.t_bool, &.{ s.t_Stack, s.t_Heap, s.t_Cond, s.t_Eq, s.t_Ne, s.t_And, s.t_Or, s.t_Xor, s.t_Not, s.t_Format });

        s.t_string = try s.internRaw(.string, "string");
        try s.addSupers(s.t_string, &.{ s.t_Stack, s.t_Heap, s.t_Call, s.t_Eq, s.t_Ne, s.t_Add, s.t_Format });

        s.t_ptr = try s.internRaw(.ptr, "ptr");
        try s.addSupers(s.t_ptr, &.{ s.t_Stack, s.t_Heap, s.t_Eq, s.t_Ne });

        s.t_type = try s.internRaw(.type_t, "type");
        try s.addSupers(s.t_type, &.{ s.t_Eq, s.t_Ne });

        s.t_int_lit = try s.internRaw(.int_lit, "IntLit");
        try s.addSupers(s.t_int_lit, &.{ s.t_Int, s.t_Eq, s.t_Ne, s.t_Lt, s.t_Le, s.t_Gt, s.t_Ge, s.t_Add, s.t_Sub, s.t_Mul, s.t_Div, s.t_Rem, s.t_Neg, s.t_Pos, s.t_And, s.t_Or, s.t_Xor, s.t_Not, s.t_Format });

        s.t_float_lit = try s.internRaw(.float_lit, "FloatLit");
        try s.addSupers(s.t_float_lit, &.{ s.t_Float, s.t_Eq, s.t_Ne, s.t_Lt, s.t_Le, s.t_Gt, s.t_Ge, s.t_Add, s.t_Sub, s.t_Mul, s.t_Div, s.t_Rem, s.t_Neg, s.t_Pos, s.t_Format });

        s.t_any = try s.internRaw(.any, "any");

        // Common integers & floats
        s.t_u8 = try s.getUInt(8);
        s.t_u16 = try s.getUInt(16);
        s.t_u32 = try s.getUInt(32);
        s.t_u64 = try s.getUInt(64);
        s.t_i8 = try s.getSInt(8);
        s.t_i16 = try s.getSInt(16);
        s.t_i32 = try s.getSInt(32);
        s.t_i64 = try s.getSInt(64);

        s.t_f16 = try s.internFloat(16, "f16");
        s.t_f32 = try s.internFloat(32, "f32");
        s.t_f64 = try s.internFloat(64, "f64");
        s.t_f128 = try s.internFloat(128, "f128");

        // Convenience aliases matching existing Hashed source code
        try s.named_types.put(s.allocator, "int", s.t_i64);
        try s.named_types.put(s.allocator, "float", s.t_f64);

        return s;
    }

    pub fn deinit(self: *TypeStore) void {
        for (self.types.items) |*t| {
            t.supers.deinit(self.allocator);
            t.assocs.deinit(self.allocator);
        }
        self.types.deinit(self.allocator);
        self.cast_edges.deinit(self.allocator);
        self.uint_cache.deinit(self.allocator);
        self.sint_cache.deinit(self.allocator);
        self.ref_cache.deinit(self.allocator);
        self.slice_cache.deinit(self.allocator);
        self.multi_ptr_cache.deinit(self.allocator);
        self.elem_ref_cache.deinit(self.allocator);
        self.named_types.deinit(self.allocator);
    }

    fn internRaw(self: *TypeStore, kind: TypeKind, name: ?[]const u8) TypeError!TypeId {
        const id: TypeId = @intCast(self.types.items.len);
        try self.types.append(self.allocator, .{
            .id = id,
            .kind = kind,
            .name = name,
        });
        if (name) |n| {
            try self.named_types.put(self.allocator, n, id);
        }
        return id;
    }

    fn internFloat(self: *TypeStore, bits: u16, name: []const u8) TypeError!TypeId {
        const id = try self.internRaw(.{ .float = bits }, name);
        try self.addSupers(id, &.{
            self.t_Float, self.t_Stack, self.t_Heap,
            self.t_Eq,    self.t_Ne,    self.t_Lt,
            self.t_Le,    self.t_Gt,    self.t_Ge,
            self.t_Add,   self.t_Sub,   self.t_Mul,
            self.t_Div,   self.t_Rem,   self.t_Neg,
            self.t_Pos,   self.t_Format,
        });
        try self.registerImplicitCast(self.t_float_lit, id, null);
        return id;
    }

    pub fn createAbstract(self: *TypeStore, name: []const u8, supers: []const TypeId) TypeError!TypeId {
        const id = try self.internRaw(.{ .abstract = name }, name);
        try self.addSupers(id, supers);
        return id;
    }

    pub fn getUInt(self: *TypeStore, bits: u32) TypeError!TypeId {
        if (bits == 0) return error.InvalidBitWidth;
        if (self.uint_cache.get(bits)) |cached| return cached;
        const name = try std.fmt.allocPrint(self.allocator, "u{d}", .{bits});
        const id = try self.internRaw(.{ .uint = bits }, name);
        try self.uint_cache.put(self.allocator, bits, id);
        try self.addSupers(id, &.{
            self.t_UInt, self.t_Stack, self.t_Heap,
            self.t_Eq,   self.t_Ne,    self.t_Lt,
            self.t_Le,   self.t_Gt,    self.t_Ge,
            self.t_Add,  self.t_Sub,   self.t_Mul,
            self.t_Div,  self.t_Rem,   self.t_And,
            self.t_Or,   self.t_Xor,   self.t_Not,
            self.t_Format,
        });
        try self.registerImplicitCast(self.t_int_lit, id, null);
        return id;
    }

    pub fn getSInt(self: *TypeStore, bits: u32) TypeError!TypeId {
        if (bits == 0) return error.InvalidBitWidth;
        if (self.sint_cache.get(bits)) |cached| return cached;
        const name = try std.fmt.allocPrint(self.allocator, "i{d}", .{bits});
        const id = try self.internRaw(.{ .sint = bits }, name);
        try self.sint_cache.put(self.allocator, bits, id);
        try self.addSupers(id, &.{
            self.t_SInt, self.t_Stack, self.t_Heap,
            self.t_Eq,   self.t_Ne,    self.t_Lt,
            self.t_Le,   self.t_Gt,    self.t_Ge,
            self.t_Add,  self.t_Sub,   self.t_Mul,
            self.t_Div,  self.t_Rem,   self.t_Neg,
            self.t_Pos,  self.t_And,   self.t_Or,
            self.t_Xor,  self.t_Not,   self.t_Format,
        });
        try self.registerImplicitCast(self.t_int_lit, id, null);
        return id;
    }

    pub fn getRef(self: *TypeStore, inner: TypeId) TypeError!TypeId {
        if (self.ref_cache.get(inner)) |cached| return cached;
        const id = try self.internRaw(.{ .ref = inner }, null);
        try self.ref_cache.put(self.allocator, inner, id);
        try self.addSupers(id, &.{ self.t_Stack, self.t_Heap, self.t_ImplicitCast, self.t_Assign });
        try self.registerImplicitCast(id, inner, null);
        return id;
    }

    pub fn getElemRef(self: *TypeStore, inner: TypeId) TypeError!TypeId {
        if (self.elem_ref_cache.get(inner)) |cached| return cached;
        const id = try self.internRaw(.{ .elem_ref = inner }, null);
        try self.elem_ref_cache.put(self.allocator, inner, id);
        try self.addSupers(id, &.{ self.t_Stack, self.t_Heap, self.t_ImplicitCast, self.t_Assign });
        try self.registerImplicitCast(id, inner, null);
        return id;
    }

    pub fn getSlice(self: *TypeStore, elem: TypeId) TypeError!TypeId {
        if (self.slice_cache.get(elem)) |cached| return cached;
        const id = try self.internRaw(.{ .slice = elem }, null);
        try self.slice_cache.put(self.allocator, elem, id);
        try self.addSupers(id, &.{ self.t_Stack, self.t_Heap, self.t_Call });
        return id;
    }

    pub fn getMultiPtr(self: *TypeStore, elem: TypeId) TypeError!TypeId {
        if (self.multi_ptr_cache.get(elem)) |cached| return cached;
        const id = try self.internRaw(.{ .multi_ptr = elem }, null);
        try self.multi_ptr_cache.put(self.allocator, elem, id);
        try self.addSupers(id, &.{ self.t_Stack, self.t_Heap, self.t_Call });
        return id;
    }

    pub fn getArray(self: *TypeStore, elem: TypeId, len: u64) TypeError!TypeId {
        const id = try self.internRaw(.{ .array = .{ .elem = elem, .len = len } }, null);
        if (self.isSubtype(elem, self.t_Stack)) {
            try self.addSupertype(id, self.t_Stack);
        }
        try self.addSupers(id, &.{ self.t_Heap, self.t_Call });
        return id;
    }

    pub fn getTuple(self: *TypeStore, elems: []const TypeId) TypeError!TypeId {
        const owned = try self.allocator.dupe(TypeId, elems);
        const id = try self.internRaw(.{ .tuple = owned }, null);
        var all_stack = true;
        for (owned) |e| {
            if (!self.isSubtype(e, self.t_Stack)) {
                all_stack = false;
                break;
            }
        }
        if (all_stack) try self.addSupertype(id, self.t_Stack);
        try self.addSupers(id, &.{ self.t_Heap, self.t_Call });
        return id;
    }

    pub fn createStruct(self: *TypeStore, name: ?[]const u8, fields_in: []const StructField, supers: []const TypeId) TypeError!TypeId {
        const fields = try self.allocator.alloc(StructField, fields_in.len);
        var off: u64 = 0;
        var all_stack = true;
        for (fields_in, 0..) |f, i| {
            const al = self.alignOf(f.type_id);
            off = alignUp(off, al);
            fields[i] = .{
                .name = f.name,
                .type_id = f.type_id,
                .offset = off,
            };
            off += self.sizeOf(f.type_id);
            if (!self.isSubtype(f.type_id, self.t_Stack)) {
                all_stack = false;
            }
        }
        const id = try self.internRaw(.{ .struct_t = .{ .name = name, .fields = fields } }, name);
        if (all_stack) try self.addSupertype(id, self.t_Stack);
        try self.addSupertype(id, self.t_Heap);
        try self.addSupers(id, supers);

        // Synthesize associated field accessor entries returning ElemRef(field_type).
        for (fields) |f| {
            const eref = try self.getElemRef(f.type_id);
            const getter_ty = try self.getProc(&.{id}, &.{eref});
            try self.addAssocConst(id, .{
                .name = f.name,
                .val_type = getter_ty,
                .is_abstract = false,
            });
        }
        return id;
    }

    pub fn getProc(self: *TypeStore, params: []const TypeId, returns: []const TypeId) TypeError!TypeId {
        const p = try self.allocator.dupe(TypeId, params);
        const r = try self.allocator.dupe(TypeId, returns);
        const id = try self.internRaw(.{ .proc_t = .{ .params = p, .returns = r } }, null);
        try self.addSupers(id, &.{ self.t_Stack, self.t_Heap, self.t_Call });
        return id;
    }

    pub fn lookupByName(self: *TypeStore, name: []const u8) TypeError!?TypeId {
        if (self.named_types.get(name)) |id| return id;
        // Parse arbitrary-width uN / iN on demand!
        if (name.len >= 2 and (name[0] == 'u' or name[0] == 'i')) {
            if (std.fmt.parseInt(u32, name[1..], 10)) |bits| {
                if (bits > 0) {
                    return if (name[0] == 'u') try self.getUInt(bits) else try self.getSInt(bits);
                }
            } else |_| {}
        }
        return null;
    }

    pub fn get(self: *const TypeStore, id: TypeId) *const TypeInfo {
        return &self.types.items[id];
    }

    pub fn typeName(self: *const TypeStore, id: TypeId) []const u8 {
        const info = self.get(id);
        if (info.name) |n| return n;
        return switch (info.kind) {
            .unit => "unit",
            .bool => "bool",
            .string => "string",
            .ptr => "ptr",
            .type_t => "type",
            .int_lit => "IntLit",
            .float_lit => "FloatLit",
            .any => "any",
            .uint => "uN",
            .sint => "iN",
            .float => "fN",
            .ref => "&T",
            .slice => "T[]",
            .multi_ptr => "T[&]",
            .elem_ref => "ElemRef(T)",
            .array => "T[N]",
            .tuple => "tuple",
            .struct_t => |st| st.name orelse "struct",
            .proc_t => "proc",
            .abstract => |n| n,
        };
    }

    pub fn isAbstract(self: *const TypeStore, id: TypeId) bool {
        return self.get(id).kind == .abstract;
    }

    pub fn isInt(self: *const TypeStore, id: TypeId) bool {
        return switch (self.get(id).kind) {
            .uint, .sint, .int_lit => true,
            else => self.isSubtype(id, self.t_Int),
        };
    }

    pub fn isUInt(self: *const TypeStore, id: TypeId) bool {
        return switch (self.get(id).kind) {
            .uint => true,
            else => false,
        };
    }

    pub fn isSInt(self: *const TypeStore, id: TypeId) bool {
        return switch (self.get(id).kind) {
            .sint => true,
            else => false,
        };
    }

    pub fn isFloat(self: *const TypeStore, id: TypeId) bool {
        return switch (self.get(id).kind) {
            .float, .float_lit => true,
            else => self.isSubtype(id, self.t_Float),
        };
    }

    pub fn bitWidth(self: *const TypeStore, id: TypeId) ?u32 {
        return switch (self.get(id).kind) {
            .uint => |n| n,
            .sint => |n| n,
            .float => |n| n,
            else => null,
        };
    }

    pub fn addSupers(self: *TypeStore, sub: TypeId, supers: []const TypeId) TypeError!void {
        for (supers) |sup| try self.addSupertype(sub, sup);
    }

    pub fn addSupertype(self: *TypeStore, sub: TypeId, sup: TypeId) TypeError!void {
        if (sub == sup) return error.InheritanceCycle;
        if (self.isSubtype(sup, sub)) return error.InheritanceCycle;
        for (self.types.items[sub].supers.items) |existing| {
            if (existing == sup) return;
        }
        try self.types.items[sub].supers.append(self.allocator, sup);
    }

    /// Reflexive + transitive subtyping check ($\tau_1 <: \tau_2$).
    pub fn isSubtype(self: *const TypeStore, sub: TypeId, sup: TypeId) bool {
        if (sub == sup) return true;
        if (sup == self.t_any) return true;
        for (self.types.items[sub].supers.items) |parent| {
            if (self.isSubtype(parent, sup)) return true;
        }
        return false;
    }

    pub fn addAssocConst(self: *TypeStore, ty: TypeId, ac: AssocConst) TypeError!void {
        try self.types.items[ty].assocs.append(self.allocator, ac);
    }

    pub const AssocMatch = struct {
        owner: TypeId,
        assoc: AssocConst,
    };

    /// Looks up an associated constant on `ty`.
    /// Own bindings override inherited ones. Conflicting concrete bindings from
    /// distinct supertypes raise `error.AmbiguousAssociatedConst` (diamond rule).
    pub fn lookupAssoc(self: *const TypeStore, ty: TypeId, name: []const u8, expected_type: ?TypeId) TypeError!?AssocMatch {
        // 1. Check direct bindings on `ty` first (overrides supertypes).
        for (self.types.items[ty].assocs.items) |ac| {
            if (std.mem.eql(u8, ac.name, name)) {
                if (expected_type == null or ac.val_type == expected_type.?) {
                    return .{ .owner = ty, .assoc = ac };
                }
            }
        }
        // 2. Collect from supertypes; detect diamond conflict.
        var found: ?AssocMatch = null;
        for (self.types.items[ty].supers.items) |parent| {
            if (try self.lookupAssoc(parent, name, expected_type)) |m| {
                if (found) |prev| {
                    if (prev.owner != m.owner and !prev.assoc.is_abstract and !m.assoc.is_abstract) {
                        return error.AmbiguousAssociatedConst;
                    }
                    if (prev.assoc.is_abstract and !m.assoc.is_abstract) {
                        found = m;
                    }
                } else {
                    found = m;
                }
            }
        }
        return found;
    }

    /// Ensures a concrete type implements every abstract associated constant
    /// inherited from all its supertypes.
    pub fn validateConcrete(self: *const TypeStore, ty: TypeId) TypeError!void {
        if (self.isAbstract(ty)) return;
        var visited: std.AutoHashMapUnmanaged(TypeId, void) = .empty;
        defer visited.deinit(self.allocator);
        try self.checkRequiredAssocs(ty, ty, &visited);
    }

    fn checkRequiredAssocs(self: *const TypeStore, concrete: TypeId, cur: TypeId, visited: *std.AutoHashMapUnmanaged(TypeId, void)) TypeError!void {
        if (visited.contains(cur)) return;
        try visited.put(self.allocator, cur, {});
        for (self.types.items[cur].assocs.items) |ac| {
            if (ac.is_abstract) {
                const resolved = try self.lookupAssoc(concrete, ac.name, ac.val_type);
                if (resolved == null or resolved.?.assoc.is_abstract) {
                    return error.MissingAbstractAssocConst;
                }
            }
        }
        for (self.types.items[cur].supers.items) |parent| {
            try self.checkRequiredAssocs(concrete, parent, visited);
        }
    }

    pub fn registerImplicitCast(self: *TypeStore, from: TypeId, to: TypeId, proc_id: ?u32) TypeError!void {
        try self.cast_edges.append(self.allocator, .{ .from = from, .to = to, .proc_id = proc_id });
    }

    /// Compound ImplicitCast chain solver (spec §5.5).
    /// Returns:
    ///   - null if no acyclic chain exists from `from` to `to`
    ///   - unique chain if exactly one acyclic chain exists
    ///   - error.AmbiguousImplicitCast if >= 2 distinct acyclic chains exist
    pub fn findImplicitCastChain(self: *const TypeStore, allocator: std.mem.Allocator, from: TypeId, to: TypeId) TypeError!?[]CastStep {
        if (from == to) {
            return try allocator.alloc(CastStep, 0);
        }
        var cur_path: std.ArrayListUnmanaged(CastStep) = .empty;
        defer cur_path.deinit(allocator);
        var visited: std.ArrayListUnmanaged(TypeId) = .empty;
        defer visited.deinit(allocator);
        try visited.append(allocator, from);

        var best: ?[]CastStep = null;
        errdefer if (best) |b| allocator.free(b);
        var count: usize = 0;

        try self.dfsCasts(allocator, from, to, &visited, &cur_path, &best, &count);
        if (count > 1) {
            return error.AmbiguousImplicitCast;
        }
        return best;
    }

    fn dfsCasts(
        self: *const TypeStore,
        allocator: std.mem.Allocator,
        cur: TypeId,
        target: TypeId,
        visited: *std.ArrayListUnmanaged(TypeId),
        cur_path: *std.ArrayListUnmanaged(CastStep),
        best: *?[]CastStep,
        count: *usize,
    ) TypeError!void {
        if (count.* > 1) return;
        for (self.cast_edges.items) |edge| {
            if (edge.from != cur) continue;
            // Acyclic rule: never revisit a type already on the current chain.
            var seen = false;
            for (visited.items) |v| {
                if (v == edge.to) {
                    seen = true;
                    break;
                }
            }
            if (seen) continue;
            try cur_path.append(allocator, .{ .from = edge.from, .to = edge.to, .proc_id = edge.proc_id });
            if (edge.to == target) {
                count.* += 1;
                if (count.* == 1) {
                    best.* = try allocator.dupe(CastStep, cur_path.items);
                }
            } else {
                try visited.append(allocator, edge.to);
                try self.dfsCasts(allocator, edge.to, target, visited, cur_path, best, count);
                _ = visited.pop();
            }
            _ = cur_path.pop();
            if (count.* > 1) return;
        }
    }

    pub fn sizeOf(self: *const TypeStore, id: TypeId) u64 {
        return switch (self.get(id).kind) {
            .unit, .abstract, .int_lit, .float_lit, .any => 0,
            .bool => 1,
            .uint, .sint => |bits| intByteWidth(bits),
            .float => |bits| @as(u64, bits) / 8,
            .ptr, .ref, .elem_ref, .multi_ptr, .proc_t, .type_t => 8,
            .string, .slice => 16,
            .array => |a| self.sizeOf(a.elem) * a.len,
            .tuple => |elems| blk: {
                var off: u64 = 0;
                var max_al: u64 = 1;
                for (elems) |e| {
                    const al = self.alignOf(e);
                    if (al > max_al) max_al = al;
                    off = alignUp(off, al);
                    off += self.sizeOf(e);
                }
                break :blk alignUp(off, max_al);
            },
            .struct_t => |st| blk: {
                var off: u64 = 0;
                var max_al: u64 = 1;
                for (st.fields) |f| {
                    const al = self.alignOf(f.type_id);
                    if (al > max_al) max_al = al;
                    const end = f.offset + self.sizeOf(f.type_id);
                    if (end > off) off = end;
                }
                break :blk alignUp(off, max_al);
            },
        };
    }

    pub fn alignOf(self: *const TypeStore, id: TypeId) u64 {
        return switch (self.get(id).kind) {
            .unit, .bool, .abstract, .int_lit, .float_lit, .any => 1,
            .uint, .sint => |bits| @min(intByteWidth(bits), 8),
            .float => |bits| @min(@as(u64, bits) / 8, 16),
            .ptr, .ref, .elem_ref, .multi_ptr, .proc_t, .type_t, .string, .slice => 8,
            .array => |a| self.alignOf(a.elem),
            .tuple => |elems| blk: {
                var max_al: u64 = 1;
                for (elems) |e| {
                    const al = self.alignOf(e);
                    if (al > max_al) max_al = al;
                }
                break :blk max_al;
            },
            .struct_t => |st| blk: {
                var max_al: u64 = 1;
                for (st.fields) |f| {
                    const al = self.alignOf(f.type_id);
                    if (al > max_al) max_al = al;
                }
                break :blk max_al;
            },
        };
    }
};

pub fn intByteWidth(bits: u32) u64 {
    if (bits <= 8) return 1;
    if (bits <= 16) return 2;
    if (bits <= 32) return 4;
    if (bits <= 64) return 8;
    const limbs: u64 = (@as(u64, bits) + 63) / 64;
    return limbs * 8;
}

fn alignUp(val: u64, alignment: u64) u64 {
    if (alignment <= 1) return val;
    return (val + alignment - 1) & ~(alignment - 1);
}

test "type store: arbitrary-width ints, floats, layouts, and subtyping" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ts = try TypeStore.init(arena.allocator());
    defer ts.deinit();

    const u1_t = try ts.getUInt(1);
    const u7_t = try ts.getUInt(7);
    const i24_t = try ts.getSInt(24);
    const u256_t = try ts.getUInt(256);

    try std.testing.expectEqual(@as(u64, 1), ts.sizeOf(u1_t));
    try std.testing.expectEqual(@as(u64, 1), ts.sizeOf(u7_t));
    try std.testing.expectEqual(@as(u64, 4), ts.sizeOf(i24_t));
    try std.testing.expectEqual(@as(u64, 32), ts.sizeOf(u256_t));
    try std.testing.expectEqual(@as(u64, 2), ts.sizeOf(ts.t_f16));
    try std.testing.expectEqual(@as(u64, 16), ts.sizeOf(ts.t_f128));

    try std.testing.expect(ts.isSubtype(u7_t, ts.t_UInt));
    try std.testing.expect(ts.isSubtype(u7_t, ts.t_Int));
    try std.testing.expect(ts.isSubtype(u7_t, ts.t_Stack));
    try std.testing.expect(!ts.isSubtype(u7_t, ts.t_SInt));
    try std.testing.expect(!ts.isSubtype(ts.t_Int, ts.t_Stack));
    try std.testing.expect(ts.isSubtype(ts.t_bool, ts.t_Cond));
    try std.testing.expect(!ts.isSubtype(ts.t_i32, ts.t_Cond));
}

test "type store: inheritance cycle detection and diamond ambiguity" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ts = try TypeStore.init(arena.allocator());
    defer ts.deinit();

    const A = try ts.createAbstract("A", &.{});
    const B = try ts.createAbstract("B", &.{A});
    const C = try ts.createAbstract("C", &.{B});
    try std.testing.expectError(error.InheritanceCycle, ts.addSupertype(A, C));

    // Diamond conflict: D inherits B1 and B2 which both define concrete `tag`.
    const B1 = try ts.createAbstract("B1", &.{});
    const B2 = try ts.createAbstract("B2", &.{});
    try ts.addAssocConst(B1, .{ .name = "tag", .val_type = ts.t_i32, .is_abstract = false, .const_val_idx = 1 });
    try ts.addAssocConst(B2, .{ .name = "tag", .val_type = ts.t_i32, .is_abstract = false, .const_val_idx = 2 });
    const D = try ts.createAbstract("D", &.{ B1, B2 });
    try std.testing.expectError(error.AmbiguousAssociatedConst, ts.lookupAssoc(D, "tag", null));

    // Override on D resolves ambiguity.
    try ts.addAssocConst(D, .{ .name = "tag", .val_type = ts.t_i32, .is_abstract = false, .const_val_idx = 3 });
    const m = (try ts.lookupAssoc(D, "tag", null)).?;
    try std.testing.expectEqual(D, m.owner);
    try std.testing.expectEqual(@as(?u32, 3), m.assoc.const_val_idx);

    // Abstract assoc const required on concrete subtypes.
    const NeedFoo = try ts.createAbstract("NeedFoo", &.{});
    try ts.addAssocConst(NeedFoo, .{ .name = "foo", .val_type = ts.t_i32, .is_abstract = true });
    const Missing = try ts.createStruct("Missing", &.{}, &.{NeedFoo});
    try std.testing.expectError(error.MissingAbstractAssocConst, ts.validateConcrete(Missing));
    try ts.addAssocConst(Missing, .{ .name = "foo", .val_type = ts.t_i32, .is_abstract = false });
    try ts.validateConcrete(Missing);
}

test "type store: compound ImplicitCast chains and ambiguity" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ts = try TypeStore.init(arena.allocator());
    defer ts.deinit();

    const A = try ts.createAbstract("A", &.{});
    const B = try ts.createAbstract("B", &.{});
    const C = try ts.createAbstract("C", &.{});
    const D = try ts.createAbstract("D", &.{});

    try ts.registerImplicitCast(A, B, 10);
    try ts.registerImplicitCast(B, C, 11);
    try ts.registerImplicitCast(C, A, 12); // cycle C->A must not loop!

    const chain = (try ts.findImplicitCastChain(std.testing.allocator, A, C)).?;
    defer std.testing.allocator.free(chain);
    try std.testing.expectEqual(@as(usize, 2), chain.len);
    try std.testing.expectEqual(@as(?u32, 10), chain[0].proc_id);
    try std.testing.expectEqual(@as(?u32, 11), chain[1].proc_id);

    // Add second distinct path A -> D -> C => ambiguous!
    try ts.registerImplicitCast(A, D, 20);
    try ts.registerImplicitCast(D, C, 21);
    try std.testing.expectError(
        error.AmbiguousImplicitCast,
        ts.findImplicitCastChain(std.testing.allocator, A, C),
    );
}
