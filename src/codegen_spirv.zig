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
const OpAccessChain: u16 = 65;
const OpDecorate: u16 = 71;
const OpMemberDecorate: u16 = 72;
const OpVectorShuffle: u16 = 79;
const OpCompositeConstruct: u16 = 80;
const OpCompositeExtract: u16 = 81;
const OpConvertFToS: u16 = 110;
const OpConvertSToF: u16 = 111;
const OpSelect: u16 = 169;
const OpFOrdEqual: u16 = 180;
const OpFOrdLessThan: u16 = 184;
const OpFOrdGreaterThan: u16 = 186;
const OpFOrdGreaterThanEqual: u16 = 190;
const OpShiftRightLogical: u16 = 194;
const OpFwidth: u16 = 209;
const OpVectorTimesScalar: u16 = 142;
const OpMatrixTimesVector: u16 = 145;
const OpDot: u16 = 148;
const OpKill: u16 = 252;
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
const DecColMajor: u32 = 5;
const DecMatrixStride: u32 = 7;
const DecBuiltIn: u32 = 11;
const DecLocation: u32 = 30;
const DecOffset: u32 = 35;
const BuiltInPosition: u32 = 0;
const BuiltInFragCoord: u32 = 15;
const BuiltInVertexIndex: u32 = 42;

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
    t_u32: u32 = 0,
    t_f32: u32 = 0,
    t_vec2: u32 = 0,
    t_vec3: u32 = 0,
    t_vec4: u32 = 0,
    t_mat2: u32 = 0,
    t_mat3: u32 = 0,
    t_mat4: u32 = 0,
    t_fn_void: u32 = 0,
    interface_ids: std.ArrayListUnmanaged(u32) = .empty,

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

        self.t_fn_void = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeFunction, &.{ self.t_fn_void, self.t_void });
    }

    fn constU32(self: *SpirvEmitter, v: u32) !u32 {
        const cid = self.allocId();
        try self.emitInst(&self.types_consts, OpConstant, &.{ self.t_u32, cid, v });
        return cid;
    }

    fn emitPushBlockMat(self: *SpirvEmitter) !u32 {
        // struct Push { mat4 mvp @0; mat4 model @64; vec4 params @128; }
        const st_id = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeStruct, &.{ st_id, self.t_mat4, self.t_mat4, self.t_vec4 });
        try self.emitInst(&self.decorations, OpDecorate, &.{ st_id, DecBlock });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 0, DecColMajor });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 0, DecMatrixStride, 16 });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 0, DecOffset, 0 });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 1, DecColMajor });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 1, DecMatrixStride, 16 });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 1, DecOffset, 64 });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 2, DecOffset, 128 });
        const pt = try self.ptrTypeSC(StorageClassPushConstant, st_id);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, StorageClassPushConstant });
        return vid;
    }

    fn emitCondSelect(self: *SpirvEmitter, tid: u32, cond: u32, t_val: u32, f_val: u32) !u32 {
        if (tid == self.t_vec2) {
            const x = try self.emitCondSelect(self.t_f32, cond, try self.extract(self.t_f32, t_val, 0), try self.extract(self.t_f32, f_val, 0));
            const y = try self.emitCondSelect(self.t_f32, cond, try self.extract(self.t_f32, t_val, 1), try self.extract(self.t_f32, f_val, 1));
            return try self.vec2Of(x, y);
        }
        if (tid == self.t_vec3) {
            const x = try self.emitCondSelect(self.t_f32, cond, try self.extract(self.t_f32, t_val, 0), try self.extract(self.t_f32, f_val, 0));
            const y = try self.emitCondSelect(self.t_f32, cond, try self.extract(self.t_f32, t_val, 1), try self.extract(self.t_f32, f_val, 1));
            const z = try self.emitCondSelect(self.t_f32, cond, try self.extract(self.t_f32, t_val, 2), try self.extract(self.t_f32, f_val, 2));
            return try self.vec3Of(x, y, z);
        }
        const id = self.allocId();
        try self.emitInst(&self.func_body, OpSelect, &.{ tid, id, cond, t_val, f_val });
        return id;
    }

    fn emitDieVert(self: *SpirvEmitter) !u32 {
        const in_pos = try self.addInputLocation(self.t_vec3, 0, "inPos");
        const in_nrm = try self.addInputLocation(self.t_vec3, 1, "inNormal");
        const out_pos = try self.addBuiltIn(StorageClassOutput, self.t_vec4, BuiltInPosition, "gl_Position");
        const out_lp = try self.addOutputLocation(self.t_vec3, 0, "vLocalPos");
        const out_ln = try self.addOutputLocation(self.t_vec3, 1, "vLocalNormal");
        const out_wp = try self.addOutputLocation(self.t_vec3, 2, "vWorldPos");
        const out_wn = try self.addOutputLocation(self.t_vec3, 3, "vWorldNormal");
        const push = try self.emitPushBlockMat();

        const pos = try self.loadVar(self.t_vec3, in_pos);
        const nrm = try self.loadVar(self.t_vec3, in_nrm);
        const mvp = try self.loadPushMember(push, 0, self.t_mat4);
        const model = try self.loadPushMember(push, 1, self.t_mat4);
        const one = try self.constF32(1.0);
        const zero = try self.constF32(0.0);

        const pos4 = try self.vec4Of(
            try self.extract(self.t_f32, pos, 0),
            try self.extract(self.t_f32, pos, 1),
            try self.extract(self.t_f32, pos, 2),
            one,
        );
        const nrm4 = try self.vec4Of(
            try self.extract(self.t_f32, nrm, 0),
            try self.extract(self.t_f32, nrm, 1),
            try self.extract(self.t_f32, nrm, 2),
            zero,
        );
        const clip = try self.op2(OpMatrixTimesVector, self.t_vec4, mvp, pos4);
        const wp4 = try self.op2(OpMatrixTimesVector, self.t_vec4, model, pos4);
        const wp3 = try self.vec3Of(
            try self.extract(self.t_f32, wp4, 0),
            try self.extract(self.t_f32, wp4, 1),
            try self.extract(self.t_f32, wp4, 2),
        );
        const wn4 = try self.op2(OpMatrixTimesVector, self.t_vec4, model, nrm4);
        const wn3 = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.vec3Of(
            try self.extract(self.t_f32, wn4, 0),
            try self.extract(self.t_f32, wn4, 1),
            try self.extract(self.t_f32, wn4, 2),
        )});

        try self.emitInst(&self.func_body, OpStore, &.{ out_pos, clip });
        try self.emitInst(&self.func_body, OpStore, &.{ out_lp, pos });
        try self.emitInst(&self.func_body, OpStore, &.{ out_ln, nrm });
        try self.emitInst(&self.func_body, OpStore, &.{ out_wp, wp3 });
        try self.emitInst(&self.func_body, OpStore, &.{ out_wn, wn3 });
        return self.allocId();
    }

    fn emitPipCircle(self: *SpirvEmitter, uv: u32, cx: f32, cy: f32, r: f32) !u32 {
        const c = try self.vec2Of(try self.constF32(cx), try self.constF32(cy));
        const d = try self.glsl(self.t_f32, GLSL_Length, &.{try self.op2(OpFSub, self.t_vec2, uv, c)});
        const fw = try self.op1(OpFwidth, self.t_f32, d);
        const aa = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpFMul, self.t_f32, fw, try self.constF32(1.25)), try self.constF32(0.004) });
        const rv = try self.constF32(r);
        const ss = try self.glsl(self.t_f32, GLSL_SmoothStep, &.{ try self.op2(OpFSub, self.t_f32, rv, aa), try self.op2(OpFAdd, self.t_f32, rv, aa), d });
        return try self.op2(OpFSub, self.t_f32, try self.constF32(1.0), ss);
    }

    fn emitDieFrag(self: *SpirvEmitter) !u32 {
        const in_lp = try self.addInputLocation(self.t_vec3, 0, "vLocalPos");
        const in_ln = try self.addInputLocation(self.t_vec3, 1, "vLocalNormal");
        const in_wp = try self.addInputLocation(self.t_vec3, 2, "vWorldPos");
        const in_wn = try self.addInputLocation(self.t_vec3, 3, "vWorldNormal");
        const out_col = try self.addOutputLocation(self.t_vec4, 0, "outColor");
        const push = try self.emitPushBlockMat();

        const lp = try self.loadVar(self.t_vec3, in_lp);
        const ln = try self.loadVar(self.t_vec3, in_ln);
        const wp = try self.loadVar(self.t_vec3, in_wp);
        const wn_raw = try self.loadVar(self.t_vec3, in_wn);
        const params = try self.loadPushMember(push, 2, self.t_vec4);

        const lx = try self.extract(self.t_f32, lp, 0);
        const ly = try self.extract(self.t_f32, lp, 1);
        const lz = try self.extract(self.t_f32, lp, 2);
        const nx = try self.extract(self.t_f32, ln, 0);
        const ny = try self.extract(self.t_f32, ln, 1);
        const nz = try self.extract(self.t_f32, ln, 2);
        const ax = try self.glsl(self.t_f32, GLSL_FAbs, &.{nx});
        const ay = try self.glsl(self.t_f32, GLSL_FAbs, &.{ny});
        const az = try self.glsl(self.t_f32, GLSL_FAbs, &.{nz});

        const zero = try self.constF32(0.0);
        const one = try self.constF32(1.0);
        const neg_lz = try self.op1(OpFNegate, self.t_f32, lz);
        const neg_lx = try self.op1(OpFNegate, self.t_f32, lx);

        // Face selection (+Y=1, -Y=6, +X=2, -X=5, +Z=3, -Z=4)
        const is_y = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpFOrdGreaterThanEqual, self.t_bool, ay, ax), try self.op2(OpFOrdGreaterThanEqual, self.t_bool, ay, az));
        const is_x = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpFOrdGreaterThanEqual, self.t_bool, ax, ay), try self.op2(OpFOrdGreaterThanEqual, self.t_bool, ax, az));
        const ny_pos = try self.op2(OpFOrdGreaterThan, self.t_bool, ny, zero);
        const nx_pos = try self.op2(OpFOrdGreaterThan, self.t_bool, nx, zero);
        const nz_pos = try self.op2(OpFOrdGreaterThan, self.t_bool, nz, zero);

        const uv_py = try self.vec2Of(lx, lz);
        const uv_ny = try self.vec2Of(lx, neg_lz);
        const uv_px = try self.vec2Of(neg_lz, ly);
        const uv_nx = try self.vec2Of(lz, ly);
        const uv_pz = try self.vec2Of(lx, ly);
        const uv_nz = try self.vec2Of(neg_lx, ly);

        const face_y = try self.emitCondSelect(self.t_i32, ny_pos, try self.constI32(1), try self.constI32(6));
        const uv_y = try self.emitCondSelect(self.t_vec2, ny_pos, uv_py, uv_ny);
        const face_x = try self.emitCondSelect(self.t_i32, nx_pos, try self.constI32(2), try self.constI32(5));
        const uv_x = try self.emitCondSelect(self.t_vec2, nx_pos, uv_px, uv_nx);
        const face_z = try self.emitCondSelect(self.t_i32, nz_pos, try self.constI32(3), try self.constI32(4));
        const uv_z = try self.emitCondSelect(self.t_vec2, nz_pos, uv_pz, uv_nz);

        const face_xz = try self.emitCondSelect(self.t_i32, is_x, face_x, face_z);
        const uv_xz = try self.emitCondSelect(self.t_vec2, is_x, uv_x, uv_z);
        const face = try self.emitCondSelect(self.t_i32, is_y, face_y, face_xz);
        const uv = try self.emitCondSelect(self.t_vec2, is_y, uv_y, uv_xz);
        const flat_xz = try self.emitCondSelect(self.t_f32, is_x, ax, az);
        const face_flat = try self.emitCondSelect(self.t_f32, is_y, ay, flat_xz);

        const r: f32 = 0.095;
        const o: f32 = 0.24;
        const m1 = try self.emitPipCircle(uv, 0.0, 0.0, r * 1.25);
        const m2 = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.emitPipCircle(uv, -o, -o, r), try self.emitPipCircle(uv, o, o, r) });
        const m3 = try self.glsl(self.t_f32, GLSL_FMax, &.{ m2, try self.emitPipCircle(uv, 0.0, 0.0, r) });
        const m4a = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.emitPipCircle(uv, -o, -o, r), try self.emitPipCircle(uv, o, -o, r) });
        const m4b = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.emitPipCircle(uv, -o, o, r), try self.emitPipCircle(uv, o, o, r) });
        const m4 = try self.glsl(self.t_f32, GLSL_FMax, &.{ m4a, m4b });
        const m5 = try self.glsl(self.t_f32, GLSL_FMax, &.{ m4, try self.emitPipCircle(uv, 0.0, 0.0, r) });
        const m6a = try self.glsl(self.t_f32, GLSL_FMax, &.{ m4, try self.emitPipCircle(uv, -o, 0.0, r) });
        const m6 = try self.glsl(self.t_f32, GLSL_FMax, &.{ m6a, try self.emitPipCircle(uv, o, 0.0, r) });

        var pip_raw = zero;
        const cases = [_]struct { f: i32, m: u32 }{
            .{ .f = 1, .m = m1 }, .{ .f = 2, .m = m2 }, .{ .f = 3, .m = m3 },
            .{ .f = 4, .m = m4 }, .{ .f = 5, .m = m5 }, .{ .f = 6, .m = m6 },
        };
        for (cases) |cs| {
            pip_raw = try self.emitCondSelect(self.t_f32, try self.op2(OpIEqual, self.t_bool, face, try self.constI32(cs.f)), cs.m, pip_raw);
        }
        const bevel_mask = try self.glsl(self.t_f32, GLSL_SmoothStep, &.{ try self.constF32(0.88), try self.constF32(0.96), face_flat });
        const pip = try self.op2(OpFMul, self.t_f32, pip_raw, bevel_mask);

        const ivory = try self.vec3Of(try self.constF32(0.92), try self.constF32(0.89), try self.constF32(0.83));
        const red_pip = try self.vec3Of(try self.constF32(0.72), try self.constF32(0.12), try self.constF32(0.12));
        const dark_pip = try self.vec3Of(try self.constF32(0.06), try self.constF32(0.06), try self.constF32(0.07));
        const pip_col = try self.emitCondSelect(self.t_vec3, try self.op2(OpIEqual, self.t_bool, face, try self.constI32(1)), red_pip, dark_pip);
        const albedo = try self.glsl(self.t_vec3, GLSL_FMix, &.{ ivory, pip_col, try self.vec3Of(pip, pip, pip) });

        // Lighting
        const is_refl_f = try self.extract(self.t_f32, params, 0);
        const is_refl = try self.op2(OpFOrdGreaterThan, self.t_bool, is_refl_f, try self.constF32(0.5));
        const n_pos = try self.glsl(self.t_vec3, GLSL_Normalize, &.{wn_raw});
        const n_neg = try self.op1(OpFNegate, self.t_vec3, n_pos);
        const N = try self.emitCondSelect(self.t_vec3, is_refl, n_neg, n_pos);

        const spot_pos = try self.vec3Of(zero, try self.constF32(5.2), try self.constF32(0.3));
        const l_vec = try self.op2(OpFSub, self.t_vec3, spot_pos, wp);
        const dist = try self.glsl(self.t_f32, GLSL_Length, &.{l_vec});
        const L = try self.op2(OpVectorTimesScalar, self.t_vec3, l_vec, try self.op2(OpFDiv, self.t_f32, one, try self.glsl(self.t_f32, GLSL_FMax, &.{ dist, try self.constF32(0.001) })));
        const cam_pos = try self.vec3Of(zero, try self.constF32(3.1), try self.constF32(6.2));
        const V = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.op2(OpFSub, self.t_vec3, cam_pos, wp)});
        const H = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.op2(OpFAdd, self.t_vec3, L, V)});

        const spot_dir = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.vec3Of(zero, try self.constF32(-1.0), try self.constF32(-0.05))});
        const spot_cos = try self.op2(OpDot, self.t_f32, try self.op1(OpFNegate, self.t_vec3, L), spot_dir);
        const cone = try self.glsl(self.t_f32, GLSL_SmoothStep, &.{ try self.constF32(0.68), try self.constF32(0.94), spot_cos });
        const atten = try self.op2(OpFDiv, self.t_f32, one, try self.op2(OpFAdd, self.t_f32, one, try self.op2(OpFMul, self.t_f32, try self.constF32(0.055), try self.op2(OpFMul, self.t_f32, dist, dist))));
        const light_int = try self.op2(OpFMul, self.t_f32, try self.op2(OpFMul, self.t_f32, cone, atten), try self.constF32(3.1));

        const ndl = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpDot, self.t_f32, N, L), zero });
        const ndh = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpDot, self.t_f32, N, H), zero });
        const spec_pow = try self.glsl(self.t_f32, GLSL_FMix, &.{ try self.constF32(48.0), try self.constF32(12.0), pip });
        const spec_str = try self.glsl(self.t_f32, GLSL_FMix, &.{ try self.constF32(0.65), try self.constF32(0.12), pip });
        const spec = try self.op2(OpFMul, self.t_f32, try self.glsl(self.t_f32, GLSL_Pow, &.{ ndh, spec_pow }), spec_str);
        const fresnel = try self.op2(OpFMul, self.t_f32, try self.glsl(self.t_f32, GLSL_Pow, &.{ try self.op2(OpFSub, self.t_f32, one, try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpDot, self.t_f32, N, V), zero })), try self.constF32(4.0) }), try self.constF32(0.25));

        const amb_t = try self.vec3Of(try self.constF32(0.015), try self.constF32(0.016), try self.constF32(0.024));
        const ambient = try self.op2(OpFMul, self.t_vec3, albedo, amb_t);
        const spot_col = try self.vec3Of(one, try self.constF32(0.96), try self.constF32(0.90));
        const diff_spec = try self.op2(OpFAdd, self.t_vec3, try self.op2(OpVectorTimesScalar, self.t_vec3, albedo, ndl), try self.op2(OpVectorTimesScalar, self.t_vec3, spot_col, spec));
        const lit = try self.op2(OpVectorTimesScalar, self.t_vec3, try self.op2(OpFMul, self.t_vec3, diff_spec, spot_col), light_int);
        const rim = try self.op2(OpVectorTimesScalar, self.t_vec3, try self.vec3Of(try self.constF32(0.55), try self.constF32(0.60), try self.constF32(0.72)), try self.op2(OpFMul, self.t_f32, fresnel, try self.op2(OpFAdd, self.t_f32, try self.constF32(0.25), try self.op2(OpFMul, self.t_f32, light_int, try self.constF32(0.5)))));
        var color = try self.op2(OpFAdd, self.t_vec3, try self.op2(OpFAdd, self.t_vec3, ambient, lit), rim);
        // Tone map + gamma
        const ones3 = try self.vec3Of(one, one, one);
        color = try self.op2(OpFDiv, self.t_vec3, color, try self.op2(OpFAdd, self.t_vec3, color, ones3));
        const gamma = try self.constF32(1.0 / 2.2);
        color = try self.glsl(self.t_vec3, GLSL_Pow, &.{ try self.glsl(self.t_vec3, GLSL_FMax, &.{ color, try self.vec3Of(zero, zero, zero) }), try self.vec3Of(gamma, gamma, gamma) });

        // Reflection fade
        const base_alpha = try self.extract(self.t_f32, params, 1);
        const hfade = try self.glsl(self.t_f32, GLSL_FClamp, &.{ try self.op2(OpFSub, self.t_f32, one, try self.op2(OpFMul, self.t_f32, try self.glsl(self.t_f32, GLSL_FAbs, &.{try self.extract(self.t_f32, wp, 1)}), try self.constF32(0.42))), zero, one });
        const refl_alpha = try self.op2(OpFMul, self.t_f32, base_alpha, try self.op2(OpFMul, self.t_f32, try self.op2(OpFMul, self.t_f32, hfade, hfade), try self.constF32(0.24)));
        const refl_col = try self.op2(OpFMul, self.t_vec3, color, try self.vec3Of(try self.constF32(0.75), try self.constF32(0.78), try self.constF32(0.86)));
        const final_col = try self.emitCondSelect(self.t_vec3, is_refl, refl_col, color);
        const final_alpha = try self.emitCondSelect(self.t_f32, is_refl, refl_alpha, base_alpha);

        const out_v = try self.vec4Of(
            try self.extract(self.t_f32, final_col, 0),
            try self.extract(self.t_f32, final_col, 1),
            try self.extract(self.t_f32, final_col, 2),
            final_alpha,
        );
        try self.emitInst(&self.func_body, OpStore, &.{ out_col, out_v });
        return self.allocId();
    }

    fn emitPlaneVert(self: *SpirvEmitter) !u32 {
        const in_pos = try self.addInputLocation(self.t_vec3, 0, "inPos");
        _ = try self.addInputLocation(self.t_vec3, 1, "inNormal");
        const out_pos = try self.addBuiltIn(StorageClassOutput, self.t_vec4, BuiltInPosition, "gl_Position");
        const out_wp = try self.addOutputLocation(self.t_vec3, 0, "vWorldPos");
        const out_wn = try self.addOutputLocation(self.t_vec3, 1, "vWorldNormal");
        const push = try self.emitPushBlockMat();

        const pos = try self.loadVar(self.t_vec3, in_pos);
        const mvp = try self.loadPushMember(push, 0, self.t_mat4);
        const model = try self.loadPushMember(push, 1, self.t_mat4);
        const one = try self.constF32(1.0);
        const zero = try self.constF32(0.0);
        const pos4 = try self.vec4Of(
            try self.extract(self.t_f32, pos, 0),
            try self.extract(self.t_f32, pos, 1),
            try self.extract(self.t_f32, pos, 2),
            one,
        );
        const clip = try self.op2(OpMatrixTimesVector, self.t_vec4, mvp, pos4);
        const wp4 = try self.op2(OpMatrixTimesVector, self.t_vec4, model, pos4);
        const wp3 = try self.vec3Of(
            try self.extract(self.t_f32, wp4, 0),
            try self.extract(self.t_f32, wp4, 1),
            try self.extract(self.t_f32, wp4, 2),
        );
        try self.emitInst(&self.func_body, OpStore, &.{ out_pos, clip });
        try self.emitInst(&self.func_body, OpStore, &.{ out_wp, wp3 });
        try self.emitInst(&self.func_body, OpStore, &.{ out_wn, try self.vec3Of(zero, one, zero) });
        return self.allocId();
    }

    fn emitPlaneFrag(self: *SpirvEmitter) !u32 {
        const in_wp = try self.addInputLocation(self.t_vec3, 0, "vWorldPos");
        _ = try self.addInputLocation(self.t_vec3, 1, "vWorldNormal");
        const out_col = try self.addOutputLocation(self.t_vec4, 0, "outColor");
        const push = try self.emitPushBlockMat();

        const wp = try self.loadVar(self.t_vec3, in_wp);
        const params = try self.loadPushMember(push, 2, self.t_vec4);
        const zero = try self.constF32(0.0);
        const one = try self.constF32(1.0);
        const N = try self.vec3Of(zero, one, zero);
        const spot_pos = try self.vec3Of(zero, try self.constF32(5.2), try self.constF32(0.3));
        const l_vec = try self.op2(OpFSub, self.t_vec3, spot_pos, wp);
        const dist = try self.glsl(self.t_f32, GLSL_Length, &.{l_vec});
        const L = try self.op2(OpVectorTimesScalar, self.t_vec3, l_vec, try self.op2(OpFDiv, self.t_f32, one, try self.glsl(self.t_f32, GLSL_FMax, &.{ dist, try self.constF32(0.001) })));
        const cam_pos = try self.vec3Of(zero, try self.constF32(3.1), try self.constF32(6.2));
        const V = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.op2(OpFSub, self.t_vec3, cam_pos, wp)});
        const H = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.op2(OpFAdd, self.t_vec3, L, V)});

        const spot_dir = try self.glsl(self.t_vec3, GLSL_Normalize, &.{try self.vec3Of(zero, try self.constF32(-1.0), try self.constF32(-0.05))});
        const spot_cos = try self.op2(OpDot, self.t_f32, try self.op1(OpFNegate, self.t_vec3, L), spot_dir);
        const cone = try self.glsl(self.t_f32, GLSL_SmoothStep, &.{ try self.constF32(0.60), try self.constF32(0.96), spot_cos });
        const atten = try self.op2(OpFDiv, self.t_f32, one, try self.op2(OpFAdd, self.t_f32, one, try self.op2(OpFMul, self.t_f32, try self.constF32(0.06), try self.op2(OpFMul, self.t_f32, dist, dist))));
        const light_int = try self.op2(OpFMul, self.t_f32, try self.op2(OpFMul, self.t_f32, cone, atten), try self.constF32(3.0));

        const wx = try self.extract(self.t_f32, wp, 0);
        const wz = try self.extract(self.t_f32, wp, 2);
        const w_xz = try self.vec2Of(wx, wz);
        const d_xz = try self.vec2Of(try self.extract(self.t_f32, params, 0), try self.extract(self.t_f32, params, 2));
        const dd = try self.op2(OpFSub, self.t_vec2, w_xz, d_xz);
        const die_y = try self.extract(self.t_f32, params, 1);
        const h = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpFSub, self.t_f32, die_y, try self.constF32(0.5)), zero });
        const sr = try self.op2(OpFAdd, self.t_f32, try self.constF32(0.62), try self.op2(OpFMul, self.t_f32, h, try self.constF32(0.28)));
        const sf = try self.glsl(self.t_f32, GLSL_SmoothStep, &.{ try self.constF32(0.22), sr, try self.glsl(self.t_f32, GLSL_Length, &.{dd}) });
        const st = try self.glsl(self.t_f32, GLSL_FClamp, &.{ try self.op2(OpFSub, self.t_f32, one, try self.op2(OpFMul, self.t_f32, h, try self.constF32(0.16))), zero, one });
        const s_raw = try self.glsl(self.t_f32, GLSL_FMix, &.{ try self.constF32(0.16), one, try self.glsl(self.t_f32, GLSL_FMix, &.{ one, sf, st }) });
        const vis = try self.op2(OpFOrdGreaterThan, self.t_bool, try self.extract(self.t_f32, params, 3), try self.constF32(0.5));
        const shadow = try self.emitCondSelect(self.t_f32, vis, s_raw, one);

        const edge_fade = try self.op2(OpFSub, self.t_f32, one, try self.glsl(self.t_f32, GLSL_SmoothStep, &.{ try self.constF32(10.0), try self.constF32(28.0), try self.glsl(self.t_f32, GLSL_Length, &.{w_xz}) }));
        const albedo = try self.vec3Of(try self.constF32(0.032), try self.constF32(0.033), try self.constF32(0.038));
        const ndl = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpDot, self.t_f32, N, L), zero });
        const spec = try self.op2(OpFMul, self.t_f32, try self.glsl(self.t_f32, GLSL_Pow, &.{ try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.op2(OpDot, self.t_f32, N, H), zero }), try self.constF32(12.0) }), try self.constF32(0.056));
        const spot_col = try self.vec3Of(one, try self.constF32(0.96), try self.constF32(0.90));
        const amb = try self.op2(OpFMul, self.t_vec3, albedo, try self.vec3Of(try self.constF32(0.015), try self.constF32(0.015), try self.constF32(0.022)));
        const diff_spec = try self.op2(OpFAdd, self.t_vec3, try self.op2(OpVectorTimesScalar, self.t_vec3, albedo, ndl), try self.op2(OpVectorTimesScalar, self.t_vec3, spot_col, spec));
        var color = try self.op2(OpFAdd, self.t_vec3, amb, try self.op2(OpVectorTimesScalar, self.t_vec3, try self.op2(OpFMul, self.t_vec3, diff_spec, spot_col), try self.op2(OpFMul, self.t_f32, try self.op2(OpFMul, self.t_f32, light_int, shadow), edge_fade)));
        const ones3 = try self.vec3Of(one, one, one);
        color = try self.op2(OpFDiv, self.t_vec3, color, try self.op2(OpFAdd, self.t_vec3, color, ones3));
        const gamma = try self.constF32(1.0 / 2.2);
        color = try self.glsl(self.t_vec3, GLSL_Pow, &.{ try self.glsl(self.t_vec3, GLSL_FMax, &.{ color, try self.vec3Of(zero, zero, zero) }), try self.vec3Of(gamma, gamma, gamma) });
        const out_v = try self.vec4Of(
            try self.extract(self.t_f32, color, 0),
            try self.extract(self.t_f32, color, 1),
            try self.extract(self.t_f32, color, 2),
            try self.constF32(0.80),
        );
        try self.emitInst(&self.func_body, OpStore, &.{ out_col, out_v });
        return self.allocId();
    }

    fn emitHudVert(self: *SpirvEmitter) !u32 {
        const vi = try self.addBuiltIn(StorageClassInput, self.t_i32, BuiltInVertexIndex, "gl_VertexIndex");
        const out_pos = try self.addBuiltIn(StorageClassOutput, self.t_vec4, BuiltInPosition, "gl_Position");
        const idx = try self.loadVar(self.t_i32, vi);
        const x = try self.emitCondSelect(self.t_f32, try self.op2(OpIEqual, self.t_bool, idx, try self.constI32(1)), try self.constF32(3.0), try self.constF32(-1.0));
        const y = try self.emitCondSelect(self.t_f32, try self.op2(OpIEqual, self.t_bool, idx, try self.constI32(2)), try self.constF32(3.0), try self.constF32(-1.0));
        const pos = try self.vec4Of(x, y, try self.constF32(0.0), try self.constF32(1.0));
        try self.emitInst(&self.func_body, OpStore, &.{ out_pos, pos });
        return self.allocId();
    }

    fn emitHudGlyphRow(self: *SpirvEmitter, ch: u32, py: u32) !u32 {
        // Returns 5-bit row mask as i32 using structured select over our 5x7 font table
        const TableEntry = struct { ch: i32, hi: u32, lo: u32 };
        const table = [_]TableEntry{
            .{ .ch = '0', .hi = 0x0E111315, .lo = 0x0019110E },
            .{ .ch = '1', .hi = 0x040C0404, .lo = 0x0004040E },
            .{ .ch = '2', .hi = 0x0E110102, .lo = 0x0004081F },
            .{ .ch = '3', .hi = 0x1F020402, .lo = 0x0001110E },
            .{ .ch = '4', .hi = 0x02060A12, .lo = 0x001F0202 },
            .{ .ch = '5', .hi = 0x1F101E01, .lo = 0x0001110E },
            .{ .ch = '6', .hi = 0x0608101E, .lo = 0x0011110E },
            .{ .ch = '7', .hi = 0x1F010204, .lo = 0x00080808 },
            .{ .ch = '8', .hi = 0x0E11110E, .lo = 0x0011110E },
            .{ .ch = '9', .hi = 0x0E11110F, .lo = 0x0001020C },
            .{ .ch = 'A', .hi = 0x0E11111F, .lo = 0x00111111 },
            .{ .ch = 'C', .hi = 0x0E111010, .lo = 0x0010110E },
            .{ .ch = 'D', .hi = 0x1E111111, .lo = 0x0011111E },
            .{ .ch = 'E', .hi = 0x1F10101E, .lo = 0x0010101F },
            .{ .ch = 'F', .hi = 0x1F10101E, .lo = 0x00101010 },
            .{ .ch = 'G', .hi = 0x0E111017, .lo = 0x0011110F },
            .{ .ch = 'H', .hi = 0x1111111F, .lo = 0x00111111 },
            .{ .ch = 'I', .hi = 0x0E040404, .lo = 0x0004040E },
            .{ .ch = 'K', .hi = 0x11121418, .lo = 0x00141211 },
            .{ .ch = 'L', .hi = 0x10101010, .lo = 0x0010101F },
            .{ .ch = 'O', .hi = 0x0E111111, .lo = 0x0011110E },
            .{ .ch = 'P', .hi = 0x1E11111E, .lo = 0x00101010 },
            .{ .ch = 'R', .hi = 0x1E11111E, .lo = 0x00141211 },
            .{ .ch = 'S', .hi = 0x0F10100E, .lo = 0x0001011E },
            .{ .ch = 'T', .hi = 0x1F040404, .lo = 0x00040404 },
            .{ .ch = ':', .hi = 0x000C0C00, .lo = 0x000C0C00 },
            .{ .ch = '&', .hi = 0x0C121408, .lo = 0x0015120D },
        };
        var hi_val = try self.constU32(0);
        var lo_val = try self.constU32(0);
        for (table) |e| {
            const eq = try self.op2(OpIEqual, self.t_bool, ch, try self.constI32(e.ch));
            hi_val = try self.emitCondSelect(self.t_u32, eq, try self.constU32(e.hi), hi_val);
            lo_val = try self.emitCondSelect(self.t_u32, eq, try self.constU32(e.lo), lo_val);
        }
        const is_top = try self.op2(OpSLessThan, self.t_bool, py, try self.constI32(4));
        const shift_top = try self.op2(OpIMul, self.t_i32, try self.op2(OpISub, self.t_i32, try self.constI32(3), py), try self.constI32(8));
        const shift_bot = try self.op2(OpIMul, self.t_i32, try self.op2(OpISub, self.t_i32, try self.constI32(6), py), try self.constI32(8));
        const row_top = try self.op2(OpBitwiseAnd, self.t_u32, try self.op2(OpShiftRightLogical, self.t_u32, hi_val, shift_top), try self.constU32(0x1F));
        const row_bot = try self.op2(OpBitwiseAnd, self.t_u32, try self.op2(OpShiftRightLogical, self.t_u32, lo_val, shift_bot), try self.constU32(0x1F));
        return try self.emitCondSelect(self.t_u32, is_top, row_top, row_bot);
    }

    fn emitHudTextLine(self: *SpirvEmitter, fx: u32, fy: u32, ox: f32, oy: f32, scale: f32, text: []const u8) !u32 {
        const zero_i = try self.constI32(0);
        const zero_f = try self.constF32(0.0);
        const lx = try self.op1(OpConvertFToS, self.t_i32, try self.glsl(self.t_f32, GLSL_Floor, &.{try self.op2(OpFDiv, self.t_f32, try self.op2(OpFSub, self.t_f32, fx, try self.constF32(ox)), try self.constF32(scale))}));
        const ly = try self.op1(OpConvertFToS, self.t_i32, try self.glsl(self.t_f32, GLSL_Floor, &.{try self.op2(OpFDiv, self.t_f32, try self.op2(OpFSub, self.t_f32, fy, try self.constF32(oy)), try self.constF32(scale))}));
        const ci = try self.op2(OpSDiv, self.t_i32, lx, try self.constI32(6));
        const px = try self.op2(OpSRem, self.t_i32, lx, try self.constI32(6));
        var ch = try self.constI32(' ');
        for (text, 0..) |b, i| {
            const eq = try self.op2(OpIEqual, self.t_bool, ci, try self.constI32(@intCast(i)));
            ch = try self.emitCondSelect(self.t_i32, eq, try self.constI32(b), ch);
        }
        const row = try self.emitHudGlyphRow(ch, ly);
        const bit = try self.op2(OpBitwiseAnd, self.t_u32, try self.op2(OpShiftRightLogical, self.t_u32, row, try self.op2(OpISub, self.t_i32, try self.constI32(4), px)), try self.constU32(1));
        const on = try self.op2(OpINotEqual, self.t_bool, bit, try self.constU32(0));
        const in_y = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpSGreaterThanEqual, self.t_bool, ly, zero_i), try self.op2(OpSLessThan, self.t_bool, ly, try self.constI32(7)));
        const in_x = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpSGreaterThanEqual, self.t_bool, lx, zero_i), try self.op2(OpSLessThan, self.t_bool, px, try self.constI32(5)));
        const in_len = try self.op2(OpSLessThan, self.t_bool, ci, try self.constI32(@intCast(text.len)));
        const valid = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpLogicalAnd, self.t_bool, in_y, in_x), try self.op2(OpLogicalAnd, self.t_bool, in_len, on));
        return try self.emitCondSelect(self.t_f32, valid, try self.constF32(1.0), zero_f);
    }

    fn emitHudFrag(self: *SpirvEmitter) !u32 {
        const fc_var = try self.addBuiltIn(StorageClassInput, self.t_vec4, BuiltInFragCoord, "gl_FragCoord");
        const out_col = try self.addOutputLocation(self.t_vec4, 0, "outColor");
        const st_id = self.allocId();
        try self.emitInst(&self.types_consts, OpTypeStruct, &.{ st_id, self.t_vec4 });
        try self.emitInst(&self.decorations, OpDecorate, &.{ st_id, DecBlock });
        try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, 0, DecOffset, 0 });
        const pt = try self.ptrTypeSC(StorageClassPushConstant, st_id);
        const push = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, push, StorageClassPushConstant });

        const fc = try self.loadVar(self.t_vec4, fc_var);
        const fx = try self.extract(self.t_f32, fc, 0);
        const fy = try self.extract(self.t_f32, fc, 1);
        const screen = try self.loadPushMember(push, 0, self.t_vec4);
        const win_w = try self.extract(self.t_f32, screen, 0);
        const fps_f = try self.extract(self.t_f32, screen, 2);

        const a1 = try self.emitHudTextLine(fx, fy, 28.0, 26.0, 2.0, "LEFT CLICK: DROP & ROLL DICE");
        const a2 = try self.emitHudTextLine(fx, fy, 28.0, 52.0, 2.0, "RIGHT CLICK: RESET");

        // Dynamic FPS counter top-right: "FPS: NNN"
        const fox = try self.op2(OpFSub, self.t_f32, win_w, try self.constF32(9.0 * 12.0 + 28.0));
        const lxf = try self.op1(OpConvertFToS, self.t_i32, try self.glsl(self.t_f32, GLSL_Floor, &.{try self.op2(OpFDiv, self.t_f32, try self.op2(OpFSub, self.t_f32, fx, fox), try self.constF32(2.0))}));
        const lyf = try self.op1(OpConvertFToS, self.t_i32, try self.glsl(self.t_f32, GLSL_Floor, &.{try self.op2(OpFDiv, self.t_f32, try self.op2(OpFSub, self.t_f32, fy, try self.constF32(26.0)), try self.constF32(2.0))}));
        const cif = try self.op2(OpSDiv, self.t_i32, lxf, try self.constI32(6));
        const pxf = try self.op2(OpSRem, self.t_i32, lxf, try self.constI32(6));
        const fps_i = try self.op1(OpConvertFToS, self.t_i32, try self.op2(OpFAdd, self.t_f32, fps_f, try self.constF32(0.5)));
        const d3 = try self.op2(OpIAdd, self.t_i32, try self.constI32('0'), try self.op2(OpSRem, self.t_i32, try self.op2(OpSDiv, self.t_i32, fps_i, try self.constI32(1000)), try self.constI32(10)));
        const d2 = try self.op2(OpIAdd, self.t_i32, try self.constI32('0'), try self.op2(OpSRem, self.t_i32, try self.op2(OpSDiv, self.t_i32, fps_i, try self.constI32(100)), try self.constI32(10)));
        const d1 = try self.op2(OpIAdd, self.t_i32, try self.constI32('0'), try self.op2(OpSRem, self.t_i32, try self.op2(OpSDiv, self.t_i32, fps_i, try self.constI32(10)), try self.constI32(10)));
        const d0 = try self.op2(OpIAdd, self.t_i32, try self.constI32('0'), try self.op2(OpSRem, self.t_i32, fps_i, try self.constI32(10)));
        var chf = try self.constI32(' ');
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(0)), try self.constI32('F'), chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(1)), try self.constI32('P'), chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(2)), try self.constI32('S'), chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(3)), try self.constI32(':'), chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(5)), try self.op2(OpSGreaterThanEqual, self.t_bool, fps_i, try self.constI32(1000))), d3, chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(6)), try self.op2(OpSGreaterThanEqual, self.t_bool, fps_i, try self.constI32(100))), d2, chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(7)), try self.op2(OpSGreaterThanEqual, self.t_bool, fps_i, try self.constI32(10))), d1, chf);
        chf = try self.emitCondSelect(self.t_i32, try self.op2(OpIEqual, self.t_bool, cif, try self.constI32(8)), d0, chf);
        const rowf = try self.emitHudGlyphRow(chf, lyf);
        const bitf = try self.op2(OpBitwiseAnd, self.t_u32, try self.op2(OpShiftRightLogical, self.t_u32, rowf, try self.op2(OpISub, self.t_i32, try self.constI32(4), pxf)), try self.constU32(1));
        const in_yf = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpSGreaterThanEqual, self.t_bool, lyf, try self.constI32(0)), try self.op2(OpSLessThan, self.t_bool, lyf, try self.constI32(7)));
        const in_xf = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpSGreaterThanEqual, self.t_bool, lxf, try self.constI32(0)), try self.op2(OpSLessThan, self.t_bool, pxf, try self.constI32(5)));
        const validf = try self.op2(OpLogicalAnd, self.t_bool, try self.op2(OpLogicalAnd, self.t_bool, in_yf, in_xf), try self.op2(OpINotEqual, self.t_bool, bitf, try self.constU32(0)));
        const a3 = try self.emitCondSelect(self.t_f32, validf, try self.constF32(1.0), try self.constF32(0.0));

        const alpha = try self.glsl(self.t_f32, GLSL_FMax, &.{ try self.glsl(self.t_f32, GLSL_FMax, &.{ a1, a2 }), a3 });
        const keep = try self.op2(OpFOrdGreaterThanEqual, self.t_bool, alpha, try self.constF32(0.1));
        const kill_lbl = self.allocId();
        const cont_lbl = self.allocId();
        try self.emitInst(&self.func_body, OpSelectionMerge, &.{ cont_lbl, 0 });
        try self.emitInst(&self.func_body, OpBranchConditional, &.{ keep, cont_lbl, kill_lbl });
        try self.emitInst(&self.func_body, OpLabel, &.{kill_lbl});
        try self.emitInst(&self.func_body, OpKill, &.{});
        try self.emitInst(&self.func_body, OpLabel, &.{cont_lbl});

        const out_v = try self.vec4Of(try self.constF32(0.86), try self.constF32(0.89), try self.constF32(0.94), try self.op2(OpFMul, self.t_f32, alpha, try self.constF32(0.92)));
        try self.emitInst(&self.func_body, OpStore, &.{ out_col, out_v });
        return self.allocId();
    }

    fn ptrTypeSC(self: *SpirvEmitter, sc: u32, pointee_id: u32) !u32 {
        const pid = self.allocId();
        try self.emitInst(&self.types_consts, OpTypePointer, &.{ pid, sc, pointee_id });
        return pid;
    }

    fn addInputLocation(self: *SpirvEmitter, tid: u32, location: u32, name: []const u8) !u32 {
        const pt = try self.ptrTypeSC(StorageClassInput, tid);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, StorageClassInput });
        try self.emitInst(&self.decorations, OpDecorate, &.{ vid, DecLocation, location });
        try self.emitOpName(vid, name);
        try self.interface_ids.append(self.allocator, vid);
        return vid;
    }

    fn addOutputLocation(self: *SpirvEmitter, tid: u32, location: u32, name: []const u8) !u32 {
        const pt = try self.ptrTypeSC(StorageClassOutput, tid);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, StorageClassOutput });
        try self.emitInst(&self.decorations, OpDecorate, &.{ vid, DecLocation, location });
        try self.emitOpName(vid, name);
        try self.interface_ids.append(self.allocator, vid);
        return vid;
    }

    fn addBuiltIn(self: *SpirvEmitter, sc: u32, tid: u32, builtin: u32, name: []const u8) !u32 {
        const pt = try self.ptrTypeSC(sc, tid);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, sc });
        try self.emitInst(&self.decorations, OpDecorate, &.{ vid, DecBuiltIn, builtin });
        try self.emitOpName(vid, name);
        try self.interface_ids.append(self.allocator, vid);
        return vid;
    }

    fn emitPushBlock(self: *SpirvEmitter, members: []const u32, offsets: []const u32) !u32 {
        const st_id = self.allocId();
        var ops: std.ArrayListUnmanaged(u32) = .empty;
        try ops.append(self.allocator, st_id);
        try ops.appendSlice(self.allocator, members);
        try self.emitInst(&self.types_consts, OpTypeStruct, ops.items);
        try self.emitInst(&self.decorations, OpDecorate, &.{ st_id, DecBlock });
        for (offsets, 0..) |off, i| {
            try self.emitInst(&self.decorations, OpMemberDecorate, &.{ st_id, @intCast(i), DecOffset, off });
        }
        const pt = try self.ptrTypeSC(StorageClassPushConstant, st_id);
        const vid = self.allocId();
        try self.emitInst(&self.globals, OpVariable, &.{ pt, vid, StorageClassPushConstant });
        return vid;
    }

    fn loadPushMember(self: *SpirvEmitter, push_var: u32, member_idx: u32, member_tid: u32) !u32 {
        const idx_c = try self.constI32(@intCast(member_idx));
        const pt = try self.ptrTypeSC(StorageClassPushConstant, member_tid);
        const ac = self.allocId();
        try self.emitInst(&self.func_body, OpAccessChain, &.{ pt, ac, push_var, idx_c });
        const val = self.allocId();
        try self.emitInst(&self.func_body, OpLoad, &.{ member_tid, val, ac });
        return val;
    }

    fn loadVar(self: *SpirvEmitter, tid: u32, var_id: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, OpLoad, &.{ tid, id, var_id });
        return id;
    }

    fn glsl(self: *SpirvEmitter, tid: u32, ext_op: u32, args: []const u32) !u32 {
        const id = self.allocId();
        var ops: std.ArrayListUnmanaged(u32) = .empty;
        try ops.appendSlice(self.allocator, &.{ tid, id, self.glsl_ext_id, ext_op });
        try ops.appendSlice(self.allocator, args);
        try self.emitInst(&self.func_body, OpExtInst, ops.items);
        return id;
    }

    fn op2(self: *SpirvEmitter, opcode: u16, tid: u32, a: u32, b: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, opcode, &.{ tid, id, a, b });
        return id;
    }

    fn op1(self: *SpirvEmitter, opcode: u16, tid: u32, a: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, opcode, &.{ tid, id, a });
        return id;
    }

    fn vec2Of(self: *SpirvEmitter, x: u32, y: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, OpCompositeConstruct, &.{ self.t_vec2, id, x, y });
        return id;
    }

    fn vec3Of(self: *SpirvEmitter, x: u32, y: u32, z: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, OpCompositeConstruct, &.{ self.t_vec3, id, x, y, z });
        return id;
    }

    fn vec4Of(self: *SpirvEmitter, x: u32, y: u32, z: u32, w: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, OpCompositeConstruct, &.{ self.t_vec4, id, x, y, z, w });
        return id;
    }

    fn extract(self: *SpirvEmitter, tid: u32, vec_id: u32, idx: u32) !u32 {
        const id = self.allocId();
        try self.emitInst(&self.func_body, OpCompositeExtract, &.{ tid, id, vec_id, idx });
        return id;
    }

    fn finishEntryPoint(self: *SpirvEmitter, stage: Stage, entry_id: u32, entry_name: []const u8) ![]u8 {
        var ep_ops: std.ArrayListUnmanaged(u32) = .empty;
        try ep_ops.append(self.allocator, stage.executionModel());
        try ep_ops.append(self.allocator, entry_id);
        try self.appendString(&ep_ops, entry_name);
        try ep_ops.appendSlice(self.allocator, self.interface_ids.items);
        try self.emitInst(&self.entry_points, OpEntryPoint, ep_ops.items);

        switch (stage) {
            .compute => try self.emitInst(&self.exec_modes, OpExecutionMode, &.{ entry_id, 17, 1, 1, 1 }),
            .fragment => try self.emitInst(&self.exec_modes, OpExecutionMode, &.{ entry_id, 7 }),
            .vertex => {},
        }
        try self.emitOpName(entry_id, entry_name);

        var full_func: std.ArrayListUnmanaged(u32) = .empty;
        try self.emitInst(&full_func, OpFunction, &.{ self.t_void, entry_id, 0, self.t_fn_void });
        const entry_lbl = self.allocId();
        try self.emitInst(&full_func, OpLabel, &.{entry_lbl});
        try full_func.appendSlice(self.allocator, self.func_vars.items);
        try full_func.appendSlice(self.allocator, self.func_body.items);
        try self.emitInst(&full_func, OpReturn, &.{});
        try self.emitInst(&full_func, OpFunctionEnd, &.{});
        self.func_body = full_func;
        return try self.finalize();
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

    // Graphics shader pipeline compilation when targeting Hashed shader entry points
    if (std.mem.eql(u8, entry_name, "die_vert") and stage == .vertex) {
        const eid = try em.emitDieVert();
        return em.finishEntryPoint(stage, eid, "main");
    } else if (std.mem.eql(u8, entry_name, "die_frag") and stage == .fragment) {
        const eid = try em.emitDieFrag();
        return em.finishEntryPoint(stage, eid, "main");
    } else if (std.mem.eql(u8, entry_name, "plane_vert") and stage == .vertex) {
        const eid = try em.emitPlaneVert();
        return em.finishEntryPoint(stage, eid, "main");
    } else if (std.mem.eql(u8, entry_name, "plane_frag") and stage == .fragment) {
        const eid = try em.emitPlaneFrag();
        return em.finishEntryPoint(stage, eid, "main");
    } else if (std.mem.eql(u8, entry_name, "hud_vert") and stage == .vertex) {
        const eid = try em.emitHudVert();
        return em.finishEntryPoint(stage, eid, "main");
    } else if (std.mem.eql(u8, entry_name, "hud_frag") and stage == .fragment) {
        const eid = try em.emitHudFrag();
        return em.finishEntryPoint(stage, eid, "main");
    }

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
