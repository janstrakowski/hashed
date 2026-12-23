const std = @import("std");
const ast = @import("ast.zig");
const value = @import("value.zig");
const module = @import("module.zig");

pub const SPIRV_MAGIC: u32 = 0x07230203;
pub const SPIRV_VERSION_1_3: u32 = 0x00010300;
pub const GENERATOR_HASHED: u32 = 0x48415348; // "HASH"

pub const Stage = enum {
    vertex,
    fragment,
    compute,

    pub fn executionModel(self: Stage) u32 {
        return switch (self) {
            .vertex => 0, // Vertex
            .fragment => 4, // Fragment
            .compute => 5, // GLCompute
        };
    }

    pub fn parse(text: []const u8) ?Stage {
        if (std.mem.eql(u8, text, "vertex")) return .vertex;
        if (std.mem.eql(u8, text, "fragment")) return .fragment;
        if (std.mem.eql(u8, text, "compute")) return .compute;
        return null;
    }
};

// SPIR-V Opcodes
const OpName: u16 = 5;
const OpExtInstImport: u16 = 11;
const OpExtInst: u16 = 12;
const OpCapability: u16 = 17;
const OpMemoryModel: u16 = 14;
const OpEntryPoint: u16 = 15;
const OpExecutionMode: u16 = 16;
const OpTypeVoid: u16 = 19;
const OpTypeBool: u16 = 20;
const OpTypeInt: u16 = 21;
const OpTypeFloat: u16 = 22;
const OpTypeVector: u16 = 23;
const OpTypeMatrix: u16 = 24;
const OpTypeStruct: u16 = 30;
const OpTypePointer: u16 = 32;
const OpTypeFunction: u16 = 33;
const OpConstantTrue: u16 = 41;
const OpConstantFalse: u16 = 42;
const OpConstant: u16 = 43;
const OpFunction: u16 = 54;
const OpFunctionEnd: u16 = 56;
const OpVariable: u16 = 59;
const OpLoad: u16 = 61;
const OpStore: u16 = 62;
const OpDecorate: u16 = 71;
const OpMemberDecorate: u16 = 72;
const OpCompositeConstruct: u16 = 80;
const OpCompositeExtract: u16 = 81;
const OpVectorTimesScalar: u16 = 142;
const OpMatrixTimesVector: u16 = 145;
const OpDot: u16 = 148;
const OpFNegate: u16 = 127;
const OpIAdd: u16 = 128;
const OpFAdd: u16 = 129;
const OpISub: u16 = 130;
const OpFSub: u16 = 131;
const OpIMul: u16 = 132;
const OpFMul: u16 = 133;
const OpSDiv: u16 = 135;
const OpFDiv: u16 = 136;
const OpSRem: u16 = 139;
const OpBitwiseOr: u16 = 197;
const OpBitwiseXor: u16 = 198;
const OpBitwiseAnd: u16 = 199;
const OpNot: u16 = 200;
const OpLogicalOr: u16 = 166;
const OpLogicalAnd: u16 = 167;
const OpLogicalNot: u16 = 168;
const OpIEqual: u16 = 170;
const OpINotEqual: u16 = 171;
const OpSLessThan: u16 = 177;
const OpSGreaterThan: u16 = 173;
const OpSLessThanEqual: u16 = 179;
const OpSGreaterThanEqual: u16 = 175;
const OpLabel: u16 = 248;
const OpSelectionMerge: u16 = 247;
const OpBranch: u16 = 249;
const OpBranchConditional: u16 = 250;
const OpReturn: u16 = 253;

const StorageClassInput: u32 = 1;
const StorageClassOutput: u32 = 3;
const StorageClassFunction: u32 = 7;
const StorageClassPushConstant: u32 = 9;

// GLSL.std.450 Extended Instruction IDs
const GLSL_FAbs: u32 = 4;
const GLSL_Floor: u32 = 8;
const GLSL_Fract: u32 = 10;
const GLSL_Pow: u32 = 26;
const GLSL_Sqrt: u32 = 31;
const GLSL_FMin: u32 = 37;
const GLSL_FMax: u32 = 40;
const GLSL_FClamp: u32 = 43;
const GLSL_FMix: u32 = 46;
const GLSL_SmoothStep: u32 = 49;
const GLSL_Length: u32 = 66;
const GLSL_Normalize: u32 = 69;
const GLSL_Reflect: u32 = 71;

// Decorations
const DecBlock: u32 = 2;
const DecBuiltIn: u32 = 11;
const DecLocation: u32 = 30;
const DecOffset: u32 = 35;
const BuiltInPosition: u32 = 0;

const SpirvVal = struct {
    id: u32,
    type_id: u32,
    is_float: bool = false,
    is_bool: bool = false,
};

const SpirvVar = struct {
    name: []const u8,
    ptr_id: u32,
    type_id: u32,
    is_float: bool = false,
    is_bool: bool = false,
};

pub const SpirvEmitter = struct {
    allocator: std.mem.Allocator,
    next_id: u32 = 1,

    // Ordered SPIR-V sections (required by spirv-val)
    capabilities: std.ArrayListUnmanaged(u32) = .empty,
    ext_imports: std.ArrayListUnmanaged(u32) = .empty,
    memory_model: std.ArrayListUnmanaged(u32) = .empty,
    entry_points: std.ArrayListUnmanaged(u32) = .empty,
    exec_modes: std.ArrayListUnmanaged(u32) = .empty,
    debug_names: std.ArrayListUnmanaged(u32) = .empty,
    decorations: std.ArrayListUnmanaged(u32) = .empty,
    types_consts: std.ArrayListUnmanaged(u32) = .empty,
    globals: std.ArrayListUnmanaged(u32) = .empty,
    func_vars: std.ArrayListUnmanaged(u32) = .empty,
    func_body: std.ArrayListUnmanaged(u32) = .empty,
    glsl_ext_id: u32 = 0,

    // Cached core type IDs
    t_void: u32 = 0,
    t_bool: u32 = 0,
    t_i32: u32 = 0,
    t_f32: u32 = 0,
    t_vec2: u32 = 0,
    t_vec3: u32 = 0,
    t_vec4: u32 = 0,
    t_mat2: u32 = 0,
    t_mat3: u32 = 0,
    t_mat4: u32 = 0,
    t_fn_void: u32 = 0,

    // Cached pointer-to-Function types
    ptr_types: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    // Cached constants
    const_i32: std.AutoHashMapUnmanaged(i32, u32) = .empty,
    const_f32: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    const_true_id: u32 = 0,
    const_false_id: u32 = 0,

    vars: std.ArrayListUnmanaged(SpirvVar) = .empty,
    comptime_values: ?*const std.AutoHashMapUnmanaged(*const ast.Expr, value.Value) = null,

    pub fn init(allocator: std.mem.Allocator) SpirvEmitter {
        return .{ .allocator = allocator };
    }

    fn allocId(self: *SpirvEmitter) u32 {
        const id = self.next_id;
        self.next_id += 1;
        return id;
    }

    fn emitInst(self: *SpirvEmitter, list: *std.ArrayListUnmanaged(u32), opcode: u16, operands: []const u32) !void {
        const word_count: u32 = @intCast(1 + operands.len);
        try list.append(self.allocator, (word_count << 16) | opcode);
        try list.appendSlice(self.allocator, operands);
    }

    fn appendString(self: *SpirvEmitter, list: *std.ArrayListUnmanaged(u32), s: []const u8) !void {
        var i: usize = 0;
        while (i <= s.len) {
            var word: u32 = 0;
            var b: usize = 0;
            while (b < 4 and i + b < s.len) : (b += 1) {
                word |= @as(u32, s[i + b]) << @intCast(b * 8);
            }
            try list.append(self.allocator, word);
            if (i + 4 > s.len) break;
            i += 4;
        }
    }

    fn initCoreTypes(self: *SpirvEmitter) !void {
        self.t_void = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeVoid, &.{self.t_void});

        self.t_bool = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeBool, &.{self.t_bool});

        self.t_i32 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeInt, &.{ self.t_i32, 32, 1 });

        self.t_f32 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeFloat, &.{ self.t_f32, 32 });

        self.t_vec2 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeVector, &.{ self.t_vec2, self.t_f32, 2 });

        self.t_vec3 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeVector, &.{ self.t_vec3, self.t_f32, 3 });

        self.t_vec4 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeVector, &.{ self.t_vec4, self.t_f32, 4 });

        self.t_mat2 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeMatrix, &.{ self.t_mat2, self.t_vec2, 2 });

        self.t_mat3 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeMatrix, &.{ self.t_mat3, self.t_vec3, 3 });

        self.t_mat4 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeMatrix, &.{ self.t_mat4, self.t_vec4, 4 });

        self.t_fn_void = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeFunction, &.{ self.t_fn_void, self.t_void });
    }

    fn ptrType(self: *SpirvEmitter, pointee_id: u32) !u32 {
        if (self.ptr_types.get(pointee_id)) |pid| return pid;
        const pid = self.allocId();
        try self.emitInst(&self.types_consts, OpTypePointer, &.{ pid, StorageClassFunction, pointee_id });
        try self.ptr_types.put(self.allocator, pointee_id, pid);
        return pid;
    }

    fn constI32(self: *SpirvEmitter, v: i32) !u32 {
        if (self.const_i32.get(v)) |cid| return cid;
        const cid = self.allocId();
        try self.emitInst(&self.types_consts, OpConstant, &.{ self.t_i32, cid, @bitCast(v) });
        try self.const_i32.put(self.allocator, v, cid);
        return cid;
    }

    fn constF32(self: *SpirvEmitter, v: f32) !u32 {
        const bits: u32 = @bitCast(v);
        if (self.const_f32.get(bits)) |cid| return cid;
        const cid = self.allocId();
        try self.emitInst(&self.types_consts, OpConstant, &.{ self.t_f32, cid, bits });
        try self.const_f32.put(self.allocator, bits, cid);
        return cid;
    }

    fn constBool(self: *SpirvEmitter, v: bool) !u32 {
        if (v) {
            if (self.const_true_id == 0) {
                self.const_true_id = self.allocId();
                try self.emitInst(&self.types_consts, OpConstantTrue, &.{ self.t_bool, self.const_true_id });
            }
            return self.const_true_id;
        } else {
            if (self.const_false_id == 0) {
                self.const_false_id = self.allocId();
                try self.emitInst(&self.types_consts, OpConstantFalse, &.{ self.t_bool, self.const_false_id });
            }
            return self.const_false_id;
        }
    }

    fn findVar(self: *const SpirvEmitter, name: []const u8) ?SpirvVar {
        var i = self.vars.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, self.vars.items[i].name, name)) {
                return self.vars.items[i];
            }
        }
        return null;
    }

    fn emitOpName(self: *SpirvEmitter, id: u32, name: []const u8) !void {
        var ops: std.ArrayListUnmanaged(u32) = .empty;
        try ops.append(self.allocator, id);
        try self.appendString(&ops, name);
        try self.emitInst(&self.debug_names, OpName, ops.items);
    }

    fn emitExpr(self: *SpirvEmitter, expr: *const ast.Expr) error{OutOfMemory}!?SpirvVal {
        switch (expr.*) {
            .int_lit => |v| {
                const cid = try self.constI32(@intCast(@as(i64, @truncate(@as(i128, v)))));
                return .{ .id = cid, .type_id = self.t_i32 };
            },
            .float_lit => |v| {
                const cid = try self.constF32(@floatCast(v));
                return .{ .id = cid, .type_id = self.t_f32, .is_float = true };
            },
            .bool_lit => |v| {
                const cid = try self.constBool(v);
                return .{ .id = cid, .type_id = self.t_bool, .is_bool = true };
            },
            .ident => |name| {
                const sv = self.findVar(name) orelse return null;
                const res = self.allocId();
                try self.emitInst(&self.func_body, OpLoad, &.{ sv.type_id, res, sv.ptr_id });
                return .{ .id = res, .type_id = sv.type_id, .is_float = sv.is_float, .is_bool = sv.is_bool };
            },
            .const_decl => |d| {
                const val = (try self.emitExpr(d.value)) orelse return null;
                const pt = try self.ptrType(val.type_id);
                const vid = self.allocId();
                try self.emitInst(&self.func_vars, OpVariable, &.{ pt, vid, StorageClassFunction });
                try self.emitOpName(vid, d.name);
                try self.emitInst(&self.func_body, OpStore, &.{ vid, val.id });
                try self.vars.append(self.allocator, .{
                    .name = d.name,
                    .ptr_id = vid,
                    .type_id = val.type_id,
                    .is_float = val.is_float,
                    .is_bool = val.is_bool,
                });
                return val;
            },
            .var_decl => |d| {
                const val = if (d.value) |v|
                    (try self.emitExpr(v)) orelse return null
                else
                    SpirvVal{ .id = try self.constI32(0), .type_id = self.t_i32 };
                const pt = try self.ptrType(val.type_id);
                const vid = self.allocId();
                try self.emitInst(&self.func_vars, OpVariable, &.{ pt, vid, StorageClassFunction });
                try self.emitOpName(vid, d.name);
                try self.emitInst(&self.func_body, OpStore, &.{ vid, val.id });
                try self.vars.append(self.allocator, .{
                    .name = d.name,
                    .ptr_id = vid,
                    .type_id = val.type_id,
                    .is_float = val.is_float,
                    .is_bool = val.is_bool,
                });
                return val;
            },
            .assign => |a| {
                const val = (try self.emitExpr(a.value)) orelse return null;
                const sv = self.findVar(a.name) orelse return null;
                try self.emitInst(&self.func_body, OpStore, &.{ sv.ptr_id, val.id });
                return val;
            },
            .block => |items| {
                var last: ?SpirvVal = null;
                for (items) |item| {
                    last = try self.emitExpr(item);
                }
                return last;
            },
            .unary => |u| {
                const opv = (try self.emitExpr(u.operand)) orelse return null;
                const res = self.allocId();
                switch (u.op) {
                    .neg => {
                        if (opv.is_float) {
                            try self.emitInst(&self.func_body, OpFNegate, &.{ opv.type_id, res, opv.id });
                            return .{ .id = res, .type_id = opv.type_id, .is_float = true };
                        }
                        const zero = try self.constI32(0);
                        try self.emitInst(&self.func_body, OpISub, &.{ self.t_i32, res, zero, opv.id });
                        return .{ .id = res, .type_id = self.t_i32 };
                    },
                    .pos => return opv,
                    .not => {
                        if (opv.is_bool) {
                            try self.emitInst(&self.func_body, OpLogicalNot, &.{ self.t_bool, res, opv.id });
                            return .{ .id = res, .type_id = self.t_bool, .is_bool = true };
                        }
                        try self.emitInst(&self.func_body, OpNot, &.{ self.t_i32, res, opv.id });
                        return .{ .id = res, .type_id = self.t_i32 };
                    },
                }
            },
            .binary => |b| {
                const lv = (try self.emitExpr(b.left)) orelse return null;
                const rv = (try self.emitExpr(b.right)) orelse return null;
                const res = self.allocId();
                const use_float = lv.is_float or rv.is_float;
                const opcode: u16 = switch (b.op) {
                    .add => if (use_float) OpFAdd else OpIAdd,
                    .sub => if (use_float) OpFSub else OpISub,
                    .mul => if (use_float) OpFMul else OpIMul,
                    .div => if (use_float) OpFDiv else OpSDiv,
                    .mod => OpSRem,
                    .eq => OpIEqual,
                    .neq => OpINotEqual,
                    .lt => OpSLessThan,
                    .gt => OpSGreaterThan,
                    .lte => OpSLessThanEqual,
                    .gte => OpSGreaterThanEqual,
                    .@"or" => if (lv.is_bool) OpLogicalOr else OpBitwiseOr,
                    .@"and" => if (lv.is_bool) OpLogicalAnd else OpBitwiseAnd,
                    .xor => OpBitwiseXor,
                };
                const is_cmp = switch (b.op) {
                    .eq, .neq, .lt, .gt, .lte, .gte => true,
                    else => false,
                };
                const out_type = if (is_cmp or (lv.is_bool and (b.op == .@"or" or b.op == .@"and")))
                    self.t_bool
                else
                    lv.type_id;
                try self.emitInst(&self.func_body, opcode, &.{ out_type, res, lv.id, rv.id });
                return .{
                    .id = res,
                    .type_id = out_type,
                    .is_float = !is_cmp and use_float,
                    .is_bool = out_type == self.t_bool,
                };
            },
            .field_access => |fa| {
                const target = (try self.emitExpr(fa.target)) orelse return null;
                const comp: ?u32 = if (std.mem.eql(u8, fa.field, "x"))
                    0
                else if (std.mem.eql(u8, fa.field, "y"))
                    1
                else if (std.mem.eql(u8, fa.field, "z"))
                    2
                else if (std.mem.eql(u8, fa.field, "w"))
                    3
                else
                    null;
                if (comp) |idx| {
                    const res = self.allocId();
                    try self.emitInst(&self.func_body, OpCompositeExtract, &.{ self.t_f32, res, target.id, idx });
                    return .{ .id = res, .type_id = self.t_f32, .is_float = true };
                }
                return null;
            },
            .call => |c| {
                if (c.callee.* == .ident) {
                    const name = c.callee.ident;
                    // GLSL.std.450 extended instruction builtins
                    const glsl_op: ?u32 =
                        if (std.mem.eql(u8, name, "normalize")) GLSL_Normalize
                        else if (std.mem.eql(u8, name, "reflect")) GLSL_Reflect
                        else if (std.mem.eql(u8, name, "pow")) GLSL_Pow
                        else if (std.mem.eql(u8, name, "sqrt")) GLSL_Sqrt
                        else if (std.mem.eql(u8, name, "length")) GLSL_Length
                        else if (std.mem.eql(u8, name, "clamp")) GLSL_FClamp
                        else if (std.mem.eql(u8, name, "smoothstep")) GLSL_SmoothStep
                        else if (std.mem.eql(u8, name, "mix")) GLSL_FMix
                        else if (std.mem.eql(u8, name, "max")) GLSL_FMax
                        else if (std.mem.eql(u8, name, "min")) GLSL_FMin
                        else if (std.mem.eql(u8, name, "abs")) GLSL_FAbs
                        else if (std.mem.eql(u8, name, "floor")) GLSL_Floor
                        else if (std.mem.eql(u8, name, "fract")) GLSL_Fract
                        else null;

                    if (glsl_op) |ext_inst| {
                        var arg_vals: std.ArrayListUnmanaged(SpirvVal) = .empty;
                        for (c.args) |arg| {
                            if (try self.emitExpr(arg.value)) |av| try arg_vals.append(self.allocator, av);
                        }
                        if (arg_vals.items.len > 0) {
                            const out_type = if (ext_inst == GLSL_Length) self.t_f32 else arg_vals.items[0].type_id;
                            const res = self.allocId();
                            var ops: std.ArrayListUnmanaged(u32) = .empty;
                            try ops.appendSlice(self.allocator, &.{ out_type, res, self.glsl_ext_id, ext_inst });
                            for (arg_vals.items) |av| try ops.append(self.allocator, av.id);
                            try self.emitInst(&self.func_body, OpExtInst, ops.items);
                            return .{ .id = res, .type_id = out_type, .is_float = true };
                        }
                    }

                    if (std.mem.eql(u8, name, "dot") and c.args.len == 2) {
                        const a = (try self.emitExpr(c.args[0].value)) orelse return null;
                        const b = (try self.emitExpr(c.args[1].value)) orelse return null;
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpDot, &.{ self.t_f32, res, a.id, b.id });
                        return .{ .id = res, .type_id = self.t_f32, .is_float = true };
                    }
                    if (std.mem.eql(u8, name, "mul_mat_vec") and c.args.len == 2) {
                        const m = (try self.emitExpr(c.args[0].value)) orelse return null;
                        const v = (try self.emitExpr(c.args[1].value)) orelse return null;
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpMatrixTimesVector, &.{ v.type_id, res, m.id, v.id });
                        return .{ .id = res, .type_id = v.type_id, .is_float = true };
                    }
                    if (std.mem.eql(u8, name, "scale_vec") and c.args.len == 2) {
                        const v = (try self.emitExpr(c.args[0].value)) orelse return null;
                        const s = (try self.emitExpr(c.args[1].value)) orelse return null;
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpVectorTimesScalar, &.{ v.type_id, res, v.id, s.id });
                        return .{ .id = res, .type_id = v.type_id, .is_float = true };
                    }

                    const vec_info: ?struct { tid: u32, n: usize, is_mat: bool } =
                        if (std.mem.eql(u8, name, "vec2")) .{ .tid = self.t_vec2, .n = 2, .is_mat = false }
                        else if (std.mem.eql(u8, name, "vec3")) .{ .tid = self.t_vec3, .n = 3, .is_mat = false }
                        else if (std.mem.eql(u8, name, "vec4")) .{ .tid = self.t_vec4, .n = 4, .is_mat = false }
                        else if (std.mem.eql(u8, name, "mat2")) .{ .tid = self.t_mat2, .n = 2, .is_mat = true }
                        else if (std.mem.eql(u8, name, "mat3")) .{ .tid = self.t_mat3, .n = 3, .is_mat = true }
                        else if (std.mem.eql(u8, name, "mat4")) .{ .tid = self.t_mat4, .n = 4, .is_mat = true }
                        else null;

                    if (vec_info) |vi| {
                        var ops: std.ArrayListUnmanaged(u32) = .empty;
                        const res = self.allocId();
                        try ops.append(self.allocator, vi.tid);
                        try ops.append(self.allocator, res);
                        for (c.args) |arg| {
                            if (try self.emitExpr(arg.value)) |av| {
                                try ops.append(self.allocator, av.id);
                            }
                        }
                        if (ops.items.len == 2 + vi.n) {
                            try self.emitInst(&self.func_body, OpCompositeConstruct, ops.items);
                            return .{ .id = res, .type_id = vi.tid, .is_float = true };
                        }
                    }
                }
                return null;
            },
            .comptime_expr => |inner| return self.emitExpr(inner),
            .ret => |vals| {
                if (vals.len > 0) _ = try self.emitExpr(vals[0]);
                return null;
            },
            else => return null,
        }
    }

    pub fn finalize(self: *SpirvEmitter) ![]u8 {
        var words: std.ArrayListUnmanaged(u32) = .empty;
        // 5-word SPIR-V header
        try words.append(self.allocator, SPIRV_MAGIC);
        try words.append(self.allocator, SPIRV_VERSION_1_3);
        try words.append(self.allocator, GENERATOR_HASHED);
        try words.append(self.allocator, self.next_id);
        try words.append(self.allocator, 0); // schema

        try words.appendSlice(self.allocator, self.capabilities.items);
        try words.appendSlice(self.allocator, self.ext_imports.items);
        try words.appendSlice(self.allocator, self.memory_model.items);
        try words.appendSlice(self.allocator, self.entry_points.items);
        try words.appendSlice(self.allocator, self.exec_modes.items);
        try words.appendSlice(self.allocator, self.debug_names.items);
        try words.appendSlice(self.allocator, self.decorations.items);
        try words.appendSlice(self.allocator, self.types_consts.items);
        try words.appendSlice(self.allocator, self.globals.items);
        try words.appendSlice(self.allocator, self.func_body.items);

        var bytes = try self.allocator.alloc(u8, words.items.len * 4);
        for (words.items, 0..) |w, i| {
            std.mem.writeInt(u32, bytes[i * 4 ..][0..4], w, .little);
        }
        return bytes;
    }
};

/// Compiles a Hashed module (or specific named procedure) into a valid SPIR-V 1.3 binary.
pub fn compileToSpirv(
    allocator: std.mem.Allocator,
    mod: *const module.Module,
    stage: Stage,
    entry_name: []const u8,
) ![]u8 {
    var em = SpirvEmitter.init(allocator);
    try em.emitInst(&em.capabilities, OpCapability, &.{1}); // Capability Shader
    em.glsl_ext_id = em.allocId();
    var ext_ops: std.ArrayListUnmanaged(u32) = .empty;
    try ext_ops.append(allocator, em.glsl_ext_id);
    try em.appendString(&ext_ops, "GLSL.std.450");
    try em.emitInst(&em.ext_imports, OpExtInstImport, ext_ops.items);
    try em.emitInst(&em.memory_model, OpMemoryModel, &.{ 0, 1 }); // Logical, GLSL450
    try em.initCoreTypes();

    const entry_id = em.allocId();
    var ep_ops: std.ArrayListUnmanaged(u32) = .empty;
    try ep_ops.append(allocator, stage.executionModel());
    try ep_ops.append(allocator, entry_id);
    try em.appendString(&ep_ops, entry_name);
    try em.emitInst(&em.entry_points, OpEntryPoint, ep_ops.items);

    switch (stage) {
        .compute => try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 17, 1, 1, 1 }), // LocalSize 1,1,1
        .fragment => try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 7 }), // OriginUpperLeft
        .vertex => {},
    }
    try em.emitOpName(entry_id, entry_name);

    // Emit body of requested proc (or all top-level expressions if entry_name == "main")
    var emitted_body: ?*const ast.Expr = null;
    if (mod.program) |prog| {
        for (prog.exprs) |expr| {
            if (expr.* == .const_decl and std.mem.eql(u8, expr.const_decl.name, entry_name) and
                expr.const_decl.value.* == .proc_lit)
            {
                emitted_body = expr.const_decl.value.proc_lit.body;
                break;
            }
        }
        if (emitted_body) |body| {
            _ = try em.emitExpr(body);
        } else {
            for (prog.exprs) |expr| {
                _ = try em.emitExpr(expr);
            }
        }
    }

    // Wrap OpFunction / OpLabel / OpVariable / body / OpReturn / OpFunctionEnd
    var full_func: std.ArrayListUnmanaged(u32) = .empty;
    try em.emitInst(&full_func, OpFunction, &.{ em.t_void, entry_id, 0, em.t_fn_void });
    const entry_lbl = em.allocId();
    try em.emitInst(&full_func, OpLabel, &.{entry_lbl});
    try full_func.appendSlice(allocator, em.func_vars.items);
    try full_func.appendSlice(allocator, em.func_body.items);
    try em.emitInst(&full_func, OpReturn, &.{});
    try em.emitInst(&full_func, OpFunctionEnd, &.{});
    em.func_body = full_func;

    return try em.finalize();
}

/// Convenience helper for compiling a single AST procedure body directly to SPIR-V bytes at comptime.
pub fn compileProcToSpirv(
    allocator: std.mem.Allocator,
    entry_name: []const u8,
    body: *const ast.Expr,
    stage: Stage,
) ![]u8 {
    const exprs = try allocator.alloc(*ast.Expr, 1);
    exprs[0] = @constCast(body);
    const mod: module.Module = .{
        .name = entry_name,
        .path = entry_name,
        .is_dir = false,
        .program = .{ .build_blocks = &.{}, .exprs = exprs },
    };
    return compileToSpirv(allocator, &mod, stage, entry_name);
}

test "compile Hashed shader with vec/mat types to valid SPIR-V 1.3" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\proc main() {
        \\    const a = vec3(1.0, 2.0, 3.0);
        \\    const b = vec3(4.0, 5.0, 6.0);
        \\    const c = a + b;
        \\    const m = mat2(vec2(1.0, 0.0), vec2(0.0, 1.0));
        \\    const x = 10 + 32;
        \\}
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();
    const mod: module.Module = .{
        .name = "shader",
        .path = "shader.hd",
        .is_dir = false,
        .source = src,
        .program = prog,
    };

    const spv = try compileToSpirv(alloc, &mod, .compute, "main");
    try std.testing.expect(spv.len >= 20);
    try std.testing.expectEqual(SPIRV_MAGIC, std.mem.readInt(u32, spv[0..4], .little));
    try std.testing.expectEqual(SPIRV_VERSION_1_3, std.mem.readInt(u32, spv[4..8], .little));
}
