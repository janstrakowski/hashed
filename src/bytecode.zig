const std = @import("std");
const ast = @import("ast.zig");
const types_mod = @import("types.zig");
const sema_mod = @import("sema.zig");

pub const TypeId = types_mod.TypeId;

/// Hashed VM opcodes covering every group in spec §10.2.
pub const Opcode = enum(u8) {
    // Constants & Moves
    load_const = 0x01,
    load_zero = 0x02,
    mov = 0x03,
    cast_implicit = 0x04,

    // Integer Arithmetic (parameterized by bit width in `aux`, signed flag in `flags`)
    iadd = 0x10,
    isub = 0x11,
    imul = 0x12,
    idiv = 0x13,
    irem = 0x14,
    ineg = 0x15,
    imask = 0x16,
    isext = 0x17,

    // Float Arithmetic (parameterized by width 16/32/64/128 in `aux`)
    fadd = 0x20,
    fsub = 0x21,
    fmul = 0x22,
    fdiv = 0x23,
    fneg = 0x24,
    fcvt = 0x25,

    // Bitwise & Compare
    band = 0x30,
    bor = 0x31,
    bxor = 0x32,
    bnot = 0x33,
    shl = 0x34,
    shr = 0x35,
    cmp_eq = 0x36,
    cmp_ne = 0x37,
    cmp_lt = 0x38,
    cmp_le = 0x39,
    cmp_gt = 0x3A,
    cmp_ge = 0x3B,

    // Memory & Protection (const trap enforcement)
    alloc_stack = 0x40,
    alloc_heap = 0x41,
    load = 0x42,
    store = 0x43,
    set_ro = 0x44,
    set_rw = 0x45,
    ref = 0x46,
    load_global = 0x47,
    store_global = 0x48,

    // Calls & Dispatch
    call_panic = 0x50,
    call_prop = 0x51,
    assoc_load = 0x52,
    ret = 0x53,

    // Control & Failure
    jmp = 0x60,
    jmp_if = 0x61,
    jmp_fail = 0x62,
    set_fail = 0x63,
    clear_fail = 0x64,
    panic = 0x65,

    // Metaprogramming & Host
    type_op = 0x70,
    mod_add = 0x71,
    host_call = 0x72,
};

/// Flags stored in `Inst.flags`.
pub const FlagSigned: u8 = 1 << 0;
pub const FlagFloat: u8 = 1 << 1;
pub const FlagReadOnly: u8 = 1 << 2;

/// Fixed 16-byte register instruction.
pub const Inst = extern struct {
    op: Opcode,
    flags: u8 = 0,
    dst: u16 = 0,
    a: u16 = 0,
    b: u16 = 0,
    aux: u32 = 0,
    imm: u32 = 0,
};

pub const HostCallKind = enum(u32) {
    print = 1,
    println = 2,
    eprint = 3,
    eprintln = 4,
    fs_exists = 5,
    fs_read_all = 6,
    fs_write_all = 7,
    monotonic_ns = 8,
    realtime_ns = 9,
    str_concat = 10,
    str_len = 11,
    rand_u64 = 12,
    dynlib_open = 13,
    dynlib_sym = 14,
    dynlib_close = 15,
    dynlib_call = 16,
    dynlib_call_f64 = 17,
    alloc_buf = 18,
    read_u8 = 19,
    read_u16 = 20,
    read_i16 = 21,
    read_u32 = 22,
    read_i32 = 23,
    read_u64 = 24,
    read_i64 = 25,
    read_f32 = 26,
    read_f64 = 27,
    write_u8 = 28,
    write_u16 = 29,
    write_i16 = 30,
    write_u32 = 31,
    write_i32 = 32,
    write_u64 = 33,
    write_i64 = 34,
    write_f32 = 35,
    write_f64 = 36,
    mem_copy = 37,
    mem_zero = 38,
    sext32 = 39,
    f32_to_bits = 40,
    bits_to_f32 = 41,
    f64_to_bits = 42,
    bits_to_f64 = 43,
    i64_to_f64 = 44,
    f64_to_i64 = 45,
    str_ptr = 46,
    proc_ptr = 47,
    syscall = 48,
    read_stdin = 49,
    write_hex = 50,
};

pub const TypeOpKind = enum(u32) {
    of = 1,
    name = 2,
    size_of = 3,
    align_of = 4,
    inherits = 5,
    is_abstract = 6,
    is_int = 7,
    is_uint = 8,
    is_sint = 9,
    is_float = 10,
    bit_width = 11,
    make_uint = 12,
    make_sint = 13,
    make_abstract = 14,
    has_implicit_cast = 15,
    supertypes = 16,
    fields = 17,
    assoc_consts = 18,
    proc_params = 19,
    proc_returns = 20,
    make_struct = 21,
    attach_const = 22,
    specialize = 23,
};

pub const ConstEntry = union(enum) {
    unit,
    bool_val: bool,
    int_val: i128,
    float_val: f64,
    string_val: []const u8,
    type_val: TypeId,
    proc_val: u32,
    f128_words: [4]u32,
};

pub const BcProc = struct {
    id: u32,
    name: []const u8,
    param_count: u16,
    reg_count: u16,
    code: []const Inst,
};

pub const BcModule = struct {
    procs: []const BcProc,
    consts: []const ConstEntry,
    entry_proc_id: u32,
    global_count: u32 = 0,
    needed_libs: []const []const u8 = &.{},
};

pub const LowerError = error{
    UnsupportedExpr,
    OutOfMemory,
};

const Lowerer = struct {
    allocator: std.mem.Allocator,
    types: *const types_mod.TypeStore,
    consts: std.ArrayListUnmanaged(ConstEntry) = .empty,
    code: std.ArrayListUnmanaged(Inst) = .empty,
    slot_to_reg: std.AutoHashMapUnmanaged(sema_mod.SlotId, u16) = .empty,
    slot_addr_reg: std.AutoHashMapUnmanaged(sema_mod.SlotId, u16) = .empty,
    slot_names: *const std.AutoHashMapUnmanaged(sema_mod.SlotId, []const u8),
    global_slots: *const std.AutoHashMapUnmanaged(sema_mod.SlotId, u32),
    next_reg: u16 = 0,
    loop_starts: std.ArrayListUnmanaged(u32) = .empty,
    loop_breaks: std.ArrayListUnmanaged(std.ArrayListUnmanaged(u32)) = .empty,
    block_escapes: std.ArrayListUnmanaged(std.ArrayListUnmanaged(u32)) = .empty,

    fn allocReg(self: *Lowerer) u16 {
        const r = self.next_reg;
        self.next_reg += 1;
        return r;
    }

    fn addConst(self: *Lowerer, c: ConstEntry) !u32 {
        const idx: u32 = @intCast(self.consts.items.len);
        try self.consts.append(self.allocator, c);
        return idx;
    }

    fn emit(self: *Lowerer, inst: Inst) !u32 {
        const idx: u32 = @intCast(self.code.items.len);
        try self.code.append(self.allocator, inst);
        return idx;
    }

    fn emitOp(self: *Lowerer, inst: Inst) !void {
        _ = try self.emit(inst);
    }

    fn patchJump(self: *Lowerer, idx: u32, target: u32) void {
        self.code.items[idx].imm = target;
    }

    fn getSlotReg(self: *Lowerer, slot: sema_mod.SlotId) !u16 {
        if (self.slot_to_reg.get(slot)) |r| return r;
        const r = self.allocReg();
        try self.slot_to_reg.put(self.allocator, slot, r);
        return r;
    }

    fn resolveFieldIdx(self: *Lowerer, ty: types_mod.TypeId, field_name: []const u8) u32 {
        const info = self.types.get(ty);
        if (info.kind == .struct_t) {
            for (info.kind.struct_t.fields, 0..) |f, i| {
                if (std.mem.eql(u8, f.name, field_name)) return @intCast(i);
            }
        }
        return 0;
    }

    fn lowerCallRef(self: *Lowerer, callee: *const sema_mod.TypedExpr, args: []const *const sema_mod.TypedExpr) LowerError!u16 {
        if (self.types.get(callee.ty).kind == .proc_t) {
            const callee_r = try self.lowerExpr(callee);
            const arg_regs = try self.allocator.alloc(u16, args.len);
            defer self.allocator.free(arg_regs);
            for (args, 0..) |a, i| {
                arg_regs[i] = try self.lowerExpr(a);
            }
            const first_arg: u16 = self.next_reg;
            for (arg_regs) |ar| {
                const tgt = self.allocReg();
                try self.emitOp(.{ .op = .mov, .dst = tgt, .a = ar });
            }
            const ref_r = self.allocReg();
            try self.emitOp(.{
                .op = .call_panic,
                .dst = ref_r,
                .a = callee_r,
                .b = first_arg,
                .aux = @intCast(args.len),
            });
            return ref_r;
        }
        return try self.lowerExpr(callee);
    }

    fn getSlotAddr(self: *Lowerer, slot: sema_mod.SlotId, size: u32, is_const: bool) !u16 {
        if (self.slot_addr_reg.get(slot)) |r| return r;
        const r = self.allocReg();
        try self.emitOp(.{
            .op = .alloc_stack,
            .flags = if (is_const) FlagReadOnly else 0,
            .dst = r,
            .aux = if (size == 0) 8 else size,
        });
        try self.slot_addr_reg.put(self.allocator, slot, r);
        return r;
    }

    fn tryLowerBuiltinCall(self: *Lowerer, name: []const u8, args: []const *sema_mod.TypedExpr) LowerError!?u16 {
        const type_op: ?TypeOpKind = if (std.mem.eql(u8, name, "type_op_of"))
            .of
        else if (std.mem.eql(u8, name, "type_op_name"))
            .name
        else if (std.mem.eql(u8, name, "type_op_size_of"))
            .size_of
        else if (std.mem.eql(u8, name, "type_op_align_of"))
            .align_of
        else if (std.mem.eql(u8, name, "type_op_inherits"))
            .inherits
        else if (std.mem.eql(u8, name, "type_op_is_abstract"))
            .is_abstract
        else if (std.mem.eql(u8, name, "type_op_is_int"))
            .is_int
        else if (std.mem.eql(u8, name, "type_op_is_uint"))
            .is_uint
        else if (std.mem.eql(u8, name, "type_op_is_sint"))
            .is_sint
        else if (std.mem.eql(u8, name, "type_op_is_float"))
            .is_float
        else if (std.mem.eql(u8, name, "type_op_bit_width"))
            .bit_width
        else if (std.mem.eql(u8, name, "type_op_make_uint"))
            .make_uint
        else if (std.mem.eql(u8, name, "type_op_make_sint"))
            .make_sint
        else if (std.mem.eql(u8, name, "type_op_make_abstract"))
            .make_abstract
        else if (std.mem.eql(u8, name, "type_op_has_implicit_cast"))
            .has_implicit_cast
        else if (std.mem.eql(u8, name, "type_op_supertypes"))
            .supertypes
        else if (std.mem.eql(u8, name, "type_op_fields"))
            .fields
        else if (std.mem.eql(u8, name, "type_op_assoc_consts"))
            .assoc_consts
        else if (std.mem.eql(u8, name, "type_op_proc_params"))
            .proc_params
        else if (std.mem.eql(u8, name, "type_op_proc_returns"))
            .proc_returns
        else if (std.mem.eql(u8, name, "type_op_make_struct"))
            .make_struct
        else if (std.mem.eql(u8, name, "type_op_attach_const"))
            .attach_const
        else if (std.mem.eql(u8, name, "type_op_specialize"))
            .specialize
        else
            null;

        if (type_op) |opk| {
            const ar: u16 = if (args.len >= 1) try self.lowerExpr(args[0]) else 0;
            const br: u16 = if (args.len >= 2) try self.lowerExpr(args[1]) else 0;
            const dst = self.allocReg();
            try self.emitOp(.{ .op = .type_op, .dst = dst, .a = ar, .b = br, .aux = @intFromEnum(opk) });
            return dst;
        }
        if (std.mem.eql(u8, name, "mod_add") or std.mem.eql(u8, name, "mod_add_so")) {
            const ar: u16 = if (args.len >= 1) try self.lowerExpr(args[0]) else 0;
            const br: u16 = if (args.len >= 2) try self.lowerExpr(args[1]) else 0;
            const dst = self.allocReg();
            try self.emitOp(.{ .op = .mod_add, .dst = dst, .a = ar, .b = br });
            return dst;
        }
        return null;
    }

    fn lowerExpr(self: *Lowerer, expr: *const sema_mod.TypedExpr) LowerError!u16 {
        switch (expr.kind) {
            .unit => {
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_zero, .dst = dst });
                return dst;
            },
            .int_lit => |v| {
                const ci = try self.addConst(.{ .int_val = v });
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_const, .dst = dst, .imm = ci });
                if (self.types.bitWidth(expr.ty)) |bits| {
                    if (self.types.isUInt(expr.ty) and bits <= 64) {
                        try self.emitOp(.{ .op = .imask, .dst = dst, .a = dst, .aux = bits });
                    } else if (self.types.isSInt(expr.ty) and bits <= 64) {
                        try self.emitOp(.{ .op = .isext, .flags = FlagSigned, .dst = dst, .a = dst, .aux = bits });
                    }
                }
                return dst;
            },
            .float_lit => |v| {
                const ci = if (expr.ty == self.types.t_f128) blk: {
                    const f128v: f128 = @floatCast(v);
                    const bits: u128 = @bitCast(f128v);
                    const words: [4]u32 = .{
                        @truncate(bits),
                        @truncate(bits >> 32),
                        @truncate(bits >> 64),
                        @truncate(bits >> 96),
                    };
                    break :blk try self.addConst(.{ .f128_words = words });
                } else try self.addConst(.{ .float_val = v });
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_const, .flags = FlagFloat, .dst = dst, .imm = ci });
                return dst;
            },
            .bool_lit => |v| {
                const ci = try self.addConst(.{ .bool_val = v });
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_const, .dst = dst, .imm = ci });
                return dst;
            },
            .string_lit => |s| {
                const ci = try self.addConst(.{ .string_val = s });
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_const, .dst = dst, .imm = ci });
                return dst;
            },
            .slot_ref => |sr| {
                if (sr.is_global) {
                    if (self.global_slots.get(sr.slot)) |gidx| {
                        const dst = self.allocReg();
                        try self.emitOp(.{ .op = .load_global, .dst = dst, .aux = gidx });
                        return dst;
                    }
                }
                if (self.slot_addr_reg.get(sr.slot)) |addr_r| {
                    const dst = self.allocReg();
                    try self.emitOp(.{ .op = .load, .dst = dst, .a = addr_r });
                    return dst;
                }
                return try self.getSlotReg(sr.slot);
            },
            .proc_ref => |pid| {
                const ci = try self.addConst(.{ .proc_val = pid });
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_const, .dst = dst, .imm = ci });
                return dst;
            },
            .ref_expr => |re| {
                if (re.inner.kind == .slot_ref) {
                    const sr = re.inner.kind.slot_ref;
                    const sz: u32 = @intCast(self.types.sizeOf(re.inner.ty));
                    const addr_r = try self.getSlotAddr(sr.slot, sz, sr.is_const);
                    // Ensure current slot value is materialized in the addressable slot before referencing.
                    if (sr.is_global) {
                        if (self.global_slots.get(sr.slot)) |gidx| {
                            const gv_r = self.allocReg();
                            try self.emitOp(.{ .op = .load_global, .dst = gv_r, .aux = gidx });
                            try self.emitOp(.{ .op = .set_rw, .dst = addr_r });
                            try self.emitOp(.{ .op = .store, .a = addr_r, .b = gv_r });
                            if (sr.is_const) {
                                try self.emitOp(.{ .op = .set_ro, .dst = addr_r });
                            }
                        }
                    } else if (self.slot_to_reg.get(sr.slot)) |vr| {
                        try self.emitOp(.{ .op = .set_rw, .dst = addr_r });
                        try self.emitOp(.{ .op = .store, .a = addr_r, .b = vr });
                        if (sr.is_const) {
                            try self.emitOp(.{ .op = .set_ro, .dst = addr_r });
                        }
                    }
                    const dst = self.allocReg();
                    try self.emitOp(.{
                        .op = .ref,
                        .flags = if (re.is_const_ref or sr.is_const) FlagReadOnly else 0,
                        .dst = dst,
                        .a = addr_r,
                    });
                    return dst;
                }
                const inner_r = try self.lowerExpr(re.inner);
                const addr_r = self.allocReg();
                try self.emitOp(.{ .op = .alloc_stack, .dst = addr_r, .aux = 8 });
                try self.emitOp(.{ .op = .store, .a = addr_r, .b = inner_r });
                if (re.is_const_ref) {
                    try self.emitOp(.{ .op = .set_ro, .dst = addr_r });
                }
                const dst = self.allocReg();
                try self.emitOp(.{
                    .op = .ref,
                    .flags = if (re.is_const_ref) FlagReadOnly else 0,
                    .dst = dst,
                    .a = addr_r,
                });
                return dst;
            },
            .cast => |c| {
                var src = try self.lowerExpr(c.expr);
                var has_proc_step = false;
                for (c.steps) |step| {
                    if (step.proc_id) |pid| {
                        has_proc_step = true;
                        const ci = try self.addConst(.{ .proc_val = pid });
                        const fn_r = self.allocReg();
                        try self.emitOp(.{ .op = .load_const, .dst = fn_r, .imm = ci });
                        const arg_r = self.allocReg();
                        try self.emitOp(.{ .op = .mov, .dst = arg_r, .a = src });
                        const res_r = self.allocReg();
                        try self.emitOp(.{
                            .op = .call_panic,
                            .dst = res_r,
                            .a = fn_r,
                            .b = arg_r,
                            .aux = 1,
                        });
                        src = res_r;
                    } else if (self.types.get(step.from).kind == .ref or self.types.get(step.from).kind == .elem_ref) {
                        has_proc_step = true;
                        const deref_r = self.allocReg();
                        try self.emitOp(.{ .op = .load, .dst = deref_r, .a = src });
                        src = deref_r;
                    }
                }
                if (has_proc_step) return src;
                const src_kind = self.types.get(c.expr.ty).kind;
                if (src_kind == .ref or src_kind == .elem_ref) {
                    const dst = self.allocReg();
                    try self.emitOp(.{ .op = .load, .dst = dst, .a = src });
                    return dst;
                }
                const dst = self.allocReg();
                const is_flt = self.types.isFloat(expr.ty);
                const bits: u32 = self.types.bitWidth(expr.ty) orelse 64;
                try self.emitOp(.{
                    .op = if (is_flt and self.types.isFloat(c.expr.ty)) .fcvt else .cast_implicit,
                    .flags = if (is_flt) FlagFloat else if (self.types.isSInt(expr.ty)) FlagSigned else 0,
                    .dst = dst,
                    .a = src,
                    .aux = bits,
                });
                return dst;
            },
            .decl => |d| {
                if (d.is_global) {
                    if (self.global_slots.get(d.slot)) |gidx| {
                        const val_r = if (d.value) |v| try self.lowerExpr(v) else blk: {
                            const zr = self.allocReg();
                            try self.emitOp(.{ .op = .load_zero, .dst = zr });
                            break :blk zr;
                        };
                        try self.emitOp(.{ .op = .store_global, .a = val_r, .aux = gidx });
                        return val_r;
                    }
                }
                const addr_r = try self.getSlotAddr(d.slot, @intCast(self.types.sizeOf(expr.ty)), false);
                // Temporarily RW during initialization / redeclaration slot reuse.
                try self.emitOp(.{ .op = .set_rw, .dst = addr_r });
                const val_r = if (d.value) |v| try self.lowerExpr(v) else blk: {
                    const zr = self.allocReg();
                    try self.emitOp(.{ .op = .load_zero, .dst = zr });
                    break :blk zr;
                };
                try self.emitOp(.{ .op = .store, .a = addr_r, .b = val_r });
                if (d.needs_init_call) {
                    const name_ci = try self.addConst(.{ .string_val = "init" });
                    const fn_r = self.allocReg();
                    try self.emitOp(.{ .op = .assoc_load, .dst = fn_r, .a = addr_r, .imm = name_ci });
                    const ret_r = self.allocReg();
                    try self.emitOp(.{ .op = .call_panic, .dst = ret_r, .a = fn_r, .b = addr_r, .aux = 1 });
                }
                if (d.is_const) {
                    try self.emitOp(.{ .op = .set_ro, .dst = addr_r });
                }
                const sr = try self.getSlotReg(d.slot);
                try self.emitOp(.{ .op = .mov, .dst = sr, .a = val_r });
                return val_r;
            },
            .assign => |a| {
                const val_r = try self.lowerExpr(a.value);
                switch (a.target) {
                    .drop => {},
                    .slot => |sid| {
                        if (self.global_slots.get(sid)) |gidx| {
                            try self.emitOp(.{ .op = .store_global, .a = val_r, .aux = gidx });
                        } else {
                            const addr_r = try self.getSlotAddr(sid, 8, false);
                            try self.emitOp(.{ .op = .store, .a = addr_r, .b = val_r });
                            const sr = try self.getSlotReg(sid);
                            try self.emitOp(.{ .op = .mov, .dst = sr, .a = val_r });
                        }
                    },
                    .call_ref => |cr| {
                        // Indirect write through reference/wrapper (triggers const trap if RO!).
                        const ref_r = try self.lowerCallRef(cr.callee, cr.args);
                        try self.emitOp(.{ .op = .store, .a = ref_r, .b = val_r });
                    },
                    .field => |fg| {
                        const target_r = try self.lowerExpr(fg.target);
                        const fidx = self.resolveFieldIdx(fg.target.ty, fg.field);
                        try self.emitOp(.{ .op = .store, .a = target_r, .b = val_r, .aux = fidx });
                    },
                }
                return val_r;
            },
            .binary => |b| {
                var lr = try self.lowerExpr(b.left);
                var rr = try self.lowerExpr(b.right);
                const dst = self.allocReg();
                const l_flt = self.types.isFloat(b.left.ty);
                const r_flt = self.types.isFloat(b.right.ty);
                const is_flt = l_flt or r_flt;
                if (is_flt) {
                    if (!l_flt) {
                        const fr = self.allocReg();
                        try self.emitOp(.{ .op = .host_call, .dst = fr, .a = lr, .aux = @intFromEnum(HostCallKind.i64_to_f64) });
                        lr = fr;
                    }
                    if (!r_flt) {
                        const fr = self.allocReg();
                        try self.emitOp(.{ .op = .host_call, .dst = fr, .a = rr, .aux = @intFromEnum(HostCallKind.i64_to_f64) });
                        rr = fr;
                    }
                }
                const is_signed = self.types.isSInt(b.left.ty) or b.left.ty == self.types.t_int_lit;
                const bits: u32 = self.types.bitWidth(expr.ty) orelse (self.types.bitWidth(b.left.ty) orelse 64);
                const flags: u8 = (if (is_flt) FlagFloat else 0) | (if (is_signed) FlagSigned else 0);
                const op: Opcode = switch (b.op) {
                    .add => if (is_flt) .fadd else .iadd,
                    .sub => if (is_flt) .fsub else .isub,
                    .mul => if (is_flt) .fmul else .imul,
                    .div => if (is_flt) .fdiv else .idiv,
                    .mod => .irem,
                    .eq => .cmp_eq,
                    .neq => .cmp_ne,
                    .lt => .cmp_lt,
                    .lte => .cmp_le,
                    .gt => .cmp_gt,
                    .gte => .cmp_ge,
                    .@"and" => .band,
                    .@"or" => .bor,
                    .xor => .bxor,
                };
                try self.emitOp(.{ .op = op, .flags = flags, .dst = dst, .a = lr, .b = rr, .aux = bits });
                return dst;
            },
            .unary => |u| {
                const xr = try self.lowerExpr(u.operand);
                const dst = self.allocReg();
                const is_flt = self.types.isFloat(u.operand.ty);
                const bits: u32 = self.types.bitWidth(u.operand.ty) orelse 64;
                const op: Opcode = switch (u.op) {
                    .neg => if (is_flt) .fneg else .ineg,
                    .pos => .mov,
                    .not => .bnot,
                };
                try self.emitOp(.{
                    .op = op,
                    .flags = if (is_flt) FlagFloat else if (self.types.isSInt(u.operand.ty)) FlagSigned else 0,
                    .dst = dst,
                    .a = xr,
                    .aux = bits,
                });
                return dst;
            },
            .block => |items| {
                try self.block_escapes.append(self.allocator, .empty);
                var last: u16 = self.allocReg();
                try self.emitOp(.{ .op = .load_zero, .dst = last });
                for (items) |it| {
                    last = try self.lowerExpr(it);
                }
                const end_pc: u32 = @intCast(self.code.items.len);
                var esc_list = self.block_escapes.pop().?;
                for (esc_list.items) |j| self.patchJump(j, end_pc);
                esc_list.deinit(self.allocator);
                return last;
            },
            .if_expr => |ie| {
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load_zero, .dst = dst });
                const cond_r = try self.lowerExpr(ie.cond);
                const j_else = if (ie.is_cond)
                    try self.emit(.{ .op = .jmp_if, .a = cond_r, .aux = 1 }) // invert: jump if false
                else
                    try self.emit(.{ .op = .jmp_fail, .a = cond_r });
                if (!ie.is_cond) {
                    try self.emitOp(.{ .op = .clear_fail });
                }
                const then_r = try self.lowerExpr(ie.then_branch);
                try self.emitOp(.{ .op = .mov, .dst = dst, .a = then_r });
                const j_end = try self.emit(.{ .op = .jmp });
                const else_pc: u32 = @intCast(self.code.items.len);
                self.patchJump(j_else, else_pc);
                if (!ie.is_cond) {
                    try self.emitOp(.{ .op = .clear_fail });
                }
                if (ie.else_branch) |eb| {
                    const else_r = try self.lowerExpr(eb);
                    try self.emitOp(.{ .op = .mov, .dst = dst, .a = else_r });
                }
                const end_pc: u32 = @intCast(self.code.items.len);
                self.patchJump(j_end, end_pc);
                return dst;
            },
            .loop_expr => |body| {
                const start_pc: u32 = @intCast(self.code.items.len);
                try self.loop_starts.append(self.allocator, start_pc);
                try self.loop_breaks.append(self.allocator, .empty);
                const body_r = try self.lowerExpr(body);
                _ = try self.emit(.{ .op = .jmp, .imm = start_pc });
                const end_pc: u32 = @intCast(self.code.items.len);
                _ = self.loop_starts.pop();
                var brks = self.loop_breaks.pop().?;
                for (brks.items) |j| self.patchJump(j, end_pc);
                brks.deinit(self.allocator);
                return body_r;
            },
            .brk => |b| {
                const vr = if (b.value) |v| try self.lowerExpr(v) else self.allocReg();
                const j = try self.emit(.{ .op = .jmp });
                const idx = self.loop_breaks.items.len - 1 - b.level;
                try self.loop_breaks.items[idx].append(self.allocator, j);
                return vr;
            },
            .cont => |level| {
                const idx = self.loop_starts.items.len - 1 - level;
                _ = try self.emit(.{ .op = .jmp, .imm = self.loop_starts.items[idx] });
                return self.allocReg();
            },
            .escape => |e| {
                const vr = if (e.value) |v| try self.lowerExpr(v) else self.allocReg();
                const j = try self.emit(.{ .op = .jmp });
                const idx = self.block_escapes.items.len - 1 - e.level;
                try self.block_escapes.items[idx].append(self.allocator, j);
                return vr;
            },
            .check_expr => |inner| {
                const cr = try self.lowerExpr(inner);
                const ok_j = try self.emit(.{ .op = .jmp_if, .a = cr, .aux = 0 });
                _ = try self.emit(.{ .op = .set_fail });
                const ok_pc: u32 = @intCast(self.code.items.len);
                self.patchJump(ok_j, ok_pc);
                return cr;
            },
            .logic_expr => |inner| {
                const dst = self.allocReg();
                const t_ci = try self.addConst(.{ .bool_val = true });
                const f_ci = try self.addConst(.{ .bool_val = false });
                _ = try self.emit(.{ .op = .clear_fail });
                _ = try self.lowerExpr(inner);
                const fail_j = try self.emit(.{ .op = .jmp_fail });
                _ = try self.emit(.{ .op = .load_const, .dst = dst, .imm = t_ci });
                const end_j = try self.emit(.{ .op = .jmp });
                const fail_pc: u32 = @intCast(self.code.items.len);
                self.patchJump(fail_j, fail_pc);
                _ = try self.emit(.{ .op = .clear_fail });
                _ = try self.emit(.{ .op = .load_const, .dst = dst, .imm = f_ci });
                const end_pc: u32 = @intCast(self.code.items.len);
                self.patchJump(end_j, end_pc);
                return dst;
            },
            .fail_expr => {
                _ = try self.emit(.{ .op = .set_fail });
                return self.allocReg();
            },
            .assert_expr => |ae| {
                const cr = try self.lowerExpr(ae.cond);
                const ok_j = try self.emit(.{ .op = .jmp_if, .a = cr, .aux = 0 });
                const msg_ci = if (ae.msg) |m| blk: {
                    if (m.kind == .string_lit) break :blk try self.addConst(.{ .string_val = m.kind.string_lit });
                    break :blk try self.addConst(.{ .string_val = "assertion failed" });
                } else try self.addConst(.{ .string_val = "assertion failed" });
                _ = try self.emit(.{ .op = .panic, .imm = msg_ci });
                const ok_pc: u32 = @intCast(self.code.items.len);
                self.patchJump(ok_j, ok_pc);
                return cr;
            },
            .panic_expr => |opt| {
                const msg = if (opt) |m| (if (m.kind == .string_lit) m.kind.string_lit else "panic") else "panic";
                const ci = try self.addConst(.{ .string_val = msg });
                _ = try self.emit(.{ .op = .panic, .imm = ci });
                return self.allocReg();
            },
            .ret => |vals| {
                const r = if (vals.len > 0) try self.lowerExpr(vals[0]) else blk: {
                    const zr = self.allocReg();
                    _ = try self.emit(.{ .op = .load_zero, .dst = zr });
                    break :blk zr;
                };
                _ = try self.emit(.{ .op = .ret, .a = r });
                return r;
            },
            .call => |c| {
                // Lower std.type / std.mod intrinsic builtins directly to bytecode opcodes (spec §10.2, §13.2, §13.3).
                if (c.callee.kind == .slot_ref) {
                    if (self.slot_names.get(c.callee.kind.slot_ref.slot)) |sname| {
                        if (try self.tryLowerBuiltinCall(sname, c.args)) |res_r| return res_r;
                    }
                }
                const callee_r = if (c.resolved_proc) |pid| blk: {
                    const ci = try self.addConst(.{ .proc_val = pid });
                    const cr = self.allocReg();
                    _ = try self.emit(.{ .op = .load_const, .dst = cr, .imm = ci });
                    break :blk cr;
                } else try self.lowerExpr(c.callee);

                // Lower args into truly contiguous registers starting at `first_arg`.
                const arg_regs = try self.allocator.alloc(u16, c.args.len);
                defer self.allocator.free(arg_regs);
                for (c.args, 0..) |a, i| {
                    arg_regs[i] = try self.lowerExpr(a);
                }
                const first_arg: u16 = self.next_reg;
                for (arg_regs) |ar| {
                    const tgt = self.allocReg();
                    _ = try self.emit(.{ .op = .mov, .dst = tgt, .a = ar });
                }
                const dst = self.allocReg();
                _ = try self.emit(.{
                    .op = if (c.propagate) .call_prop else .call_panic,
                    .dst = dst,
                    .a = callee_r,
                    .b = first_arg,
                    .aux = @intCast(c.args.len),
                });
                return dst;
            },
            .tuple => |items| {
                const base_r = self.allocReg();
                try self.emitOp(.{ .op = .alloc_stack, .dst = base_r, .aux = @intCast(@max(items.len, 1)) });
                for (items, 0..) |it, i| {
                    const vr = try self.lowerExpr(it);
                    try self.emitOp(.{ .op = .store, .a = base_r, .b = vr, .aux = @intCast(i) });
                }
                return base_r;
            },
            .struct_lit => |fields| {
                const base_r = self.allocReg();
                try self.emitOp(.{ .op = .alloc_stack, .dst = base_r, .aux = @intCast(@max(fields.len, 1)) });
                for (fields, 0..) |f, i| {
                    const vr = try self.lowerExpr(f.value);
                    try self.emitOp(.{ .op = .store, .a = base_r, .b = vr, .aux = @intCast(i) });
                }
                return base_r;
            },
            .field_get => |fg| {
                const base_r = try self.lowerExpr(fg.target);
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .load, .dst = dst, .a = base_r, .aux = fg.field_idx });
                return dst;
            },
            .string_interp => |parts| {
                const empty_ci = try self.addConst(.{ .string_val = "" });
                const acc = self.allocReg();
                try self.emitOp(.{ .op = .load_const, .dst = acc, .imm = empty_ci });
                for (parts) |part| {
                    const pr = switch (part) {
                        .text => |t| blk_t: {
                            const ci = try self.addConst(.{ .string_val = t });
                            const r = self.allocReg();
                            try self.emitOp(.{ .op = .load_const, .dst = r, .imm = ci });
                            break :blk_t r;
                        },
                        .expr => |e| try self.lowerExpr(e),
                    };
                    try self.emitOp(.{ .op = .host_call, .dst = acc, .a = acc, .b = pr, .aux = @intFromEnum(HostCallKind.str_concat) });
                }
                return acc;
            },
            .multi_decl => |md| {
                const val_r = try self.lowerExpr(md.value);
                for (md.slots, 0..) |sid, i| {
                    if (sid == std.math.maxInt(sema_mod.SlotId)) continue;
                    const elem_r = self.allocReg();
                    try self.emitOp(.{ .op = .load, .dst = elem_r, .a = val_r, .aux = @intCast(i) });
                    if (self.global_slots.get(sid)) |gidx| {
                        try self.emitOp(.{ .op = .store_global, .a = elem_r, .aux = gidx });
                    } else {
                        const addr_r = try self.getSlotAddr(sid, 8, false);
                        try self.emitOp(.{ .op = .set_rw, .dst = addr_r });
                        try self.emitOp(.{ .op = .store, .a = addr_r, .b = elem_r });
                        if (md.is_consts[i]) {
                            try self.emitOp(.{ .op = .set_ro, .dst = addr_r });
                        }
                        const sr = try self.getSlotReg(sid);
                        try self.emitOp(.{ .op = .mov, .dst = sr, .a = elem_r });
                    }
                }
                return val_r;
            },
            .multi_assign => |ma| {
                const val_r = try self.lowerExpr(ma.value);
                for (ma.targets, 0..) |t, i| {
                    switch (t) {
                        .drop => {},
                        .slot => |sid| {
                            const elem_r = self.allocReg();
                            try self.emitOp(.{ .op = .load, .dst = elem_r, .a = val_r, .aux = @intCast(i) });
                            if (self.global_slots.get(sid)) |gidx| {
                                try self.emitOp(.{ .op = .store_global, .a = elem_r, .aux = gidx });
                            } else {
                                const addr_r = try self.getSlotAddr(sid, 8, false);
                                try self.emitOp(.{ .op = .store, .a = addr_r, .b = elem_r });
                                const sr = try self.getSlotReg(sid);
                                try self.emitOp(.{ .op = .mov, .dst = sr, .a = elem_r });
                            }
                        },
                        .field => |fg| {
                            const elem_r = self.allocReg();
                            try self.emitOp(.{ .op = .load, .dst = elem_r, .a = val_r, .aux = @intCast(i) });
                            const target_r = try self.lowerExpr(fg.target);
                            const fidx = self.resolveFieldIdx(fg.target.ty, fg.field);
                            try self.emitOp(.{ .op = .store, .a = target_r, .b = elem_r, .aux = fidx });
                        },
                        .call_ref => |cr| {
                            const elem_r = self.allocReg();
                            try self.emitOp(.{ .op = .load, .dst = elem_r, .a = val_r, .aux = @intCast(i) });
                            const ref_r = try self.lowerCallRef(cr.callee, cr.args);
                            try self.emitOp(.{ .op = .store, .a = ref_r, .b = elem_r });
                        },
                    }
                }
                return val_r;
            },
            .assoc_const => |ac| {
                const name_ci = try self.addConst(.{ .string_val = ac.name });
                const dst = self.allocReg();
                _ = try self.emit(.{ .op = .assoc_load, .dst = dst, .aux = ac.owner, .imm = name_ci });
                return dst;
            },
            .builtin_call => |bc_call| {
                return try self.lowerBuiltinCall(bc_call.name, bc_call.args);
            },
        }
    }

    fn lowerBuiltinCall(self: *Lowerer, name: []const u8, args: []const *sema_mod.TypedExpr) LowerError!u16 {
        // Special handling for to_int / to_float convenience aliases.
        if (std.mem.eql(u8, name, "to_int")) {
            if (args.len == 0) {
                const zr = self.allocReg();
                try self.emitOp(.{ .op = .load_zero, .dst = zr });
                return zr;
            }
            const ar = try self.lowerExpr(args[0]);
            if (self.types.isFloat(args[0].ty)) {
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .host_call, .dst = dst, .a = ar, .aux = @intFromEnum(HostCallKind.f64_to_i64) });
                return dst;
            }
            return ar;
        }
        if (std.mem.eql(u8, name, "to_float")) {
            if (args.len == 0) {
                const zr = self.allocReg();
                try self.emitOp(.{ .op = .load_zero, .dst = zr });
                return zr;
            }
            const ar = try self.lowerExpr(args[0]);
            if (!self.types.isFloat(args[0].ty)) {
                const dst = self.allocReg();
                try self.emitOp(.{ .op = .host_call, .dst = dst, .a = ar, .aux = @intFromEnum(HostCallKind.i64_to_f64) });
                return dst;
            }
            return ar;
        }

        const kind: HostCallKind = if (std.mem.eql(u8, name, "print"))
            .print
        else if (std.mem.eql(u8, name, "println"))
            .println
        else if (std.mem.eql(u8, name, "eprint"))
            .eprint
        else if (std.mem.eql(u8, name, "eprintln"))
            .eprintln
        else if (std.mem.eql(u8, name, "fs_exists"))
            .fs_exists
        else if (std.mem.eql(u8, name, "fs_read_all"))
            .fs_read_all
        else if (std.mem.eql(u8, name, "fs_write_all"))
            .fs_write_all
        else if (std.mem.eql(u8, name, "monotonic_ns"))
            .monotonic_ns
        else if (std.mem.eql(u8, name, "realtime_ns"))
            .realtime_ns
        else if (std.mem.eql(u8, name, "str_concat"))
            .str_concat
        else if (std.mem.eql(u8, name, "str_len") or std.mem.eql(u8, name, "len"))
            .str_len
        else if (std.mem.eql(u8, name, "str_ptr"))
            .str_ptr
        else if (std.mem.eql(u8, name, "rand_u64"))
            .rand_u64
        else if (std.mem.eql(u8, name, "dynlib_open"))
            .dynlib_open
        else if (std.mem.eql(u8, name, "dynlib_sym"))
            .dynlib_sym
        else if (std.mem.eql(u8, name, "dynlib_close"))
            .dynlib_close
        else if (std.mem.eql(u8, name, "dynlib_call"))
            .dynlib_call
        else if (std.mem.eql(u8, name, "dynlib_call_f64"))
            .dynlib_call_f64
        else if (std.mem.eql(u8, name, "alloc_buf"))
            .alloc_buf
        else if (std.mem.eql(u8, name, "read_u8"))
            .read_u8
        else if (std.mem.eql(u8, name, "read_u16"))
            .read_u16
        else if (std.mem.eql(u8, name, "read_i16"))
            .read_i16
        else if (std.mem.eql(u8, name, "read_u32"))
            .read_u32
        else if (std.mem.eql(u8, name, "read_i32"))
            .read_i32
        else if (std.mem.eql(u8, name, "read_u64"))
            .read_u64
        else if (std.mem.eql(u8, name, "read_i64"))
            .read_i64
        else if (std.mem.eql(u8, name, "read_f32"))
            .read_f32
        else if (std.mem.eql(u8, name, "read_f64"))
            .read_f64
        else if (std.mem.eql(u8, name, "write_u8"))
            .write_u8
        else if (std.mem.eql(u8, name, "write_u16"))
            .write_u16
        else if (std.mem.eql(u8, name, "write_i16"))
            .write_i16
        else if (std.mem.eql(u8, name, "write_u32"))
            .write_u32
        else if (std.mem.eql(u8, name, "write_i32"))
            .write_i32
        else if (std.mem.eql(u8, name, "write_u64"))
            .write_u64
        else if (std.mem.eql(u8, name, "write_i64"))
            .write_i64
        else if (std.mem.eql(u8, name, "write_f32"))
            .write_f32
        else if (std.mem.eql(u8, name, "write_f64"))
            .write_f64
        else if (std.mem.eql(u8, name, "memcpy_raw") or std.mem.eql(u8, name, "mem_copy"))
            .mem_copy
        else if (std.mem.eql(u8, name, "mem_zero"))
            .mem_zero
        else if (std.mem.eql(u8, name, "sext32"))
            .sext32
        else if (std.mem.eql(u8, name, "f32_to_bits"))
            .f32_to_bits
        else if (std.mem.eql(u8, name, "bits_to_f32"))
            .bits_to_f32
        else if (std.mem.eql(u8, name, "f64_to_bits"))
            .f64_to_bits
        else if (std.mem.eql(u8, name, "bits_to_f64"))
            .bits_to_f64
        else if (std.mem.eql(u8, name, "i64_to_f64"))
            .i64_to_f64
        else if (std.mem.eql(u8, name, "f64_to_i64"))
            .f64_to_i64
        else if (std.mem.eql(u8, name, "proc_ptr"))
            .proc_ptr
        else if (std.mem.eql(u8, name, "syscall"))
            .syscall
        else if (std.mem.eql(u8, name, "read_stdin"))
            .read_stdin
        else if (std.mem.eql(u8, name, "write_hex"))
            .write_hex
        else
            return error.UnsupportedExpr;

        const dst = self.allocReg();
        switch (kind) {
            .dynlib_call, .dynlib_call_f64, .syscall, .mem_copy => {
                const a0: u16 = if (args.len >= 1) try self.lowerExpr(args[0]) else 0;
                const rest_count: usize = if (args.len > 1) args.len - 1 else 0;
                var first_rest: u16 = self.next_reg;
                // Evaluate all rest args first, then copy into contiguous registers so
                // sub-expressions cannot interleave between rest arg registers!
                const tmp_regs = try self.allocator.alloc(u16, rest_count);
                defer self.allocator.free(tmp_regs);
                for (0..rest_count) |i| {
                    var ar = try self.lowerExpr(args[1 + i]);
                    if (kind == .dynlib_call_f64 and !self.types.isFloat(args[1 + i].ty)) {
                        const fr = self.allocReg();
                        try self.emitOp(.{ .op = .host_call, .dst = fr, .a = ar, .aux = @intFromEnum(HostCallKind.i64_to_f64) });
                        ar = fr;
                    }
                    tmp_regs[i] = ar;
                }
                for (0..rest_count) |i| {
                    const tgt = self.allocReg();
                    if (i == 0) first_rest = tgt;
                    try self.emitOp(.{ .op = .mov, .dst = tgt, .a = tmp_regs[i] });
                }
                try self.emitOp(.{
                    .op = .host_call,
                    .dst = dst,
                    .a = a0,
                    .b = first_rest,
                    .aux = @intFromEnum(kind),
                    .imm = @intCast(rest_count),
                });
            },
            else => {
                const a0: u16 = if (args.len >= 1) try self.lowerExpr(args[0]) else 0;
                const a1: u16 = if (args.len >= 2) try self.lowerExpr(args[1]) else 0;
                var flags: u8 = 0;
                if ((kind == .write_f32 or kind == .write_f64) and args.len >= 2 and self.types.isFloat(args[1].ty)) {
                    flags |= FlagFloat;
                }
                try self.emitOp(.{
                    .op = .host_call,
                    .flags = flags,
                    .dst = dst,
                    .a = a0,
                    .b = a1,
                    .aux = @intFromEnum(kind),
                    .imm = @intCast(args.len),
                });
            },
        }
        return dst;
    }
};

pub fn lowerToBytecode(
    allocator: std.mem.Allocator,
    types: *const types_mod.TypeStore,
    typed_mod: *const sema_mod.TypedModule,
) LowerError!BcModule {
    var consts: std.ArrayListUnmanaged(ConstEntry) = .empty;
    var procs: std.ArrayListUnmanaged(BcProc) = .empty;
    var slot_names: std.AutoHashMapUnmanaged(sema_mod.SlotId, []const u8) = .empty;
    defer slot_names.deinit(allocator);
    var global_slots: std.AutoHashMapUnmanaged(sema_mod.SlotId, u32) = .empty;
    defer global_slots.deinit(allocator);
    for (typed_mod.globals.items, 0..) |g, gi| {
        try slot_names.put(allocator, g.id, g.name);
        try global_slots.put(allocator, g.id, @intCast(gi));
    }

    var needed_libs: std.ArrayListUnmanaged([]const u8) = .empty;
    for (typed_mod.links.items) |l| {
        try needed_libs.append(allocator, l.spec);
    }

    for (typed_mod.procs.items) |tp| {
        if (tp.ast_lit != null and !tp.is_specialized) {
            // Skip unspecialized abstract generic template body.
            var has_abs = false;
            for (tp.params) |pr| {
                if (types.isAbstract(pr.type_id)) {
                    has_abs = true;
                    break;
                }
            }
            if (has_abs) {
                try procs.append(allocator, .{
                    .id = tp.id,
                    .name = tp.name,
                    .param_count = @intCast(tp.params.len),
                    .reg_count = 1,
                    .code = &.{},
                });
                continue;
            }
        }
        var l: Lowerer = .{ .allocator = allocator, .types = types, .consts = consts, .slot_names = &slot_names, .global_slots = &global_slots };
        for (tp.params, 0..) |p, i| {
            const pr: u16 = @intCast(i);
            l.next_reg = pr + 1;
            try l.slot_to_reg.put(allocator, p.slot, pr);
            try slot_names.put(allocator, p.slot, p.name);
        }
        const res_r = try l.lowerExpr(tp.body);
        _ = try l.emit(.{ .op = .ret, .a = res_r });
        consts = l.consts;
        try procs.append(allocator, .{
            .id = tp.id,
            .name = tp.name,
            .param_count = @intCast(tp.params.len),
            .reg_count = @max(l.next_reg, 1),
            .code = try l.code.toOwnedSlice(allocator),
        });
    }

    // Lower top-level expressions into entry procedure.
    var entry_l: Lowerer = .{ .allocator = allocator, .types = types, .consts = consts, .slot_names = &slot_names, .global_slots = &global_slots };
    var last_r: u16 = entry_l.allocReg();
    _ = try entry_l.emit(.{ .op = .load_zero, .dst = last_r });
    for (typed_mod.top_exprs.items) |te| {
        last_r = try entry_l.lowerExpr(te);
    }
    _ = try entry_l.emit(.{ .op = .ret, .a = last_r });
    consts = entry_l.consts;

    const entry_id: u32 = @intCast(procs.items.len);
    try procs.append(allocator, .{
        .id = entry_id,
        .name = "__entry",
        .param_count = 0,
        .reg_count = @max(entry_l.next_reg, 1),
        .code = try entry_l.code.toOwnedSlice(allocator),
    });

    return .{
        .procs = try procs.toOwnedSlice(allocator),
        .consts = try consts.toOwnedSlice(allocator),
        .entry_proc_id = entry_id,
        .global_count = @intCast(typed_mod.globals.items.len),
        .needed_libs = try needed_libs.toOwnedSlice(allocator),
    };
}

pub fn disassemble(mod: BcModule, w: *std.Io.Writer) std.Io.Writer.Error!void {
    for (mod.procs) |p| {
        try w.print("proc #{d} {s} (params={d}, regs={d}):\n", .{ p.id, p.name, p.param_count, p.reg_count });
        for (p.code, 0..) |inst, i| {
            try w.print("  {d:0>4}: {s} dst=r{d} a=r{d} b=r{d} aux={d} imm={d}\n", .{
                i, @tagName(inst.op), inst.dst, inst.a, inst.b, inst.aux, inst.imm,
            });
        }
    }
}
