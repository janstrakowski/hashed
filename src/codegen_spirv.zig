const std = @import("std");
const ast = @import("ast.zig");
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
const OpMemoryModel: u16 = 14;
const OpEntryPoint: u16 = 15;
const OpExecutionMode: u16 = 16;
const OpCapability: u16 = 17;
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
const OpFunctionParameter: u16 = 55;
const OpFunctionEnd: u16 = 56;
const OpFunctionCall: u16 = 57;
const OpVariable: u16 = 59;
const OpLoad: u16 = 61;
const OpStore: u16 = 62;
const OpAccessChain: u16 = 65;
const OpDecorate: u16 = 71;
const OpMemberDecorate: u16 = 72;
const OpCompositeConstruct: u16 = 80;
const OpCompositeExtract: u16 = 81;
const OpConvertFToU: u16 = 109;
const OpConvertFToS: u16 = 110;
const OpConvertSToF: u16 = 111;
const OpConvertUToF: u16 = 112;
const OpUConvert: u16 = 113;
const OpSConvert: u16 = 114;
const OpFConvert: u16 = 115;
const OpBitcast: u16 = 124;
const OpSNegate: u16 = 126;
const OpFNegate: u16 = 127;
const OpIAdd: u16 = 128;
const OpFAdd: u16 = 129;
const OpISub: u16 = 130;
const OpFSub: u16 = 131;
const OpIMul: u16 = 132;
const OpFMul: u16 = 133;
const OpUDiv: u16 = 134;
const OpSDiv: u16 = 135;
const OpFDiv: u16 = 136;
const OpUMod: u16 = 137;
const OpSRem: u16 = 139;
const OpFRem: u16 = 140;
const OpVectorTimesScalar: u16 = 142;
const OpMatrixTimesVector: u16 = 145;
const OpDot: u16 = 148;
const OpIAddCarry: u16 = 149;
const OpISubBorrow: u16 = 150;
const OpUMulExtended: u16 = 151;
const OpLogicalEqual: u16 = 164;
const OpLogicalNotEqual: u16 = 165;
const OpLogicalOr: u16 = 166;
const OpLogicalAnd: u16 = 167;
const OpLogicalNot: u16 = 168;
const OpSelect: u16 = 169;
const OpIEqual: u16 = 170;
const OpINotEqual: u16 = 171;
const OpUGreaterThan: u16 = 172;
const OpSGreaterThan: u16 = 173;
const OpUGreaterThanEqual: u16 = 174;
const OpSGreaterThanEqual: u16 = 175;
const OpULessThan: u16 = 176;
const OpSLessThan: u16 = 177;
const OpULessThanEqual: u16 = 178;
const OpSLessThanEqual: u16 = 179;
const OpFOrdEqual: u16 = 180;
const OpFOrdNotEqual: u16 = 182;
const OpFOrdLessThan: u16 = 184;
const OpFOrdGreaterThan: u16 = 186;
const OpFOrdLessThanEqual: u16 = 188;
const OpFOrdGreaterThanEqual: u16 = 190;
const OpShiftRightLogical: u16 = 194;
const OpShiftRightArithmetic: u16 = 195;
const OpShiftLeftLogical: u16 = 196;
const OpBitwiseOr: u16 = 197;
const OpBitwiseXor: u16 = 198;
const OpBitwiseAnd: u16 = 199;
const OpNot: u16 = 200;
const OpFwidth: u16 = 209;
const OpPhi: u16 = 245;
const OpLoopMerge: u16 = 246;
const OpSelectionMerge: u16 = 247;
const OpLabel: u16 = 248;
const OpBranch: u16 = 249;
const OpBranchConditional: u16 = 250;
const OpKill: u16 = 252;
const OpReturn: u16 = 253;
const OpReturnValue: u16 = 254;

// Storage classes
const StorageClassInput: u32 = 1;
const StorageClassOutput: u32 = 3;
const StorageClassFunction: u32 = 7;
const StorageClassPushConstant: u32 = 9;

// Decorations
const DecBlock: u32 = 2;
const DecColMajor: u32 = 5;
const DecMatrixStride: u32 = 7;
const DecBuiltIn: u32 = 11;
const DecLocation: u32 = 30;
const DecOffset: u32 = 35;

const BuiltInPosition: u32 = 0;
const BuiltInFragCoord: u32 = 15;
const BuiltInVertexIndex: u32 = 42;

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

const SpirvVal = struct {
    id: u32,
    type_id: u32,
    is_float: bool = false,
    is_bool: bool = false,
    is_uint: bool = false,
};

const SpirvVar = struct {
    name: []const u8,
    ptr_id: u32,
    type_id: u32,
    is_float: bool = false,
    is_bool: bool = false,
    is_uint: bool = false,
};

const PushField = struct {
    offset: u32,
    is_mat4: bool,
    type_id: u32 = 0,
    member_idx: u32 = 0,
};

const HelperProc = struct {
    name: []const u8,
    proc_lit: ast.ProcLit,
};

const IoKey = struct {
    is_output: bool,
    location: u32,
};

pub const SpirvEmitter = struct {
    allocator: std.mem.Allocator,
    next_id: u32 = 1,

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
    interface_ids: std.ArrayListUnmanaged(u32) = .empty,
    glsl_ext_id: u32 = 0,

    // Core types
    t_void: u32 = 0,
    t_bool: u32 = 0,
    t_i32: u32 = 0,
    t_u32: u32 = 0,
    t_f32: u32 = 0,
    t_vec2: u32 = 0,
    t_vec3: u32 = 0,
    t_vec4: u32 = 0,
    t_mat2: u32 = 0,
    t_mat3: u32 = 0,
    t_mat4: u32 = 0,
    t_fn_void: u32 = 0,

    // Caches
    ptr_types: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    fn_types: std.ArrayListUnmanaged(struct { ret: u32, params: []const u32, id: u32 }) = .empty,
    const_i32: std.AutoHashMapUnmanaged(i32, u32) = .empty,
    const_u32: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    const_f32: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    const_true_id: u32 = 0,
    const_false_id: u32 = 0,
    io_vars: std.AutoHashMapUnmanaged(IoKey, u32) = .empty,
    bi_position_id: u32 = 0,
    bi_frag_coord_id: u32 = 0,
    bi_vertex_index_id: u32 = 0,

    // Push constant block (auto-collected from AST)
    push_fields: std.ArrayListUnmanaged(PushField) = .empty,
    push_var_id: u32 = 0,

    // Lexical bindings & inlineable helper procedures
    vars: std.ArrayListUnmanaged(SpirvVar) = .empty,
    helpers: std.ArrayListUnmanaged(HelperProc) = .empty,
    // Inline parameter value overrides (for helper proc calls)
    inline_params: std.StringHashMapUnmanaged(SpirvVal) = .empty,
    // Pending `return` value captured while inlining a helper proc
    inline_return: ?SpirvVal = null,
    // Active loop merge/continue labels for `break`/`continue`
    loop_header_lbl: u32 = 0,
    loop_merge_lbl: u32 = 0,
    loop_continue_lbl: u32 = 0,
    // Cached helper type/function ids for numeric parity lowering
    u32_pair_ty: u32 = 0,
    soft_f128_ty: u32 = 0,
    soft_f128_add_fn: u32 = 0,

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

    fn emitOpName(self: *SpirvEmitter, id: u32, name: []const u8) !void {
        var ops: std.ArrayListUnmanaged(u32) = .empty;
        try ops.append(self.allocator, id);
        try self.appendString(&ops, name);
        try self.emitInst(&self.debug_names, OpName, ops.items);
    }

    fn initCoreTypes(self: *SpirvEmitter) !void {
        self.t_void = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeVoid, &.{self.t_void});
        self.t_bool = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeBool, &.{self.t_bool});
        self.t_i32 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeInt, &.{ self.t_i32, 32, 1 });
        self.t_u32 = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeInt, &.{ self.t_u32, 32, 0 });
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
        self.t_fn_void = try self.fnType(self.t_void, &.{});
    }

    fn ptrType(self: *SpirvEmitter, pointee_id: u32) !u32 {
        if (self.ptr_types.get(pointee_id)) |pid| return pid;
        const pid = self.allocId();
        try self.emitInst(&self.types_consts, OpTypePointer, &.{ pid, StorageClassFunction, pointee_id });
        try self.ptr_types.put(self.allocator, pointee_id, pid);
        return pid;
    }

    fn fnType(self: *SpirvEmitter, ret_ty: u32, param_tys: []const u32) !u32 {
        for (self.fn_types.items) |entry| {
            if (entry.ret == ret_ty and std.mem.eql(u32, entry.params, param_tys)) return entry.id;
        }
        const id = self.allocId();
        const ops = try self.allocator.alloc(u32, 2 + param_tys.len);
        ops[0] = id;
        ops[1] = ret_ty;
        @memcpy(ops[2..], param_tys);
        try self.emitInst(&self.types_consts, OpTypeFunction, ops);
        const stored_params = try self.allocator.dupe(u32, param_tys);
        try self.fn_types.append(self.allocator, .{ .ret = ret_ty, .params = stored_params, .id = id });
        return id;
    }

    fn u32PairType(self: *SpirvEmitter) !u32 {
        if (self.u32_pair_ty != 0) return self.u32_pair_ty;
        const tid = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeStruct, &.{ tid, self.t_u32, self.t_u32 });
        self.u32_pair_ty = tid;
        return tid;
    }

    fn ptrTypeSC(self: *SpirvEmitter, sc: u32, pointee_id: u32) !u32 {
        const pid = self.allocId();
        try self.emitInst(&self.types_consts, OpTypePointer, &.{ pid, sc, pointee_id });
        return pid;
    }

    fn constI32(self: *SpirvEmitter, v: i32) !u32 {
        if (self.const_i32.get(v)) |cid| return cid;
        const cid = self.allocId();
        try self.emitInst(&self.types_consts, OpConstant, &.{ self.t_i32, cid, @bitCast(v) });
        try self.const_i32.put(self.allocator, v, cid);
        return cid;
    }

    fn constU32(self: *SpirvEmitter, v: u32) !u32 {
        if (self.const_u32.get(v)) |cid| return cid;
        const cid = self.allocId();
        try self.emitInst(&self.types_consts, OpConstant, &.{ self.t_u32, cid, v });
        try self.const_u32.put(self.allocator, v, cid);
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
        }
        if (self.const_false_id == 0) {
            self.const_false_id = self.allocId();
            try self.emitInst(&self.types_consts, OpConstantFalse, &.{ self.t_bool, self.const_false_id });
        }
        return self.const_false_id;
    }

    fn getOrCreateIo(self: *SpirvEmitter, is_output: bool, location: u32, tid: u32) !u32 {
        const key: IoKey = .{ .is_output = is_output, .location = location };
        if (self.io_vars.get(key)) |vid| return vid;
        const sc: u32 = if (is_output) StorageClassOutput else StorageClassInput;
        const pt = try self.ptrTypeSC(sc, tid);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, sc });
        try self.emitInst(&self.decorations, OpDecorate, &.{ vid, DecLocation, location });
        try self.interface_ids.append(self.allocator, vid);
        try self.io_vars.put(self.allocator, key, vid);
        return vid;
    }

    fn getOrCreateBuiltIn(self: *SpirvEmitter, sc: u32, tid: u32, builtin: u32) !u32 {
        const slot = switch (builtin) {
            BuiltInPosition => &self.bi_position_id,
            BuiltInFragCoord => &self.bi_frag_coord_id,
            BuiltInVertexIndex => &self.bi_vertex_index_id,
            else => unreachable,
        };
        if (slot.* != 0) return slot.*;
        const pt = try self.ptrTypeSC(sc, tid);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, sc });
        try self.emitInst(&self.decorations, OpDecorate, &.{ vid, DecBuiltIn, builtin });
        try self.interface_ids.append(self.allocator, vid);
        slot.* = vid;
        return vid;
    }

    fn collectPushFields(self: *SpirvEmitter, expr: *const ast.Expr) error{OutOfMemory}!void {
        switch (expr.*) {
            .call => |c| {
                if (c.callee.* == .ident and c.args.len == 1 and c.args[0].value.* == .int_lit) {
                    const name = c.callee.ident;
                    const off: u32 = @intCast(c.args[0].value.int_lit);
                    const is_mat4 = std.mem.eql(u8, name, "push_mat4");
                    const is_vec4 = std.mem.eql(u8, name, "push_vec4");
                    if (is_mat4 or is_vec4) {
                        var exists = false;
                        for (self.push_fields.items) |pf| {
                            if (pf.offset == off) {
                                exists = true;
                                break;
                            }
                        }
                        if (!exists) {
                            try self.push_fields.append(self.allocator, .{
                                .offset = off,
                                .is_mat4 = is_mat4,
                                .type_id = if (is_mat4) self.t_mat4 else self.t_vec4,
                            });
                        }
                    }
                }
                for (c.args) |a| try self.collectPushFields(a.value);
            },
            .block => |items| for (items) |it| try self.collectPushFields(it),
            .decl => |d| if (d.value) |v| try self.collectPushFields(v),
            .assign => |a| try self.collectPushFields(a.value),
            .binary => |b| {
                try self.collectPushFields(b.left);
                try self.collectPushFields(b.right);
            },
            .unary => |u| try self.collectPushFields(u.operand),
            .field_access => |fa| try self.collectPushFields(fa.target),
            .if_expr => |ie| {
                try self.collectPushFields(ie.cond);
                try self.collectPushFields(ie.then_branch);
                if (ie.else_branch) |eb| try self.collectPushFields(eb);
            },
            .loop_expr => |body| try self.collectPushFields(body),
            .ret => |vals| for (vals) |v| try self.collectPushFields(v),
            else => {},
        }
    }

    fn buildPushBlock(self: *SpirvEmitter) !void {
        if (self.push_fields.items.len == 0) return;
        std.mem.sort(PushField, self.push_fields.items, {}, struct {
            fn lessThan(_: void, a: PushField, b: PushField) bool {
                return a.offset < b.offset;
            }
        }.lessThan);
        const st_id = self.allocId();
        var ops: std.ArrayListUnmanaged(u32) = .empty;
        try ops.append(self.allocator, st_id);
        for (self.push_fields.items, 0..) |*pf, i| {
            pf.member_idx = @intCast(i);
            try ops.append(self.allocator, pf.type_id);
        }
        try self.emitInst(&self.types_consts, OpTypeStruct, ops.items);
        try self.emitInst(&self.decorations, OpDecorate, &.{ st_id, DecBlock });
        for (self.push_fields.items) |pf| {
            if (pf.is_mat4) {
                try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, pf.member_idx, DecColMajor });
                try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, pf.member_idx, DecMatrixStride, 16 });
            }
            try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, pf.member_idx, DecOffset, pf.offset });
        }
        const pt = try self.ptrTypeSC(StorageClassPushConstant, st_id);
        self.push_var_id = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, self.push_var_id, StorageClassPushConstant });
    }

    fn findVar(self: *const SpirvEmitter, name: []const u8) ?SpirvVar {
        var i = self.vars.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, self.vars.items[i].name, name)) return self.vars.items[i];
        }
        return null;
    }

    fn findHelper(self: *const SpirvEmitter, name: []const u8) ?HelperProc {
        for (self.helpers.items) |h| {
            if (std.mem.eql(u8, h.name, name)) return h;
        }
        return null;
    }

    fn emitSelectVal(self: *SpirvEmitter, cond: u32, t_val: SpirvVal, f_val: SpirvVal) error{OutOfMemory}!SpirvVal {
        const tid = t_val.type_id;
        if (tid == self.t_vec2 or tid == self.t_vec3 or tid == self.t_vec4) {
            const n: u32 = if (tid == self.t_vec2) 2 else if (tid == self.t_vec3) 3 else 4;
            var ops: std.ArrayListUnmanaged(u32) = .empty;
            const out_id = self.allocId();
            try ops.append(self.allocator, tid);
            try ops.append(self.allocator, out_id);
            for (0..n) |i| {
                const tc = self.allocId();
                try self.emitInst(&self.func_body, OpCompositeExtract, &.{ self.t_f32, tc, t_val.id, @intCast(i) });
                const fc = self.allocId();
                try self.emitInst(&self.func_body, OpCompositeExtract, &.{ self.t_f32, fc, f_val.id, @intCast(i) });
                const sc = self.allocId();
                try self.emitInst(&self.func_body, OpSelect, &.{ self.t_f32, sc, cond, tc, fc });
                try ops.append(self.allocator, sc);
            }
            try self.emitInst(&self.func_body, OpCompositeConstruct, ops.items);
            return .{ .id = out_id, .type_id = tid, .is_float = true };
        }
        const out_id = self.allocId();
        try self.emitInst(&self.func_body, OpSelect, &.{ tid, out_id, cond, t_val.id, f_val.id });
        return .{ .id = out_id, .type_id = tid, .is_float = t_val.is_float, .is_bool = t_val.is_bool, .is_uint = t_val.is_uint };
    }

    fn emitExpr(self: *SpirvEmitter, expr: *const ast.Expr) error{OutOfMemory}!?SpirvVal {
        switch (expr.*) {
            .int_lit => |v| return .{
                .id = try self.constI32(@intCast(@as(i64, @truncate(v)))),
                .type_id = self.t_i32,
            },
            .float_lit => |v| return .{
                .id = try self.constF32(@floatCast(v)),
                .type_id = self.t_f32,
                .is_float = true,
            },
            .bool_lit => |v| return .{
                .id = try self.constBool(v),
                .type_id = self.t_bool,
                .is_bool = true,
            },
            .ident => |name| {
                if (self.inline_params.get(name)) |pv| return pv;
                const sv = self.findVar(name) orelse return null;
                const res = self.allocId();
                try self.emitInst(&self.func_body, OpLoad, &.{ sv.type_id, res, sv.ptr_id });
                return .{
                    .id = res,
                    .type_id = sv.type_id,
                    .is_float = sv.is_float,
                    .is_bool = sv.is_bool,
                    .is_uint = sv.is_uint,
                };
            },
            .decl => |d| {
                const name = if (d.targets.len == 1) (d.targets[0].name orelse return null) else return null;
                const val = if (d.value) |v|
                    (try self.emitExpr(v)) orelse return null
                else
                    SpirvVal{ .id = try self.constI32(0), .type_id = self.t_i32 };
                const pt = try self.ptrType(val.type_id);
                const vid = self.allocId();
                try self.emitInst(&self.func_vars, OpVariable, &.{ pt, vid, StorageClassFunction });
                try self.emitOpName(vid, name);
                try self.emitInst(&self.func_body, OpStore, &.{ vid, val.id });
                try self.vars.append(self.allocator, .{
                    .name = name,
                    .ptr_id = vid,
                    .type_id = val.type_id,
                    .is_float = val.is_float,
                    .is_bool = val.is_bool,
                    .is_uint = val.is_uint,
                });
                return val;
            },
            .assign => |a| {
                const val = (try self.emitExpr(a.value)) orelse return null;
                if (a.targets.len == 1 and a.targets[0] == .expr and a.targets[0].expr.* == .ident) {
                    const sv = self.findVar(a.targets[0].expr.ident) orelse return null;
                    try self.emitInst(&self.func_body, OpStore, &.{ sv.ptr_id, val.id });
                }
                return val;
            },
            .block => |items| {
                var last: ?SpirvVal = null;
                for (items) |item| {
                    last = try self.emitExpr(item);
                    if (self.inline_return != null) break;
                }
                return last;
            },
            .if_expr => |ie| {
                const cond = (try self.emitExpr(ie.cond)) orelse return null;
                const then_lbl = self.allocId();
                const else_lbl = self.allocId();
                const merge_lbl = self.allocId();
                try self.emitInst(&self.func_body, OpSelectionMerge, &.{ merge_lbl, 0 });
                try self.emitInst(&self.func_body, OpBranchConditional, &.{ cond.id, then_lbl, if (ie.else_branch != null) else_lbl else merge_lbl });
                try self.emitInst(&self.func_body, OpLabel, &.{then_lbl});
                _ = try self.emitExpr(ie.then_branch);
                try self.emitInst(&self.func_body, OpBranch, &.{merge_lbl});
                if (ie.else_branch) |eb| {
                    try self.emitInst(&self.func_body, OpLabel, &.{else_lbl});
                    _ = try self.emitExpr(eb);
                    try self.emitInst(&self.func_body, OpBranch, &.{merge_lbl});
                }
                try self.emitInst(&self.func_body, OpLabel, &.{merge_lbl});
                return null;
            },
            .loop_expr => |body| {
                const header_lbl = self.allocId();
                const body_lbl = self.allocId();
                const cont_lbl = self.allocId();
                const merge_lbl = self.allocId();
                const prev_h = self.loop_header_lbl;
                const prev_m = self.loop_merge_lbl;
                const prev_c = self.loop_continue_lbl;
                self.loop_header_lbl = header_lbl;
                self.loop_merge_lbl = merge_lbl;
                self.loop_continue_lbl = cont_lbl;

                try self.emitInst(&self.func_body, OpBranch, &.{header_lbl});
                try self.emitInst(&self.func_body, OpLabel, &.{header_lbl});
                try self.emitInst(&self.func_body, OpLoopMerge, &.{ merge_lbl, cont_lbl, 0 });
                try self.emitInst(&self.func_body, OpBranch, &.{body_lbl});
                try self.emitInst(&self.func_body, OpLabel, &.{body_lbl});
                _ = try self.emitExpr(body);
                try self.emitInst(&self.func_body, OpBranch, &.{cont_lbl});
                try self.emitInst(&self.func_body, OpLabel, &.{cont_lbl});
                try self.emitInst(&self.func_body, OpBranch, &.{header_lbl});
                try self.emitInst(&self.func_body, OpLabel, &.{merge_lbl});

                self.loop_header_lbl = prev_h;
                self.loop_merge_lbl = prev_m;
                self.loop_continue_lbl = prev_c;
                return null;
            },
            .brk => {
                if (self.loop_merge_lbl != 0) {
                    const dead_lbl = self.allocId();
                    try self.emitInst(&self.func_body, OpBranch, &.{self.loop_merge_lbl});
                    try self.emitInst(&self.func_body, OpLabel, &.{dead_lbl});
                }
                return null;
            },
            .cont => {
                if (self.loop_continue_lbl != 0) {
                    const dead_lbl = self.allocId();
                    try self.emitInst(&self.func_body, OpBranch, &.{self.loop_continue_lbl});
                    try self.emitInst(&self.func_body, OpLabel, &.{dead_lbl});
                }
                return null;
            },
            .field_access => |fa| {
                const target = (try self.emitExpr(fa.target)) orelse return null;
                const field = fa.field;
                if (field.len == 1) {
                    const idx: ?u32 = switch (field[0]) {
                        'x' => 0,
                        'y' => 1,
                        'z' => 2,
                        'w' => 3,
                        else => null,
                    };
                    if (idx) |i| {
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpCompositeExtract, &.{ self.t_f32, res, target.id, i });
                        return .{ .id = res, .type_id = self.t_f32, .is_float = true };
                    }
                }
                if (field.len == 2 or field.len == 3) {
                    var ops: std.ArrayListUnmanaged(u32) = .empty;
                    const out_tid = if (field.len == 2) self.t_vec2 else self.t_vec3;
                    const res = self.allocId();
                    try ops.append(self.allocator, out_tid);
                    try ops.append(self.allocator, res);
                    for (field) |ch| {
                        const i: u32 = switch (ch) {
                            'x' => 0,
                            'y' => 1,
                            'z' => 2,
                            'w' => 3,
                            else => return null,
                        };
                        const c = self.allocId();
                        try self.emitInst(&self.func_body, OpCompositeExtract, &.{ self.t_f32, c, target.id, i });
                        try ops.append(self.allocator, c);
                    }
                    try self.emitInst(&self.func_body, OpCompositeConstruct, ops.items);
                    return .{ .id = res, .type_id = out_tid, .is_float = true };
                }
                return null;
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
                        try self.emitInst(&self.func_body, OpNot, &.{ opv.type_id, res, opv.id });
                        return .{ .id = res, .type_id = opv.type_id, .is_uint = opv.is_uint };
                    },
                }
            },
            .binary => |b| {
                const lv = (try self.emitExpr(b.left)) orelse return null;
                const rv = (try self.emitExpr(b.right)) orelse return null;

                // Automatic matrix * vector and vector * scalar on `*`
                if (b.op == .mul) {
                    if (lv.type_id == self.t_mat4 and rv.type_id == self.t_vec4) {
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpMatrixTimesVector, &.{ self.t_vec4, res, lv.id, rv.id });
                        return .{ .id = res, .type_id = self.t_vec4, .is_float = true };
                    }
                    if (lv.type_id == self.t_mat3 and rv.type_id == self.t_vec3) {
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpMatrixTimesVector, &.{ self.t_vec3, res, lv.id, rv.id });
                        return .{ .id = res, .type_id = self.t_vec3, .is_float = true };
                    }
                    if ((lv.type_id == self.t_vec2 or lv.type_id == self.t_vec3 or lv.type_id == self.t_vec4) and rv.type_id == self.t_f32) {
                        const res = self.allocId();
                        try self.emitInst(&self.func_body, OpVectorTimesScalar, &.{ lv.type_id, res, lv.id, rv.id });
                        return .{ .id = res, .type_id = lv.type_id, .is_float = true };
                    }
                }

                const use_float = lv.is_float or rv.is_float;
                const is_cmp = switch (b.op) {
                    .eq, .neq, .lt, .gt, .lte, .gte => true,
                    else => false,
                };
                const opcode: u16 = switch (b.op) {
                    .add => if (use_float) OpFAdd else OpIAdd,
                    .sub => if (use_float) OpFSub else OpISub,
                    .mul => if (use_float) OpFMul else OpIMul,
                    .div => if (use_float) OpFDiv else OpSDiv,
                    .mod => OpSRem,
                    .eq => if (use_float) OpFOrdEqual else OpIEqual,
                    .neq => if (use_float) OpFOrdNotEqual else OpINotEqual,
                    .lt => if (use_float) OpFOrdLessThan else OpSLessThan,
                    .gt => if (use_float) OpFOrdGreaterThan else OpSGreaterThan,
                    .lte => if (use_float) OpFOrdLessThanEqual else OpSLessThanEqual,
                    .gte => if (use_float) OpFOrdGreaterThanEqual else OpSGreaterThanEqual,
                    .@"or" => if (lv.is_bool) OpLogicalOr else OpBitwiseOr,
                    .@"and" => if (lv.is_bool) OpLogicalAnd else OpBitwiseAnd,
                    .xor => OpBitwiseXor,
                };
                const out_type = if (is_cmp or (lv.is_bool and (b.op == .@"or" or b.op == .@"and")))
                    self.t_bool
                else
                    lv.type_id;
                const res = self.allocId();
                try self.emitInst(&self.func_body, opcode, &.{ out_type, res, lv.id, rv.id });
                return .{
                    .id = res,
                    .type_id = out_type,
                    .is_float = !is_cmp and use_float,
                    .is_bool = out_type == self.t_bool,
                    .is_uint = !is_cmp and (lv.is_uint or rv.is_uint),
                };
            },
            .call => |c| {
                if (c.callee.* != .ident) return null;
                const name = c.callee.ident;

                // ---- Shader I/O builtins ----
                if (std.mem.eql(u8, name, "in_f32") and c.args.len == 1 and c.args[0].value.* == .int_lit) {
                    const vid = try self.getOrCreateIo(false, @intCast(c.args[0].value.int_lit), self.t_f32);
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpLoad, &.{ self.t_f32, id, vid });
                    return .{ .id = id, .type_id = self.t_f32, .is_float = true };
                }
                if (std.mem.eql(u8, name, "in_vec2") and c.args.len == 1 and c.args[0].value.* == .int_lit) {
                    const vid = try self.getOrCreateIo(false, @intCast(c.args[0].value.int_lit), self.t_vec2);
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpLoad, &.{ self.t_vec2, id, vid });
                    return .{ .id = id, .type_id = self.t_vec2, .is_float = true };
                }
                if (std.mem.eql(u8, name, "in_vec3") and c.args.len == 1 and c.args[0].value.* == .int_lit) {
                    const vid = try self.getOrCreateIo(false, @intCast(c.args[0].value.int_lit), self.t_vec3);
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpLoad, &.{ self.t_vec3, id, vid });
                    return .{ .id = id, .type_id = self.t_vec3, .is_float = true };
                }
                if (std.mem.eql(u8, name, "in_vec4") and c.args.len == 1 and c.args[0].value.* == .int_lit) {
                    const vid = try self.getOrCreateIo(false, @intCast(c.args[0].value.int_lit), self.t_vec4);
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpLoad, &.{ self.t_vec4, id, vid });
                    return .{ .id = id, .type_id = self.t_vec4, .is_float = true };
                }
                if ((std.mem.eql(u8, name, "out_f32") or std.mem.eql(u8, name, "out_vec2") or
                    std.mem.eql(u8, name, "out_vec3") or std.mem.eql(u8, name, "out_vec4")) and
                    c.args.len == 2 and c.args[0].value.* == .int_lit)
                {
                    const tid = if (std.mem.eql(u8, name, "out_f32")) self.t_f32
                        else if (std.mem.eql(u8, name, "out_vec2")) self.t_vec2
                        else if (std.mem.eql(u8, name, "out_vec3")) self.t_vec3
                        else self.t_vec4;
                    const val = (try self.emitExpr(c.args[1].value)) orelse return null;
                    const vid = try self.getOrCreateIo(true, @intCast(c.args[0].value.int_lit), tid);
                    try self.emitInst(&self.func_body, OpStore, &.{ vid, val.id });
                    return val;
                }
                if (std.mem.eql(u8, name, "set_position") and c.args.len == 1) {
                    const val = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const vid = try self.getOrCreateBuiltIn(StorageClassOutput, self.t_vec4, BuiltInPosition);
                    try self.emitInst(&self.func_body, OpStore, &.{ vid, val.id });
                    return val;
                }
                if (std.mem.eql(u8, name, "vertex_index") and c.args.len == 0) {
                    const vid = try self.getOrCreateBuiltIn(StorageClassInput, self.t_i32, BuiltInVertexIndex);
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpLoad, &.{ self.t_i32, id, vid });
                    return .{ .id = id, .type_id = self.t_i32 };
                }
                if (std.mem.eql(u8, name, "frag_coord") and c.args.len == 0) {
                    const vid = try self.getOrCreateBuiltIn(StorageClassInput, self.t_vec4, BuiltInFragCoord);
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpLoad, &.{ self.t_vec4, id, vid });
                    return .{ .id = id, .type_id = self.t_vec4, .is_float = true };
                }
                if ((std.mem.eql(u8, name, "push_mat4") or std.mem.eql(u8, name, "push_vec4")) and
                    c.args.len == 1 and c.args[0].value.* == .int_lit)
                {
                    const off: u32 = @intCast(c.args[0].value.int_lit);
                    for (self.push_fields.items) |pf| {
                        if (pf.offset == off) {
                            const idx_c = try self.constI32(@intCast(pf.member_idx));
                            const pt = try self.ptrTypeSC(StorageClassPushConstant, pf.type_id);
                            const ac = self.allocId();
                            try self.emitInst(&self.func_body, OpAccessChain, &.{ pt, ac, self.push_var_id, idx_c });
                            const val = self.allocId();
                            try self.emitInst(&self.func_body, OpLoad, &.{ pf.type_id, val, ac });
                            return .{ .id = val, .type_id = pf.type_id, .is_float = true };
                        }
                    }
                    return null;
                }
                if (std.mem.eql(u8, name, "discard_frag")) {
                    const cont_lbl = self.allocId();
                    try self.emitInst(&self.func_body, OpKill, &.{});
                    try self.emitInst(&self.func_body, OpLabel, &.{cont_lbl});
                    return null;
                }

                // ---- Scalar/bit/control builtins ----
                if (std.mem.eql(u8, name, "u32") and c.args.len == 1 and c.args[0].value.* == .int_lit) {
                    const v: u32 = @intCast(@as(u128, @bitCast(c.args[0].value.int_lit)) & 0xFFFFFFFF);
                    return .{ .id = try self.constU32(v), .type_id = self.t_u32, .is_uint = true };
                }
                if (std.mem.eql(u8, name, "to_int") and c.args.len == 1) {
                    const v = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpConvertFToS, &.{ self.t_i32, id, v.id });
                    return .{ .id = id, .type_id = self.t_i32 };
                }
                if (std.mem.eql(u8, name, "to_float") and c.args.len == 1) {
                    const v = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpConvertSToF, &.{ self.t_f32, id, v.id });
                    return .{ .id = id, .type_id = self.t_f32, .is_float = true };
                }
                if (std.mem.eql(u8, name, "shr") and c.args.len == 2) {
                    const a = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const b = (try self.emitExpr(c.args[1].value)) orelse return null;
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpShiftRightLogical, &.{ self.t_u32, id, a.id, b.id });
                    return .{ .id = id, .type_id = self.t_u32, .is_uint = true };
                }
                if (std.mem.eql(u8, name, "bit_and") and c.args.len == 2) {
                    const a = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const b = (try self.emitExpr(c.args[1].value)) orelse return null;
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpBitwiseAnd, &.{ self.t_u32, id, a.id, b.id });
                    return .{ .id = id, .type_id = self.t_u32, .is_uint = true };
                }
                if (std.mem.eql(u8, name, "select") and c.args.len == 3) {
                    const cond = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const tv = (try self.emitExpr(c.args[1].value)) orelse return null;
                    const fv = (try self.emitExpr(c.args[2].value)) orelse return null;
                    return try self.emitSelectVal(cond.id, tv, fv);
                }
                if (std.mem.eql(u8, name, "fwidth") and c.args.len == 1) {
                    const v = (try self.emitExpr(c.args[0].value)) orelse return null;
                    const id = self.allocId();
                    try self.emitInst(&self.func_body, OpFwidth, &.{ v.type_id, id, v.id });
                    return .{ .id = id, .type_id = v.type_id, .is_float = true };
                }

                // ---- GLSL.std.450 builtins ----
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
                    if (arg_vals.items.len == c.args.len and arg_vals.items.len > 0) {
                        const out_type = if (ext_inst == GLSL_Length) self.t_f32 else arg_vals.items[0].type_id;
                        const res = self.allocId();
                        var ops: std.ArrayListUnmanaged(u32) = .empty;
                        try ops.appendSlice(self.allocator, &.{ out_type, res, self.glsl_ext_id, ext_inst });
                        for (arg_vals.items) |av| try ops.append(self.allocator, av.id);
                        try self.emitInst(&self.func_body, OpExtInst, ops.items);
                        return .{ .id = res, .type_id = out_type, .is_float = true };
                    }
                }

                // ---- Vector / Matrix builtins ----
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
                const vec_info: ?struct { tid: u32, n: usize } =
                    if (std.mem.eql(u8, name, "vec2")) .{ .tid = self.t_vec2, .n = 2 }
                    else if (std.mem.eql(u8, name, "vec3")) .{ .tid = self.t_vec3, .n = 3 }
                    else if (std.mem.eql(u8, name, "vec4")) .{ .tid = self.t_vec4, .n = 4 }
                    else if (std.mem.eql(u8, name, "mat2")) .{ .tid = self.t_mat2, .n = 2 }
                    else if (std.mem.eql(u8, name, "mat3")) .{ .tid = self.t_mat3, .n = 3 }
                    else if (std.mem.eql(u8, name, "mat4")) .{ .tid = self.t_mat4, .n = 4 }
                    else null;
                if (vec_info) |vi| {
                    var ops: std.ArrayListUnmanaged(u32) = .empty;
                    const res = self.allocId();
                    try ops.append(self.allocator, vi.tid);
                    try ops.append(self.allocator, res);
                    for (c.args) |arg| {
                        if (try self.emitExpr(arg.value)) |av| try ops.append(self.allocator, av.id);
                    }
                    if (ops.items.len == 2 + vi.n) {
                        try self.emitInst(&self.func_body, OpCompositeConstruct, ops.items);
                        return .{ .id = res, .type_id = vi.tid, .is_float = true };
                    }
                }

                // ---- Inline helper Hashed proc calls ----
                if (self.findHelper(name)) |hp| {
                    // Evaluate call arguments in the CALLER's scope before swapping inline_params!
                    var new_params: std.StringHashMapUnmanaged(SpirvVal) = .empty;
                    for (hp.proc_lit.params, 0..) |p, i| {
                        if (i < c.args.len) {
                            if (try self.emitExpr(c.args[i].value)) |av| {
                                try new_params.put(self.allocator, p.name, av);
                            }
                        }
                    }
                    const saved_params = self.inline_params;
                    const saved_ret = self.inline_return;
                    const saved_vars_len = self.vars.items.len;
                    self.inline_params = new_params;
                    self.inline_return = null;
                    const body_res = try self.emitExpr(hp.proc_lit.body);
                    const ret_val = self.inline_return orelse body_res;
                    self.inline_params = saved_params;
                    self.inline_return = saved_ret;
                    self.vars.items.len = saved_vars_len;
                    return ret_val;
                }

                return null;
            },
            .comptime_expr => |inner| return self.emitExpr(inner),
            .ret => |vals| {
                if (vals.len > 0) {
                    const v = try self.emitExpr(vals[0]);
                    self.inline_return = v;
                    return v;
                }
                return null;
            },
            else => return null,
        }
    }

    pub fn finalize(self: *SpirvEmitter) ![]u8 {
        var words: std.ArrayListUnmanaged(u32) = .empty;
        try words.append(self.allocator, SPIRV_MAGIC);
        try words.append(self.allocator, SPIRV_VERSION_1_3);
        try words.append(self.allocator, GENERATOR_HASHED);
        try words.append(self.allocator, self.next_id);
        try words.append(self.allocator, 0);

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

/// Compiles any Hashed procedure (or module) directly from its AST into a valid SPIR-V 1.3 binary.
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

    // Register all procs in the module as inlineable helpers, and find the entry proc body.
    var entry_body: ?*const ast.Expr = null;
    if (mod.program) |prog| {
        for (prog.exprs) |expr| {
            if (expr.* == .decl and expr.decl.kind == .@"const" and expr.decl.targets.len == 1 and expr.decl.value != null and expr.decl.value.?.* == .proc_lit) {
                const name = expr.decl.targets[0].name orelse continue;
                const pl = expr.decl.value.?.proc_lit;
                try em.helpers.append(allocator, .{
                    .name = name,
                    .proc_lit = pl,
                });
                if (std.mem.eql(u8, name, entry_name)) {
                    entry_body = pl.body;
                }
            }
        }
        // Pre-pass: collect PushConstant fields from entry body (and helper procs)
        if (entry_body) |body| {
            try em.collectPushFields(body);
        } else {
            for (prog.exprs) |expr| try em.collectPushFields(expr);
        }
        try em.buildPushBlock();

        // Emit entry body
        if (entry_body) |body| {
            _ = try em.emitExpr(body);
        } else {
            for (prog.exprs) |expr| _ = try em.emitExpr(expr);
        }
    }

    const entry_id = em.allocId();
    var ep_ops: std.ArrayListUnmanaged(u32) = .empty;
    try ep_ops.append(allocator, stage.executionModel());
    try ep_ops.append(allocator, entry_id);
    try em.appendString(&ep_ops, "main");
    try ep_ops.appendSlice(allocator, em.interface_ids.items);
    try em.emitInst(&em.entry_points, OpEntryPoint, ep_ops.items);

    switch (stage) {
        .compute => try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 17, 1, 1, 1 }),
        .fragment => try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 7 }),
        .vertex => {},
    }
    try em.emitOpName(entry_id, entry_name);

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

test "compile Hashed vertex/fragment shaders via generalized AST lowerer" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\proc add_bias(v: vec3) -> vec3 {
        \\    return v + vec3(0.0, 1.0, 0.0);
        \\}
        \\proc my_vert() {
        \\    const p = in_vec3(0);
        \\    const mvp = push_mat4(0);
        \\    const bp = add_bias(p);
        \\    set_position(mvp * vec4(bp.x, bp.y, bp.z, 1.0));
        \\    out_vec3(0, bp);
        \\}
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();
    const mod: module.Module = .{
        .name = "gen_shader",
        .path = "gen_shader.hd",
        .is_dir = false,
        .source = src,
        .program = prog,
    };
    const spv = try compileToSpirv(alloc, &mod, .vertex, "my_vert");
    try std.testing.expectEqual(SPIRV_MAGIC, std.mem.readInt(u32, spv[0..4], .little));
}

/// Numeric lowering descriptor for SPIR-V 1.3 (spec §5.2).
pub const SpirvNumericLayout = union(enum) {
    native_int: struct { spirv_bits: u32, mask_bits: u32, signed: bool },
    /// Multi-limb `u32` struct representation for arbitrary integers with N > 64.
    limb_struct: struct { limb_count: u32, bit_width: u32, signed: bool },
    native_float: u16,
    /// Software IEEE-754 binary128 lowered as `struct { w0, w1, w2, w3: u32 }`.
    soft_f128: void,
};

pub fn numericLayoutForSpirv(is_float: bool, is_signed: bool, bits: u32) SpirvNumericLayout {
    if (is_float) {
        return switch (bits) {
            16, 32, 64 => .{ .native_float = @intCast(bits) },
            else => .soft_f128,
        };
    }
    if (bits <= 32) {
        return .{ .native_int = .{ .spirv_bits = 32, .mask_bits = bits, .signed = is_signed } };
    }
    if (bits <= 64) {
        return .{ .native_int = .{ .spirv_bits = 64, .mask_bits = bits, .signed = is_signed } };
    }
    const limbs: u32 = (bits + 31) / 32;
    return .{ .limb_struct = .{ .limb_count = limbs, .bit_width = bits, .signed = is_signed } };
}

/// Emits SPIR-V struct type declarations for a multi-limb integer (`struct { w0..wK: u32 }`)
/// or software `f128` (`struct { w0, w1, w2, w3: u32 }`) into `em`.
pub fn emitWideOrSoftFloatType(em: *SpirvEmitter, layout: SpirvNumericLayout) !u32 {
    switch (layout) {
        .native_float => |b| {
            const id = em.allocId();
            try em.emitInst(&em.types_consts, OpTypeFloat, &.{ id, b });
            return id;
        },
        .native_int => |ni| {
            const id = em.allocId();
            try em.emitInst(&em.types_consts, OpTypeInt, &.{ id, ni.spirv_bits, @intFromBool(ni.signed) });
            return id;
        },
        .limb_struct => |ls| {
            const member_ids = try em.allocator.alloc(u32, ls.limb_count + 1);
            const struct_id = em.allocId();
            member_ids[0] = struct_id;
            for (0..ls.limb_count) |i| member_ids[i + 1] = em.t_u32;
            try em.emitInst(&em.types_consts, OpTypeStruct, member_ids);
            return struct_id;
        },
        .soft_f128 => {
            const struct_id = em.allocId();
            try em.emitInst(&em.types_consts, OpTypeStruct, &.{ struct_id, em.t_u32, em.t_u32, em.t_u32, em.t_u32 });
            try em.emitOpName(struct_id, "soft_f128");
            return struct_id;
        },
    }
}

/// Emits a real SPIR-V function adding two multi-limb `u32` structs with carry propagation (spec §5.2).
pub fn emitWideIntAddFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{ struct_id, struct_id });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pb });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const carry_pair_ty = em.allocId();
    try em.emitInst(&em.types_consts, OpTypeStruct, &.{ carry_pair_ty, em.t_u32, em.t_u32 });

    const out_limbs = try em.allocator.alloc(u32, limb_count);
    var carry_id = try em.constU32(0);
    for (0..limb_count) |i| {
        const la = em.allocId();
        const lb = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la, pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb, pb, @intCast(i) });
        const sum1_pair = em.allocId();
        try em.emitInst(&em.func_body, OpIAddCarry, &.{ carry_pair_ty, sum1_pair, la, lb });
        const s1 = em.allocId();
        const c1 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s1, sum1_pair, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c1, sum1_pair, 1 });
        const sum2_pair = em.allocId();
        try em.emitInst(&em.func_body, OpIAddCarry, &.{ carry_pair_ty, sum2_pair, s1, carry_id });
        const s2 = em.allocId();
        const c2 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s2, sum2_pair, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c2, sum2_pair, 1 });
        out_limbs[i] = s2;
        const next_carry = em.allocId();
        try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, next_carry, c1, c2 });
        carry_id = next_carry;
    }

    const res_id = em.allocId();
    const construct_ops = try em.allocator.alloc(u32, 2 + limb_count);
    construct_ops[0] = struct_id;
    construct_ops[1] = res_id;
    @memcpy(construct_ops[2..], out_limbs);
    try em.emitInst(&em.func_body, OpCompositeConstruct, construct_ops);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V schoolbook multi-limb unsigned integer multiplication function
/// using `OpUMulExtended` and `OpIAddCarry` across `limb_count` 32-bit limbs (mod 2^(32*N)).
pub fn emitWideIntMulFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{ struct_id, struct_id });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pb });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const pair_ty = em.allocId();
    try em.emitInst(&em.types_consts, OpTypeStruct, &.{ pair_ty, em.t_u32, em.t_u32 });

    const zero = try em.constU32(0);
    const acc = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |k| acc[k] = zero;

    for (0..limb_count) |i| {
        const la = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la, pa, @intCast(i) });
        var j: usize = 0;
        while (i + j < limb_count) : (j += 1) {
            const lb = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb, pb, @intCast(j) });
            const prod_pair = em.allocId();
            try em.emitInst(&em.func_body, OpUMulExtended, &.{ pair_ty, prod_pair, la, lb });
            const lo = em.allocId();
            const hi = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lo, prod_pair, 0 });
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, hi, prod_pair, 1 });

            // Add lo into acc[i+j]
            const add0 = em.allocId();
            try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, add0, acc[i + j], lo });
            const sum0 = em.allocId();
            const carry0 = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, sum0, add0, 0 });
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, carry0, add0, 1 });
            acc[i + j] = sum0;

            // Propagate hi + carry0 into acc[i+j+1..]
            var pos = i + j + 1;
            var rem_carry = hi;
            if (pos < limb_count) {
                const add1 = em.allocId();
                try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, add1, acc[pos], carry0 });
                const s1 = em.allocId();
                const c1 = em.allocId();
                try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s1, add1, 0 });
                try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c1, add1, 1 });
                acc[pos] = s1;

                const add2 = em.allocId();
                try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, add2, acc[pos], rem_carry });
                const s2 = em.allocId();
                const c2 = em.allocId();
                try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s2, add2, 0 });
                try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c2, add2, 1 });
                acc[pos] = s2;

                rem_carry = em.allocId();
                try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, rem_carry, c1, c2 });
                pos += 1;
                while (pos < limb_count) : (pos += 1) {
                    const addk = em.allocId();
                    try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, addk, acc[pos], rem_carry });
                    const sk = em.allocId();
                    const ck = em.allocId();
                    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, sk, addk, 0 });
                    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, ck, addk, 1 });
                    acc[pos] = sk;
                    rem_carry = ck;
                }
            }
        }
    }

    const res_id = em.allocId();
    const construct_ops = try em.allocator.alloc(u32, 2 + limb_count);
    construct_ops[0] = struct_id;
    construct_ops[1] = res_id;
    @memcpy(construct_ops[2..], acc);
    try em.emitInst(&em.func_body, OpCompositeConstruct, construct_ops);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V IEEE-754 binary32 (`f32`) -> binary128 (`soft_f128`) conversion function.
pub fn emitSoftF128FromF32Func(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(f128_ty, &.{em.t_f32});
    const fn_id = em.allocId();
    const pa = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ em.t_f32, pa });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const bits = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_u32, bits, pa });
    const zero = try em.constU32(0);
    const sign_mask = try em.constU32(0x80000000);
    const exp_mask = try em.constU32(0xFF);
    const mant_mask = try em.constU32(0x7FFFFF);
    const sh23 = try em.constU32(23);
    const sh16 = try em.constU32(16);
    const sh7 = try em.constU32(7);
    const rebias = try em.constU32(16383 - 127);

    const sign = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sign, bits, sign_mask });
    const exp_shifted = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, exp_shifted, bits, sh23 });
    const exp32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, exp32, exp_shifted, exp_mask });
    const mant32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, mant32, bits, mant_mask });

    const is_zero_exp = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, is_zero_exp, exp32, zero });
    const exp128_norm = em.allocId();
    try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, exp128_norm, exp32, rebias });
    const exp128_shifted = em.allocId();
    try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, exp128_shifted, exp128_norm, sh16 });

    // Top 16 bits of 23-bit mantissa go into w3[15:0]; bottom 7 bits go into w2[31:25].
    const mant_hi = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, mant_hi, mant32, sh7 });
    const w3_norm = em.allocId();
    const w3_tmp = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_tmp, sign, exp128_shifted });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_norm, w3_tmp, mant_hi });
    const w3 = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3, is_zero_exp, sign, w3_norm });

    const sh25 = try em.constU32(25);
    const w2_norm = em.allocId();
    try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, w2_norm, mant32, sh25 });
    const w2 = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w2, is_zero_exp, zero, w2_norm });

    const res = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, res, zero, zero, w2, w3 });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V multi-limb unsigned/two's-complement integer subtraction function
/// using `OpISubBorrow` across `limb_count` 32-bit limbs.
pub fn emitWideIntSubFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{ struct_id, struct_id });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pb });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const borrow_pair_ty = em.allocId();
    try em.emitInst(&em.types_consts, OpTypeStruct, &.{ borrow_pair_ty, em.t_u32, em.t_u32 });

    const out_limbs = try em.allocator.alloc(u32, limb_count);
    var borrow_id = try em.constU32(0);
    for (0..limb_count) |i| {
        const la = em.allocId();
        const lb = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la, pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb, pb, @intCast(i) });
        const diff1_pair = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ borrow_pair_ty, diff1_pair, la, lb });
        const d1 = em.allocId();
        const b1 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, d1, diff1_pair, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b1, diff1_pair, 1 });
        const diff2_pair = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ borrow_pair_ty, diff2_pair, d1, borrow_id });
        const d2 = em.allocId();
        const b2 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, d2, diff2_pair, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b2, diff2_pair, 1 });
        out_limbs[i] = d2;
        const next_borrow = em.allocId();
        try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, next_borrow, b1, b2 });
        borrow_id = next_borrow;
    }

    const res_id = em.allocId();
    const construct_ops = try em.allocator.alloc(u32, 2 + limb_count);
    construct_ops[0] = struct_id;
    construct_ops[1] = res_id;
    @memcpy(construct_ops[2..], out_limbs);
    try em.emitInst(&em.func_body, OpCompositeConstruct, construct_ops);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 sign negation function (`w3 ^= 0x80000000`).
pub fn emitSoftF128NegFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(f128_ty, &.{f128_ty});
    const fn_id = em.allocId();
    const pa = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const w0 = em.allocId();
    const w1 = em.allocId();
    const w2 = em.allocId();
    const w3 = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w0, pa, 0 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w1, pa, 1 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w2, pa, 2 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w3, pa, 3 });
    const sign_mask = try em.constU32(0x80000000);
    const w3_neg = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseXor, &.{ em.t_u32, w3_neg, w3, sign_mask });
    const res = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, res, w0, w1, w2, w3_neg });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 abs function (`w3 &= 0x7FFFFFFF`).
pub fn emitSoftF128AbsFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(f128_ty, &.{f128_ty});
    const fn_id = em.allocId();
    const pa = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const w0 = em.allocId();
    const w1 = em.allocId();
    const w2 = em.allocId();
    const w3 = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w0, pa, 0 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w1, pa, 1 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w2, pa, 2 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w3, pa, 3 });
    const abs_mask = try em.constU32(0x7FFFFFFF);
    const w3_abs = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, w3_abs, w3, abs_mask });
    const res = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, res, w0, w1, w2, w3_abs });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 bitwise equality function (`w0..w3` all equal).
pub fn emitSoftF128EqFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(em.t_bool, &.{ f128_ty, f128_ty });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ em.t_bool, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pb });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    var acc_id: u32 = 0;
    for (0..4) |i| {
        const la = em.allocId();
        const lb = em.allocId();
        const eq = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la, pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb, pb, @intCast(i) });
        try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, eq, la, lb });
        if (i == 0) {
            acc_id = eq;
        } else {
            const both = em.allocId();
            try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, both, acc_id, eq });
            acc_id = both;
        }
    }
    try em.emitInst(&em.func_body, OpReturnValue, &.{acc_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 `<` comparison function
/// comparing sign bits and lexicographical magnitude across `(w3, w2, w1, w0)`.
pub fn emitSoftF128CmpLtFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(em.t_bool, &.{ f128_ty, f128_ty });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ em.t_bool, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pb });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    var la: [4]u32 = undefined;
    var lb: [4]u32 = undefined;
    for (0..4) |i| {
        la[i] = em.allocId();
        lb[i] = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la[i], pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb[i], pb, @intCast(i) });
    }
    const sign_mask = try em.constU32(0x80000000);
    const abs_mask = try em.constU32(0x7FFFFFFF);
    const zero = try em.constU32(0);

    const sa_bits = em.allocId();
    const sb_bits = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sa_bits, la[3], sign_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sb_bits, lb[3], sign_mask });
    const a_neg = em.allocId();
    const b_neg = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, a_neg, sa_bits, zero });
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, b_neg, sb_bits, zero });

    // Strip sign bit on w3 for magnitude comparison.
    const ma3 = em.allocId();
    const mb3 = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ma3, la[3], abs_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, mb3, lb[3], abs_mask });
    const mag_a = [4]u32{ la[0], la[1], la[2], ma3 };
    const mag_b = [4]u32{ lb[0], lb[1], lb[2], mb3 };

    // Lexicographical mag_a < mag_b (from low limb up using OpSelect).
    var lt_acc = em.allocId();
    try em.emitInst(&em.func_body, OpULessThan, &.{ em.t_bool, lt_acc, mag_a[0], mag_b[0] });
    for (1..4) |i| {
        const limb_lt = em.allocId();
        const limb_eq = em.allocId();
        const tie_break = em.allocId();
        try em.emitInst(&em.func_body, OpULessThan, &.{ em.t_bool, limb_lt, mag_a[i], mag_b[i] });
        try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, limb_eq, mag_a[i], mag_b[i] });
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_bool, tie_break, limb_eq, lt_acc, limb_lt });
        lt_acc = tie_break;
    }
    var gt_acc = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, gt_acc, mag_a[0], mag_b[0] });
    for (1..4) |i| {
        const limb_gt = em.allocId();
        const limb_eq = em.allocId();
        const tie_break = em.allocId();
        try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, limb_gt, mag_a[i], mag_b[i] });
        try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, limb_eq, mag_a[i], mag_b[i] });
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_bool, tie_break, limb_eq, gt_acc, limb_gt });
        gt_acc = tie_break;
    }

    const same_sign = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, same_sign, sa_bits, sb_bits });
    const same_res = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_bool, same_res, a_neg, gt_acc, lt_acc });
    const diff_res = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_bool, diff_res, same_sign, same_res, a_neg });

    try em.emitInst(&em.func_body, OpReturnValue, &.{diff_res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V multi-limb left-shift-by-1 function (`x << 1`) carrying bit 31 of limb `i` into bit 0 of limb `i+1`.
pub fn emitWideIntShl1Func(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{struct_id});
    const fn_id = em.allocId();
    const pa = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const sh1 = try em.constU32(1);
    const sh31 = try em.constU32(31);
    var carry = try em.constU32(0);
    const out_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        const l = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, l, pa, @intCast(i) });
        const shifted = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, shifted, l, sh1 });
        const combined = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, combined, shifted, carry });
        out_limbs[i] = combined;
        const next_c = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, next_c, l, sh31 });
        carry = next_c;
    }

    const res_id = em.allocId();
    const ops = try em.allocator.alloc(u32, 2 + limb_count);
    ops[0] = struct_id;
    ops[1] = res_id;
    @memcpy(ops[2..], out_limbs);
    try em.emitInst(&em.func_body, OpCompositeConstruct, ops);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V multi-limb logical right-shift-by-1 function (`x >> 1`) carrying bit 0 of limb `i` into bit 31 of limb `i-1`.
pub fn emitWideIntShr1Func(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{struct_id});
    const fn_id = em.allocId();
    const pa = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const sh1 = try em.constU32(1);
    const sh31 = try em.constU32(31);
    var carry = try em.constU32(0);
    const out_limbs = try em.allocator.alloc(u32, limb_count);
    var idx = limb_count;
    while (idx > 0) {
        idx -= 1;
        const l = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, l, pa, idx });
        const shifted = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, shifted, l, sh1 });
        const combined = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, combined, shifted, carry });
        out_limbs[idx] = combined;
        const next_c = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, next_c, l, sh31 });
        carry = next_c;
    }

    const res_id = em.allocId();
    const ops = try em.allocator.alloc(u32, 2 + limb_count);
    ops[0] = struct_id;
    ops[1] = res_id;
    @memcpy(ops[2..], out_limbs);
    try em.emitInst(&em.func_body, OpCompositeConstruct, ops);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a helper to construct a `struct { w0..w{N-1}: u32 }` from `limb_ids`.
fn emitConstructLimbs(em: *SpirvEmitter, struct_id: u32, limb_ids: []const u32) !u32 {
    const res_id = em.allocId();
    const ops = try em.allocator.alloc(u32, 2 + limb_ids.len);
    ops[0] = struct_id;
    ops[1] = res_id;
    @memcpy(ops[2..], limb_ids);
    try em.emitInst(&em.func_body, OpCompositeConstruct, ops);
    return res_id;
}

/// Emits a helper comparing two limb arrays lexicographically for `a >= b` (unsigned).
fn emitLimbsGe(em: *SpirvEmitter, a: []const u32, b: []const u32) !u32 {
    var ge_acc = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThanEqual, &.{ em.t_bool, ge_acc, a[0], b[0] });
    for (1..a.len) |i| {
        const limb_gt = em.allocId();
        const limb_eq = em.allocId();
        const tie_break = em.allocId();
        try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, limb_gt, a[i], b[i] });
        try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, limb_eq, a[i], b[i] });
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_bool, tie_break, limb_eq, ge_acc, limb_gt });
        ge_acc = tie_break;
    }
    return ge_acc;
}

/// Emits a helper testing whether all limbs are zero.
fn emitLimbsIsZero(em: *SpirvEmitter, a: []const u32) !u32 {
    const zero = try em.constU32(0);
    var acc = zero;
    for (a) |limb| {
        const ored = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, ored, acc, limb });
        acc = ored;
    }
    const eq = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, eq, acc, zero });
    return eq;
}

/// Emits a real SPIR-V variable-amount multi-limb logical left-shift function `(x, shift) -> x << shift`.
pub fn emitWideIntShlFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{ struct_id, em.t_u32 });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pshift = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ em.t_u32, pshift });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const p_u32 = try em.ptrType(em.t_u32);
    const v_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        v_limbs[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_limbs[i], StorageClassFunction });
    }
    const v_rem = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_rem, StorageClassFunction });

    const zero = try em.constU32(0);
    const one = try em.constU32(1);
    const sh31 = try em.constU32(31);
    const max_bits = try em.constU32(limb_count * 32);

    const too_big = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThanEqual, &.{ em.t_bool, too_big, pshift, max_bits });
    const clamped_shift = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, clamped_shift, too_big, max_bits, pshift });
    try em.emitInst(&em.func_body, OpStore, &.{ v_rem, clamped_shift });

    for (0..limb_count) |i| {
        const la = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la, pa, @intCast(i) });
        const init_val = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, init_val, too_big, zero, la });
        try em.emitInst(&em.func_body, OpStore, &.{ v_limbs[i], init_val });
    }

    const header_lbl = em.allocId();
    const body_lbl = em.allocId();
    const cont_lbl = em.allocId();
    const merge_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpBranch, &.{header_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{header_lbl});
    const rem_val = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, rem_val, v_rem });
    const cond = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, cond, rem_val, zero });
    try em.emitInst(&em.func_body, OpLoopMerge, &.{ merge_lbl, cont_lbl, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ cond, body_lbl, merge_lbl });

    try em.emitInst(&em.func_body, OpLabel, &.{body_lbl});
    var carry = zero;
    for (0..limb_count) |i| {
        const lv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, lv, v_limbs[i] });
        const shifted = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, shifted, lv, one });
        const combined = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, combined, shifted, carry });
        try em.emitInst(&em.func_body, OpStore, &.{ v_limbs[i], combined });
        const next_c = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, next_c, lv, sh31 });
        carry = next_c;
    }
    try em.emitInst(&em.func_body, OpBranch, &.{cont_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{cont_lbl});
    const rem_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, rem_dec, rem_val, one });
    try em.emitInst(&em.func_body, OpStore, &.{ v_rem, rem_dec });
    try em.emitInst(&em.func_body, OpBranch, &.{header_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{merge_lbl});
    const out_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        out_limbs[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, out_limbs[i], v_limbs[i] });
    }
    const res_id = try emitConstructLimbs(em, struct_id, out_limbs);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V variable-amount multi-limb logical right-shift function `(x, shift) -> x >> shift`.
pub fn emitWideIntShrFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{ struct_id, em.t_u32 });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pshift = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ em.t_u32, pshift });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const p_u32 = try em.ptrType(em.t_u32);
    const v_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        v_limbs[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_limbs[i], StorageClassFunction });
    }
    const v_rem = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_rem, StorageClassFunction });

    const zero = try em.constU32(0);
    const one = try em.constU32(1);
    const sh31 = try em.constU32(31);
    const max_bits = try em.constU32(limb_count * 32);

    const too_big = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThanEqual, &.{ em.t_bool, too_big, pshift, max_bits });
    const clamped_shift = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, clamped_shift, too_big, max_bits, pshift });
    try em.emitInst(&em.func_body, OpStore, &.{ v_rem, clamped_shift });

    for (0..limb_count) |i| {
        const la = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la, pa, @intCast(i) });
        const init_val = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, init_val, too_big, zero, la });
        try em.emitInst(&em.func_body, OpStore, &.{ v_limbs[i], init_val });
    }

    const header_lbl = em.allocId();
    const body_lbl = em.allocId();
    const cont_lbl = em.allocId();
    const merge_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpBranch, &.{header_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{header_lbl});
    const rem_val = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, rem_val, v_rem });
    const cond = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, cond, rem_val, zero });
    try em.emitInst(&em.func_body, OpLoopMerge, &.{ merge_lbl, cont_lbl, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ cond, body_lbl, merge_lbl });

    try em.emitInst(&em.func_body, OpLabel, &.{body_lbl});
    var carry = zero;
    var idx = limb_count;
    while (idx > 0) {
        idx -= 1;
        const lv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, lv, v_limbs[idx] });
        const shifted = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, shifted, lv, one });
        const combined = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, combined, shifted, carry });
        try em.emitInst(&em.func_body, OpStore, &.{ v_limbs[idx], combined });
        const next_c = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, next_c, lv, sh31 });
        carry = next_c;
    }
    try em.emitInst(&em.func_body, OpBranch, &.{cont_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{cont_lbl});
    const rem_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, rem_dec, rem_val, one });
    try em.emitInst(&em.func_body, OpStore, &.{ v_rem, rem_dec });
    try em.emitInst(&em.func_body, OpBranch, &.{header_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{merge_lbl});
    const out_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        out_limbs[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, out_limbs[i], v_limbs[i] });
    }
    const res_id = try emitConstructLimbs(em, struct_id, out_limbs);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Shared restoring binary long division helper for multi-limb unsigned integers.
fn emitWideIntDivModHelper(em: *SpirvEmitter, struct_id: u32, limb_count: u32, is_rem: bool) !u32 {
    const fn_ty = try em.fnType(struct_id, &.{ struct_id, struct_id });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ struct_id, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ struct_id, pb });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const p_u32 = try em.ptrType(em.t_u32);
    const v_rem = try em.allocator.alloc(u32, limb_count);
    const v_quot = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        v_rem[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_rem[i], StorageClassFunction });
        v_quot[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_quot[i], StorageClassFunction });
    }
    const v_bit = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_bit, StorageClassFunction });

    const pair_ty = try em.u32PairType();
    const zero = try em.constU32(0);
    const one = try em.constU32(1);
    const sh5 = try em.constU32(5);
    const sh31 = try em.constU32(31);
    const mask31 = try em.constU32(31);
    const total_bits = try em.constU32(limb_count * 32);

    const a_limbs = try em.allocator.alloc(u32, limb_count);
    const b_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        a_limbs[i] = em.allocId();
        b_limbs[i] = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, a_limbs[i], pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b_limbs[i], pb, @intCast(i) });
        try em.emitInst(&em.func_body, OpStore, &.{ v_rem[i], zero });
        try em.emitInst(&em.func_body, OpStore, &.{ v_quot[i], zero });
    }

    const div_by_zero = try emitLimbsIsZero(em, b_limbs);
    const init_bit = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, init_bit, div_by_zero, zero, total_bits });
    try em.emitInst(&em.func_body, OpStore, &.{ v_bit, init_bit });

    const header_lbl = em.allocId();
    const body_lbl = em.allocId();
    const cont_lbl = em.allocId();
    const merge_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpBranch, &.{header_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{header_lbl});
    const cur_bit = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, cur_bit, v_bit });
    const has_more = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, has_more, cur_bit, zero });
    try em.emitInst(&em.func_body, OpLoopMerge, &.{ merge_lbl, cont_lbl, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ has_more, body_lbl, merge_lbl });

    try em.emitInst(&em.func_body, OpLabel, &.{body_lbl});
    const bit_idx = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, bit_idx, cur_bit, one });
    const limb_idx = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, limb_idx, bit_idx, sh5 });
    const bit_in_limb = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, bit_in_limb, bit_idx, mask31 });

    // Select dividend limb[limb_idx] using OpSelect chain.
    var num_limb = a_limbs[0];
    for (1..limb_count) |i| {
        const ci = try em.constU32(@intCast(i));
        const match = em.allocId();
        const sel = em.allocId();
        try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, match, limb_idx, ci });
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, sel, match, a_limbs[i], num_limb });
        num_limb = sel;
    }
    const num_shifted = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, num_shifted, num_limb, bit_in_limb });
    const num_bit = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, num_bit, num_shifted, one });

    // Shift rem left by 1 and bring in num_bit.
    const rem_cur = try em.allocator.alloc(u32, limb_count);
    var carry = num_bit;
    for (0..limb_count) |i| {
        const rv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, rv, v_rem[i] });
        const sh = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, sh, rv, one });
        const comb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, comb, sh, carry });
        rem_cur[i] = comb;
        const next_c = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, next_c, rv, sh31 });
        carry = next_c;
    }
    const rem_ovf = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, rem_ovf, carry, zero });
    const rem_ge_b = try emitLimbsGe(em, rem_cur, b_limbs);
    const can_sub = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, can_sub, rem_ovf, rem_ge_b });

    // Compute rem_cur - b_limbs with borrow.
    var borrow = zero;
    const rem_sub = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        const p1 = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ pair_ty, p1, rem_cur[i], b_limbs[i] });
        const d1 = em.allocId();
        const b1 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, d1, p1, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b1, p1, 1 });
        const p2 = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ pair_ty, p2, d1, borrow });
        const d2 = em.allocId();
        const b2 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, d2, p2, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b2, p2, 1 });
        rem_sub[i] = d2;
        borrow = em.allocId();
        try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, borrow, b1, b2 });
    }

    const bit_mask = em.allocId();
    try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, bit_mask, one, bit_in_limb });
    for (0..limb_count) |i| {
        const new_rem = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, new_rem, can_sub, rem_sub[i], rem_cur[i] });
        try em.emitInst(&em.func_body, OpStore, &.{ v_rem[i], new_rem });

        const qv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, qv, v_quot[i] });
        const ci = try em.constU32(@intCast(i));
        const in_limb = em.allocId();
        try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, in_limb, limb_idx, ci });
        const set_bit = em.allocId();
        try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, set_bit, can_sub, in_limb });
        const q_set = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, q_set, qv, bit_mask });
        const new_q = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, new_q, set_bit, q_set, qv });
        try em.emitInst(&em.func_body, OpStore, &.{ v_quot[i], new_q });
    }
    try em.emitInst(&em.func_body, OpBranch, &.{cont_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{cont_lbl});
    try em.emitInst(&em.func_body, OpStore, &.{ v_bit, bit_idx });
    try em.emitInst(&em.func_body, OpBranch, &.{header_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{merge_lbl});
    const out_vars = if (is_rem) v_rem else v_quot;
    const out_limbs = try em.allocator.alloc(u32, limb_count);
    for (0..limb_count) |i| {
        out_limbs[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, out_limbs[i], out_vars[i] });
    }
    const res_id = try emitConstructLimbs(em, struct_id, out_limbs);
    try em.emitInst(&em.func_body, OpReturnValue, &.{res_id});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V multi-limb unsigned integer division function `(a, b) -> a / b`.
pub fn emitWideIntDivFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    return emitWideIntDivModHelper(em, struct_id, limb_count, false);
}

/// Emits a real SPIR-V multi-limb unsigned integer remainder function `(a, b) -> a % b`.
pub fn emitWideIntRemFunc(em: *SpirvEmitter, struct_id: u32, limb_count: u32) !u32 {
    return emitWideIntDivModHelper(em, struct_id, limb_count, true);
}

/// Emits a real SPIR-V software IEEE-754 binary128 addition function `(a, b) -> a + b`.
pub fn emitSoftF128AddFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(f128_ty, &.{ f128_ty, f128_ty });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pb });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const p_u32 = try em.ptrType(em.t_u32);
    const p_i32 = try em.ptrType(em.t_i32);
    var v_bm: [4]u32 = undefined;
    var v_res: [4]u32 = undefined;
    for (0..4) |i| {
        v_bm[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_bm[i], StorageClassFunction });
        v_res[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_res[i], StorageClassFunction });
    }
    const v_shift = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_shift, StorageClassFunction });
    const v_exp = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_i32, v_exp, StorageClassFunction });
    const v_norm_cnt = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_norm_cnt, StorageClassFunction });
    const v_out_w3 = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_out_w3, StorageClassFunction });

    const pair_ty = try em.u32PairType();
    const zero = try em.constU32(0);
    const one = try em.constU32(1);
    const sh16 = try em.constU32(16);
    const sh31 = try em.constU32(31);
    const sign_mask = try em.constU32(0x80000000);
    const exp_mask = try em.constU32(0x7FFF);
    const exp_inf_shifted = try em.constU32(0x7FFF0000);
    const mant_hi_mask = try em.constU32(0xFFFF);
    const implicit_bit = try em.constU32(0x10000);
    const bit113 = try em.constU32(0x20000);
    const qnan_w3 = try em.constU32(0x7FFF8000);
    const max_shift = try em.constU32(115);
    const i_zero = try em.constI32(0);
    const i_one = try em.constI32(1);
    const i_exp_max = try em.constI32(0x7FFF);

    var la: [4]u32 = undefined;
    var lb: [4]u32 = undefined;
    for (0..4) |i| {
        la[i] = em.allocId();
        lb[i] = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la[i], pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb[i], pb, @intCast(i) });
    }

    const sa = em.allocId();
    const sb = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sa, la[3], sign_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sb, lb[3], sign_mask });

    const ea_sh = em.allocId();
    const eb_sh = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, ea_sh, la[3], sh16 });
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, eb_sh, lb[3], sh16 });
    const ea = em.allocId();
    const eb = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ea, ea_sh, exp_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, eb, eb_sh, exp_mask });

    const ma3_frac = em.allocId();
    const mb3_frac = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ma3_frac, la[3], mant_hi_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, mb3_frac, lb[3], mant_hi_mask });

    // Special checks: NaN or Inf
    const a_frac_zero = try emitLimbsIsZero(em, &.{ la[0], la[1], la[2], ma3_frac });
    const b_frac_zero = try emitLimbsIsZero(em, &.{ lb[0], lb[1], lb[2], mb3_frac });
    const a_exp_max = em.allocId();
    const b_exp_max = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, a_exp_max, ea, exp_mask });
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, b_exp_max, eb, exp_mask });
    const a_frac_nz = em.allocId();
    const b_frac_nz = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalNot, &.{ em.t_bool, a_frac_nz, a_frac_zero });
    try em.emitInst(&em.func_body, OpLogicalNot, &.{ em.t_bool, b_frac_nz, b_frac_zero });
    const a_is_nan = em.allocId();
    const b_is_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, a_is_nan, a_exp_max, a_frac_nz });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, b_is_nan, b_exp_max, b_frac_nz });
    const any_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, any_nan, a_is_nan, b_is_nan });
    const any_inf = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, any_inf, a_exp_max, b_exp_max });
    const is_special = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, is_special, any_nan, any_inf });

    const spec_lbl = em.allocId();
    const norm_path_lbl = em.allocId();
    const ret_merge_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpSelectionMerge, &.{ ret_merge_lbl, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ is_special, spec_lbl, norm_path_lbl });

    try em.emitInst(&em.func_body, OpLabel, &.{spec_lbl});
    const both_inf = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, both_inf, a_exp_max, b_exp_max });
    const diff_sign = em.allocId();
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, diff_sign, sa, sb });
    const inf_cancel = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, inf_cancel, both_inf, diff_sign });
    const ret_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_nan, any_nan, inf_cancel });
    const inf_w3_a = em.allocId();
    const inf_w3_b = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, inf_w3_a, sa, exp_inf_shifted });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, inf_w3_b, sb, exp_inf_shifted });
    const inf_w3 = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, inf_w3, a_exp_max, inf_w3_a, inf_w3_b });
    const spec_w3 = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, spec_w3, ret_nan, qnan_w3, inf_w3 });
    for (0..3) |i| try em.emitInst(&em.func_body, OpStore, &.{ v_res[i], zero });
    try em.emitInst(&em.func_body, OpStore, &.{ v_out_w3, spec_w3 });
    try em.emitInst(&em.func_body, OpBranch, &.{ret_merge_lbl});

    // Normal / subnormal / zero path
    try em.emitInst(&em.func_body, OpLabel, &.{norm_path_lbl});
    const ea_nz = em.allocId();
    const eb_nz = em.allocId();
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, ea_nz, ea, zero });
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, eb_nz, eb, zero });
    const ma3_imp = em.allocId();
    const mb3_imp = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, ma3_imp, ma3_frac, implicit_bit });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, mb3_imp, mb3_frac, implicit_bit });
    const ma = [4]u32{ la[0], la[1], la[2], em.allocId() };
    const mb = [4]u32{ lb[0], lb[1], lb[2], em.allocId() };
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, ma[3], ea_nz, ma3_imp, ma3_frac });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, mb[3], eb_nz, mb3_imp, mb3_frac });

    // Order operands so |big| >= |small|
    const ea_gt_eb = em.allocId();
    const ea_eq_eb = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, ea_gt_eb, ea, eb });
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, ea_eq_eb, ea, eb });
    const ma_ge_mb = try emitLimbsGe(em, &ma, &mb);
    const eq_and_ge = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, eq_and_ge, ea_eq_eb, ma_ge_mb });
    const a_ge_b = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, a_ge_b, ea_gt_eb, eq_and_ge });

    var big_m: [4]u32 = undefined;
    for (0..4) |i| {
        big_m[i] = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, big_m[i], a_ge_b, ma[i], mb[i] });
        const sm_i = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, sm_i, a_ge_b, mb[i], ma[i] });
        try em.emitInst(&em.func_body, OpStore, &.{ v_bm[i], sm_i });
    }
    const big_s = em.allocId();
    const big_e = em.allocId();
    const sm_e = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, big_s, a_ge_b, sa, sb });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, big_e, a_ge_b, ea, eb });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, sm_e, a_ge_b, eb, ea });
    const ediff = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, ediff, big_e, sm_e });
    const ediff_big = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, ediff_big, ediff, max_shift });
    const ediff_clamped = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, ediff_clamped, ediff_big, max_shift, ediff });
    try em.emitInst(&em.func_body, OpStore, &.{ v_shift, ediff_clamped });
    const big_e_i32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_i32, big_e_i32, big_e });
    try em.emitInst(&em.func_body, OpStore, &.{ v_exp, big_e_i32 });

    // Alignment loop: shift small mantissa right by ediff_clamped bits
    const sh_hdr = em.allocId();
    const sh_body = em.allocId();
    const sh_cont = em.allocId();
    const sh_merge = em.allocId();
    try em.emitInst(&em.func_body, OpBranch, &.{sh_hdr});
    try em.emitInst(&em.func_body, OpLabel, &.{sh_hdr});
    const sh_rem = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, sh_rem, v_shift });
    const sh_cond = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, sh_cond, sh_rem, zero });
    try em.emitInst(&em.func_body, OpLoopMerge, &.{ sh_merge, sh_cont, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ sh_cond, sh_body, sh_merge });
    try em.emitInst(&em.func_body, OpLabel, &.{sh_body});
    var rcarry = zero;
    var ridx: usize = 4;
    while (ridx > 0) {
        ridx -= 1;
        const mv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, mv, v_bm[ridx] });
        const sr = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, sr, mv, one });
        const cb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, cb, sr, rcarry });
        try em.emitInst(&em.func_body, OpStore, &.{ v_bm[ridx], cb });
        rcarry = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, rcarry, mv, sh31 });
    }
    try em.emitInst(&em.func_body, OpBranch, &.{sh_cont});
    try em.emitInst(&em.func_body, OpLabel, &.{sh_cont});
    const sh_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, sh_dec, sh_rem, one });
    try em.emitInst(&em.func_body, OpStore, &.{ v_shift, sh_dec });
    try em.emitInst(&em.func_body, OpBranch, &.{sh_hdr});

    try em.emitInst(&em.func_body, OpLabel, &.{sh_merge});
    var sm_m: [4]u32 = undefined;
    for (0..4) |i| {
        sm_m[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, sm_m[i], v_bm[i] });
    }

    // Add (same sign) or subtract (opposite sign)
    const same_sign = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, same_sign, sa, sb });
    var add_m: [4]u32 = undefined;
    var sub_m: [4]u32 = undefined;
    var carry = zero;
    var borrow = zero;
    for (0..4) |i| {
        const a1 = em.allocId();
        try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, a1, big_m[i], sm_m[i] });
        const s1 = em.allocId();
        const c1 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s1, a1, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c1, a1, 1 });
        const a2 = em.allocId();
        try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, a2, s1, carry });
        add_m[i] = em.allocId();
        const c2 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, add_m[i], a2, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c2, a2, 1 });
        carry = em.allocId();
        try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, carry, c1, c2 });

        const b1p = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ pair_ty, b1p, big_m[i], sm_m[i] });
        const d1 = em.allocId();
        const b1 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, d1, b1p, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b1, b1p, 1 });
        const b2p = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ pair_ty, b2p, d1, borrow });
        sub_m[i] = em.allocId();
        const b2 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, sub_m[i], b2p, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b2, b2p, 1 });
        borrow = em.allocId();
        try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, borrow, b1, b2 });
    }

    // If add carried into bit 113, shift right by 1 and bump exp.
    const add_ovf_bits = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, add_ovf_bits, add_m[3], bit113 });
    const add_ovf = em.allocId();
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, add_ovf, add_ovf_bits, zero });
    var add_norm: [4]u32 = undefined;
    var add_rc = zero;
    ridx = 4;
    while (ridx > 0) {
        ridx -= 1;
        const sr = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, sr, add_m[ridx], one });
        const cb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, cb, sr, add_rc });
        add_norm[ridx] = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, add_norm[ridx], add_ovf, cb, add_m[ridx] });
        add_rc = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, add_rc, add_m[ridx], sh31 });
    }

    for (0..4) |i| {
        const chosen = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, chosen, same_sign, add_norm[i], sub_m[i] });
        try em.emitInst(&em.func_body, OpStore, &.{ v_res[i], chosen });
    }
    const do_bump = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, do_bump, same_sign, add_ovf });
    const exp_bumped = em.allocId();
    try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_i32, exp_bumped, big_e_i32, i_one });
    const exp_after_add = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_i32, exp_after_add, do_bump, exp_bumped, big_e_i32 });
    try em.emitInst(&em.func_body, OpStore, &.{ v_exp, exp_after_add });
    try em.emitInst(&em.func_body, OpStore, &.{ v_norm_cnt, max_shift });

    // Normalize left while top mantissa is nonzero, bit 112 is 0, and exp > 0.
    const nm_hdr = em.allocId();
    const nm_body = em.allocId();
    const nm_cont = em.allocId();
    const nm_merge = em.allocId();
    try em.emitInst(&em.func_body, OpBranch, &.{nm_hdr});
    try em.emitInst(&em.func_body, OpLabel, &.{nm_hdr});
    const r3_v = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, r3_v, v_res[3] });
    const e_v = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_i32, e_v, v_exp });
    const nc_v = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, nc_v, v_norm_cnt });
    const imp_set = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, imp_set, r3_v, implicit_bit });
    const need_lsh = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, need_lsh, imp_set, zero });
    const e_pos = em.allocId();
    try em.emitInst(&em.func_body, OpSGreaterThan, &.{ em.t_bool, e_pos, e_v, i_zero });
    const nc_pos = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, nc_pos, nc_v, zero });
    const c1 = em.allocId();
    const nm_cond = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, c1, need_lsh, e_pos });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, nm_cond, c1, nc_pos });
    try em.emitInst(&em.func_body, OpLoopMerge, &.{ nm_merge, nm_cont, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ nm_cond, nm_body, nm_merge });
    try em.emitInst(&em.func_body, OpLabel, &.{nm_body});
    var lcarry = zero;
    for (0..4) |i| {
        const rv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, rv, v_res[i] });
        const sl = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, sl, rv, one });
        const cb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, cb, sl, lcarry });
        try em.emitInst(&em.func_body, OpStore, &.{ v_res[i], cb });
        lcarry = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, lcarry, rv, sh31 });
    }
    try em.emitInst(&em.func_body, OpBranch, &.{nm_cont});
    try em.emitInst(&em.func_body, OpLabel, &.{nm_cont});
    const e_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_i32, e_dec, e_v, i_one });
    try em.emitInst(&em.func_body, OpStore, &.{ v_exp, e_dec });
    const nc_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, nc_dec, nc_v, one });
    try em.emitInst(&em.func_body, OpStore, &.{ v_norm_cnt, nc_dec });
    try em.emitInst(&em.func_body, OpBranch, &.{nm_hdr});

    try em.emitInst(&em.func_body, OpLabel, &.{nm_merge});
    var fr: [4]u32 = undefined;
    for (0..4) |i| {
        fr[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, fr[i], v_res[i] });
    }
    const final_e = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_i32, final_e, v_exp });
    const res_zero = try emitLimbsIsZero(em, &fr);
    const is_ovf = em.allocId();
    try em.emitInst(&em.func_body, OpSGreaterThanEqual, &.{ em.t_bool, is_ovf, final_e, i_exp_max });
    const is_udf = em.allocId();
    try em.emitInst(&em.func_body, OpSLessThanEqual, &.{ em.t_bool, is_udf, final_e, i_zero });
    const out_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, out_zero, res_zero, is_udf });
    const fr3_masked = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, fr3_masked, fr[3], mant_hi_mask });
    const fe_u32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_u32, fe_u32, final_e });
    const fe_sh = em.allocId();
    try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, fe_sh, fe_u32, sh16 });
    const w3_tmp = em.allocId();
    const w3_norm = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_tmp, big_s, fe_sh });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_norm, w3_tmp, fr3_masked });
    const w3_inf = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_inf, big_s, exp_inf_shifted });
    const w3_a = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_a, is_ovf, w3_inf, w3_norm });
    const w3_b = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_b, out_zero, zero, w3_a });
    for (0..3) |i| {
        const drop = em.allocId();
        try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, drop, out_zero, is_ovf });
        const fv = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, fv, drop, zero, fr[i] });
        try em.emitInst(&em.func_body, OpStore, &.{ v_res[i], fv });
    }
    try em.emitInst(&em.func_body, OpStore, &.{ v_out_w3, w3_b });
    try em.emitInst(&em.func_body, OpBranch, &.{ret_merge_lbl});

    try em.emitInst(&em.func_body, OpLabel, &.{ret_merge_lbl});
    const o0 = em.allocId();
    const o1 = em.allocId();
    const o2 = em.allocId();
    const o3 = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, o0, v_res[0] });
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, o1, v_res[1] });
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, o2, v_res[2] });
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, o3, v_out_w3 });
    const res = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, res, o0, o1, o2, o3 });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    em.soft_f128_ty = f128_ty;
    em.soft_f128_add_fn = fn_id;
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 subtraction function `(a, b) -> a + (-b)`.
pub fn emitSoftF128SubFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const add_fn = if (em.soft_f128_ty == f128_ty and em.soft_f128_add_fn != 0)
        em.soft_f128_add_fn
    else
        try emitSoftF128AddFunc(em, f128_ty);
    const fn_ty = try em.fnType(f128_ty, &.{ f128_ty, f128_ty });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pb });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const w0 = em.allocId();
    const w1 = em.allocId();
    const w2 = em.allocId();
    const w3 = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w0, pb, 0 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w1, pb, 1 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w2, pb, 2 });
    try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, w3, pb, 3 });
    const sign_mask = try em.constU32(0x80000000);
    const w3_neg = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseXor, &.{ em.t_u32, w3_neg, w3, sign_mask });
    const neg_b = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, neg_b, w0, w1, w2, w3_neg });
    const res = em.allocId();
    try em.emitInst(&em.func_body, OpFunctionCall, &.{ f128_ty, res, add_fn, pa, neg_b });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 multiplication function `(a, b) -> a * b`.
pub fn emitSoftF128MulFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(f128_ty, &.{ f128_ty, f128_ty });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pb });
    const lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{lbl});

    const pair_ty = try em.u32PairType();
    const zero = try em.constU32(0);
    const two = try em.constU32(2);
    const sh15 = try em.constU32(15);
    const sh16 = try em.constU32(16);
    const sh17 = try em.constU32(17);
    const sign_mask = try em.constU32(0x80000000);
    const exp_mask = try em.constU32(0x7FFF);
    const exp_inf_shifted = try em.constU32(0x7FFF0000);
    const mant_hi_mask = try em.constU32(0xFFFF);
    const implicit_bit = try em.constU32(0x10000);
    const qnan_w3 = try em.constU32(0x7FFF8000);
    const i_zero = try em.constI32(0);
    const i_one = try em.constI32(1);
    const i_bias = try em.constI32(16383);
    const i_exp_max = try em.constI32(0x7FFF);

    var la: [4]u32 = undefined;
    var lb: [4]u32 = undefined;
    for (0..4) |i| {
        la[i] = em.allocId();
        lb[i] = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la[i], pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb[i], pb, @intCast(i) });
    }
    const sa = em.allocId();
    const sb = em.allocId();
    const sr = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sa, la[3], sign_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sb, lb[3], sign_mask });
    try em.emitInst(&em.func_body, OpBitwiseXor, &.{ em.t_u32, sr, sa, sb });

    const ea_sh = em.allocId();
    const eb_sh = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, ea_sh, la[3], sh16 });
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, eb_sh, lb[3], sh16 });
    const ea = em.allocId();
    const eb = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ea, ea_sh, exp_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, eb, eb_sh, exp_mask });

    const ma3_frac = em.allocId();
    const mb3_frac = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ma3_frac, la[3], mant_hi_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, mb3_frac, lb[3], mant_hi_mask });

    const ea_nz = em.allocId();
    const eb_nz = em.allocId();
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, ea_nz, ea, zero });
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, eb_nz, eb, zero });
    const ma3_imp = em.allocId();
    const mb3_imp = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, ma3_imp, ma3_frac, implicit_bit });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, mb3_imp, mb3_frac, implicit_bit });
    const ma = [4]u32{ la[0], la[1], la[2], em.allocId() };
    const mb = [4]u32{ lb[0], lb[1], lb[2], em.allocId() };
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, ma[3], ea_nz, ma3_imp, ma3_frac });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, mb[3], eb_nz, mb3_imp, mb3_frac });

    // Schoolbook 4x4 -> 8 limb multiply using OpUMulExtended + OpIAddCarry
    var prod = [8]u32{ zero, zero, zero, zero, zero, zero, zero, zero };
    for (0..4) |i| {
        for (0..4) |j| {
            const p = em.allocId();
            try em.emitInst(&em.func_body, OpUMulExtended, &.{ pair_ty, p, ma[i], mb[j] });
            const lo = em.allocId();
            const hi = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lo, p, 0 });
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, hi, p, 1 });

            const a0 = em.allocId();
            try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, a0, prod[i + j], lo });
            const s0 = em.allocId();
            const c0 = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s0, a0, 0 });
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c0, a0, 1 });
            prod[i + j] = s0;

            const a1 = em.allocId();
            try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, a1, prod[i + j + 1], hi });
            const s1 = em.allocId();
            const c1 = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s1, a1, 0 });
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c1, a1, 1 });
            const a2 = em.allocId();
            try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, a2, s1, c0 });
            const s2 = em.allocId();
            const c2 = em.allocId();
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, s2, a2, 0 });
            try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, c2, a2, 1 });
            prod[i + j + 1] = s2;

            var carry = em.allocId();
            try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, carry, c1, c2 });
            var pos = i + j + 2;
            while (pos < 8) : (pos += 1) {
                const ak = em.allocId();
                try em.emitInst(&em.func_body, OpIAddCarry, &.{ pair_ty, ak, prod[pos], carry });
                const sk = em.allocId();
                const ck = em.allocId();
                try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, sk, ak, 0 });
                try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, ck, ak, 1 });
                prod[pos] = sk;
                carry = ck;
            }
        }
    }

    // Check bit 225 (prod[7] >= 2): shift right by 113 (3*32+17) vs 112 (3*32+16).
    const need_norm = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThanEqual, &.{ em.t_bool, need_norm, prod[7], two });
    var out_m: [4]u32 = undefined;
    for (0..4) |k| {
        const lo16 = em.allocId();
        const hi16 = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, lo16, prod[k + 3], sh16 });
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, hi16, prod[k + 4], sh16 });
        const m112 = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, m112, lo16, hi16 });

        const lo17 = em.allocId();
        const hi15 = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, lo17, prod[k + 3], sh17 });
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, hi15, prod[k + 4], sh15 });
        const m113 = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, m113, lo17, hi15 });

        out_m[k] = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, out_m[k], need_norm, m113, m112 });
    }

    const ea_i32 = em.allocId();
    const eb_i32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_i32, ea_i32, ea });
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_i32, eb_i32, eb });
    const e_sum = em.allocId();
    try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_i32, e_sum, ea_i32, eb_i32 });
    const e_unb = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_i32, e_unb, e_sum, i_bias });
    const e_inc = em.allocId();
    try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_i32, e_inc, e_unb, i_one });
    const e_final = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_i32, e_final, need_norm, e_inc, e_unb });

    // Special value detection
    const a_exp_max = em.allocId();
    const b_exp_max = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, a_exp_max, ea, exp_mask });
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, b_exp_max, eb, exp_mask });
    const a_frac_zero = try emitLimbsIsZero(em, &.{ la[0], la[1], la[2], ma3_frac });
    const b_frac_zero = try emitLimbsIsZero(em, &.{ lb[0], lb[1], lb[2], mb3_frac });
    const a_frac_nz = em.allocId();
    const b_frac_nz = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalNot, &.{ em.t_bool, a_frac_nz, a_frac_zero });
    try em.emitInst(&em.func_body, OpLogicalNot, &.{ em.t_bool, b_frac_nz, b_frac_zero });
    const a_nan = em.allocId();
    const b_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, a_nan, a_exp_max, a_frac_nz });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, b_nan, b_exp_max, b_frac_nz });
    const a_zero = try emitLimbsIsZero(em, &.{ la[0], la[1], la[2], ma3_frac });
    const b_zero = try emitLimbsIsZero(em, &.{ lb[0], lb[1], lb[2], mb3_frac });
    const ea_zero = em.allocId();
    const eb_zero = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, ea_zero, ea, zero });
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, eb_zero, eb, zero });
    const a_is_zero = em.allocId();
    const b_is_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, a_is_zero, ea_zero, a_zero });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, b_is_zero, eb_zero, b_zero });
    const any_inf = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, any_inf, a_exp_max, b_exp_max });
    const any_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, any_zero, a_is_zero, b_is_zero });
    const inf_x_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, inf_x_zero, any_inf, any_zero });
    const any_nan = em.allocId();
    const ret_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, any_nan, a_nan, b_nan });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_nan, any_nan, inf_x_zero });
    const is_ovf = em.allocId();
    try em.emitInst(&em.func_body, OpSGreaterThanEqual, &.{ em.t_bool, is_ovf, e_final, i_exp_max });
    const is_udf = em.allocId();
    try em.emitInst(&em.func_body, OpSLessThanEqual, &.{ em.t_bool, is_udf, e_final, i_zero });
    const ret_inf = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_inf, any_inf, is_ovf });
    const ret_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_zero, any_zero, is_udf });
    const special_clear_mant = em.allocId();
    const tmp_sp = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, tmp_sp, ret_nan, ret_inf });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, special_clear_mant, tmp_sp, ret_zero });

    const out3_masked = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, out3_masked, out_m[3], mant_hi_mask });
    const ef_u32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_u32, ef_u32, e_final });
    const ef_sh = em.allocId();
    try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, ef_sh, ef_u32, sh16 });
    const w3_t = em.allocId();
    const w3_norm = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_t, sr, ef_sh });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_norm, w3_t, out3_masked });
    const w3_inf = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_inf, sr, exp_inf_shifted });
    const w3_1 = em.allocId();
    const w3_2 = em.allocId();
    const w3_final = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_1, ret_zero, sr, w3_norm });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_2, ret_inf, w3_inf, w3_1 });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_final, ret_nan, qnan_w3, w3_2 });

    const r0 = em.allocId();
    const r1 = em.allocId();
    const r2 = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, r0, special_clear_mant, zero, out_m[0] });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, r1, special_clear_mant, zero, out_m[1] });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, r2, special_clear_mant, zero, out_m[2] });
    const res = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, res, r0, r1, r2, w3_final });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

/// Emits a real SPIR-V software IEEE-754 binary128 division function `(a, b) -> a / b`.
pub fn emitSoftF128DivFunc(em: *SpirvEmitter, f128_ty: u32) !u32 {
    const fn_ty = try em.fnType(f128_ty, &.{ f128_ty, f128_ty });
    const fn_id = em.allocId();
    const pa = em.allocId();
    const pb = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ f128_ty, fn_id, 0, fn_ty });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pa });
    try em.emitInst(&em.func_body, OpFunctionParameter, &.{ f128_ty, pb });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});

    const p_u32 = try em.ptrType(em.t_u32);
    var v_rem: [4]u32 = undefined;
    var v_quot: [4]u32 = undefined;
    for (0..4) |i| {
        v_rem[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_rem[i], StorageClassFunction });
        v_quot[i] = em.allocId();
        try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_quot[i], StorageClassFunction });
    }
    const v_rem_hi = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_rem_hi, StorageClassFunction });
    const v_iter = em.allocId();
    try em.emitInst(&em.func_body, OpVariable, &.{ p_u32, v_iter, StorageClassFunction });

    const pair_ty = try em.u32PairType();
    const zero = try em.constU32(0);
    const one = try em.constU32(1);
    const sh16 = try em.constU32(16);
    const sh31 = try em.constU32(31);
    const sign_mask = try em.constU32(0x80000000);
    const exp_mask = try em.constU32(0x7FFF);
    const exp_inf_shifted = try em.constU32(0x7FFF0000);
    const mant_hi_mask = try em.constU32(0xFFFF);
    const implicit_bit = try em.constU32(0x10000);
    const qnan_w3 = try em.constU32(0x7FFF8000);
    const n_iters = try em.constU32(113);
    const i_zero = try em.constI32(0);
    const i_one = try em.constI32(1);
    const i_bias = try em.constI32(16383);
    const i_exp_max = try em.constI32(0x7FFF);

    var la: [4]u32 = undefined;
    var lb: [4]u32 = undefined;
    for (0..4) |i| {
        la[i] = em.allocId();
        lb[i] = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, la[i], pa, @intCast(i) });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, lb[i], pb, @intCast(i) });
    }
    const sa = em.allocId();
    const sb = em.allocId();
    const sr = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sa, la[3], sign_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, sb, lb[3], sign_mask });
    try em.emitInst(&em.func_body, OpBitwiseXor, &.{ em.t_u32, sr, sa, sb });

    const ea_sh = em.allocId();
    const eb_sh = em.allocId();
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, ea_sh, la[3], sh16 });
    try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, eb_sh, lb[3], sh16 });
    const ea = em.allocId();
    const eb = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ea, ea_sh, exp_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, eb, eb_sh, exp_mask });

    const ma3_frac = em.allocId();
    const mb3_frac = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, ma3_frac, la[3], mant_hi_mask });
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, mb3_frac, lb[3], mant_hi_mask });

    const ea_nz = em.allocId();
    const eb_nz = em.allocId();
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, ea_nz, ea, zero });
    try em.emitInst(&em.func_body, OpINotEqual, &.{ em.t_bool, eb_nz, eb, zero });
    const ma3_imp = em.allocId();
    const mb3_imp = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, ma3_imp, ma3_frac, implicit_bit });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, mb3_imp, mb3_frac, implicit_bit });
    const ma = [4]u32{ la[0], la[1], la[2], em.allocId() };
    const mb = [4]u32{ lb[0], lb[1], lb[2], em.allocId() };
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, ma[3], ea_nz, ma3_imp, ma3_frac });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, mb[3], eb_nz, mb3_imp, mb3_frac });

    for (0..4) |i| {
        try em.emitInst(&em.func_body, OpStore, &.{ v_rem[i], ma[i] });
        try em.emitInst(&em.func_body, OpStore, &.{ v_quot[i], zero });
    }
    try em.emitInst(&em.func_body, OpStore, &.{ v_rem_hi, zero });
    try em.emitInst(&em.func_body, OpStore, &.{ v_iter, n_iters });

    const hdr = em.allocId();
    const body = em.allocId();
    const cont = em.allocId();
    const merge = em.allocId();
    try em.emitInst(&em.func_body, OpBranch, &.{hdr});
    try em.emitInst(&em.func_body, OpLabel, &.{hdr});
    const it = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, it, v_iter });
    const cond = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, cond, it, zero });
    try em.emitInst(&em.func_body, OpLoopMerge, &.{ merge, cont, 0 });
    try em.emitInst(&em.func_body, OpBranchConditional, &.{ cond, body, merge });

    try em.emitInst(&em.func_body, OpLabel, &.{body});
    var rc: [4]u32 = undefined;
    for (0..4) |i| {
        rc[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, rc[i], v_rem[i] });
    }
    const rhi = em.allocId();
    try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, rhi, v_rem_hi });
    const rhi_nz = em.allocId();
    try em.emitInst(&em.func_body, OpUGreaterThan, &.{ em.t_bool, rhi_nz, rhi, zero });
    const r_ge_b = try emitLimbsGe(em, &rc, &mb);
    const can_sub = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, can_sub, rhi_nz, r_ge_b });

    var borrow = zero;
    var r_sub: [4]u32 = undefined;
    for (0..4) |i| {
        const p1 = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ pair_ty, p1, rc[i], mb[i] });
        const d1 = em.allocId();
        const b1 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, d1, p1, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b1, p1, 1 });
        const p2 = em.allocId();
        try em.emitInst(&em.func_body, OpISubBorrow, &.{ pair_ty, p2, d1, borrow });
        r_sub[i] = em.allocId();
        const b2 = em.allocId();
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, r_sub[i], p2, 0 });
        try em.emitInst(&em.func_body, OpCompositeExtract, &.{ em.t_u32, b2, p2, 1 });
        borrow = em.allocId();
        try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_u32, borrow, b1, b2 });
    }

    // Shift rem left by 1 after conditional subtract
    var rem_carry = zero;
    for (0..4) |i| {
        const rv = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, rv, can_sub, r_sub[i], rc[i] });
        const sl = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, sl, rv, one });
        const cb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, cb, sl, rem_carry });
        try em.emitInst(&em.func_body, OpStore, &.{ v_rem[i], cb });
        rem_carry = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, rem_carry, rv, sh31 });
    }
    try em.emitInst(&em.func_body, OpStore, &.{ v_rem_hi, rem_carry });

    // Shift quot left by 1 and insert qbit = can_sub
    const qbit = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, qbit, can_sub, one, zero });
    var qcarry = qbit;
    for (0..4) |i| {
        const qv = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, qv, v_quot[i] });
        const sl = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, sl, qv, one });
        const cb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, cb, sl, qcarry });
        try em.emitInst(&em.func_body, OpStore, &.{ v_quot[i], cb });
        qcarry = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, qcarry, qv, sh31 });
    }
    try em.emitInst(&em.func_body, OpBranch, &.{cont});
    try em.emitInst(&em.func_body, OpLabel, &.{cont});
    const it_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_u32, it_dec, it, one });
    try em.emitInst(&em.func_body, OpStore, &.{ v_iter, it_dec });
    try em.emitInst(&em.func_body, OpBranch, &.{hdr});

    try em.emitInst(&em.func_body, OpLabel, &.{merge});
    var q: [4]u32 = undefined;
    for (0..4) |i| {
        q[i] = em.allocId();
        try em.emitInst(&em.func_body, OpLoad, &.{ em.t_u32, q[i], v_quot[i] });
    }
    const imp_check = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, imp_check, q[3], implicit_bit });
    const need_lsh = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, need_lsh, imp_check, zero });
    var q_norm: [4]u32 = undefined;
    var qc = zero;
    for (0..4) |i| {
        const sl = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, sl, q[i], one });
        const cb = em.allocId();
        try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, cb, sl, qc });
        q_norm[i] = em.allocId();
        try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, q_norm[i], need_lsh, cb, q[i] });
        qc = em.allocId();
        try em.emitInst(&em.func_body, OpShiftRightLogical, &.{ em.t_u32, qc, q[i], sh31 });
    }

    const ea_i32 = em.allocId();
    const eb_i32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_i32, ea_i32, ea });
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_i32, eb_i32, eb });
    const e_diff = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_i32, e_diff, ea_i32, eb_i32 });
    const e_biased = em.allocId();
    try em.emitInst(&em.func_body, OpIAdd, &.{ em.t_i32, e_biased, e_diff, i_bias });
    const e_dec = em.allocId();
    try em.emitInst(&em.func_body, OpISub, &.{ em.t_i32, e_dec, e_biased, i_one });
    const e_final = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_i32, e_final, need_lsh, e_dec, e_biased });

    // Special cases
    const a_exp_max = em.allocId();
    const b_exp_max = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, a_exp_max, ea, exp_mask });
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, b_exp_max, eb, exp_mask });
    const a_frac_zero = try emitLimbsIsZero(em, &.{ la[0], la[1], la[2], ma3_frac });
    const b_frac_zero = try emitLimbsIsZero(em, &.{ lb[0], lb[1], lb[2], mb3_frac });
    const a_frac_nz = em.allocId();
    const b_frac_nz = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalNot, &.{ em.t_bool, a_frac_nz, a_frac_zero });
    try em.emitInst(&em.func_body, OpLogicalNot, &.{ em.t_bool, b_frac_nz, b_frac_zero });
    const a_nan = em.allocId();
    const b_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, a_nan, a_exp_max, a_frac_nz });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, b_nan, b_exp_max, b_frac_nz });
    const ea_zero = em.allocId();
    const eb_zero = em.allocId();
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, ea_zero, ea, zero });
    try em.emitInst(&em.func_body, OpIEqual, &.{ em.t_bool, eb_zero, eb, zero });
    const a_is_zero = em.allocId();
    const b_is_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, a_is_zero, ea_zero, a_frac_zero });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, b_is_zero, eb_zero, b_frac_zero });
    const zero_div_zero = em.allocId();
    const inf_div_inf = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, zero_div_zero, a_is_zero, b_is_zero });
    try em.emitInst(&em.func_body, OpLogicalAnd, &.{ em.t_bool, inf_div_inf, a_exp_max, b_exp_max });
    const n1 = em.allocId();
    const n2 = em.allocId();
    const ret_nan = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, n1, a_nan, b_nan });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, n2, zero_div_zero, inf_div_inf });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_nan, n1, n2 });
    const is_ovf = em.allocId();
    const is_udf = em.allocId();
    try em.emitInst(&em.func_body, OpSGreaterThanEqual, &.{ em.t_bool, is_ovf, e_final, i_exp_max });
    try em.emitInst(&em.func_body, OpSLessThanEqual, &.{ em.t_bool, is_udf, e_final, i_zero });
    const inf_t = em.allocId();
    const ret_inf = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, inf_t, a_exp_max, b_is_zero });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_inf, inf_t, is_ovf });
    const z_t = em.allocId();
    const ret_zero = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, z_t, a_is_zero, b_exp_max });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, ret_zero, z_t, is_udf });
    const sp_t = em.allocId();
    const sp_clear = em.allocId();
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, sp_t, ret_nan, ret_inf });
    try em.emitInst(&em.func_body, OpLogicalOr, &.{ em.t_bool, sp_clear, sp_t, ret_zero });

    const q3_m = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, q3_m, q_norm[3], mant_hi_mask });
    const ef_u32 = em.allocId();
    try em.emitInst(&em.func_body, OpBitcast, &.{ em.t_u32, ef_u32, e_final });
    const ef_sh = em.allocId();
    try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_u32, ef_sh, ef_u32, sh16 });
    const w3_t = em.allocId();
    const w3_norm = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_t, sr, ef_sh });
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_norm, w3_t, q3_m });
    const w3_inf = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseOr, &.{ em.t_u32, w3_inf, sr, exp_inf_shifted });
    const w3_1 = em.allocId();
    const w3_2 = em.allocId();
    const w3_final = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_1, ret_zero, sr, w3_norm });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_2, ret_inf, w3_inf, w3_1 });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, w3_final, ret_nan, qnan_w3, w3_2 });

    const r0 = em.allocId();
    const r1 = em.allocId();
    const r2 = em.allocId();
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, r0, sp_clear, zero, q_norm[0] });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, r1, sp_clear, zero, q_norm[1] });
    try em.emitInst(&em.func_body, OpSelect, &.{ em.t_u32, r2, sp_clear, zero, q_norm[2] });
    const res = em.allocId();
    try em.emitInst(&em.func_body, OpCompositeConstruct, &.{ f128_ty, res, r0, r1, r2, w3_final });
    try em.emitInst(&em.func_body, OpReturnValue, &.{res});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    return fn_id;
}

const TypedSpirvCtx = struct {
    const types_mod = @import("types.zig");
    const sema_mod = @import("sema.zig");

    em: *SpirvEmitter,
    ts: *const types_mod.TypeStore,
    typed_mod: *const sema_mod.TypedModule,
    f128_ty: u32 = 0,
    f128_add_fn: u32 = 0,
    f128_sub_fn: u32 = 0,
    f128_mul_fn: u32 = 0,
    f128_div_fn: u32 = 0,
    f128_neg_fn: u32 = 0,
    f128_abs_fn: u32 = 0,
    f128_eq_fn: u32 = 0,
    f128_lt_fn: u32 = 0,
    f128_from_f32_fn: u32 = 0,
    wide_ty: u32 = 0,
    wide_limbs: u32 = 0,
    wide_add_fn: u32 = 0,
    wide_sub_fn: u32 = 0,
    wide_mul_fn: u32 = 0,
    wide_div_fn: u32 = 0,
    wide_rem_fn: u32 = 0,
    wide_shl_fn: u32 = 0,
    wide_shr_fn: u32 = 0,
    proc_ids: std.AutoHashMapUnmanaged(sema_mod.ProcId, u32) = .empty,
    slot_vars: std.AutoHashMapUnmanaged(sema_mod.SlotId, SpirvVal) = .empty,
    fn_vars: std.ArrayListUnmanaged(u32) = .empty,
    fn_body: std.ArrayListUnmanaged(u32) = .empty,
    fn_ret_ty: u32 = 0,
    fn_is_void: bool = true,
    loop_merge_lbl: u32 = 0,
    loop_cont_lbl: u32 = 0,
    block_terminated: bool = false,

    fn mapType(self: *TypedSpirvCtx, tid: types_mod.TypeId) u32 {
        if (tid >= self.ts.types.items.len) return self.em.t_i32;
        return switch (self.ts.types.items[tid].kind) {
            .unit => self.em.t_void,
            .bool => self.em.t_bool,
            .sint => |bits| if (bits <= 32) self.em.t_i32 else if (bits > 64 and self.wide_ty != 0) self.wide_ty else self.em.t_i32,
            .uint => |bits| if (bits <= 32) self.em.t_u32 else if (bits > 64 and self.wide_ty != 0) self.wide_ty else self.em.t_u32,
            .float => |bits| if (bits == 128 and self.f128_ty != 0) self.f128_ty else self.em.t_f32,
            else => self.em.t_i32,
        };
    }

    fn isFloatType(self: *TypedSpirvCtx, tid: types_mod.TypeId) bool {
        if (tid >= self.ts.types.items.len) return false;
        return self.ts.types.items[tid].kind == .float;
    }

    fn isUintType(self: *TypedSpirvCtx, tid: types_mod.TypeId) bool {
        if (tid >= self.ts.types.items.len) return false;
        return self.ts.types.items[tid].kind == .uint;
    }

    fn isBoolType(self: *TypedSpirvCtx, tid: types_mod.TypeId) bool {
        if (tid >= self.ts.types.items.len) return false;
        return self.ts.types.items[tid].kind == .bool;
    }

    fn zeroVal(self: *TypedSpirvCtx, spv_ty: u32, tid: types_mod.TypeId) !SpirvVal {
        const em = self.em;
        if (spv_ty == em.t_bool) return .{ .id = try em.constBool(false), .type_id = em.t_bool, .is_bool = true };
        if (spv_ty == em.t_f32) return .{ .id = try em.constF32(0.0), .type_id = em.t_f32, .is_float = true };
        if (spv_ty == em.t_u32) return .{ .id = try em.constU32(0), .type_id = em.t_u32, .is_uint = true };
        if (spv_ty == em.t_i32) return .{ .id = try em.constI32(0), .type_id = em.t_i32 };
        if (self.f128_ty != 0 and spv_ty == self.f128_ty) {
            const z = try em.constU32(0);
            const cid = em.allocId();
            try em.emitInst(&self.fn_body, OpCompositeConstruct, &.{ spv_ty, cid, z, z, z, z });
            return .{ .id = cid, .type_id = spv_ty, .is_float = true };
        }
        if (self.wide_ty != 0 and spv_ty == self.wide_ty) {
            const z = try em.constU32(0);
            const ops = try em.allocator.alloc(u32, 2 + self.wide_limbs);
            const cid = em.allocId();
            ops[0] = spv_ty;
            ops[1] = cid;
            for (0..self.wide_limbs) |i| ops[2 + i] = z;
            try em.emitInst(&self.fn_body, OpCompositeConstruct, ops);
            return .{ .id = cid, .type_id = spv_ty, .is_uint = self.isUintType(tid) };
        }
        return .{ .id = try em.constI32(0), .type_id = em.t_i32 };
    }

    fn allocLocalVar(self: *TypedSpirvCtx, spv_ty: u32, tid: types_mod.TypeId) !SpirvVal {
        const pt = try self.em.ptrType(spv_ty);
        const vid = self.em.allocId();
        try self.em.emitInst(&self.fn_vars, OpVariable, &.{ pt, vid, StorageClassFunction });
        return .{
            .id = vid,
            .type_id = spv_ty,
            .is_float = self.isFloatType(tid),
            .is_bool = self.isBoolType(tid),
            .is_uint = self.isUintType(tid),
        };
    }

    fn ensureSlot(self: *TypedSpirvCtx, slot: sema_mod.SlotId, tid: types_mod.TypeId) !SpirvVal {
        if (self.slot_vars.get(slot)) |v| return v;
        const spv_ty = self.mapType(tid);
        const v = try self.allocLocalVar(if (spv_ty == self.em.t_void) self.em.t_i32 else spv_ty, tid);
        try self.slot_vars.put(self.em.allocator, slot, v);
        return v;
    }

    fn coerceVal(self: *TypedSpirvCtx, v: SpirvVal, target_spv: u32, target_tid: types_mod.TypeId) !SpirvVal {
        if (v.type_id == target_spv or target_spv == self.em.t_void) return v;
        const em = self.em;
        if (self.f128_ty != 0 and target_spv == self.f128_ty and v.type_id == em.t_f32 and self.f128_from_f32_fn != 0) {
            const id = em.allocId();
            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ target_spv, id, self.f128_from_f32_fn, v.id });
            return .{ .id = id, .type_id = target_spv, .is_float = true };
        }
        if (target_spv == em.t_f32 and v.type_id == em.t_i32) {
            const id = em.allocId();
            try em.emitInst(&self.fn_body, OpConvertSToF, &.{ em.t_f32, id, v.id });
            return .{ .id = id, .type_id = em.t_f32, .is_float = true };
        }
        if (target_spv == em.t_f32 and v.type_id == em.t_u32) {
            const id = em.allocId();
            try em.emitInst(&self.fn_body, OpConvertUToF, &.{ em.t_f32, id, v.id });
            return .{ .id = id, .type_id = em.t_f32, .is_float = true };
        }
        if (target_spv == em.t_i32 and v.type_id == em.t_f32) {
            const id = em.allocId();
            try em.emitInst(&self.fn_body, OpConvertFToS, &.{ em.t_i32, id, v.id });
            return .{ .id = id, .type_id = em.t_i32 };
        }
        if (target_spv == em.t_u32 and v.type_id == em.t_f32) {
            const id = em.allocId();
            try em.emitInst(&self.fn_body, OpConvertFToU, &.{ em.t_u32, id, v.id });
            return .{ .id = id, .type_id = em.t_u32, .is_uint = true };
        }
        if ((target_spv == em.t_u32 and v.type_id == em.t_i32) or (target_spv == em.t_i32 and v.type_id == em.t_u32)) {
            const id = em.allocId();
            try em.emitInst(&self.fn_body, OpBitcast, &.{ target_spv, id, v.id });
            return .{ .id = id, .type_id = target_spv, .is_uint = target_spv == em.t_u32 };
        }
        return self.zeroVal(target_spv, target_tid);
    }

    fn emitExpr(self: *TypedSpirvCtx, expr: *const sema_mod.TypedExpr) error{OutOfMemory}!?SpirvVal {
        if (self.block_terminated) return null;
        const em = self.em;
        switch (expr.kind) {
            .unit => return null,
            .bool_lit => |b| return .{ .id = try em.constBool(b), .type_id = em.t_bool, .is_bool = true },
            .int_lit => |iv| {
                const spv_ty = self.mapType(expr.ty);
                if (self.wide_ty != 0 and spv_ty == self.wide_ty) {
                    const ops = try em.allocator.alloc(u32, 2 + self.wide_limbs);
                    const cid = em.allocId();
                    ops[0] = spv_ty;
                    ops[1] = cid;
                    const uv: u128 = @bitCast(iv);
                    for (0..self.wide_limbs) |i| {
                        const word: u32 = if (i < 4) @truncate(uv >> @intCast(i * 32)) else 0;
                        ops[2 + i] = try em.constU32(word);
                    }
                    try em.emitInst(&self.fn_body, OpCompositeConstruct, ops);
                    return .{ .id = cid, .type_id = spv_ty, .is_uint = self.isUintType(expr.ty) };
                }
                if (spv_ty == em.t_u32) {
                    const uv: u32 = @truncate(@as(u128, @bitCast(iv)));
                    return .{ .id = try em.constU32(uv), .type_id = em.t_u32, .is_uint = true };
                }
                if (spv_ty == em.t_f32) {
                    return .{ .id = try em.constF32(@floatFromInt(iv)), .type_id = em.t_f32, .is_float = true };
                }
                const sv: i32 = @truncate(iv);
                return .{ .id = try em.constI32(sv), .type_id = em.t_i32 };
            },
            .float_lit => |fv| {
                const spv_ty = self.mapType(expr.ty);
                const f32_id = try em.constF32(@floatCast(fv));
                if (self.f128_ty != 0 and spv_ty == self.f128_ty and self.f128_from_f32_fn != 0) {
                    const cid = em.allocId();
                    try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.f128_ty, cid, self.f128_from_f32_fn, f32_id });
                    return .{ .id = cid, .type_id = self.f128_ty, .is_float = true };
                }
                return .{ .id = f32_id, .type_id = em.t_f32, .is_float = true };
            },
            .slot_ref => |sr| {
                const v = try self.ensureSlot(sr.slot, expr.ty);
                const lid = em.allocId();
                try em.emitInst(&self.fn_body, OpLoad, &.{ v.type_id, lid, v.id });
                return .{ .id = lid, .type_id = v.type_id, .is_float = v.is_float, .is_bool = v.is_bool, .is_uint = v.is_uint };
            },
            .decl => |d| {
                const val_tid = if (d.value) |ve| ve.ty else expr.ty;
                const slot_var = try self.ensureSlot(d.slot, val_tid);
                if (d.value) |ve| {
                    if (try self.emitExpr(ve)) |rv| {
                        const coerced = try self.coerceVal(rv, slot_var.type_id, val_tid);
                        if (!self.block_terminated) {
                            try em.emitInst(&self.fn_body, OpStore, &.{ slot_var.id, coerced.id });
                        }
                    }
                }
                return null;
            },
            .assign => |a| {
                const rv_opt = try self.emitExpr(a.value);
                if (self.block_terminated) return null;
                switch (a.target) {
                    .slot => |sid| {
                        const slot_var = try self.ensureSlot(sid, a.value.ty);
                        if (rv_opt) |rv| {
                            const coerced = try self.coerceVal(rv, slot_var.type_id, a.value.ty);
                            try em.emitInst(&self.fn_body, OpStore, &.{ slot_var.id, coerced.id });
                        }
                    },
                    else => {},
                }
                return null;
            },
            .block => |items| {
                var last: ?SpirvVal = null;
                for (items) |it| {
                    if (self.block_terminated) break;
                    last = try self.emitExpr(it);
                }
                return last;
            },
            .unary => |u| {
                const opv = (try self.emitExpr(u.operand)) orelse return null;
                if (self.block_terminated) return null;
                const id = em.allocId();
                switch (u.op) {
                    .neg => {
                        if (self.f128_ty != 0 and opv.type_id == self.f128_ty and self.f128_neg_fn != 0) {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.f128_ty, id, self.f128_neg_fn, opv.id });
                            return .{ .id = id, .type_id = self.f128_ty, .is_float = true };
                        }
                        if (self.wide_ty != 0 and opv.type_id == self.wide_ty and self.wide_sub_fn != 0) {
                            const ops = try em.allocator.alloc(u32, 2 + self.wide_limbs);
                            const zero_id = em.allocId();
                            ops[0] = self.wide_ty;
                            ops[1] = zero_id;
                            const z32 = try em.constU32(0);
                            for (0..self.wide_limbs) |i| {
                                ops[2 + i] = z32;
                            }
                            try em.emitInst(&self.fn_body, OpCompositeConstruct, ops);
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.wide_ty, id, self.wide_sub_fn, zero_id, opv.id });
                            return .{ .id = id, .type_id = self.wide_ty, .is_uint = opv.is_uint };
                        }
                        try em.emitInst(&self.fn_body, if (opv.is_float) OpFNegate else OpSNegate, &.{ opv.type_id, id, opv.id });
                        return .{ .id = id, .type_id = opv.type_id, .is_float = opv.is_float, .is_uint = opv.is_uint };
                    },
                    .not => {
                        if (opv.type_id == em.t_bool) {
                            try em.emitInst(&self.fn_body, OpLogicalNot, &.{ em.t_bool, id, opv.id });
                            return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                        }
                        try em.emitInst(&self.fn_body, OpNot, &.{ opv.type_id, id, opv.id });
                        return .{ .id = id, .type_id = opv.type_id, .is_uint = opv.is_uint };
                    },
                    .pos => return opv,
                }
            },
            .binary => |b| {
                const lv = (try self.emitExpr(b.left)) orelse return null;
                const rv = (try self.emitExpr(b.right)) orelse return null;
                if (self.block_terminated) return null;
                const id = em.allocId();
                const is_f128 = self.f128_ty != 0 and lv.type_id == self.f128_ty;
                const is_wide = self.wide_ty != 0 and lv.type_id == self.wide_ty;
                if (is_f128) {
                    switch (b.op) {
                        .add => {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.f128_ty, id, self.f128_add_fn, lv.id, rv.id });
                            return .{ .id = id, .type_id = self.f128_ty, .is_float = true };
                        },
                        .sub => {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.f128_ty, id, self.f128_sub_fn, lv.id, rv.id });
                            return .{ .id = id, .type_id = self.f128_ty, .is_float = true };
                        },
                        .mul => {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.f128_ty, id, self.f128_mul_fn, lv.id, rv.id });
                            return .{ .id = id, .type_id = self.f128_ty, .is_float = true };
                        },
                        .div => {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.f128_ty, id, self.f128_div_fn, lv.id, rv.id });
                            return .{ .id = id, .type_id = self.f128_ty, .is_float = true };
                        },
                        .eq => {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ em.t_bool, id, self.f128_eq_fn, lv.id, rv.id });
                            return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                        },
                        .lt => {
                            try em.emitInst(&self.fn_body, OpFunctionCall, &.{ em.t_bool, id, self.f128_lt_fn, lv.id, rv.id });
                            return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                        },
                        else => return lv,
                    }
                }
                if (is_wide) {
                    const helper: u32 = switch (b.op) {
                        .add => self.wide_add_fn,
                        .sub => self.wide_sub_fn,
                        .mul => self.wide_mul_fn,
                        .div => self.wide_div_fn,
                        .mod => self.wide_rem_fn,
                        else => 0,
                    };
                    if (helper != 0) {
                        try em.emitInst(&self.fn_body, OpFunctionCall, &.{ self.wide_ty, id, helper, lv.id, rv.id });
                        return .{ .id = id, .type_id = self.wide_ty, .is_uint = lv.is_uint };
                    }
                    return lv;
                }
                const rhs = if (rv.type_id == lv.type_id) rv else try self.coerceVal(rv, lv.type_id, b.left.ty);
                const is_f = lv.is_float;
                const is_u = lv.is_uint;
                const is_b = lv.is_bool;
                switch (b.op) {
                    .add => {
                        try em.emitInst(&self.fn_body, if (is_f) OpFAdd else OpIAdd, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_float = is_f, .is_uint = is_u };
                    },
                    .sub => {
                        try em.emitInst(&self.fn_body, if (is_f) OpFSub else OpISub, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_float = is_f, .is_uint = is_u };
                    },
                    .mul => {
                        try em.emitInst(&self.fn_body, if (is_f) OpFMul else OpIMul, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_float = is_f, .is_uint = is_u };
                    },
                    .div => {
                        const op: u16 = if (is_f) OpFDiv else if (is_u) OpUDiv else OpSDiv;
                        try em.emitInst(&self.fn_body, op, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_float = is_f, .is_uint = is_u };
                    },
                    .mod => {
                        const op: u16 = if (is_f) OpFRem else if (is_u) OpUMod else OpSRem;
                        try em.emitInst(&self.fn_body, op, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_float = is_f, .is_uint = is_u };
                    },
                    .@"and" => {
                        try em.emitInst(&self.fn_body, if (is_b) OpLogicalAnd else OpBitwiseAnd, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_bool = is_b, .is_uint = is_u };
                    },
                    .@"or" => {
                        try em.emitInst(&self.fn_body, if (is_b) OpLogicalOr else OpBitwiseOr, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_bool = is_b, .is_uint = is_u };
                    },
                    .xor => {
                        try em.emitInst(&self.fn_body, OpBitwiseXor, &.{ lv.type_id, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = lv.type_id, .is_uint = is_u };
                    },
                    .eq => {
                        const op: u16 = if (is_f) OpFOrdEqual else if (is_b) OpLogicalEqual else OpIEqual;
                        try em.emitInst(&self.fn_body, op, &.{ em.t_bool, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                    },
                    .neq => {
                        const op: u16 = if (is_f) OpFOrdNotEqual else if (is_b) OpLogicalNotEqual else OpINotEqual;
                        try em.emitInst(&self.fn_body, op, &.{ em.t_bool, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                    },
                    .lt => {
                        const op: u16 = if (is_f) OpFOrdLessThan else if (is_u) OpULessThan else OpSLessThan;
                        try em.emitInst(&self.fn_body, op, &.{ em.t_bool, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                    },
                    .lte => {
                        const op: u16 = if (is_f) OpFOrdLessThanEqual else if (is_u) OpULessThanEqual else OpSLessThanEqual;
                        try em.emitInst(&self.fn_body, op, &.{ em.t_bool, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                    },
                    .gt => {
                        const op: u16 = if (is_f) OpFOrdGreaterThan else if (is_u) OpUGreaterThan else OpSGreaterThan;
                        try em.emitInst(&self.fn_body, op, &.{ em.t_bool, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                    },
                    .gte => {
                        const op: u16 = if (is_f) OpFOrdGreaterThanEqual else if (is_u) OpUGreaterThanEqual else OpSGreaterThanEqual;
                        try em.emitInst(&self.fn_body, op, &.{ em.t_bool, id, lv.id, rhs.id });
                        return .{ .id = id, .type_id = em.t_bool, .is_bool = true };
                    },
                }
            },
            .cast => |c| {
                const v = (try self.emitExpr(c.expr)) orelse return null;
                if (self.block_terminated) return null;
                return try self.coerceVal(v, self.mapType(expr.ty), expr.ty);
            },
            .if_expr => |ie| {
                const cond_opt = try self.emitExpr(ie.cond);
                if (self.block_terminated) return null;
                const cond_id = if (cond_opt) |cv| blk: {
                    if (cv.type_id == em.t_bool) break :blk cv.id;
                    const zero = try self.zeroVal(cv.type_id, ie.cond.ty);
                    const b_id = em.allocId();
                    try em.emitInst(&self.fn_body, OpINotEqual, &.{ em.t_bool, b_id, cv.id, zero.id });
                    break :blk b_id;
                } else try em.constBool(true);

                const res_ty = self.mapType(expr.ty);
                const has_val = res_ty != em.t_void and ie.else_branch != null;
                const res_var: ?SpirvVal = if (has_val) try self.allocLocalVar(res_ty, expr.ty) else null;

                const then_lbl = em.allocId();
                const else_lbl = em.allocId();
                const merge_lbl = em.allocId();
                try em.emitInst(&self.fn_body, OpSelectionMerge, &.{ merge_lbl, 0 });
                try em.emitInst(&self.fn_body, OpBranchConditional, &.{ cond_id, then_lbl, if (ie.else_branch != null) else_lbl else merge_lbl });

                try em.emitInst(&self.fn_body, OpLabel, &.{then_lbl});
                self.block_terminated = false;
                const tv = try self.emitExpr(ie.then_branch);
                if (!self.block_terminated) {
                    if (res_var) |rv| {
                        if (tv) |tval| {
                            const cv = try self.coerceVal(tval, rv.type_id, expr.ty);
                            try em.emitInst(&self.fn_body, OpStore, &.{ rv.id, cv.id });
                        }
                    }
                    try em.emitInst(&self.fn_body, OpBranch, &.{merge_lbl});
                }

                if (ie.else_branch) |eb| {
                    try em.emitInst(&self.fn_body, OpLabel, &.{else_lbl});
                    self.block_terminated = false;
                    const ev = try self.emitExpr(eb);
                    if (!self.block_terminated) {
                        if (res_var) |rv| {
                            if (ev) |eval| {
                                const cv = try self.coerceVal(eval, rv.type_id, expr.ty);
                                try em.emitInst(&self.fn_body, OpStore, &.{ rv.id, cv.id });
                            }
                        }
                        try em.emitInst(&self.fn_body, OpBranch, &.{merge_lbl});
                    }
                }

                try em.emitInst(&self.fn_body, OpLabel, &.{merge_lbl});
                self.block_terminated = false;
                if (res_var) |rv| {
                    const lid = em.allocId();
                    try em.emitInst(&self.fn_body, OpLoad, &.{ rv.type_id, lid, rv.id });
                    return .{ .id = lid, .type_id = rv.type_id, .is_float = rv.is_float, .is_bool = rv.is_bool, .is_uint = rv.is_uint };
                }
                return null;
            },
            .loop_expr => |body| {
                const prev_merge = self.loop_merge_lbl;
                const prev_cont = self.loop_cont_lbl;
                const hdr_lbl = em.allocId();
                const body_lbl = em.allocId();
                const cont_lbl = em.allocId();
                const merge_lbl = em.allocId();
                self.loop_merge_lbl = merge_lbl;
                self.loop_cont_lbl = cont_lbl;

                try em.emitInst(&self.fn_body, OpBranch, &.{hdr_lbl});
                try em.emitInst(&self.fn_body, OpLabel, &.{hdr_lbl});
                try em.emitInst(&self.fn_body, OpLoopMerge, &.{ merge_lbl, cont_lbl, 0 });
                try em.emitInst(&self.fn_body, OpBranch, &.{body_lbl});

                try em.emitInst(&self.fn_body, OpLabel, &.{body_lbl});
                self.block_terminated = false;
                _ = try self.emitExpr(body);
                if (!self.block_terminated) {
                    try em.emitInst(&self.fn_body, OpBranch, &.{cont_lbl});
                }

                try em.emitInst(&self.fn_body, OpLabel, &.{cont_lbl});
                try em.emitInst(&self.fn_body, OpBranch, &.{hdr_lbl});

                try em.emitInst(&self.fn_body, OpLabel, &.{merge_lbl});
                self.block_terminated = false;
                self.loop_merge_lbl = prev_merge;
                self.loop_cont_lbl = prev_cont;
                return null;
            },
            .brk => {
                if (self.loop_merge_lbl != 0) {
                    try em.emitInst(&self.fn_body, OpBranch, &.{self.loop_merge_lbl});
                    self.block_terminated = true;
                }
                return null;
            },
            .cont => {
                if (self.loop_cont_lbl != 0) {
                    try em.emitInst(&self.fn_body, OpBranch, &.{self.loop_cont_lbl});
                    self.block_terminated = true;
                }
                return null;
            },
            .ret => |vals| {
                if (!self.fn_is_void and vals.len > 0) {
                    if (try self.emitExpr(vals[0])) |rv| {
                        const cv = try self.coerceVal(rv, self.fn_ret_ty, vals[0].ty);
                        if (!self.block_terminated) {
                            try em.emitInst(&self.fn_body, OpReturnValue, &.{cv.id});
                            self.block_terminated = true;
                        }
                        return null;
                    }
                }
                if (!self.block_terminated) {
                    if (self.fn_is_void) {
                        try em.emitInst(&self.fn_body, OpReturn, &.{});
                    } else {
                        const z = try self.zeroVal(self.fn_ret_ty, 0);
                        try em.emitInst(&self.fn_body, OpReturnValue, &.{z.id});
                    }
                    self.block_terminated = true;
                }
                return null;
            },
            .call => |c| {
                var arg_ids: std.ArrayListUnmanaged(u32) = .empty;
                for (c.args) |a| {
                    if (try self.emitExpr(a)) |av| {
                        try arg_ids.append(em.allocator, av.id);
                    }
                }
                if (self.block_terminated) return null;
                if (c.resolved_proc) |pid| {
                    if (self.proc_ids.get(pid)) |fn_id| {
                        const ret_ty = self.mapType(expr.ty);
                        if (ret_ty == em.t_void) {
                            const ops = try em.allocator.alloc(u32, 3 + arg_ids.items.len);
                            const rid = em.allocId();
                            ops[0] = em.t_void;
                            ops[1] = rid;
                            ops[2] = fn_id;
                            @memcpy(ops[3..], arg_ids.items);
                            try em.emitInst(&self.fn_body, OpFunctionCall, ops);
                            return null;
                        } else {
                            const ops = try em.allocator.alloc(u32, 3 + arg_ids.items.len);
                            const rid = em.allocId();
                            ops[0] = ret_ty;
                            ops[1] = rid;
                            ops[2] = fn_id;
                            @memcpy(ops[3..], arg_ids.items);
                            try em.emitInst(&self.fn_body, OpFunctionCall, ops);
                            return .{ .id = rid, .type_id = ret_ty, .is_float = self.isFloatType(expr.ty), .is_bool = self.isBoolType(expr.ty), .is_uint = self.isUintType(expr.ty) };
                        }
                    }
                }
                // Builtin GLSL.std.450 math call by identifier
                if (c.callee.kind == .slot_ref and em.glsl_ext_id != 0 and arg_ids.items.len > 0) {
                    const ret_ty = self.mapType(expr.ty);
                    if (ret_ty != em.t_void) return try self.zeroVal(ret_ty, expr.ty);
                }
                return null;
            },
            else => return null,
        }
    }
};

/// Lowers a typed `sema.TypedModule` directly to a SPIR-V 1.3 binary, emitting
/// numeric parity helpers for any wide integer (`>32`-bit) or `f128` types used,
/// and lowering shader procedure bodies to valid structured SPIR-V 1.3.
pub fn compileTypedToSpirv(
    allocator: std.mem.Allocator,
    ts: *const @import("types.zig").TypeStore,
    typed_mod: *const @import("sema.zig").TypedModule,
    stage: Stage,
    entry_name: []const u8,
) ![]u8 {
    var em: SpirvEmitter = .{ .allocator = allocator };
    try em.initCoreTypes();

    var ctx: TypedSpirvCtx = .{
        .em = &em,
        .ts = ts,
        .typed_mod = typed_mod,
    };

    // Emit numeric parity types/helpers for wide ints & f128 referenced in the typed module.
    for (ts.types.items) |t| {
        switch (t.kind) {
            .float => |bits| if (bits == 128 and ctx.f128_ty == 0) {
                const f128_ty = try emitWideOrSoftFloatType(&em, numericLayoutForSpirv(true, false, 128));
                ctx.f128_ty = f128_ty;
                ctx.f128_neg_fn = try emitSoftF128NegFunc(&em, f128_ty);
                ctx.f128_abs_fn = try emitSoftF128AbsFunc(&em, f128_ty);
                ctx.f128_eq_fn = try emitSoftF128EqFunc(&em, f128_ty);
                ctx.f128_lt_fn = try emitSoftF128CmpLtFunc(&em, f128_ty);
                ctx.f128_from_f32_fn = try emitSoftF128FromF32Func(&em, f128_ty);
                ctx.f128_add_fn = try emitSoftF128AddFunc(&em, f128_ty);
                ctx.f128_sub_fn = try emitSoftF128SubFunc(&em, f128_ty);
                ctx.f128_mul_fn = try emitSoftF128MulFunc(&em, f128_ty);
                ctx.f128_div_fn = try emitSoftF128DivFunc(&em, f128_ty);
            },
            .uint, .sint => |bits| if (bits > 64 and ctx.wide_ty == 0) {
                const layout = numericLayoutForSpirv(false, false, bits);
                const wty = try emitWideOrSoftFloatType(&em, layout);
                ctx.wide_ty = wty;
                ctx.wide_limbs = layout.limb_struct.limb_count;
                ctx.wide_add_fn = try emitWideIntAddFunc(&em, wty, ctx.wide_limbs);
                ctx.wide_sub_fn = try emitWideIntSubFunc(&em, wty, ctx.wide_limbs);
                ctx.wide_mul_fn = try emitWideIntMulFunc(&em, wty, ctx.wide_limbs);
                _ = try emitWideIntShl1Func(&em, wty, ctx.wide_limbs);
                _ = try emitWideIntShr1Func(&em, wty, ctx.wide_limbs);
                ctx.wide_shl_fn = try emitWideIntShlFunc(&em, wty, ctx.wide_limbs);
                ctx.wide_shr_fn = try emitWideIntShrFunc(&em, wty, ctx.wide_limbs);
                ctx.wide_div_fn = try emitWideIntDivFunc(&em, wty, ctx.wide_limbs);
                ctx.wide_rem_fn = try emitWideIntRemFunc(&em, wty, ctx.wide_limbs);
            },
            else => {},
        }
    }

    // Pre-allocate SPIR-V function IDs for all procedures so calls resolve cleanly.
    var entry_id: u32 = 0;
    for (typed_mod.procs.items) |tp| {
        const fid = em.allocId();
        try ctx.proc_ids.put(allocator, tp.id, fid);
        if (std.mem.eql(u8, tp.name, entry_name)) entry_id = fid;
    }

    // Emit all typed procedures.
    for (typed_mod.procs.items) |tp| {
        const is_entry = std.mem.eql(u8, tp.name, entry_name);
        const fn_id = ctx.proc_ids.get(tp.id).?;
        const ret_spv_ty = if (!is_entry and tp.returns.len > 0) ctx.mapType(tp.returns[0]) else em.t_void;
        ctx.fn_ret_ty = ret_spv_ty;
        ctx.fn_is_void = ret_spv_ty == em.t_void;
        ctx.slot_vars.clearRetainingCapacity();
        ctx.fn_vars.clearRetainingCapacity();
        ctx.fn_body.clearRetainingCapacity();
        ctx.block_terminated = false;
        ctx.loop_merge_lbl = 0;
        ctx.loop_cont_lbl = 0;

        var fn_param_tys: std.ArrayListUnmanaged(u32) = .empty;
        if (!is_entry) {
            for (tp.params) |param| {
                const pty = ctx.mapType(param.type_id);
                try fn_param_tys.append(allocator, if (pty == em.t_void) em.t_i32 else pty);
            }
        }
        const fn_ty = try em.fnType(ret_spv_ty, fn_param_tys.items);
        try em.emitInst(&em.func_body, OpFunction, &.{ ret_spv_ty, fn_id, 0, fn_ty });

        var param_ids: std.ArrayListUnmanaged(u32) = .empty;
        if (!is_entry) {
            for (tp.params) |param| {
                const pty_raw = ctx.mapType(param.type_id);
                const pty = if (pty_raw == em.t_void) em.t_i32 else pty_raw;
                const pid = em.allocId();
                try em.emitInst(&em.func_body, OpFunctionParameter, &.{ pty, pid });
                try param_ids.append(allocator, pid);
            }
        }

        const entry_lbl = em.allocId();
        if (!is_entry) {
            for (tp.params, 0..) |param, idx| {
                const slot_var = try ctx.ensureSlot(param.slot, param.type_id);
                try em.emitInst(&ctx.fn_body, OpStore, &.{ slot_var.id, param_ids.items[idx] });
            }
        }
        const tail = try ctx.emitExpr(tp.body);
        if (!ctx.block_terminated) {
            if (ctx.fn_is_void) {
                try em.emitInst(&ctx.fn_body, OpReturn, &.{});
            } else if (tail) |tv| {
                const cv = try ctx.coerceVal(tv, ret_spv_ty, tp.returns[0]);
                try em.emitInst(&ctx.fn_body, OpReturnValue, &.{cv.id});
            } else {
                const z = try ctx.zeroVal(ret_spv_ty, tp.returns[0]);
                try em.emitInst(&ctx.fn_body, OpReturnValue, &.{z.id});
            }
        }

        // Emit entry label, then ALL OpVariable declarations, then function body.
        try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});
        try em.func_body.appendSlice(allocator, ctx.fn_vars.items);
        try em.func_body.appendSlice(allocator, ctx.fn_body.items);
        try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    }

    if (entry_id == 0) {
        entry_id = em.allocId();
        const fn_ty = try em.fnType(em.t_void, &.{});
        try em.emitInst(&em.func_body, OpFunction, &.{ em.t_void, entry_id, 0, fn_ty });
        const lbl = em.allocId();
        try em.emitInst(&em.func_body, OpLabel, &.{lbl});
        try em.emitInst(&em.func_body, OpReturn, &.{});
        try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    }

    try em.emitInst(&em.capabilities, OpCapability, &.{1}); // Shader
    try em.emitInst(&em.memory_model, OpMemoryModel, &.{ 0, 1 }); // Logical, GLSL450
    var ep_ops: std.ArrayListUnmanaged(u32) = .empty;
    try ep_ops.append(allocator, stage.executionModel());
    try ep_ops.append(allocator, entry_id);
    try em.appendString(&ep_ops, entry_name);
    try em.emitInst(&em.entry_points, OpEntryPoint, ep_ops.items);
    switch (stage) {
        .compute => try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 17, 1, 1, 1 }),
        .fragment => try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 7 }),
        .vertex => {},
    }
    return try em.finalize();
}

/// Emits masking (unsigned) or sign-extension (signed) instructions for sub-32-bit `uN`/`iN`.
pub fn emitIntMaskOrSext(em: *SpirvEmitter, val_id: u32, bits: u32, is_signed: bool) !u32 {
    if (bits == 0 or bits >= 32) return val_id;
    if (is_signed) {
        const sh = try em.constU32(32 - bits);
        const lsh = em.allocId();
        const rsh = em.allocId();
        try em.emitInst(&em.func_body, OpShiftLeftLogical, &.{ em.t_i32, lsh, val_id, sh });
        try em.emitInst(&em.func_body, OpShiftRightArithmetic, &.{ em.t_i32, rsh, lsh, sh });
        return rsh;
    }
    const mask = try em.constU32((@as(u32, 1) << @intCast(bits)) - 1);
    const masked = em.allocId();
    try em.emitInst(&em.func_body, OpBitwiseAnd, &.{ em.t_u32, masked, val_id, mask });
    return masked;
}

test "SPIR-V numeric parity layouts for u24, u128, u256, f16, f64, f128" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    try std.testing.expectEqual(@as(u32, 32), numericLayoutForSpirv(false, false, 24).native_int.spirv_bits);
    try std.testing.expectEqual(@as(u32, 24), numericLayoutForSpirv(false, false, 24).native_int.mask_bits);
    try std.testing.expectEqual(@as(u32, 4), numericLayoutForSpirv(false, false, 128).limb_struct.limb_count);
    try std.testing.expectEqual(@as(u32, 8), numericLayoutForSpirv(false, false, 256).limb_struct.limb_count);
    try std.testing.expectEqual(@as(u16, 16), numericLayoutForSpirv(true, false, 16).native_float);
    try std.testing.expect(numericLayoutForSpirv(true, false, 128) == .soft_f128);

    var em: SpirvEmitter = .{ .allocator = alloc };
    try em.initCoreTypes();
    const u256_id = try emitWideOrSoftFloatType(&em, numericLayoutForSpirv(false, false, 256));
    const f128_id = try emitWideOrSoftFloatType(&em, numericLayoutForSpirv(true, false, 128));
    try std.testing.expect(u256_id != f128_id);
    const add_fn = try emitWideIntAddFunc(&em, u256_id, 8);
    const sub_fn = try emitWideIntSubFunc(&em, u256_id, 8);
    const mul_fn = try emitWideIntMulFunc(&em, u256_id, 8);
    const shl1_fn = try emitWideIntShl1Func(&em, u256_id, 8);
    const shr1_fn = try emitWideIntShr1Func(&em, u256_id, 8);
    const shl_fn = try emitWideIntShlFunc(&em, u256_id, 8);
    const shr_fn = try emitWideIntShrFunc(&em, u256_id, 8);
    const div_fn = try emitWideIntDivFunc(&em, u256_id, 8);
    const rem_fn = try emitWideIntRemFunc(&em, u256_id, 8);
    const neg_fn = try emitSoftF128NegFunc(&em, f128_id);
    const abs_fn = try emitSoftF128AbsFunc(&em, f128_id);
    const eq_fn = try emitSoftF128EqFunc(&em, f128_id);
    const lt_fn = try emitSoftF128CmpLtFunc(&em, f128_id);
    const cvt_fn = try emitSoftF128FromF32Func(&em, f128_id);
    const fadd_fn = try emitSoftF128AddFunc(&em, f128_id);
    const fsub_fn = try emitSoftF128SubFunc(&em, f128_id);
    const fmul_fn = try emitSoftF128MulFunc(&em, f128_id);
    const fdiv_fn = try emitSoftF128DivFunc(&em, f128_id);
    try std.testing.expect(add_fn != sub_fn);
    try std.testing.expect(sub_fn != mul_fn);
    try std.testing.expect(mul_fn != shl1_fn);
    try std.testing.expect(shl1_fn != shr1_fn);
    try std.testing.expect(shl_fn != shr_fn);
    try std.testing.expect(div_fn != rem_fn);
    try std.testing.expect(neg_fn != abs_fn);
    try std.testing.expect(abs_fn != eq_fn);
    try std.testing.expect(eq_fn != lt_fn);
    try std.testing.expect(lt_fn != cvt_fn);
    try std.testing.expect(fadd_fn != fsub_fn);
    try std.testing.expect(fmul_fn != fdiv_fn);

    // Emit dummy compute entry point and validate the entire module with spirv-val.
    const entry_id = em.allocId();
    try em.emitInst(&em.func_body, OpFunction, &.{ em.t_void, entry_id, 0, em.t_fn_void });
    const entry_lbl = em.allocId();
    try em.emitInst(&em.func_body, OpLabel, &.{entry_lbl});
    try em.emitInst(&em.func_body, OpReturn, &.{});
    try em.emitInst(&em.func_body, OpFunctionEnd, &.{});
    try em.emitInst(&em.capabilities, OpCapability, &.{1});
    try em.emitInst(&em.memory_model, OpMemoryModel, &.{ 0, 1 });
    var ep_ops: std.ArrayListUnmanaged(u32) = .empty;
    try ep_ops.append(alloc, Stage.compute.executionModel());
    try ep_ops.append(alloc, entry_id);
    try em.appendString(&ep_ops, "main");
    try em.emitInst(&em.entry_points, OpEntryPoint, ep_ops.items);
    try em.emitInst(&em.exec_modes, OpExecutionMode, &.{ entry_id, 17, 1, 1, 1 });
    const spv = try em.finalize();
    try validateSpirvWithTool(alloc, spv, "numeric_parity_helpers.spv");
}

pub fn validateSpirvWithTool(alloc: std.mem.Allocator, spv: []const u8, name: []const u8) !void {
    const io = std.testing.io;
    const tmp_path = try std.fmt.allocPrint(alloc, "/tmp/hashed_test_{s}", .{name});
    {
        var f = try std.Io.Dir.cwd().createFile(io, tmp_path, .{});
        defer f.close(io);
        try f.writeStreamingAll(io, spv);
    }
    defer std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};

    const res = std.process.run(alloc, io, .{
        .argv = &.{ "spirv-val", tmp_path },
    }) catch |err| switch (err) {
        error.FileNotFound => return, // spirv-val not installed on host
        else => return err,
    };
    switch (res.term) {
        .exited => |code| if (code != 0) {
            std.debug.print("spirv-val failed on {s} (exit {d}):\n{s}{s}\n", .{ name, code, res.stdout, res.stderr });
            return error.SpirvValidationFailed;
        },
        else => {
            std.debug.print("spirv-val terminated abnormally on {s}:\n{s}{s}\n", .{ name, res.stdout, res.stderr });
            return error.SpirvValidationFailed;
        },
    }
}
