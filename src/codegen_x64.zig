const std = @import("std");
const ast = @import("ast.zig");
const module = @import("module.zig");
const types_mod = @import("types.zig");
const sema_mod = @import("sema.zig");
const vm_mod = @import("vm.zig");
const sandbox = @import("sandbox.zig");

const LOAD_ADDR: u64 = 0x400000;
const ELF_HEADER_SIZE: u64 = 64;
const PHDR_SIZE: u64 = 56;
const CODE_OFFSET: u64 = ELF_HEADER_SIZE + PHDR_SIZE; // 120 bytes

const Patch = struct {
    offset: usize,
    target_label: usize,
};

const AddrPatch = struct {
    offset: usize, // offset of u64 immediate inside code buffer
    rodata_offset: usize,
};

const PicRodataPatch = struct {
    offset: usize, // offset of i32 disp32 inside code buffer (RIP = offset + 4)
    rodata_offset: usize,
};

const GotSym = enum(usize) {
    dlopen = 0,
    dlsym = 1,
    dlclose = 2,
    calloc = 3,
};

const GotPatch = struct {
    offset: usize, // offset of u64 immediate inside code buffer
    sym: GotSym,
};

const Label = struct {
    offset: ?usize = null,
};

const Local = struct {
    name: []const u8,
    slot: i32, // negative offset in bytes from rbp: [rbp + slot]
    is_string: bool = false,
    str_len_slot: i32 = 0,
    is_float: bool = false,
    is_bool: bool = false,
    is_array: bool = false,
    arr_len: usize = 0,
    struct_fields: []const []const u8 = &.{},
    is_proc: bool = false,
};

const ProcDef = struct {
    name: []const u8,
    label: usize,
    params: []const ast.ProcParam,
    returns: []const ast.ProcReturn,
    body: *const ast.Expr,
    returns_float: bool = false,
};

fn isBoolCondExpr(self: *const Emitter, expr: *const ast.Expr) bool {
    return switch (expr.*) {
        .bool_lit, .logic_expr => true,
        .ident => |name| if (self.findLocal(name)) |loc| loc.is_bool else false,
        .unary => |u| u.op == .not,
        .binary => |b| switch (b.op) {
            .eq, .neq, .lt, .lte, .gt, .gte => true,
            .@"and", .@"or", .xor => isBoolCondExpr(self, b.left) and isBoolCondExpr(self, b.right),
            else => false,
        },
        else => false,
    };
}

fn isFloatTypeName(name: ?[]const u8) bool {
    const n = name orelse return false;
    return std.mem.eql(u8, n, "float") or std.mem.eql(u8, n, "f32") or std.mem.eql(u8, n, "f64");
}

const LoopCtx = struct {
    start_label: usize,
    end_label: usize,
};

const BlockCtx = struct {
    end_label: usize,
};

const LineEntry = struct {
    pc_off: usize,
    line: u32,
};

const SymEntry = struct {
    name: []const u8,
    start_off: usize,
    end_off: usize,
};

const GlobalVar = struct {
    name: []const u8,
    slot_idx: u32,
    is_float: bool = false,
};

const GlobalPatch = struct {
    offset: usize,
    slot_idx: u32,
};

pub const CodegenError = error{
    UnsupportedExpr,
    UndefinedVariable,
    OutOfMemory,
};

pub const Emitter = struct {
    allocator: std.mem.Allocator,
    code: std.ArrayListUnmanaged(u8) = .empty,
    rodata: std.ArrayListUnmanaged(u8) = .empty,
    labels: std.ArrayListUnmanaged(Label) = .empty,
    rel32_patches: std.ArrayListUnmanaged(Patch) = .empty,
    addr_patches: std.ArrayListUnmanaged(AddrPatch) = .empty,
    pic_rodata_patches: std.ArrayListUnmanaged(PicRodataPatch) = .empty,
    got_patches: std.ArrayListUnmanaged(GotPatch) = .empty,
    global_vars: std.ArrayListUnmanaged(GlobalVar) = .empty,
    global_patches: std.ArrayListUnmanaged(GlobalPatch) = .empty,
    needed_libs: std.ArrayListUnmanaged([]const u8) = .empty,
    uses_dynlib: bool = false,
    needs_libc: bool = true,
    runpath: ?[]const u8 = null,
    locals: std.ArrayListUnmanaged(Local) = .empty,
    loops: std.ArrayListUnmanaged(LoopCtx) = .empty,
    blocks: std.ArrayListUnmanaged(BlockCtx) = .empty,
    next_slot: i32 = 0,
    min_slot: i32 = 0,
    comptime_values: *const std.AutoHashMapUnmanaged(*const ast.Expr, vm_mod.RegVal),
    // Tracks whether the most recently emitted expression produced a string (len in rcx)
    last_is_string: bool = false,
    last_str_len_static: ?usize = null,
    last_is_float: bool = false,
    last_is_array: bool = false,
    last_arr_len: usize = 0,
    last_struct_fields: []const []const u8 = &.{},
    procs: std.ArrayListUnmanaged(ProcDef) = .empty,
    print_int_label: ?usize = null,
    in_proc: bool = false,
    proc_epilogue_label: ?usize = null,
    proc_return_fields: []const []const u8 = &.{},
    line_entries: std.ArrayListUnmanaged(LineEntry) = .empty,
    symbols: std.ArrayListUnmanaged(SymEntry) = .empty,
    source_name: []const u8 = "main.hd",
    next_debug_line: u32 = 1,

    pub fn init(
        allocator: std.mem.Allocator,
        comptime_values: *const std.AutoHashMapUnmanaged(*const ast.Expr, vm_mod.RegVal),
    ) Emitter {
        return .{
            .allocator = allocator,
            .comptime_values = comptime_values,
        };
    }

    fn emit(self: *Emitter, byte: u8) !void {
        try self.code.append(self.allocator, byte);
    }

    fn emitBytes(self: *Emitter, bytes: []const u8) !void {
        try self.code.appendSlice(self.allocator, bytes);
    }

    fn emitU32(self: *Emitter, v: u32) !void {
        var buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &buf, v, .little);
        try self.emitBytes(&buf);
    }

    fn emitU64(self: *Emitter, v: u64) !void {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, v, .little);
        try self.emitBytes(&buf);
    }

    fn newLabel(self: *Emitter) !usize {
        const id = self.labels.items.len;
        try self.labels.append(self.allocator, .{});
        return id;
    }

    fn bindLabel(self: *Emitter, id: usize) void {
        self.labels.items[id].offset = self.code.items.len;
    }

    fn emitRel32Patch(self: *Emitter, label_id: usize) !void {
        const off = self.code.items.len;
        try self.emitU32(0);
        try self.rel32_patches.append(self.allocator, .{ .offset = off, .target_label = label_id });
    }

    fn emitMovRaxImm64(self: *Emitter, v: u64) !void {
        try self.emitBytes(&.{ 0x48, 0xB8 }); // mov rax, imm64
        try self.emitU64(v);
    }

    fn emitMovRegImm64(self: *Emitter, reg_opcode: u8, v: u64) !void {
        try self.emitBytes(&.{ 0x48, reg_opcode });
        try self.emitU64(v);
    }

    fn addRodata(self: *Emitter, bytes: []const u8) !usize {
        const off = self.rodata.items.len;
        try self.rodata.appendSlice(self.allocator, bytes);
        return off;
    }

    fn emitLoadRodata(self: *Emitter, rodata_off: usize) !void {
        try self.emitBytes(&.{ 0x48, 0xB8 }); // mov rax, imm64 (patched to LOAD_ADDR + rodata_base + rodata_off)
        const patch_off = self.code.items.len;
        try self.emitU64(0);
        try self.addr_patches.append(self.allocator, .{
            .offset = patch_off,
            .rodata_offset = rodata_off,
        });
    }

    fn allocLocal(self: *Emitter, name: []const u8, is_string: bool) !Local {
        for (self.locals.items) |*loc| {
            if (std.mem.eql(u8, loc.name, name)) {
                loc.is_string = is_string;
                return loc.*;
            }
        }
        self.next_slot -= 8;
        const slot = self.next_slot;
        var len_slot: i32 = 0;
        if (is_string) {
            self.next_slot -= 8;
            len_slot = self.next_slot;
        }
        if (self.next_slot < self.min_slot) self.min_slot = self.next_slot;
        const loc: Local = .{
            .name = name,
            .slot = slot,
            .is_string = is_string,
            .str_len_slot = len_slot,
        };
        try self.locals.append(self.allocator, loc);
        return loc;
    }

    fn findLocal(self: *const Emitter, name: []const u8) ?Local {
        var i = self.locals.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, self.locals.items[i].name, name)) {
                return self.locals.items[i];
            }
        }
        return null;
    }

    fn emitLoadGotSym(self: *Emitter, sym: GotSym) !void {
        self.uses_dynlib = true;
        // mov rax, imm64 (patched to GOT slot vaddr)
        try self.emitBytes(&.{ 0x48, 0xB8 });
        const patch_off = self.code.items.len;
        try self.emitU64(0);
        try self.got_patches.append(self.allocator, .{
            .offset = patch_off,
            .sym = sym,
        });
        // mov r11, [rax]
        try self.emitBytes(&.{ 0x4C, 0x8B, 0x18 });
    }

    /// Calls function pointer in `r11` with 16-byte aligned stack (preserves callee-saved r12).
    fn emitAlignedCallR11(self: *Emitter) !void {
        try self.emitBytes(&.{ 0x41, 0x54 }); // push r12
        try self.emitBytes(&.{ 0x49, 0x89, 0xE4 }); // mov r12, rsp
        try self.emitBytes(&.{ 0x48, 0x83, 0xE4, 0xF0 }); // and rsp, -16
        try self.emitBytes(&.{ 0x41, 0xFF, 0xD3 }); // call r11
        try self.emitBytes(&.{ 0x4C, 0x89, 0xE4 }); // mov rsp, r12
        try self.emitBytes(&.{ 0x41, 0x5C }); // pop r12
    }

    fn allocTempSlot(self: *Emitter) i32 {
        self.next_slot -= 8;
        if (self.next_slot < self.min_slot) self.min_slot = self.next_slot;
        return self.next_slot;
    }

    fn emitStoreSlot(self: *Emitter, slot: i32) !void {
        // mov [rbp + slot], rax
        try self.emitBytes(&.{ 0x48, 0x89, 0x85 });
        try self.emitU32(@bitCast(slot));
    }

    fn emitLoadSlot(self: *Emitter, slot: i32) !void {
        // mov rax, [rbp + slot]
        try self.emitBytes(&.{ 0x48, 0x8B, 0x85 });
        try self.emitU32(@bitCast(slot));
    }

    fn emitStoreRcxSlot(self: *Emitter, slot: i32) !void {
        // mov [rbp + slot], rcx
        try self.emitBytes(&.{ 0x48, 0x89, 0x8D });
        try self.emitU32(@bitCast(slot));
    }

    fn emitLoadRcxSlot(self: *Emitter, slot: i32) !void {
        // mov rcx, [rbp + slot]
        try self.emitBytes(&.{ 0x48, 0x8B, 0x8D });
        try self.emitU32(@bitCast(slot));
    }

    fn emitWriteFd1(self: *Emitter, rodata_off: usize, len: usize) !void {
        // mov rax, 1 (sys_write)
        try self.emitMovRegImm64(0xB8, 1);
        // mov rdi, 1 (stdout)
        try self.emitMovRegImm64(0xBF, 1);
        // mov rsi, ptr
        try self.emitBytes(&.{ 0x48, 0xBE });
        const patch_off = self.code.items.len;
        try self.emitU64(0);
        try self.addr_patches.append(self.allocator, .{
            .offset = patch_off,
            .rodata_offset = rodata_off,
        });
        // mov rdx, len
        try self.emitMovRegImm64(0xBA, @intCast(len));
        // syscall
        try self.emitBytes(&.{ 0x0F, 0x05 });
    }

    fn emitWriteFd(self: *Emitter, fd: u64, rodata_off: usize, len: usize) !void {
        try self.emitMovRegImm64(0xB8, 1); // sys_write
        try self.emitMovRegImm64(0xBF, fd);
        try self.emitBytes(&.{ 0x48, 0xBE }); // mov rsi, imm64
        const patch_off = self.code.items.len;
        try self.emitU64(0);
        try self.addr_patches.append(self.allocator, .{
            .offset = patch_off,
            .rodata_offset = rodata_off,
        });
        try self.emitMovRegImm64(0xBA, @intCast(len));
        try self.emitBytes(&.{ 0x0F, 0x05 });
    }

    fn emitExit(self: *Emitter, code: u64) !void {
        try self.emitMovRegImm64(0xB8, 60); // sys_exit
        try self.emitMovRegImm64(0xBF, code);
        try self.emitBytes(&.{ 0x0F, 0x05 });
    }

    fn emitValueLiteral(self: *Emitter, v: vm_mod.RegVal) !void {
        self.last_is_string = false;
        self.last_str_len_static = null;
        switch (v) {
            .unit => try self.emitBytes(&.{ 0x48, 0x31, 0xC0 }), // xor rax, rax
            .int_val => |iv| try self.emitMovRaxImm64(@bitCast(iv)),
            .bool_val => |bv| try self.emitMovRaxImm64(if (bv) 1 else 0),
            .string_val => |s| {
                const off = try self.addRodata(s);
                try self.emitLoadRodata(off);
                try self.emitMovRegImm64(0xB9, @intCast(s.len)); // mov rcx, len
                self.last_is_string = true;
                self.last_str_len_static = s.len;
            },
            .float_val => |fv| {
                const iv: i64 = @intFromFloat(fv);
                try self.emitMovRaxImm64(@bitCast(iv));
            },
            else => try self.emitBytes(&.{ 0x48, 0x31, 0xC0 }),
        }
        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx (no failure)
    }

    fn findProc(self: *const Emitter, name: []const u8) ?ProcDef {
        var i = self.procs.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, self.procs.items[i].name, name)) {
                return self.procs.items[i];
            }
        }
        return null;
    }

    fn emitPanicMsg(self: *Emitter, msg: []const u8) !void {
        const off = try self.addRodata(msg);
        try self.emitWriteFd(2, off, msg.len);
        try self.emitExit(1);
    }

    /// Emits a small reusable x86_64 helper that prints signed 64-bit integer in `rax` to stdout.
    fn emitPrintIntHelper(self: *Emitter) !void {
        const lbl = try self.newLabel();
        self.print_int_label = lbl;
        const done_lbl = try self.newLabel();
        const pos_lbl = try self.newLabel();
        const loop_lbl = try self.newLabel();

        try self.emit(0xE9); // jmp done_lbl (skip helper during inline execution)
        try self.emitRel32Patch(done_lbl);

        self.bindLabel(lbl);
        // push rbp; mov rbp, rsp; sub rsp, 32
        try self.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5, 0x48, 0x83, 0xEC, 0x20 });
        // r8 = sign flag (0), rdi = buffer end (rbp)
        try self.emitBytes(&.{ 0x4D, 0x31, 0xC0 }); // xor r8, r8
        try self.emitBytes(&.{ 0x48, 0x89, 0xEF }); // mov rdi, rbp
        // Check negative
        try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
        try self.emitBytes(&.{ 0x0F, 0x89 }); // jns pos_lbl
        try self.emitRel32Patch(pos_lbl);
        try self.emitBytes(&.{ 0x48, 0xF7, 0xD8 }); // neg rax
        try self.emitBytes(&.{ 0x49, 0xC7, 0xC0, 0x01, 0x00, 0x00, 0x00 }); // mov r8, 1
        self.bindLabel(pos_lbl);
        // rcx = 10
        try self.emitMovRegImm64(0xB9, 10);
        self.bindLabel(loop_lbl);
        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
        try self.emitBytes(&.{ 0x48, 0xF7, 0xF1 }); // div rcx (unsigned: rax = q, rdx = r)
        try self.emitBytes(&.{ 0x80, 0xC2, '0' }); // add dl, '0'
        try self.emitBytes(&.{ 0x48, 0xFF, 0xCF }); // dec rdi
        try self.emitBytes(&.{ 0x88, 0x17 }); // mov [rdi], dl
        try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
        try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz loop_lbl
        try self.emitRel32Patch(loop_lbl);
        // Add '-' if r8 != 0
        const no_minus = try self.newLabel();
        try self.emitBytes(&.{ 0x4D, 0x85, 0xC0 }); // test r8, r8
        try self.emitBytes(&.{ 0x0F, 0x84 }); // jz no_minus
        try self.emitRel32Patch(no_minus);
        try self.emitBytes(&.{ 0x48, 0xFF, 0xCF }); // dec rdi
        try self.emitBytes(&.{ 0xC6, 0x07, '-' }); // mov byte [rdi], '-'
        self.bindLabel(no_minus);
        // sys_write(1, rdi, rbp - rdi)
        try self.emitBytes(&.{ 0x48, 0x89, 0xFE }); // mov rsi, rdi
        try self.emitBytes(&.{ 0x48, 0x89, 0xEA }); // mov rdx, rbp
        try self.emitBytes(&.{ 0x48, 0x29, 0xFA }); // sub rdx, rdi
        try self.emitMovRegImm64(0xB8, 1); // sys_write
        try self.emitMovRegImm64(0xBF, 1); // stdout
        try self.emitBytes(&.{ 0x0F, 0x05 }); // syscall
        // mov rsp, rbp; pop rbp; ret
        try self.emitBytes(&.{ 0x48, 0x89, 0xEC, 0x5D, 0xC3 });

        self.bindLabel(done_lbl);
    }

    fn emitCallPrintInt(self: *Emitter) !void {
        const lbl = self.print_int_label orelse return error.UnsupportedExpr;
        try self.emit(0xE8); // call rel32
        try self.emitRel32Patch(lbl);
    }

    fn recordLine(self: *Emitter, line: u32) !void {
        try self.line_entries.append(self.allocator, .{
            .pc_off = self.code.items.len,
            .line = line,
        });
    }

    fn emitProcBody(self: *Emitter, pd: ProcDef) !void {
        const skip_lbl = try self.newLabel();
        try self.emit(0xE9); // jmp skip_lbl (don't fall into proc body)
        try self.emitRel32Patch(skip_lbl);

        const proc_start_off = self.code.items.len;
        self.bindLabel(pd.label);
        if (pd.name.len > 0) {
            try self.recordLine(self.next_debug_line);
        }
        // Save caller state
        const saved_locals = self.locals;
        const saved_next_slot = self.next_slot;
        const saved_min_slot = self.min_slot;
        const saved_in_proc = self.in_proc;
        const saved_epilogue = self.proc_epilogue_label;
        const saved_ret_fields = self.proc_return_fields;
        const saved_loops = self.loops;
        const saved_blocks = self.blocks;

        self.locals = .empty;
        self.next_slot = 0;
        self.min_slot = 0;
        self.in_proc = true;
        const epilogue_lbl = try self.newLabel();
        self.proc_epilogue_label = epilogue_lbl;
        self.loops = .empty;
        self.blocks = .empty;

        var ret_fields_list: std.ArrayListUnmanaged([]const u8) = .empty;
        for (pd.returns) |r| {
            try ret_fields_list.append(self.allocator, r.name orelse "");
        }
        self.proc_return_fields = try ret_fields_list.toOwnedSlice(self.allocator);

        // Prologue: push rbp; mov rbp, rsp; sub rsp, <patched frame size>
        try self.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC });
        const frame_patch_off = self.code.items.len;
        try self.emitU32(512);

        // Spill register params (rdi, rsi, rdx, rcx, r8, r9) into local slots
        for (pd.params, 0..) |p, i| {
            const loc = try self.allocLocal(p.name, false);
            if (isFloatTypeName(if (p.type_expr) |te| te.simpleName() else null)) {
                self.locals.items[self.locals.items.len - 1].is_float = true;
            }
            switch (i) {
                0 => try self.emitBytes(&.{ 0x48, 0x89, 0xBD }), // mov [rbp + slot], rdi
                1 => try self.emitBytes(&.{ 0x48, 0x89, 0xB5 }), // mov [rbp + slot], rsi
                2 => try self.emitBytes(&.{ 0x48, 0x89, 0x95 }), // mov [rbp + slot], rdx
                3 => try self.emitBytes(&.{ 0x48, 0x89, 0x8D }), // mov [rbp + slot], rcx
                4 => try self.emitBytes(&.{ 0x4C, 0x89, 0x85 }), // mov [rbp + slot], r8
                5 => try self.emitBytes(&.{ 0x4C, 0x89, 0x8D }), // mov [rbp + slot], r9
                else => try self.emitBytes(&.{ 0x48, 0x89, 0x85 }),
            }
            try self.emitU32(@bitCast(loc.slot));
        }

        try self.emitExpr(pd.body);

        // Patch frame size to cover all locals and temp slots (16-byte aligned + headroom).
        const needed: u32 = @intCast(-self.min_slot);
        const frame_sz: u32 = std.mem.alignForward(u32, needed + 64, 16);
        std.mem.writeInt(u32, self.code.items[frame_patch_off..][0..4], frame_sz, .little);

        self.bindLabel(epilogue_lbl);
        // Epilogue: mov rsp, rbp; pop rbp; ret
        try self.emitBytes(&.{ 0x48, 0x89, 0xEC, 0x5D, 0xC3 });
        const proc_end_off = self.code.items.len;
        if (pd.name.len > 0) {
            try self.symbols.append(self.allocator, .{
                .name = pd.name,
                .start_off = proc_start_off,
                .end_off = proc_end_off,
            });
        }

        // Restore caller state
        self.locals = saved_locals;
        self.next_slot = saved_next_slot;
        self.min_slot = saved_min_slot;
        self.in_proc = saved_in_proc;
        self.proc_epilogue_label = saved_epilogue;
        self.proc_return_fields = saved_ret_fields;
        self.loops = saved_loops;
        self.blocks = saved_blocks;

        self.bindLabel(skip_lbl);
    }

    fn emitIndexAccess(self: *Emitter, target: *const ast.Expr, key: *const ast.Expr) CodegenError!void {
        try self.emitExpr(target);
        const arr_len = self.last_arr_len;
        const is_arr = self.last_is_array;
        try self.emit(0x50); // push ptr
        try self.emitExpr(key); // idx in rax
        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, rax (idx)
        try self.emit(0x58); // pop rax (ptr)

        if (is_arr) {
            // Bounds check: 0 <= idx < arr_len
            const oob_lbl = try self.newLabel();
            const ok_lbl = try self.newLabel();
            try self.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
            try self.emitBytes(&.{ 0x0F, 0x88 }); // js oob_lbl (idx < 0)
            try self.emitRel32Patch(oob_lbl);
            try self.emitBytes(&.{ 0x48, 0x81, 0xF9 }); // cmp rcx, arr_len
            try self.emitU32(@intCast(arr_len));
            try self.emitBytes(&.{ 0x0F, 0x8D }); // jge oob_lbl (idx >= arr_len)
            try self.emitRel32Patch(oob_lbl);
            try self.emit(0xE9); // jmp ok_lbl
            try self.emitRel32Patch(ok_lbl);
            self.bindLabel(oob_lbl);
            try self.emitPanicMsg("panic: index out of bounds\n");
            self.bindLabel(ok_lbl);
        }

        // Load [rax + rcx * 8]
        try self.emitBytes(&.{ 0x48, 0x8B, 0x04, 0xC8 }); // mov rax, [rax + rcx*8]
        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
        self.last_is_string = false;
        self.last_is_array = false;
    }

    pub fn emitExpr(self: *Emitter, expr: *const ast.Expr) CodegenError!void {
        self.last_is_string = false;
        self.last_str_len_static = null;
        self.last_is_float = false;
        self.last_is_array = false;
        self.last_arr_len = 0;
        self.last_struct_fields = &.{};

        switch (expr.*) {
            .unit => {
                try self.emitBytes(&.{ 0x48, 0x31, 0xC0 }); // xor rax, rax
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
            },
            .int_lit => |v| {
                try self.emitMovRaxImm64(@bitCast(@as(i64, @intCast(v))));
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .bool_lit => |v| {
                try self.emitMovRaxImm64(if (v) 1 else 0);
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .float_lit => |v| {
                const bits: u64 = @bitCast(v);
                try self.emitMovRaxImm64(bits);
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                self.last_is_float = true;
            },
            .comptime_expr => {
                if (self.comptime_values.get(expr)) |cv| {
                    try self.emitValueLiteral(cv);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
            },
            .build_block => {
                try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
            },
            .string => |parts| {
                // Static string literal (no interpolation) or compile-time-folded string interpolation
                var buf: std.ArrayListUnmanaged(u8) = .empty;
                for (parts) |p| switch (p) {
                    .text => |t| try buf.appendSlice(self.allocator, t),
                    .expr => |inner| {
                        if (inner.* == .comptime_expr) {
                            if (self.comptime_values.get(inner)) |cv| {
                                switch (cv) {
                                    .string_val => |s| try buf.appendSlice(self.allocator, s),
                                    .int_val => |iv| {
                                        var aw: std.Io.Writer.Allocating = .init(self.allocator);
                                        defer aw.deinit();
                                        aw.writer.print("{d}", .{iv}) catch return error.OutOfMemory;
                                        try buf.appendSlice(self.allocator, aw.written());
                                    },
                                    .float_val => |fv| {
                                        var aw: std.Io.Writer.Allocating = .init(self.allocator);
                                        defer aw.deinit();
                                        aw.writer.print("{d}", .{fv}) catch return error.OutOfMemory;
                                        try buf.appendSlice(self.allocator, aw.written());
                                    },
                                    .bool_val => |bv| try buf.appendSlice(self.allocator, if (bv) "true" else "false"),
                                    else => {},
                                }
                                continue;
                            }
                        }
                        if (inner.* == .int_lit) {
                            var aw: std.Io.Writer.Allocating = .init(self.allocator);
                            defer aw.deinit();
                            aw.writer.print("{d}", .{inner.int_lit}) catch return error.OutOfMemory;
                            try buf.appendSlice(self.allocator, aw.written());
                            continue;
                        }
                        return error.UnsupportedExpr;
                    },
                };
                const str = try buf.toOwnedSlice(self.allocator);
                const off = try self.addRodata(str);
                try self.rodata.append(self.allocator, 0); // NUL-terminate for C FFI
                try self.emitLoadRodata(off);
                try self.emitMovRegImm64(0xB9, @intCast(str.len)); // mov rcx, len
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                self.last_is_string = true;
                self.last_str_len_static = str.len;
            },
            .ident => |name| {
                if (self.findLocal(name)) |loc| {
                    try self.emitLoadSlot(loc.slot);
                    if (loc.is_string) {
                        try self.emitLoadRcxSlot(loc.str_len_slot);
                        self.last_is_string = true;
                    }
                    if (loc.is_float) {
                        self.last_is_float = true;
                    }
                    if (loc.is_array) {
                        self.last_is_array = true;
                        self.last_arr_len = loc.arr_len;
                    }
                    if (loc.struct_fields.len > 0) {
                        self.last_struct_fields = loc.struct_fields;
                    }
                    try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                } else {
                    var found_g: ?GlobalVar = null;
                    var gi = self.global_vars.items.len;
                    while (gi > 0) {
                        gi -= 1;
                        if (std.mem.eql(u8, self.global_vars.items[gi].name, name)) {
                            found_g = self.global_vars.items[gi];
                            break;
                        }
                    }
                    const gv = found_g orelse return error.UndefinedVariable;
                    // mov r11, imm64 (patched to globals_vaddr + gv.slot_idx * 8)
                    try self.emitBytes(&.{ 0x49, 0xBB });
                    const p_off = self.code.items.len;
                    try self.emitBytes(&.{ 0, 0, 0, 0, 0, 0, 0, 0 });
                    try self.global_patches.append(self.allocator, .{ .offset = p_off, .slot_idx = gv.slot_idx });
                    try self.emitBytes(&.{ 0x49, 0x8B, 0x03 }); // mov rax, qword ptr [r11]
                    if (gv.is_float) self.last_is_float = true;
                    try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                }
            },
            .tuple => |items| {
                const base_slot = self.next_slot - @as(i32, @intCast(items.len * 8));
                self.next_slot = base_slot;
                for (items, 0..) |item, i| {
                    try self.emitExpr(item);
                    const slot = base_slot + @as(i32, @intCast(i * 8));
                    try self.emitStoreSlot(slot);
                }
                // lea rax, [rbp + base_slot]
                try self.emitBytes(&.{ 0x48, 0x8D, 0x85 });
                try self.emitU32(@bitCast(base_slot));
                try self.emitMovRegImm64(0xB9, @intCast(items.len)); // mov rcx, len
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                self.last_is_array = true;
                self.last_arr_len = items.len;
            },
            .struct_lit => |fields| {
                const base_slot = self.next_slot - @as(i32, @intCast(fields.len * 8));
                self.next_slot = base_slot;
                const fnames = try self.allocator.alloc([]const u8, fields.len);
                for (fields, 0..) |f, i| {
                    try self.emitExpr(f.value);
                    const slot = base_slot + @as(i32, @intCast(i * 8));
                    try self.emitStoreSlot(slot);
                    fnames[i] = f.name;
                }
                // lea rax, [rbp + base_slot]
                try self.emitBytes(&.{ 0x48, 0x8D, 0x85 });
                try self.emitU32(@bitCast(base_slot));
                try self.emitMovRegImm64(0xB9, @intCast(fields.len));
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                self.last_is_array = true;
                self.last_arr_len = fields.len;
                self.last_struct_fields = fnames;
            },
            .field_access => |fa| {
                try self.emitExpr(fa.target);
                var field_idx: ?usize = null;
                for (self.last_struct_fields, 0..) |fn_name, i| {
                    if (std.mem.eql(u8, fn_name, fa.field)) {
                        field_idx = i;
                        break;
                    }
                }
                const idx = field_idx orelse return error.UndefinedVariable;
                // mov rax, [rax + idx * 8]
                try self.emitBytes(&.{ 0x48, 0x8B, 0x80 });
                try self.emitU32(@intCast(idx * 8));
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .ref_expr => |inner| {
                if (inner.* == .ident) {
                    const loc = self.findLocal(inner.ident) orelse return error.UndefinedVariable;
                    // lea rax, [rbp + loc.slot]
                    try self.emitBytes(&.{ 0x48, 0x8D, 0x85 });
                    try self.emitU32(@bitCast(loc.slot));
                    try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                    return;
                }
                try self.emitExpr(inner);
                self.next_slot -= 8;
                const slot = self.next_slot;
                try self.emitStoreSlot(slot);
                try self.emitBytes(&.{ 0x48, 0x8D, 0x85 });
                try self.emitU32(@bitCast(slot));
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .proc_lit => |pl| {
                const lbl = try self.newLabel();
                const pd: ProcDef = .{
                    .name = "",
                    .label = lbl,
                    .params = pl.params,
                    .returns = pl.returns,
                    .body = pl.body,
                };
                try self.emitProcBody(pd);
                try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
            },
            .decl => |d| {
                if (d.targets.len == 1) {
                    const name = d.targets[0].name orelse {
                        if (d.value) |v| try self.emitExpr(v);
                        return;
                    };
                    if (d.kind == .@"const" and d.value != null and d.value.?.* == .proc_lit) {
                        const pl = d.value.?.proc_lit;
                        const lbl = try self.newLabel();
                        const ret_flt = pl.returns.len == 1 and isFloatTypeName(pl.returns[0].type_expr.simpleName());
                        const pd: ProcDef = .{
                            .name = name,
                            .label = lbl,
                            .params = pl.params,
                            .returns = pl.returns,
                            .body = pl.body,
                            .returns_float = ret_flt,
                        };
                        try self.procs.append(self.allocator, pd);
                        try self.emitProcBody(pd);
                        var loc = try self.allocLocal(name, false);
                        loc.is_proc = true;
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (d.value) |v| {
                        try self.emitExpr(v);
                    } else {
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                    }
                    const is_str = self.last_is_string;
                    const is_flt = self.last_is_float;
                    const is_bl = if (d.value) |v| isBoolCondExpr(self, v) else false;
                    const is_arr = self.last_is_array;
                    const arr_len = self.last_arr_len;
                    const sf = self.last_struct_fields;
                    const loc = try self.allocLocal(name, is_str);
                    for (self.locals.items) |*l| {
                        if (std.mem.eql(u8, l.name, name)) {
                            l.is_float = is_flt;
                            l.is_bool = is_bl;
                            l.is_array = is_arr;
                            l.arr_len = arr_len;
                            l.struct_fields = sf;
                        }
                    }
                    try self.emitStoreSlot(loc.slot);
                    if (is_str) try self.emitStoreRcxSlot(loc.str_len_slot);
                    if (d.kind == .@"const" and !self.in_proc) {
                        const g_idx: u32 = @intCast(self.global_vars.items.len);
                        try self.global_vars.append(self.allocator, .{ .name = name, .slot_idx = g_idx, .is_float = is_flt });
                        try self.emitBytes(&.{ 0x49, 0xBB }); // mov r11, imm64
                        const p_off = self.code.items.len;
                        try self.emitBytes(&.{ 0, 0, 0, 0, 0, 0, 0, 0 });
                        try self.global_patches.append(self.allocator, .{ .offset = p_off, .slot_idx = g_idx });
                        try self.emitBytes(&.{ 0x49, 0x89, 0x03 }); // mov qword ptr [r11], rax
                    }
                } else {
                    if (d.value) |v| try self.emitExpr(v);
                    try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                    for (d.targets, 0..) |t, i| {
                        const name = t.name orelse continue;
                        const loc = try self.allocLocal(name, false);
                        try self.emitBytes(&.{ 0x49, 0x8B, 0x83 });
                        try self.emitU32(@intCast(i * 8));
                        try self.emitStoreSlot(loc.slot);
                    }
                }
            },
            .assign => |a| {
                try self.emitExpr(a.value);
                if (a.targets.len == 1) {
                    switch (a.targets[0]) {
                        .drop => {},
                        .expr => |te| if (te.* == .ident) {
                            const loc = self.findLocal(te.ident) orelse return error.UndefinedVariable;
                            try self.emitStoreSlot(loc.slot);
                            if (loc.is_string) try self.emitStoreRcxSlot(loc.str_len_slot);
                        },
                    }
                } else {
                    try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                    for (a.targets, 0..) |t, i| {
                        switch (t) {
                            .drop => {},
                            .expr => |te| if (te.* == .ident) {
                                const loc = self.findLocal(te.ident) orelse return error.UndefinedVariable;
                                try self.emitBytes(&.{ 0x49, 0x8B, 0x83 });
                                try self.emitU32(@intCast(i * 8));
                                try self.emitStoreSlot(loc.slot);
                            },
                        }
                    }
                }
            },
            .block => |items| {
                const end_lbl = try self.newLabel();
                try self.blocks.append(self.allocator, .{ .end_label = end_lbl });
                for (items) |item| {
                    try self.emitExpr(item);
                }
                _ = self.blocks.pop();
                self.bindLabel(end_lbl);
            },
            .escape => |j| {
                if (j.value) |v| {
                    try self.emitExpr(v);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
                if (self.blocks.items.len > j.level) {
                    const idx = self.blocks.items.len - 1 - j.level;
                    try self.emit(0xE9); // jmp rel32
                    try self.emitRel32Patch(self.blocks.items[idx].end_label);
                }
            },
            .unary => |u| {
                try self.emitExpr(u.operand);
                const op_flt = self.last_is_float;
                switch (u.op) {
                    .neg => {
                        if (op_flt) {
                            // Flip IEEE-754 f64 sign bit
                            try self.emitBytes(&.{ 0x48, 0xB9, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80 }); // mov rcx, 0x8000000000000000
                            try self.emitBytes(&.{ 0x48, 0x31, 0xC8 }); // xor rax, rcx
                            self.last_is_float = true;
                        } else {
                            try self.emitBytes(&.{ 0x48, 0xF7, 0xD8 }); // neg rax
                        }
                    },
                    .pos => self.last_is_float = op_flt,
                    .not => try self.emitBytes(&.{ 0x48, 0xF7, 0xD0 }), // not rax
                }
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .binary => |b| {
                try self.emitExpr(b.left);
                const left_flt = self.last_is_float;
                try self.emit(0x50); // push rax
                try self.emitExpr(b.right);
                const right_flt = self.last_is_float;
                try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, rax (right)
                try self.emit(0x58); // pop rax (left)
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx

                if ((left_flt or right_flt) and switch (b.op) {
                    .add, .sub, .mul, .div, .lt, .gt, .lte, .gte, .eq, .neq => true,
                    else => false,
                }) {
                    // Convert operands to xmm0 (left) and xmm1 (right)
                    if (left_flt) {
                        try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }); // movq xmm0, rax
                    } else {
                        try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC0 }); // cvtsi2sd xmm0, rax
                    }
                    if (right_flt) {
                        try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC9 }); // movq xmm1, rcx
                    } else {
                        try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC9 }); // cvtsi2sd xmm1, rcx
                    }
                    switch (b.op) {
                        .add => try self.emitBytes(&.{ 0xF2, 0x0F, 0x58, 0xC1 }), // addsd xmm0, xmm1
                        .sub => try self.emitBytes(&.{ 0xF2, 0x0F, 0x5C, 0xC1 }), // subsd xmm0, xmm1
                        .mul => try self.emitBytes(&.{ 0xF2, 0x0F, 0x59, 0xC1 }), // mulsd xmm0, xmm1
                        .div => try self.emitBytes(&.{ 0xF2, 0x0F, 0x5E, 0xC1 }), // divsd xmm0, xmm1
                        .eq, .neq, .lt, .gt, .lte, .gte => {
                            try self.emitBytes(&.{ 0x66, 0x0F, 0x2E, 0xC1 }); // ucomisd xmm0, xmm1
                            const setcc: u8 = switch (b.op) {
                                .eq => 0x94, // sete
                                .neq => 0x95, // setne
                                .lt => 0x92, // setb
                                .gt => 0x97, // seta
                                .lte => 0x96, // setbe
                                .gte => 0x93, // setae
                                else => unreachable,
                            };
                            try self.emitBytes(&.{ 0x0F, setcc, 0xC0 }); // setcc al
                            try self.emitBytes(&.{ 0x48, 0x0F, 0xB6, 0xC0 }); // movzx rax, al
                            self.last_is_float = false;
                            return;
                        },
                        else => unreachable,
                    }
                    try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                    self.last_is_float = true;
                    return;
                }

                switch (b.op) {
                    .add => try self.emitBytes(&.{ 0x48, 0x01, 0xC8 }), // add rax, rcx
                    .sub => try self.emitBytes(&.{ 0x48, 0x29, 0xC8 }), // sub rax, rcx
                    .mul => try self.emitBytes(&.{ 0x48, 0x0F, 0xAF, 0xC1 }), // imul rax, rcx
                    .@"and" => try self.emitBytes(&.{ 0x48, 0x21, 0xC8 }), // and rax, rcx
                    .@"or" => try self.emitBytes(&.{ 0x48, 0x09, 0xC8 }), // or rax, rcx
                    .xor => try self.emitBytes(&.{ 0x48, 0x31, 0xC8 }), // xor rax, rcx
                    .div, .mod => {
                        const ok_lbl = try self.newLabel();
                        const done_lbl = try self.newLabel();
                        try self.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
                        try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                        try self.emitRel32Patch(ok_lbl);
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0 }); // xor rax, rax
                        try self.emitMovRegImm64(0xBA, 1); // rdx = 1 (fail: div by zero)
                        try self.emit(0xE9); // jmp done_lbl
                        try self.emitRel32Patch(done_lbl);
                        self.bindLabel(ok_lbl);
                        try self.emitBytes(&.{ 0x48, 0x99 }); // cqo
                        try self.emitBytes(&.{ 0x48, 0xF7, 0xF9 }); // idiv rcx
                        if (b.op == .mod) {
                            try self.emitBytes(&.{ 0x48, 0x89, 0xD0 }); // mov rax, rdx
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                        self.bindLabel(done_lbl);
                    },
                    .eq, .neq, .lt, .gt, .lte, .gte => {
                        try self.emitBytes(&.{ 0x48, 0x39, 0xC8 }); // cmp rax, rcx
                        const setcc: u8 = switch (b.op) {
                            .eq => 0x94, // sete
                            .neq => 0x95, // setne
                            .lt => 0x9C, // setl
                            .gt => 0x9F, // setg
                            .lte => 0x9E, // setle
                            .gte => 0x9D, // setge
                            else => unreachable,
                        };
                        try self.emitBytes(&.{ 0x0F, setcc, 0xC0 }); // setcc al
                        try self.emitBytes(&.{ 0x48, 0x0F, 0xB6, 0xC0 }); // movzx rax, al
                    },
                }
            },
            .logic_expr => |inner| {
                try self.emitExpr(inner);
                try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                try self.emitBytes(&.{ 0x0F, 0x94, 0xC0 }); // sete al (1 if succeeded, 0 if failed)
                try self.emitBytes(&.{ 0x48, 0x0F, 0xB6, 0xC0 }); // movzx rax, al
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
            },
            .check_expr => |inner| {
                try self.emitExpr(inner);
                const ok_lbl = try self.newLabel();
                try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                try self.emitRel32Patch(ok_lbl);
                try self.emitMovRegImm64(0xBA, 1); // rdx = 1 (fail)
                self.bindLabel(ok_lbl);
            },
            .fail_expr => {
                try self.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                try self.emitMovRegImm64(0xBA, 1); // rdx = 1 (fail)
            },
            .assert_expr => |ae| {
                const ok_lbl = try self.newLabel();
                try self.emitExpr(ae.cond);
                try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                try self.emitRel32Patch(ok_lbl);
                // exit_group(1)
                try self.emitMovRegImm64(0xB8, 231);
                try self.emitMovRegImm64(0xBF, 1);
                try self.emitBytes(&.{ 0x0F, 0x05 });
                self.bindLabel(ok_lbl);
            },
            .panic_expr => {
                // exit_group(1)
                try self.emitMovRegImm64(0xB8, 231);
                try self.emitMovRegImm64(0xBF, 1);
                try self.emitBytes(&.{ 0x0F, 0x05 });
            },
            .cast_expr => |ce| try self.emitExpr(ce.expr),
            .assoc_access => |aa| try self.emitExpr(aa.target),
            .if_expr => |ie| {
                const else_lbl = try self.newLabel();
                const end_lbl = try self.newLabel();
                try self.emitExpr(ie.cond);
                const is_cond = isBoolCondExpr(self, ie.cond);
                if (is_cond) {
                    // Spec §8.2 rule 4: Cond condition propagates failure (`rdx != 0`)
                    // past the `if`, and branches on boolean truthiness (`rax != 0`).
                    try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                    try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz end_lbl (propagate failure)
                    try self.emitRel32Patch(end_lbl);
                    try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                    try self.emitBytes(&.{ 0x0F, 0x84 }); // jz else_lbl
                    try self.emitRel32Patch(else_lbl);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                    try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz else_lbl (on failure)
                    try self.emitRel32Patch(else_lbl);
                }
                try self.emitExpr(ie.then_branch);
                try self.emit(0xE9); // jmp end_lbl
                try self.emitRel32Patch(end_lbl);
                self.bindLabel(else_lbl);
                if (ie.else_branch) |eb| {
                    try self.emitExpr(eb);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
                self.bindLabel(end_lbl);
            },
            .loop_expr => |body| {
                const start_lbl = try self.newLabel();
                const end_lbl = try self.newLabel();
                try self.loops.append(self.allocator, .{ .start_label = start_lbl, .end_label = end_lbl });
                self.bindLabel(start_lbl);
                try self.emitExpr(body);
                try self.emit(0xE9); // jmp start_lbl
                try self.emitRel32Patch(start_lbl);
                _ = self.loops.pop();
                self.bindLabel(end_lbl);
            },
            .brk => |j| {
                if (j.value) |v| {
                    try self.emitExpr(v);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
                if (self.loops.items.len > j.level) {
                    const idx = self.loops.items.len - 1 - j.level;
                    try self.emit(0xE9);
                    try self.emitRel32Patch(self.loops.items[idx].end_label);
                }
            },
            .cont => |level| {
                if (self.loops.items.len > level) {
                    const idx = self.loops.items.len - 1 - level;
                    try self.emit(0xE9);
                    try self.emitRel32Patch(self.loops.items[idx].start_label);
                }
            },
            .ret => |vals| {
                if (vals.len == 0) {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                } else if (vals.len == 1) {
                    try self.emitExpr(vals[0]);
                } else {
                    const base_slot = self.next_slot - @as(i32, @intCast(vals.len * 8));
                    self.next_slot = base_slot;
                    for (vals, 0..) |item, i| {
                        try self.emitExpr(item);
                        if (self.in_proc) {
                            // Propagate failure immediately if a return expression failed (rdx != 0)
                            const ok_lbl = try self.newLabel();
                            try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                            try self.emitBytes(&.{ 0x0F, 0x84 }); // jz ok_lbl
                            try self.emitRel32Patch(ok_lbl);
                            try self.emit(0xE9); // jmp proc_epilogue
                            try self.emitRel32Patch(self.proc_epilogue_label.?);
                            self.bindLabel(ok_lbl);
                        }
                        const slot = base_slot + @as(i32, @intCast(i * 8));
                        try self.emitStoreSlot(slot);
                    }
                    try self.emitBytes(&.{ 0x48, 0x8D, 0x85 }); // lea rax, [rbp + base_slot]
                    try self.emitU32(@bitCast(base_slot));
                    try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                }
                if (self.in_proc) {
                    try self.emit(0xE9); // jmp proc_epilogue
                    try self.emitRel32Patch(self.proc_epilogue_label.?);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax
                    try self.emitMovRegImm64(0xB8, 60); // sys_exit
                    try self.emitBytes(&.{ 0x0F, 0x05 });
                }
            },
            .call => |c| {
                if (c.callee.* == .ident) {
                    const name = c.callee.ident;
                    // Disambiguate `a[key]` indexing when callee is a non-proc local variable!
                    if (c.propagate and c.args.len == 1 and c.args[0].name == null and
                        self.findProc(name) == null and
                        !std.mem.eql(u8, name, "print") and
                        !std.mem.eql(u8, name, "println") and
                        !std.mem.eql(u8, name, "assert") and
                        !std.mem.eql(u8, name, "panic") and
                        !std.mem.eql(u8, name, "syscall"))
                    {
                        try self.emitIndexAccess(c.callee, c.args[0].value);
                        return;
                    }
                    if (std.mem.eql(u8, name, "print") or std.mem.eql(u8, name, "println")) {
                        for (c.args) |arg| {
                            if (arg.value.* == .string) {
                                for (arg.value.string) |part| switch (part) {
                                    .text => |t| {
                                        const off = try self.addRodata(t);
                                        try self.emitWriteFd1(off, t.len);
                                    },
                                    .expr => |inner| {
                                        try self.emitExpr(inner);
                                        if (self.last_is_string) {
                                            try self.emitBytes(&.{ 0x48, 0x89, 0xC6, 0x48, 0x89, 0xCA });
                                            try self.emitMovRegImm64(0xB8, 1);
                                            try self.emitMovRegImm64(0xBF, 1);
                                            try self.emitBytes(&.{ 0x0F, 0x05 });
                                        } else {
                                            try self.emitCallPrintInt();
                                        }
                                    },
                                };
                            } else {
                                try self.emitExpr(arg.value);
                                if (self.last_is_string) {
                                    try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // mov rsi, rax
                                    try self.emitBytes(&.{ 0x48, 0x89, 0xCA }); // mov rdx, rcx
                                    try self.emitMovRegImm64(0xB8, 1); // sys_write
                                    try self.emitMovRegImm64(0xBF, 1); // stdout
                                    try self.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                                } else {
                                    try self.emitCallPrintInt();
                                }
                            }
                        }
                        if (std.mem.eql(u8, name, "println")) {
                            const nl_off = try self.addRodata("\n");
                            try self.emitWriteFd1(nl_off, 1);
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "assert")) {
                        if (c.args.len >= 1) {
                            try self.emitExpr(c.args[0].value);
                            const ok_lbl = try self.newLabel();
                            try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                            try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                            try self.emitRel32Patch(ok_lbl);
                            if (c.args.len >= 2 and c.args[1].value.* == .string and c.args[1].value.string.len == 1 and c.args[1].value.string[0] == .text) {
                                const pfx_off = try self.addRodata("panic: ");
                                try self.emitWriteFd(2, pfx_off, 7);
                                const msg = c.args[1].value.string[0].text;
                                const msg_off = try self.addRodata(msg);
                                try self.emitWriteFd(2, msg_off, msg.len);
                                const nl_off = try self.addRodata("\n");
                                try self.emitWriteFd(2, nl_off, 1);
                                try self.emitExit(1);
                            } else {
                                try self.emitPanicMsg("panic: assertion failed\n");
                            }
                            self.bindLabel(ok_lbl);
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "len")) {
                        if (c.args.len == 1) {
                            try self.emitExpr(c.args[0].value);
                            if (self.last_is_string) {
                                try self.emitBytes(&.{ 0x48, 0x89, 0xC8 }); // mov rax, rcx
                            } else if (self.last_is_array) {
                                try self.emitMovRaxImm64(@intCast(self.last_arr_len));
                            } else {
                                try self.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                            }
                            try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            self.last_is_string = false;
                            self.last_is_array = false;
                            return;
                        }
                    }
                    if (std.mem.eql(u8, name, "dynlib_open")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax (path)
                        try self.emitMovRegImm64(0xBE, 1); // mov rsi, RTLD_LAZY (1)
                        try self.emitLoadGotSym(.dlopen);
                        try self.emitAlignedCallR11();
                        // Set rdx = 1 if NULL
                        const ok_lbl = try self.newLabel();
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                        try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                        try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                        try self.emitRel32Patch(ok_lbl);
                        try self.emitMovRegImm64(0xBA, 1); // rdx = 1 (fail)
                        self.bindLabel(ok_lbl);
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "dynlib_sym")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emit(0x50); // push handle
                        try self.emitExpr(c.args[1].value);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // mov rsi, rax (name)
                        try self.emit(0x5F); // pop rdi (handle)
                        try self.emitLoadGotSym(.dlsym);
                        try self.emitAlignedCallR11();
                        const ok_lbl = try self.newLabel();
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                        try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                        try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                        try self.emitRel32Patch(ok_lbl);
                        try self.emitMovRegImm64(0xBA, 1);
                        self.bindLabel(ok_lbl);
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "dynlib_close")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax
                        try self.emitLoadGotSym(.dlclose);
                        try self.emitAlignedCallR11();
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "dynlib_call")) {
                        const n = @min(c.args.len, 13); // fn_ptr + up to 12 args
                        // Evaluate fn_ptr and args, save into temp stack slots
                        var tmp_slots: [13]i32 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
                        for (0..n) |i| {
                            try self.emitExpr(c.args[i].value);
                            tmp_slots[i] = self.allocTempSlot();
                            try self.emitStoreSlot(tmp_slots[i]);
                        }
                        const arg_count = if (n > 0) n - 1 else 0;
                        const stack_args = if (arg_count > 6) arg_count - 6 else 0;
                        // Align stack to 16 bytes before pushing stack args (SysV ABI).
                        // Save original rsp in r12 (callee-saved? we save/restore around call).
                        try self.emitBytes(&.{ 0x41, 0x54 }); // push r12
                        try self.emitBytes(&.{ 0x49, 0x89, 0xE4 }); // mov r12, rsp
                        try self.emitBytes(&.{ 0x48, 0x83, 0xE4, 0xF0 }); // and rsp, -16
                        if (stack_args % 2 == 1) {
                            try self.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x08 }); // sub rsp, 8 (padding)
                        }
                        // Push extra args in right-to-left order (arg n-1 down to arg 7)
                        var si: usize = n;
                        while (si > 7) {
                            si -= 1;
                            try self.emitLoadSlot(tmp_slots[si]);
                            try self.emit(0x50); // push rax
                        }
                        // Load fn_ptr into r11
                        try self.emitLoadSlot(tmp_slots[0]);
                        try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                        // Load first 6 args into rdi, rsi, rdx, rcx, r8, r9
                        const reg_args = @min(arg_count, 6);
                        for (0..reg_args) |i| {
                            try self.emitLoadSlot(tmp_slots[1 + i]);
                            switch (i) {
                                0 => try self.emitBytes(&.{ 0x48, 0x89, 0xC7 }), // mov rdi, rax
                                1 => try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }), // mov rsi, rax
                                2 => try self.emitBytes(&.{ 0x48, 0x89, 0xC2 }), // mov rdx, rax
                                3 => try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }), // mov rcx, rax
                                4 => try self.emitBytes(&.{ 0x49, 0x89, 0xC0 }), // mov r8, rax
                                5 => try self.emitBytes(&.{ 0x49, 0x89, 0xC1 }), // mov r9, rax
                                else => unreachable,
                            }
                        }
                        // SysV varargs ABI: al = number of vector (XMM) args (0 for integer/ptr calls)
                        try self.emitBytes(&.{ 0x31, 0xC0 }); // xor eax, eax
                        try self.emitBytes(&.{ 0x41, 0xFF, 0xD3 }); // call r11
                        try self.emitBytes(&.{ 0x4C, 0x89, 0xE4 }); // mov rsp, r12
                        try self.emitBytes(&.{ 0x41, 0x5C }); // pop r12
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "dynlib_call_f64")) {
                        // dynlib_call_f64(fn_ptr, a0..a3) -> f64 in rax (SysV xmm0..xmm3 -> xmm0)
                        const n = @min(c.args.len, 5);
                        var tmp_slots: [5]i32 = .{ 0, 0, 0, 0, 0 };
                        for (0..n) |i| {
                            try self.emitExpr(c.args[i].value);
                            if (i > 0 and !self.last_is_float) {
                                try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC0 }); // cvtsi2sd xmm0, rax
                                try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                            }
                            tmp_slots[i] = self.allocTempSlot();
                            try self.emitStoreSlot(tmp_slots[i]);
                        }
                        try self.emitLoadSlot(tmp_slots[0]);
                        try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                        const arg_count = if (n > 0) n - 1 else 0;
                        for (0..arg_count) |i| {
                            try self.emitLoadSlot(tmp_slots[1 + i]);
                            const modrm: u8 = switch (i) {
                                0 => 0xC0, // xmm0
                                1 => 0xC8, // xmm1
                                2 => 0xD0, // xmm2
                                3 => 0xD8, // xmm3
                                else => unreachable,
                            };
                            try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, modrm }); // movq xmmN, rax
                        }
                        try self.emitAlignedCallR11();
                        try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_float = true;
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "to_int")) {
                        try self.emitExpr(c.args[0].value);
                        if (self.last_is_float) {
                            try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }); // movq xmm0, rax
                            try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2C, 0xC0 }); // cvttsd2si rax, xmm0
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_float = false;
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "to_float")) {
                        try self.emitExpr(c.args[0].value);
                        if (!self.last_is_float) {
                            try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC0 }); // cvtsi2sd xmm0, rax
                            try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_float = true;
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "sext32")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x63, 0xC0 }); // movsxd rax, eax
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_float = false;
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "alloc_buf")) {
                        try self.emitMovRegImm64(0xBF, 1); // rdi = 1
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // rsi = size
                        try self.emitLoadGotSym(.calloc);
                        try self.emitAlignedCallR11();
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_u8")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x0F, 0xB6, 0x00 }); // movzx rax, byte ptr [rax]
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_i16")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x0F, 0xBF, 0x00 }); // movsx rax, word ptr [rax]
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_f64")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x8B, 0x00 }); // mov rax, qword ptr [rax]
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_float = true;
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_i32")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x63, 0x00 }); // movsxd rax, dword ptr [rax]
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_string = false;
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_u32")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x8B, 0x00 }); // mov eax, dword ptr [rax] (zero-extends to rax)
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_u64")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0x48, 0x8B, 0x00 }); // mov rax, qword ptr [rax]
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_f32")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emitBytes(&.{ 0xF3, 0x0F, 0x10, 0x00 }); // movss xmm0, [rax]
                        try self.emitBytes(&.{ 0xF3, 0x0F, 0x5A, 0xC0 }); // cvtss2sd xmm0, xmm0
                        try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_float = true;
                        return;
                    }
                    if (std.mem.eql(u8, name, "write_u8") or std.mem.eql(u8, name, "write_i16") or
                        std.mem.eql(u8, name, "write_i32") or std.mem.eql(u8, name, "write_u32") or
                        std.mem.eql(u8, name, "write_u64"))
                    {
                        try self.emitExpr(c.args[0].value);
                        try self.emit(0x50); // push ptr
                        try self.emitExpr(c.args[1].value);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, val
                        try self.emit(0x58); // pop rax (ptr)
                        if (std.mem.eql(u8, name, "write_u8")) {
                            try self.emitBytes(&.{ 0x88, 0x08 }); // mov byte ptr [rax], cl
                        } else if (std.mem.eql(u8, name, "write_i16")) {
                            try self.emitBytes(&.{ 0x66, 0x89, 0x08 }); // mov word ptr [rax], cx
                        } else if (std.mem.eql(u8, name, "write_i32") or std.mem.eql(u8, name, "write_u32")) {
                            try self.emitBytes(&.{ 0x89, 0x08 }); // mov dword ptr [rax], ecx
                        } else {
                            try self.emitBytes(&.{ 0x48, 0x89, 0x08 }); // mov qword ptr [rax], rcx
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "write_f64")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emit(0x50); // push ptr
                        try self.emitExpr(c.args[1].value);
                        const val_is_flt = self.last_is_float;
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, val
                        try self.emit(0x58); // pop rax (ptr)
                        if (val_is_flt) {
                            try self.emitBytes(&.{ 0x48, 0x89, 0x08 }); // mov qword ptr [rax], rcx
                        } else {
                            try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC1 }); // cvtsi2sd xmm0, rcx
                            try self.emitBytes(&.{ 0xF2, 0x0F, 0x11, 0x00 }); // movsd qword ptr [rax], xmm0
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "write_f32")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emit(0x50); // push ptr
                        try self.emitExpr(c.args[1].value);
                        const val_is_flt = self.last_is_float;
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, val
                        try self.emit(0x58); // pop rax (ptr)
                        if (val_is_flt) {
                            try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC1 }); // movq xmm0, rcx
                        } else {
                            try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC1 }); // cvtsi2sd xmm0, rcx
                        }
                        try self.emitBytes(&.{ 0xF2, 0x0F, 0x5A, 0xC0 }); // cvtsd2ss xmm0, xmm0
                        try self.emitBytes(&.{ 0xF3, 0x0F, 0x11, 0x00 }); // movss dword ptr [rax], xmm0
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "memcpy_raw")) {
                        try self.emitExpr(c.args[0].value);
                        try self.emit(0x50); // push dst
                        try self.emitExpr(c.args[1].value);
                        try self.emit(0x50); // push src
                        try self.emitExpr(c.args[2].value);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, len
                        try self.emit(0x5E); // pop rsi (src)
                        try self.emit(0x5F); // pop rdi (dst)
                        try self.emitBytes(&.{ 0xF3, 0xA4 }); // rep movsb
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "proc_ptr")) {
                        if (c.args.len == 1 and c.args[0].value.* == .ident) {
                            if (self.findProc(c.args[0].value.ident)) |pd| {
                                // lea rax, [rip + rel32] -> patched to pd.label
                                try self.emitBytes(&.{ 0x48, 0x8D, 0x05 });
                                try self.emitRel32Patch(pd.label);
                                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                                return;
                            }
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "read_stdin")) {
                        const max_bytes_expr = if (c.args.len >= 1) c.args[0].value else null;
                        if (max_bytes_expr) |me| {
                            try self.emitExpr(me);
                        } else {
                            try self.emitMovRaxImm64(65536);
                        }
                        self.next_slot -= 8;
                        const cap_slot = self.next_slot;
                        try self.emitStoreSlot(cap_slot);
                        // buf = calloc(1, cap)
                        try self.emitMovRegImm64(0xBF, 1);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // mov rsi, rax
                        try self.emitLoadGotSym(.calloc);
                        try self.emitAlignedCallR11();
                        self.next_slot -= 8;
                        const buf_slot = self.next_slot;
                        try self.emitStoreSlot(buf_slot);
                        // total = 0
                        self.next_slot -= 8;
                        const total_slot = self.next_slot;
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                        try self.emitStoreSlot(total_slot);
                        // loop: sys_read(0, buf + total, cap - total)
                        const loop_lbl = try self.newLabel();
                        const done_lbl = try self.newLabel();
                        self.bindLabel(loop_lbl);
                        try self.emitLoadSlot(cap_slot);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC2 }); // rdx = cap
                        try self.emitLoadSlot(total_slot);
                        try self.emitBytes(&.{ 0x48, 0x29, 0xC2 }); // rdx = cap - total
                        try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                        try self.emitBytes(&.{ 0x0F, 0x8E }); // jle done_lbl
                        try self.emitRel32Patch(done_lbl);
                        try self.emitLoadSlot(buf_slot);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // rsi = buf
                        try self.emitLoadSlot(total_slot);
                        try self.emitBytes(&.{ 0x48, 0x01, 0xC6 }); // rsi = buf + total
                        try self.emitMovRegImm64(0xB8, 0); // sys_read
                        try self.emitMovRegImm64(0xBF, 0); // stdin
                        try self.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                        try self.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                        try self.emitBytes(&.{ 0x0F, 0x8E }); // jle done_lbl
                        try self.emitRel32Patch(done_lbl);
                        // total += rax
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // rcx = rax
                        try self.emitLoadSlot(total_slot);
                        try self.emitBytes(&.{ 0x48, 0x01, 0xC8 }); // rax += rcx
                        try self.emitStoreSlot(total_slot);
                        try self.emit(0xE9);
                        try self.emitRel32Patch(loop_lbl);
                        self.bindLabel(done_lbl);
                        // return ptr in rax, len in rcx
                        try self.emitLoadSlot(buf_slot);
                        try self.emitLoadRcxSlot(total_slot);
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                        self.last_is_string = true;
                        return;
                    }
                    if (std.mem.eql(u8, name, "write_hex")) {
                        // write_hex(ptr, len)
                        try self.emitExpr(c.args[0].value);
                        self.next_slot -= 8;
                        const ptr_slot = self.next_slot;
                        try self.emitStoreSlot(ptr_slot);
                        try self.emitExpr(c.args[1].value);
                        self.next_slot -= 8;
                        const len_slot = self.next_slot;
                        try self.emitStoreSlot(len_slot);
                        // hex_table in rodata
                        const hex_off = try self.addRodata("0123456789abcdef");
                        // i = 0
                        self.next_slot -= 8;
                        const i_slot = self.next_slot;
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                        try self.emitStoreSlot(i_slot);
                        // 2-byte output buffer on stack
                        self.next_slot -= 8;
                        const out2_slot = self.next_slot;

                        const loop_lbl = try self.newLabel();
                        const done_lbl = try self.newLabel();
                        self.bindLabel(loop_lbl);
                        try self.emitLoadSlot(i_slot);
                        try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // rcx = i
                        try self.emitLoadSlot(len_slot);
                        try self.emitBytes(&.{ 0x48, 0x39, 0xC1 }); // cmp i, len
                        try self.emitBytes(&.{ 0x0F, 0x8D }); // jge done_lbl
                        try self.emitRel32Patch(done_lbl);
                        // byte = *(ptr + i)
                        try self.emitLoadSlot(ptr_slot);
                        try self.emitBytes(&.{ 0x44, 0x0F, 0xB6, 0x04, 0x08 }); // movzx r8d, byte ptr [rax + rcx]
                        // r9 = hex_table
                        try self.emitLoadRodata(hex_off);
                        try self.emitBytes(&.{ 0x49, 0x89, 0xC1 }); // mov r9, rax
                        // high nibble -> out2[0]
                        try self.emitBytes(&.{ 0x44, 0x89, 0xC0 }); // mov eax, r8d
                        try self.emitBytes(&.{ 0xC1, 0xE8, 0x04 }); // shr eax, 4
                        try self.emitBytes(&.{ 0x45, 0x0F, 0xB6, 0x14, 0x01 }); // movzx r10d, byte ptr [r9 + rax]
                        // low nibble -> out2[1]
                        try self.emitBytes(&.{ 0x44, 0x89, 0xC0 }); // mov eax, r8d
                        try self.emitBytes(&.{ 0x83, 0xE0, 0x0F }); // and eax, 0xF
                        try self.emitBytes(&.{ 0x45, 0x0F, 0xB6, 0x1C, 0x01 }); // movzx r11d, byte ptr [r9 + rax]
                        // store into out2_slot
                        try self.emitBytes(&.{ 0x4C, 0x8D, 0x85 }); // lea r8, [rbp + out2_slot]
                        try self.emitU32(@bitCast(out2_slot));
                        try self.emitBytes(&.{ 0x45, 0x88, 0x10 }); // mov [r8], r10b
                        try self.emitBytes(&.{ 0x45, 0x88, 0x58, 0x01 }); // mov [r8+1], r11b
                        // sys_write(1, r8, 2)
                        try self.emitMovRegImm64(0xB8, 1);
                        try self.emitMovRegImm64(0xBF, 1);
                        try self.emitBytes(&.{ 0x4C, 0x89, 0xC6 }); // mov rsi, r8
                        try self.emitMovRegImm64(0xBA, 2);
                        try self.emitBytes(&.{ 0x0F, 0x05 });
                        // i += 1
                        try self.emitLoadSlot(i_slot);
                        try self.emitBytes(&.{ 0x48, 0xFF, 0xC0 }); // inc rax
                        try self.emitStoreSlot(i_slot);
                        try self.emit(0xE9);
                        try self.emitRel32Patch(loop_lbl);
                        self.bindLabel(done_lbl);
                        const nl_off = try self.addRodata("\n");
                        try self.emitWriteFd1(nl_off, 1);
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "panic")) {
                        if (c.args.len >= 1 and c.args[0].value.* == .string and c.args[0].value.string.len == 1 and c.args[0].value.string[0] == .text) {
                            const pfx_off = try self.addRodata("panic: ");
                            try self.emitWriteFd(2, pfx_off, 7);
                            const msg = c.args[0].value.string[0].text;
                            const msg_off = try self.addRodata(msg);
                            try self.emitWriteFd(2, msg_off, msg.len);
                            const nl_off = try self.addRodata("\n");
                            try self.emitWriteFd(2, nl_off, 1);
                            try self.emitExit(1);
                        } else {
                            try self.emitPanicMsg("panic\n");
                        }
                        return;
                    }
                    if (std.mem.eql(u8, name, "syscall")) {
                        // Direct Linux x86_64 syscall(num, a1, a2, a3, a4, a5, a6)
                        const n = @min(c.args.len, 7);
                        for (0..n) |i| {
                            try self.emitExpr(c.args[i].value);
                            try self.emit(0x50); // push rax
                        }
                        var idx = n;
                        while (idx > 0) {
                            idx -= 1;
                            switch (idx) {
                                0 => try self.emit(0x58), // pop rax
                                1 => try self.emit(0x5F), // pop rdi
                                2 => try self.emit(0x5E), // pop rsi
                                3 => try self.emit(0x5A), // pop rdx
                                4 => try self.emitBytes(&.{ 0x41, 0x5A }), // pop r10
                                5 => try self.emitBytes(&.{ 0x41, 0x58 }), // pop r8
                                6 => try self.emitBytes(&.{ 0x41, 0x59 }), // pop r9
                                else => unreachable,
                            }
                        }
                        try self.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                        try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                        return;
                    }
                    // User-defined procedure call!
                    if (self.findProc(name)) |pd| {
                        const n = @min(c.args.len, 6);
                        for (0..n) |i| {
                            try self.emitExpr(c.args[i].value);
                            if (i < pd.params.len and isFloatTypeName(if (pd.params[i].type_expr) |te| te.simpleName() else null) and !self.last_is_float) {
                                try self.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC0 }); // cvtsi2sd xmm0, rax
                                try self.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                            }
                            try self.emit(0x50); // push arg
                        }
                        var idx = n;
                        while (idx > 0) {
                            idx -= 1;
                            switch (idx) {
                                0 => try self.emit(0x5F), // pop rdi
                                1 => try self.emit(0x5E), // pop rsi
                                2 => try self.emit(0x5A), // pop rdx
                                3 => try self.emit(0x59), // pop rcx
                                4 => try self.emitBytes(&.{ 0x41, 0x58 }), // pop r8
                                5 => try self.emitBytes(&.{ 0x41, 0x59 }), // pop r9
                                else => unreachable,
                            }
                        }
                        try self.emit(0xE8); // call rel32
                        try self.emitRel32Patch(pd.label);
                        if (!c.propagate) {
                            const ok_lbl = try self.newLabel();
                            try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                            try self.emitBytes(&.{ 0x0F, 0x84 }); // jz ok_lbl
                            try self.emitRel32Patch(ok_lbl);
                            try self.emitPanicMsg("panic: procedure failed\n");
                            self.bindLabel(ok_lbl);
                        }
                        self.last_is_float = pd.returns_float;
                        if (pd.returns.len > 1) {
                            self.last_is_array = true;
                            self.last_arr_len = pd.returns.len;
                            var fnames = try self.allocator.alloc([]const u8, pd.returns.len);
                            for (pd.returns, 0..) |r, i| fnames[i] = r.name orelse "";
                            self.last_struct_fields = fnames;
                        }
                        return;
                    }
                }
                return error.UnsupportedExpr;
            },
        }
    }

    pub fn finalizeElf64(self: *Emitter) ![]u8 {
        if (self.uses_dynlib or self.needed_libs.items.len > 0) {
            return self.finalizeDynamicElf64();
        }
        return self.finalizeStaticElf64();
    }

    fn finalizeDynamicElf64(self: *Emitter) ![]u8 {
        const interp_str = "/lib64/ld-linux-x86-64.so.2\x00";
        const num_phdrs: u64 = 4; // PT_PHDR, PT_INTERP, PT_LOAD(RX), PT_LOAD(RW), wait -> 5? Let's use 4: PT_INTERP, PT_LOAD(RX), PT_LOAD(RW), PT_DYNAMIC
        const dyn_code_off: u64 = ELF_HEADER_SIZE + num_phdrs * PHDR_SIZE; // 64 + 224 = 288

        // Build .dynstr: \x00 + [libc.so.6] + needed_libs + [runpath] + [dlopen, dlsym, dlclose, calloc]
        const with_libc = self.uses_dynlib or self.needs_libc;
        var dynstr: std.ArrayListUnmanaged(u8) = .empty;
        try dynstr.append(self.allocator, 0);
        var libc_name_off: u32 = 0;
        if (with_libc) {
            libc_name_off = @intCast(dynstr.items.len);
            try dynstr.appendSlice(self.allocator, "libc.so.6\x00");
        }
        var lib_name_offs: std.ArrayListUnmanaged(u32) = .empty;
        var seen_libs: std.ArrayListUnmanaged([]const u8) = .empty;
        for (self.needed_libs.items) |lib| {
            if (with_libc and std.mem.eql(u8, lib, "libc.so.6")) continue;
            var dup = false;
            for (seen_libs.items) |s| {
                if (std.mem.eql(u8, s, lib)) {
                    dup = true;
                    break;
                }
            }
            if (dup) continue;
            try seen_libs.append(self.allocator, lib);
            try lib_name_offs.append(self.allocator, @intCast(dynstr.items.len));
            try dynstr.appendSlice(self.allocator, lib);
            try dynstr.append(self.allocator, 0);
        }
        var runpath_name_off: ?u32 = null;
        if (self.runpath) |rp| {
            runpath_name_off = @intCast(dynstr.items.len);
            try dynstr.appendSlice(self.allocator, rp);
            try dynstr.append(self.allocator, 0);
        }
        const imp_names = [_][]const u8{ "dlopen", "dlsym", "dlclose", "calloc" };
        const n_imports: usize = if (with_libc) imp_names.len else 0;
        var imp_name_offs: [imp_names.len]u32 = .{ 0, 0, 0, 0 };
        if (with_libc) {
            for (imp_names, 0..) |sn, i| {
                imp_name_offs[i] = @intCast(dynstr.items.len);
                try dynstr.appendSlice(self.allocator, sn);
                try dynstr.append(self.allocator, 0);
            }
        }

        // Build .dynsym (null + imported global funcs)
        const nsyms: u32 = @intCast(1 + n_imports);
        var dynsym: std.ArrayListUnmanaged(u8) = .empty;
        try dynsym.appendNTimes(self.allocator, 0, 24);
        if (with_libc) {
            for (imp_name_offs) |no| {
                try appendU32(&dynsym, self.allocator, no);
                try dynsym.append(self.allocator, 0x12); // STB_GLOBAL | STT_FUNC
                try dynsym.append(self.allocator, 0);
                try appendU16(&dynsym, self.allocator, 0); // SHN_UNDEF
                try appendU64(&dynsym, self.allocator, 0);
                try appendU64(&dynsym, self.allocator, 0);
            }
        }

        // Build minimal SysV DT_HASH (nbucket=1, nchain=nsyms)
        var hash_sec: std.ArrayListUnmanaged(u8) = .empty;
        try appendU32(&hash_sec, self.allocator, 1);
        try appendU32(&hash_sec, self.allocator, nsyms);
        try appendU32(&hash_sec, self.allocator, if (n_imports > 0) 1 else 0); // bucket[0]
        try appendU32(&hash_sec, self.allocator, 0); // chain[0]
        if (n_imports > 0) {
            for (1..n_imports) |i| {
                try appendU32(&hash_sec, self.allocator, @intCast(i + 1));
            }
            try appendU32(&hash_sec, self.allocator, 0); // chain[last]
        }

        // RX segment layout (starting at file offset 0, vaddr LOAD_ADDR)
        const text_off: u64 = dyn_code_off;
        const text_size: u64 = self.code.items.len;
        const text_vaddr: u64 = LOAD_ADDR + text_off;
        const rodata_off: u64 = text_off + text_size;
        const rodata_size: u64 = self.rodata.items.len;
        const rodata_vaddr: u64 = LOAD_ADDR + rodata_off;
        const interp_off: u64 = rodata_off + rodata_size;
        const interp_vaddr: u64 = LOAD_ADDR + interp_off;
        const dynstr_off: u64 = interp_off + interp_str.len;
        const dynstr_vaddr: u64 = LOAD_ADDR + dynstr_off;
        const dynsym_off: u64 = std.mem.alignForward(u64, dynstr_off + dynstr.items.len, 8);
        const dynsym_vaddr: u64 = LOAD_ADDR + dynsym_off;
        const hash_off: u64 = std.mem.alignForward(u64, dynsym_off + dynsym.items.len, 4);
        const hash_vaddr: u64 = LOAD_ADDR + hash_off;
        const rela_off: u64 = std.mem.alignForward(u64, hash_off + hash_sec.items.len, 8);
        const rela_vaddr: u64 = LOAD_ADDR + rela_off;
        const rela_size: u64 = n_imports * 24;
        const rx_size: u64 = rela_off + rela_size;

        // RW segment layout (page-aligned vaddr after RX)
        const rw_file_off: u64 = std.mem.alignForward(u64, rx_size, 0x1000);
        const rw_vaddr: u64 = LOAD_ADDR + rw_file_off;
        const got_off_in_rw: u64 = 0;
        const got_vaddr: u64 = rw_vaddr + got_off_in_rw;
        const got_size: u64 = n_imports * 8;
        const dynamic_off_in_rw: u64 = std.mem.alignForward(u64, got_size, 8);
        const dynamic_file_off: u64 = rw_file_off + dynamic_off_in_rw;
        const dynamic_vaddr: u64 = rw_vaddr + dynamic_off_in_rw;

        // Build .rela.dyn (R_X86_64_GLOB_DAT = 6) targeting GOT slots
        var rela: std.ArrayListUnmanaged(u8) = .empty;
        if (with_libc) {
            for (0..n_imports) |i| {
                const sym_idx: u64 = @intCast(i + 1);
                try appendU64(&rela, self.allocator, got_vaddr + @as(u64, @intCast(i * 8))); // r_offset
                try appendU64(&rela, self.allocator, (sym_idx << 32) | 6); // R_X86_64_GLOB_DAT
                try appendU64(&rela, self.allocator, 0); // r_addend
            }
        }

        // Build .dynamic entries
        var dynamic: std.ArrayListUnmanaged(u8) = .empty;
        if (with_libc) {
            try appendU64(&dynamic, self.allocator, 1); // DT_NEEDED
            try appendU64(&dynamic, self.allocator, libc_name_off);
        }
        for (lib_name_offs.items) |lo| {
            try appendU64(&dynamic, self.allocator, 1); // DT_NEEDED
            try appendU64(&dynamic, self.allocator, lo);
        }
        if (runpath_name_off) |rpo| {
            try appendU64(&dynamic, self.allocator, 29); // DT_RUNPATH
            try appendU64(&dynamic, self.allocator, rpo);
        }
        try appendU64(&dynamic, self.allocator, 4); // DT_HASH
        try appendU64(&dynamic, self.allocator, hash_vaddr);
        try appendU64(&dynamic, self.allocator, 5); // DT_STRTAB
        try appendU64(&dynamic, self.allocator, dynstr_vaddr);
        try appendU64(&dynamic, self.allocator, 6); // DT_SYMTAB
        try appendU64(&dynamic, self.allocator, dynsym_vaddr);
        try appendU64(&dynamic, self.allocator, 10); // DT_STRSZ
        try appendU64(&dynamic, self.allocator, dynstr.items.len);
        try appendU64(&dynamic, self.allocator, 11); // DT_SYMENT
        try appendU64(&dynamic, self.allocator, 24);
        try appendU64(&dynamic, self.allocator, 7); // DT_RELA
        try appendU64(&dynamic, self.allocator, rela_vaddr);
        try appendU64(&dynamic, self.allocator, 8); // DT_RELASZ
        try appendU64(&dynamic, self.allocator, rela_size);
        try appendU64(&dynamic, self.allocator, 9); // DT_RELAENT
        try appendU64(&dynamic, self.allocator, 24);
        try appendU64(&dynamic, self.allocator, 0); // DT_NULL
        try appendU64(&dynamic, self.allocator, 0);

        const globals_off_in_rw: u64 = std.mem.alignForward(u64, dynamic_off_in_rw + dynamic.items.len, 8);
        const globals_vaddr: u64 = rw_vaddr + globals_off_in_rw;
        const globals_size: u64 = @as(u64, self.global_vars.items.len) * 8;
        const rw_size: u64 = globals_off_in_rw + globals_size;
        const total_file_size: u64 = rw_file_off + rw_size;

        // Patch relative jumps inside code
        for (self.rel32_patches.items) |p| {
            const target = self.labels.items[p.target_label].offset orelse unreachable;
            const rel: i32 = @intCast(@as(i64, @intCast(target)) - @as(i64, @intCast(p.offset + 4)));
            std.mem.writeInt(i32, self.code.items[p.offset..][0..4], rel, .little);
        }
        // Patch rodata addresses
        for (self.addr_patches.items) |p| {
            std.mem.writeInt(u64, self.code.items[p.offset..][0..8], rodata_vaddr + p.rodata_offset, .little);
        }
        // Patch RIP-relative rodata addresses
        for (self.pic_rodata_patches.items) |p| {
            const target: i64 = @intCast(self.code.items.len + p.rodata_offset);
            const rip: i64 = @intCast(p.offset + 4);
            std.mem.writeInt(i32, self.code.items[p.offset..][0..4], @intCast(target - rip), .little);
        }
        // Patch GOT slot addresses
        for (self.got_patches.items) |p| {
            const slot_addr = got_vaddr + @as(u64, @intFromEnum(p.sym)) * 8;
            std.mem.writeInt(u64, self.code.items[p.offset..][0..8], slot_addr, .little);
        }
        // Patch RW global slot addresses
        for (self.global_patches.items) |p| {
            std.mem.writeInt(u64, self.code.items[p.offset..][0..8], globals_vaddr + @as(u64, p.slot_idx) * 8, .little);
        }

        var elf = try self.allocator.alloc(u8, @intCast(total_file_size));
        @memset(elf, 0);

        // ELF64 header
        @memcpy(elf[0..4], "\x7FELF");
        elf[4] = 2; // ELFCLASS64
        elf[5] = 1; // ELFDATA2LSB
        elf[6] = 1; // EV_CURRENT
        elf[7] = 0; // ELFOSABI_NONE
        std.mem.writeInt(u16, elf[16..18], 2, .little); // ET_EXEC
        std.mem.writeInt(u16, elf[18..20], 0x3E, .little); // EM_X86_64
        std.mem.writeInt(u32, elf[20..24], 1, .little); // EV_CURRENT
        std.mem.writeInt(u64, elf[24..32], text_vaddr, .little); // e_entry
        std.mem.writeInt(u64, elf[32..40], ELF_HEADER_SIZE, .little); // e_phoff
        std.mem.writeInt(u16, elf[52..54], ELF_HEADER_SIZE, .little); // e_ehsize
        std.mem.writeInt(u16, elf[54..56], PHDR_SIZE, .little); // e_phentsize
        std.mem.writeInt(u16, elf[56..58], @intCast(num_phdrs), .little); // e_phnum

        // Phdr 0: PT_INTERP
        writePhdr(elf, 0, 3, 4, interp_off, interp_vaddr, interp_str.len, interp_str.len, 1);
        // Phdr 1: PT_LOAD (RX)
        writePhdr(elf, 1, 1, 5, 0, LOAD_ADDR, rx_size, rx_size, 0x1000);
        // Phdr 2: PT_LOAD (RW)
        writePhdr(elf, 2, 1, 6, rw_file_off, rw_vaddr, rw_size, rw_size, 0x1000);
        // Phdr 3: PT_DYNAMIC
        writePhdr(elf, 3, 2, 6, dynamic_file_off, dynamic_vaddr, dynamic.items.len, dynamic.items.len, 8);

        @memcpy(elf[@intCast(text_off)..][0..self.code.items.len], self.code.items);
        @memcpy(elf[@intCast(rodata_off)..][0..self.rodata.items.len], self.rodata.items);
        @memcpy(elf[@intCast(interp_off)..][0..interp_str.len], interp_str);
        @memcpy(elf[@intCast(dynstr_off)..][0..dynstr.items.len], dynstr.items);
        @memcpy(elf[@intCast(dynsym_off)..][0..dynsym.items.len], dynsym.items);
        @memcpy(elf[@intCast(hash_off)..][0..hash_sec.items.len], hash_sec.items);
        @memcpy(elf[@intCast(rela_off)..][0..rela.items.len], rela.items);
        @memcpy(elf[@intCast(dynamic_file_off)..][0..dynamic.items.len], dynamic.items);

        return elf;
    }

    fn finalizeStaticElf64(self: *Emitter) ![]u8 {
        const has_globals = self.global_vars.items.len > 0;
        const num_phdrs: u16 = if (has_globals) 2 else 1;
        const text_offset: u64 = ELF_HEADER_SIZE + @as(u64, num_phdrs) * PHDR_SIZE;
        const text_size: u64 = self.code.items.len;
        const text_vaddr: u64 = LOAD_ADDR + text_offset;
        const rodata_offset: u64 = text_offset + text_size;
        const rodata_size: u64 = self.rodata.items.len;
        const rodata_vaddr: u64 = LOAD_ADDR + rodata_offset;
        const load_size: u64 = rodata_offset + rodata_size;
        const globals_vaddr: u64 = std.mem.alignForward(u64, LOAD_ADDR + load_size, 0x1000);
        const globals_size: u64 = @as(u64, self.global_vars.items.len) * 8;

        // Patch relative jumps
        for (self.rel32_patches.items) |p| {
            const target = self.labels.items[p.target_label].offset orelse unreachable;
            const rel: i32 = @intCast(@as(i64, @intCast(target)) - @as(i64, @intCast(p.offset + 4)));
            std.mem.writeInt(i32, self.code.items[p.offset..][0..4], rel, .little);
        }

        // Patch absolute rodata addresses
        for (self.addr_patches.items) |p| {
            const addr: u64 = rodata_vaddr + p.rodata_offset;
            std.mem.writeInt(u64, self.code.items[p.offset..][0..8], addr, .little);
        }

        // Patch RIP-relative rodata addresses
        for (self.pic_rodata_patches.items) |p| {
            const target: i64 = @intCast(self.code.items.len + p.rodata_offset);
            const rip: i64 = @intCast(p.offset + 4);
            std.mem.writeInt(i32, self.code.items[p.offset..][0..4], @intCast(target - rip), .little);
        }

        // Patch RW global slot addresses (BSS)
        for (self.global_patches.items) |p| {
            std.mem.writeInt(u64, self.code.items[p.offset..][0..8], globals_vaddr + @as(u64, p.slot_idx) * 8, .little);
        }

        // Ensure _start symbol is present
        var all_syms: std.ArrayListUnmanaged(SymEntry) = .empty;
        try all_syms.append(self.allocator, .{
            .name = "_start",
            .start_off = 0,
            .end_off = @intCast(text_size),
        });
        try all_syms.appendSlice(self.allocator, self.symbols.items);

        // ---- Build .debug_str ----
        var debug_str: std.ArrayListUnmanaged(u8) = .empty;
        const producer_off = debug_str.items.len;
        try debug_str.appendSlice(self.allocator, "hashed 0.1\x00");
        const src_name_off = debug_str.items.len;
        try debug_str.appendSlice(self.allocator, self.source_name);
        try debug_str.append(self.allocator, 0);
        var sym_str_offs = try self.allocator.alloc(usize, all_syms.items.len);
        for (all_syms.items, 0..) |s, i| {
            sym_str_offs[i] = debug_str.items.len;
            try debug_str.appendSlice(self.allocator, s.name);
            try debug_str.append(self.allocator, 0);
        }

        // ---- Build .debug_abbrev (DWARF v4) ----
        var debug_abbrev: std.ArrayListUnmanaged(u8) = .empty;
        // Abbrev 1: DW_TAG_compile_unit (0x11), DW_CHILDREN_yes (1)
        try debug_abbrev.appendSlice(self.allocator, &.{
            0x01, 0x11, 0x01,
            0x25, 0x0E, // DW_AT_producer, DW_FORM_strp
            0x13, 0x05, // DW_AT_language, DW_FORM_data2
            0x03, 0x0E, // DW_AT_name, DW_FORM_strp
            0x11, 0x01, // DW_AT_low_pc, DW_FORM_addr
            0x12, 0x07, // DW_AT_high_pc, DW_FORM_data8
            0x10, 0x17, // DW_AT_stmt_list, DW_FORM_sec_offset
            0x00, 0x00,
        });
        // Abbrev 2: DW_TAG_subprogram (0x2E), DW_CHILDREN_no (0)
        try debug_abbrev.appendSlice(self.allocator, &.{
            0x02, 0x2E, 0x00,
            0x03, 0x0E, // DW_AT_name, DW_FORM_strp
            0x11, 0x01, // DW_AT_low_pc, DW_FORM_addr
            0x12, 0x07, // DW_AT_high_pc, DW_FORM_data8
            0x00, 0x00,
        });
        try debug_abbrev.append(self.allocator, 0x00); // end of abbrev table

        // ---- Build .debug_info (DWARF v4) ----
        var debug_info: std.ArrayListUnmanaged(u8) = .empty;
        try appendU32(&debug_info, self.allocator, 0); // unit_length placeholder
        try appendU16(&debug_info, self.allocator, 4); // DWARF version 4
        try appendU32(&debug_info, self.allocator, 0); // debug_abbrev_offset
        try debug_info.append(self.allocator, 8); // address_size = 8

        // CU DIE (abbrev 1)
        try debug_info.append(self.allocator, 0x01);
        try appendU32(&debug_info, self.allocator, @intCast(producer_off));
        try appendU16(&debug_info, self.allocator, 0x8001); // DW_LANG_lo_user + 1 (Hashed)
        try appendU32(&debug_info, self.allocator, @intCast(src_name_off));
        try appendU64(&debug_info, self.allocator, text_vaddr); // low_pc
        try appendU64(&debug_info, self.allocator, text_size); // high_pc (length)
        try appendU32(&debug_info, self.allocator, 0); // stmt_list offset

        // Subprogram DIEs (abbrev 2)
        for (all_syms.items, 0..) |s, i| {
            try debug_info.append(self.allocator, 0x02);
            try appendU32(&debug_info, self.allocator, @intCast(sym_str_offs[i]));
            try appendU64(&debug_info, self.allocator, text_vaddr + s.start_off);
            const len = if (s.end_off >= s.start_off) s.end_off - s.start_off else 0;
            try appendU64(&debug_info, self.allocator, len);
        }
        try debug_info.append(self.allocator, 0x00); // end children of CU
        std.mem.writeInt(u32, debug_info.items[0..4], @intCast(debug_info.items.len - 4), .little);

        // ---- Build .debug_line (DWARF v4) ----
        var debug_line: std.ArrayListUnmanaged(u8) = .empty;
        try appendU32(&debug_line, self.allocator, 0); // unit_length placeholder
        try appendU16(&debug_line, self.allocator, 4); // version 4
        const hdr_len_pos = debug_line.items.len;
        try appendU32(&debug_line, self.allocator, 0); // header_length placeholder
        const hdr_start = debug_line.items.len;
        try debug_line.appendSlice(self.allocator, &.{
            1, // minimum_instruction_length
            1, // maximum_operations_per_instruction
            1, // default_is_stmt
            @bitCast(@as(i8, -5)), // line_base
            14, // line_range
            13, // opcode_base
            0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1, // standard_opcode_lengths[1..12]
        });
        try debug_line.append(self.allocator, 0); // end include_directories
        // file_names: name\0 dir_idx=0 mtime=0 length=0
        try debug_line.appendSlice(self.allocator, self.source_name);
        try debug_line.appendSlice(self.allocator, &.{ 0, 0, 0, 0 });
        try debug_line.append(self.allocator, 0); // end file_names
        std.mem.writeInt(u32, debug_line.items[hdr_len_pos..][0..4], @intCast(debug_line.items.len - hdr_start), .little);

        // Line program: set address to start of .text
        try debug_line.appendSlice(self.allocator, &.{ 0x00, 0x09, 0x02 }); // extended opcode DW_LNE_set_address
        try appendU64(&debug_line, self.allocator, text_vaddr);
        var cur_pc: usize = 0;
        var cur_line: i64 = 1;
        if (self.line_entries.items.len == 0) {
            try debug_line.append(self.allocator, 0x01); // DW_LNS_copy
        } else {
            for (self.line_entries.items) |le| {
                if (le.pc_off > cur_pc) {
                    try debug_line.append(self.allocator, 0x02); // DW_LNS_advance_pc
                    try appendULEB128(&debug_line, self.allocator, le.pc_off - cur_pc);
                    cur_pc = le.pc_off;
                }
                const line_delta: i64 = @as(i64, le.line) - cur_line;
                if (line_delta != 0) {
                    try debug_line.append(self.allocator, 0x03); // DW_LNS_advance_line
                    try appendSLEB128(&debug_line, self.allocator, line_delta);
                    cur_line = le.line;
                }
                try debug_line.append(self.allocator, 0x01); // DW_LNS_copy
            }
        }
        if (text_size > cur_pc) {
            try debug_line.append(self.allocator, 0x02); // DW_LNS_advance_pc
            try appendULEB128(&debug_line, self.allocator, @intCast(text_size - cur_pc));
        }
        try debug_line.appendSlice(self.allocator, &.{ 0x00, 0x01, 0x01 }); // DW_LNE_end_sequence
        std.mem.writeInt(u32, debug_line.items[0..4], @intCast(debug_line.items.len - 4), .little);

        // ---- Build .strtab & .symtab ----
        var strtab: std.ArrayListUnmanaged(u8) = .empty;
        try strtab.append(self.allocator, 0);
        var symtab: std.ArrayListUnmanaged(u8) = .empty;
        // Null symbol entry (24 bytes)
        try symtab.appendNTimes(self.allocator, 0, 24);
        for (all_syms.items) |s| {
            const name_off: u32 = @intCast(strtab.items.len);
            try strtab.appendSlice(self.allocator, s.name);
            try strtab.append(self.allocator, 0);
            try appendU32(&symtab, self.allocator, name_off); // st_name
            try symtab.append(self.allocator, 0x12); // STB_GLOBAL | STT_FUNC
            try symtab.append(self.allocator, 0); // st_other
            try appendU16(&symtab, self.allocator, 1); // st_shndx = .text
            try appendU64(&symtab, self.allocator, text_vaddr + s.start_off); // st_value
            const len = if (s.end_off >= s.start_off) s.end_off - s.start_off else 0;
            try appendU64(&symtab, self.allocator, len); // st_size
        }

        // ---- Build .shstrtab ----
        const shstrtab_data = "\x00.text\x00.rodata\x00.debug_abbrev\x00.debug_info\x00.debug_line\x00.debug_str\x00.symtab\x00.strtab\x00.shstrtab\x00";
        const sh_names = [_]u32{ 0, 1, 7, 15, 29, 41, 53, 64, 72, 80 };

        // Layout non-load sections after load_size
        const off_abbrev = load_size;
        const off_info = off_abbrev + debug_abbrev.items.len;
        const off_line = off_info + debug_info.items.len;
        const off_dstr = off_line + debug_line.items.len;
        const off_symtab = off_dstr + debug_str.items.len;
        const off_strtab = off_symtab + symtab.items.len;
        const off_shstrtab = off_strtab + strtab.items.len;
        const off_shdrs = std.mem.alignForward(u64, off_shstrtab + shstrtab_data.len, 8);
        const num_shdrs: u16 = 10;
        const total_file_size: u64 = off_shdrs + @as(u64, num_shdrs) * 64;

        var elf = try self.allocator.alloc(u8, @intCast(total_file_size));
        @memset(elf, 0);

        // ELF64 header
        @memcpy(elf[0..4], "\x7FELF");
        elf[4] = 2; // ELFCLASS64
        elf[5] = 1; // ELFDATA2LSB
        elf[6] = 1; // EV_CURRENT
        elf[7] = 0; // ELFOSABI_NONE
        std.mem.writeInt(u16, elf[16..18], 2, .little); // ET_EXEC
        std.mem.writeInt(u16, elf[18..20], 0x3E, .little); // EM_X86_64
        std.mem.writeInt(u32, elf[20..24], 1, .little); // EV_CURRENT
        std.mem.writeInt(u64, elf[24..32], text_vaddr, .little); // e_entry
        std.mem.writeInt(u64, elf[32..40], ELF_HEADER_SIZE, .little); // e_phoff
        std.mem.writeInt(u64, elf[40..48], off_shdrs, .little); // e_shoff
        std.mem.writeInt(u16, elf[52..54], ELF_HEADER_SIZE, .little); // e_ehsize
        std.mem.writeInt(u16, elf[54..56], PHDR_SIZE, .little); // e_phentsize
        std.mem.writeInt(u16, elf[56..58], num_phdrs, .little); // e_phnum
        std.mem.writeInt(u16, elf[58..60], 64, .little); // e_shentsize
        std.mem.writeInt(u16, elf[60..62], num_shdrs, .little); // e_shnum
        std.mem.writeInt(u16, elf[62..64], 9, .little); // e_shstrndx = .shstrtab

        // Program header 0 (PT_LOAD, PF_R | PF_X) — covers code + rodata
        writePhdr(elf, 0, 1, 5, 0, LOAD_ADDR, load_size, load_size, 0x1000);
        if (has_globals) {
            // Program header 1 (PT_LOAD, PF_R | PF_W) — zero-filled BSS for module globals
            writePhdr(elf, 1, 1, 6, 0, globals_vaddr, 0, globals_size, 0x1000);
        }

        // Copy section payloads
        @memcpy(elf[@intCast(text_offset)..][0..self.code.items.len], self.code.items);
        @memcpy(elf[@intCast(rodata_offset)..][0..self.rodata.items.len], self.rodata.items);
        @memcpy(elf[@intCast(off_abbrev)..][0..debug_abbrev.items.len], debug_abbrev.items);
        @memcpy(elf[@intCast(off_info)..][0..debug_info.items.len], debug_info.items);
        @memcpy(elf[@intCast(off_line)..][0..debug_line.items.len], debug_line.items);
        @memcpy(elf[@intCast(off_dstr)..][0..debug_str.items.len], debug_str.items);
        @memcpy(elf[@intCast(off_symtab)..][0..symtab.items.len], symtab.items);
        @memcpy(elf[@intCast(off_strtab)..][0..strtab.items.len], strtab.items);
        @memcpy(elf[@intCast(off_shstrtab)..][0..shstrtab_data.len], shstrtab_data);

        // Write section headers
        writeShdr(elf, off_shdrs, 1, sh_names[1], 1, 6, text_vaddr, text_offset, text_size, 0, 0, 16, 0); // .text
        writeShdr(elf, off_shdrs, 2, sh_names[2], 1, 2, rodata_vaddr, rodata_offset, rodata_size, 0, 0, 1, 0); // .rodata
        writeShdr(elf, off_shdrs, 3, sh_names[3], 1, 0, 0, off_abbrev, debug_abbrev.items.len, 0, 0, 1, 0); // .debug_abbrev
        writeShdr(elf, off_shdrs, 4, sh_names[4], 1, 0, 0, off_info, debug_info.items.len, 0, 0, 1, 0); // .debug_info
        writeShdr(elf, off_shdrs, 5, sh_names[5], 1, 0, 0, off_line, debug_line.items.len, 0, 0, 1, 0); // .debug_line
        writeShdr(elf, off_shdrs, 6, sh_names[6], 1, 0x30, 0, off_dstr, debug_str.items.len, 0, 0, 1, 1); // .debug_str
        writeShdr(elf, off_shdrs, 7, sh_names[7], 2, 0, 0, off_symtab, symtab.items.len, 8, 1, 8, 24); // .symtab
        writeShdr(elf, off_shdrs, 8, sh_names[8], 3, 0, 0, off_strtab, strtab.items.len, 0, 0, 1, 0); // .strtab
        writeShdr(elf, off_shdrs, 9, sh_names[9], 3, 0, 0, off_shstrtab, shstrtab_data.len, 0, 0, 1, 0); // .shstrtab

        return elf;
    }
};

fn writePhdr(
    elf: []u8,
    index: usize,
    p_type: u32,
    p_flags: u32,
    p_offset: u64,
    p_vaddr: u64,
    p_filesz: u64,
    p_memsz: u64,
    p_align: u64,
) void {
    const off: usize = @intCast(ELF_HEADER_SIZE + index * PHDR_SIZE);
    const ph = elf[off..][0..PHDR_SIZE];
    std.mem.writeInt(u32, ph[0..4], p_type, .little);
    std.mem.writeInt(u32, ph[4..8], p_flags, .little);
    std.mem.writeInt(u64, ph[8..16], p_offset, .little);
    std.mem.writeInt(u64, ph[16..24], p_vaddr, .little);
    std.mem.writeInt(u64, ph[24..32], p_vaddr, .little);
    std.mem.writeInt(u64, ph[32..40], p_filesz, .little);
    std.mem.writeInt(u64, ph[40..48], p_memsz, .little);
    std.mem.writeInt(u64, ph[48..56], p_align, .little);
}

fn writeShdr(
    elf: []u8,
    shdrs_off: u64,
    index: usize,
    name: u32,
    sh_type: u32,
    flags: u64,
    addr: u64,
    offset: u64,
    size: u64,
    link: u32,
    info: u32,
    addralign: u64,
    entsize: u64,
) void {
    const off: usize = @intCast(shdrs_off + index * 64);
    const sh = elf[off..][0..64];
    std.mem.writeInt(u32, sh[0..4], name, .little);
    std.mem.writeInt(u32, sh[4..8], sh_type, .little);
    std.mem.writeInt(u64, sh[8..16], flags, .little);
    std.mem.writeInt(u64, sh[16..24], addr, .little);
    std.mem.writeInt(u64, sh[24..32], offset, .little);
    std.mem.writeInt(u64, sh[32..40], size, .little);
    std.mem.writeInt(u32, sh[40..44], link, .little);
    std.mem.writeInt(u32, sh[44..48], info, .little);
    std.mem.writeInt(u64, sh[48..56], addralign, .little);
    std.mem.writeInt(u64, sh[56..64], entsize, .little);
}

fn appendU16(list: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, v: u16) !void {
    var buf: [2]u8 = undefined;
    std.mem.writeInt(u16, &buf, v, .little);
    try list.appendSlice(allocator, &buf);
}

fn appendU32(list: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, v: u32) !void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, v, .little);
    try list.appendSlice(allocator, &buf);
}

fn appendU64(list: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, v: u64) !void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    try list.appendSlice(allocator, &buf);
}

fn appendULEB128(list: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, value_in: usize) !void {
    var v = value_in;
    while (true) {
        var byte: u8 = @intCast(v & 0x7F);
        v >>= 7;
        if (v != 0) byte |= 0x80;
        try list.append(allocator, byte);
        if (v == 0) break;
    }
}

fn appendSLEB128(list: *std.ArrayListUnmanaged(u8), allocator: std.mem.Allocator, value_in: i64) !void {
    var v = value_in;
    while (true) {
        var byte: u8 = @intCast(@as(u64, @bitCast(v)) & 0x7F);
        v >>= 7;
        const sign_bit = (byte & 0x40) != 0;
        if ((v == 0 and !sign_bit) or (v == -1 and sign_bit)) {
            try list.append(allocator, byte);
            break;
        }
        byte |= 0x80;
        try list.append(allocator, byte);
    }
}

fn emitModuleRecursive(emitter: *Emitter, allocator: std.mem.Allocator, mod: *const module.Module) !void {
    for (mod.children) |child| {
        if (!child.module.is_c and !std.mem.eql(u8, child.name, "shaders")) {
            try emitModuleRecursive(emitter, allocator, child.module);
        }
    }
    if (mod.program) |prog| {
        for (prog.links) |l| {
            var dup = false;
            for (emitter.needed_libs.items) |existing| {
                if (std.mem.eql(u8, existing, l.spec)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) try emitter.needed_libs.append(allocator, l.spec);
        }
        for (prog.exprs, 0..) |expr, i| {
            emitter.next_debug_line = @intCast(i + 1);
            try emitter.recordLine(@intCast(i + 1));
            try emitter.emitExpr(expr);
        }
    }
}

pub const NativeLinkOptions = struct {
    is_static: bool = true,
    nostdlib: bool = false,
    runpath: ?[]const u8 = null,
    needed_libs: []const []const u8 = &.{},
};

pub fn compileModuleToElf64(
    allocator: std.mem.Allocator,
    mod: *const module.Module,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    io: ?std.Io,
) ![]u8 {
    return compileModuleToElf64WithOptions(allocator, mod, stdout, stderr, io, .path_mode, .{ .is_static = true });
}

pub fn compileModuleToElf64WithPolicy(
    allocator: std.mem.Allocator,
    mod: *const module.Module,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    io: ?std.Io,
    policy: sandbox.CapabilityPolicy,
) ![]u8 {
    return compileModuleToElf64WithOptions(allocator, mod, stdout, stderr, io, policy, .{ .is_static = true });
}

pub fn compileModuleToElf64WithOptions(
    allocator: std.mem.Allocator,
    mod: *const module.Module,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    io: ?std.Io,
    policy: sandbox.CapabilityPolicy,
    link_opts: NativeLinkOptions,
) ![]u8 {
    // 1. Run global build { ... } blocks and `!` comptime pass on the Hashed VM (spec §2.1, §9).
    var ts = try types_mod.TypeStore.init(allocator);
    defer ts.deinit();
    var vm = vm_mod.Vm.init(allocator, &ts, policy);
    defer vm.deinit();
    vm.io = io;
    vm.stdout = stdout;
    vm.stderr = stderr;
    try mod.runBuildsVm(allocator, &ts, &vm);
    if (io) |live_io| {
        const mut_mod: *module.Module = @constCast(mod);
        try mut_mod.applyRegisteredModules(live_io, allocator, &vm);
    }

    var comptime_values: std.AutoHashMapUnmanaged(*const ast.Expr, vm_mod.RegVal) = .empty;
    var ct_bindings: std.ArrayListUnmanaged(*const ast.Expr) = .empty;
    if (mod.program) |prog| {
        for (prog.exprs) |expr| {
            try collectComptimeExprsVm(allocator, &ts, &vm, expr, &ct_bindings, &comptime_values);
        }
    }

    // 2. Emit x86_64 code
    var emitter = Emitter.init(allocator, &comptime_values);
    emitter.source_name = mod.path;
    emitter.needs_libc = false;
    const is_nostdlib = link_opts.nostdlib or (if (mod.program) |p| p.nostdlib else false);
    if (!link_opts.is_static and !is_nostdlib) {
        try emitter.needed_libs.append(allocator, "libhashed_std.so");
        emitter.runpath = link_opts.runpath;
    }
    // Function prologue: push rbp; mov rbp, rsp; sub rsp, <patched frame size>
    try emitter.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC });
    const main_frame_patch_off = emitter.code.items.len;
    try emitter.emitU32(1024);

    // Emit runtime decimal integer printing helper
    try emitter.emitPrintIntHelper();

    try emitModuleRecursive(&emitter, allocator, mod);

    // Patch main frame size to cover all top-level locals and temp slots.
    const main_needed: u32 = @intCast(-emitter.min_slot);
    const main_frame_sz: u32 = std.mem.alignForward(u32, main_needed + 64, 16);
    std.mem.writeInt(u32, emitter.code.items[main_frame_patch_off..][0..4], main_frame_sz, .little);

    // Exit cleanly with status 0
    try emitter.emitExit(0);
    return try emitter.finalizeElf64();
}

const bc = @import("bytecode.zig");
const elf_sections = @import("elf_sections.zig");

fn collectComptimeExprsVm(
    allocator: std.mem.Allocator,
    ts: *types_mod.TypeStore,
    vm: *vm_mod.Vm,
    expr: *const ast.Expr,
    ct_stmts: *std.ArrayListUnmanaged(*const ast.Expr),
    results: *std.AutoHashMapUnmanaged(*const ast.Expr, vm_mod.RegVal),
) !void {
    switch (expr.*) {
        .comptime_expr => |inner| {
            var prog_exprs: std.ArrayListUnmanaged(*ast.Expr) = .empty;
            for (ct_stmts.items) |prev| try prog_exprs.append(allocator, @constCast(prev));
            try prog_exprs.append(allocator, inner);
            const prog: ast.Program = .{ .nostdlib = true, .build_blocks = &.{}, .exprs = prog_exprs.items };
            var sema = sema_mod.Sema.init(allocator, ts) catch return;
            const typed = sema.analyzeProgram(prog) catch return;
            const bc_mod = bc.lowerToBytecode(allocator, ts, typed) catch return;
            const val = vm.runEntry(bc_mod) catch return;
            try results.put(allocator, expr, val);
            if (inner.* == .decl) {
                try ct_stmts.append(allocator, inner);
            }
        },
        .block => |items| {
            const saved_len = ct_stmts.items.len;
            defer ct_stmts.shrinkRetainingCapacity(saved_len);
            for (items) |it| try collectComptimeExprsVm(allocator, ts, vm, it, ct_stmts, results);
        },
        .string => |parts| {
            for (parts) |p| switch (p) {
                .expr => |e| try collectComptimeExprsVm(allocator, ts, vm, e, ct_stmts, results),
                .text => {},
            };
        },
        .decl => |d| if (d.value) |v| try collectComptimeExprsVm(allocator, ts, vm, v, ct_stmts, results),
        .assign => |a| try collectComptimeExprsVm(allocator, ts, vm, a.value, ct_stmts, results),
        .call => |c| {
            try collectComptimeExprsVm(allocator, ts, vm, c.callee, ct_stmts, results);
            for (c.args) |a| try collectComptimeExprsVm(allocator, ts, vm, a.value, ct_stmts, results);
        },
        .if_expr => |ie| {
            try collectComptimeExprsVm(allocator, ts, vm, ie.cond, ct_stmts, results);
            try collectComptimeExprsVm(allocator, ts, vm, ie.then_branch, ct_stmts, results);
            if (ie.else_branch) |eb| try collectComptimeExprsVm(allocator, ts, vm, eb, ct_stmts, results);
        },
        .loop_expr => |b| try collectComptimeExprsVm(allocator, ts, vm, b, ct_stmts, results),
        .proc_lit => |pl| try collectComptimeExprsVm(allocator, ts, vm, pl.body, ct_stmts, results),
        .binary => |b| {
            try collectComptimeExprsVm(allocator, ts, vm, b.left, ct_stmts, results);
            try collectComptimeExprsVm(allocator, ts, vm, b.right, ct_stmts, results);
        },
        .unary => |u| try collectComptimeExprsVm(allocator, ts, vm, u.operand, ct_stmts, results),
        else => {},
    }
}

/// Lowers a Hashed Bytecode module (`bc.BcModule`) directly to a standalone Linux x86_64 ELF64 binary.
/// ABI convention:
///   - `rax` = primary return / accumulator value
///   - `rdx` = 1-bit valueless failure flag (`0` = Ok, `1` = Fail)
///   - `r15` = indirect write-protection trap flag check register
pub fn compileBytecodeToElf64(allocator: std.mem.Allocator, mod: bc.BcModule) ![]u8 {
    return compileBytecodeToElf64WithOptions(allocator, mod, .{ .is_static = true });
}

pub fn compileBytecodeToElf64WithOptions(
    allocator: std.mem.Allocator,
    mod: bc.BcModule,
    link_opts: NativeLinkOptions,
) ![]u8 {
    var emitter = Emitter.init(allocator, &.{});
    emitter.source_name = "bytecode.hbc";
    emitter.needs_libc = false;
    if (!link_opts.is_static and !link_opts.nostdlib) {
        try emitter.needed_libs.append(allocator, "libhashed_std.so");
        emitter.runpath = link_opts.runpath;
    }
    for (link_opts.needed_libs) |lib| {
        try emitter.needed_libs.append(allocator, lib);
    }
    for (mod.needed_libs) |lib| {
        var dup = false;
        for (emitter.needed_libs.items) |existing| {
            if (std.mem.eql(u8, existing, lib)) {
                dup = true;
                break;
            }
        }
        if (!dup) try emitter.needed_libs.append(allocator, lib);
    }
    for (0..mod.global_count) |gi| {
        try emitter.global_vars.append(allocator, .{
            .name = try std.fmt.allocPrint(allocator, "__g{d}", .{gi}),
            .slot_idx = @intCast(gi),
        });
    }

    // Allocate labels for every procedure in the bytecode module.
    const proc_labels = try allocator.alloc(usize, mod.procs.len);
    for (0..mod.procs.len) |i| {
        proc_labels[i] = try emitter.newLabel();
    }

    const sigsegv_lbl = try emitter.newLabel();
    const sigret_lbl = try emitter.newLabel();

    // Entry trampoline: install SIGSEGV handler for .rodata const-write traps (spec §7.4).
    try emitter.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5 }); // push rbp; mov rbp, rsp
    try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x20 }); // sub rsp, 32 (struct sigaction)
    try emitter.emitBytes(&.{ 0x48, 0x8D, 0x05 }); // lea rax, [rip + sigsegv_lbl]
    try emitter.emitRel32Patch(sigsegv_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x89, 0x04, 0x24 }); // mov [rsp], rax (sa_handler)
    try emitter.emitMovRegImm64(0xB8, 0x04000000); // SA_RESTORER
    try emitter.emitBytes(&.{ 0x48, 0x89, 0x44, 0x24, 0x08 }); // mov [rsp+8], rax (sa_flags)
    try emitter.emitBytes(&.{ 0x48, 0x8D, 0x05 }); // lea rax, [rip + sigret_lbl]
    try emitter.emitRel32Patch(sigret_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x89, 0x44, 0x24, 0x10 }); // mov [rsp+16], rax (sa_restorer)
    try emitter.emitBytes(&.{ 0x48, 0xC7, 0x44, 0x24, 0x18, 0, 0, 0, 0 }); // sa_mask = 0
    try emitter.emitMovRegImm64(0xB8, 13); // SYS_RT_SIGACTION
    try emitter.emitMovRegImm64(0xBF, 11); // SIGSEGV
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xE6 }); // mov rsi, rsp
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
    try emitter.emitBytes(&.{ 0x49, 0xC7, 0xC2, 8, 0, 0, 0 }); // mov r10, 8 (sizeof(sigset_t))
    try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
    try emitter.emitBytes(&.{ 0x48, 0x83, 0xC4, 0x20 }); // add rsp, 32

    try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx (FF = 0)
    if (mod.entry_proc_id < mod.procs.len) {
        try emitter.emit(0xE8); // call rel32 entry_proc
        try emitter.emitRel32Patch(proc_labels[mod.entry_proc_id]);
    }
    try emitter.emitExit(0);

    // rt_sigreturn trampoline
    emitter.bindLabel(sigret_lbl);
    try emitter.emitMovRegImm64(0xB8, 15); // SYS_RT_SIGRETURN
    try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall

    // SIGSEGV handler: print "panic: write to const memory\n" and exit(139).
    emitter.bindLabel(sigsegv_lbl);
    const smsg = "panic: write to const memory\n";
    const smsg_off = try emitter.addRodata(smsg);
    try emitter.emitMovRegImm64(0xB8, 1); // SYS_WRITE
    try emitter.emitMovRegImm64(0xBF, 2); // STDERR
    try emitPicLeaRsi(&emitter, allocator, smsg_off);
    try emitter.emitMovRegImm64(0xBA, smsg.len);
    try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
    try emitter.emitExit(139);

    // Emit runtime decimal integer printing helper (zero libc).
    try emitter.emitPrintIntHelper();

    // Runtime panic stub: write(2, msg, len); exit_group(1).
    const panic_lbl = try emitter.newLabel();
    emitter.bindLabel(panic_lbl);
    const pmsg = "panic: runtime trap or unhandled failure\n";
    const pmsg_off = try emitter.addRodata(pmsg);
    try emitter.emitMovRegImm64(0xB8, 1); // SYS_WRITE
    try emitter.emitMovRegImm64(0xBF, 2); // STDERR
    try emitPicLeaRsi(&emitter, allocator, pmsg_off);
    try emitter.emitMovRegImm64(0xBA, pmsg.len);
    try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
    try emitter.emitExit(1);

    try compileBytecodeProcs(allocator, mod, &emitter, proc_labels, null, null, sigsegv_lbl, panic_lbl);
    return try emitter.finalizeElf64();
}

fn emitPicLeaReg(emitter: *Emitter, allocator: std.mem.Allocator, modrm: u8, rodata_off: usize) !void {
    try emitter.emitBytes(&.{ 0x48, 0x8D, modrm }); // lea reg, [rip + disp32]
    const patch_off = emitter.code.items.len;
    try emitter.emitU32(0);
    try emitter.pic_rodata_patches.append(allocator, .{ .offset = patch_off, .rodata_offset = rodata_off });
}

fn emitPicLeaRsi(emitter: *Emitter, allocator: std.mem.Allocator, rodata_off: usize) !void {
    try emitPicLeaReg(emitter, allocator, 0x35, rodata_off); // lea rsi, [rip + disp32]
}

fn compileBytecodeProcs(
    allocator: std.mem.Allocator,
    mod: bc.BcModule,
    emitter: *Emitter,
    proc_labels: []const usize,
    proc_offsets: ?[]usize,
    proc_sizes: ?[]usize,
    sigsegv_lbl: usize,
    panic_lbl: usize,
) !void {
    const TrampolineEntry = struct { proc_id: u32, label: usize };
    var trampolines: std.ArrayListUnmanaged(TrampolineEntry) = .empty;
    defer trampolines.deinit(allocator);
    for (mod.procs, 0..) |p, pi| {
        const start_off = emitter.code.items.len;
        if (proc_offsets) |po| po[pi] = start_off;
        emitter.bindLabel(proc_labels[pi]);
        const ro_base_slot: i32 = -@as(i32, @intCast((@as(u32, @max(p.reg_count, 1)) + 1) * 8));
        const frame_bytes: u32 = std.mem.alignForward(u32, (@as(u32, @max(p.reg_count, 1)) * 2) * 8 + 32, 16);
        try emitter.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC });
        try emitter.emitU32(frame_bytes);

        // Spill incoming params (rdi, rsi, rcx, r8) into r0..r3 frame slots.
        for (0..@min(p.param_count, 4)) |pi_arg| {
            const p_off: i32 = -@as(i32, @intCast((@as(u32, @intCast(pi_arg)) + 1) * 8));
            switch (pi_arg) {
                0 => try emitter.emitBytes(&.{ 0x48, 0x89, 0xBD }), // mov [rbp+off], rdi
                1 => try emitter.emitBytes(&.{ 0x48, 0x89, 0xB5 }), // mov [rbp+off], rsi
                2 => try emitter.emitBytes(&.{ 0x48, 0x89, 0x8D }), // mov [rbp+off], rcx
                3 => try emitter.emitBytes(&.{ 0x4C, 0x89, 0x85 }), // mov [rbp+off], r8
                else => unreachable,
            }
            try emitter.emitU32(@bitCast(p_off));
        }
        // Clear all RO flag slots at proc entry so uninitialized stack never falsely traps.
        const rcount: u32 = @max(p.reg_count, 1);
        try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 }); // xor rax, rax
        try emitter.emitBytes(&.{ 0x4C, 0x8D, 0x9D }); // lea r11, [rbp + ro_base_slot]
        try emitter.emitU32(@bitCast(ro_base_slot));
        try emitter.emitBytes(&.{ 0x49, 0xC7, 0xC2 }); // mov r10, rcount
        try emitter.emitU32(rcount);
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x03 }); // mov [r11], rax
        try emitter.emitBytes(&.{ 0x49, 0x83, 0xEB, 0x08 }); // sub r11, 8
        try emitter.emitBytes(&.{ 0x49, 0xFF, 0xCA }); // dec r10
        try emitter.emitBytes(&.{ 0x75, 0xF4 }); // jnz -12

        const inst_labels = try allocator.alloc(usize, p.code.len + 1);
        for (0..inst_labels.len) |li| inst_labels[li] = try emitter.newLabel();

        for (p.code, 0..) |inst, ii| {
            emitter.bindLabel(inst_labels[ii]);
            const dst_off: i32 = -@as(i32, @intCast((@as(u32, inst.dst) + 1) * 8));
            const a_off: i32 = -@as(i32, @intCast((@as(u32, inst.a) + 1) * 8));
            const b_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + 1) * 8));
            const dst_ro_off: i32 = ro_base_slot - @as(i32, @intCast(@as(u32, inst.dst) * 8));
            const a_ro_off: i32 = ro_base_slot - @as(i32, @intCast(@as(u32, inst.a) * 8));
            switch (inst.op) {
                .load_zero => {
                    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 }); // xor rax, rax
                    try emitter.emitStoreSlot(dst_off);
                },
                .load_const => {
                    const c = mod.consts[inst.imm];
                    if (c == .f128_words) {
                        const w = c.f128_words;
                        const lo: u64 = @as(u64, w[0]) | (@as(u64, w[1]) << 32);
                        const hi: u64 = @as(u64, w[2]) | (@as(u64, w[3]) << 32);
                        try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x10 }); // sub rsp, 16
                        try emitter.emitMovRegImm64(0xB8, lo);
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0x04, 0x24 }); // mov [rsp], rax
                        try emitter.emitMovRegImm64(0xB8, hi);
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0x44, 0x24, 0x08 }); // mov [rsp+8], rax
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0xE0 }); // mov rax, rsp
                        try emitter.emitStoreSlot(dst_off);
                    } else if (c == .int_val and inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        const byte_sz: u32 = std.mem.alignForward(u32, limbs * 8, 16);
                        try emitter.emitBytes(&.{ 0x48, 0x81, 0xEC }); // sub rsp, byte_sz
                        try emitter.emitU32(byte_sz);
                        const bits128: u128 = @bitCast(c.int_val);
                        const lo: u64 = @truncate(bits128);
                        const hi: u64 = @truncate(bits128 >> 64);
                        const sign_ext: u64 = if ((inst.flags & bc.FlagSigned) != 0 and c.int_val < 0) std.math.maxInt(u64) else 0;
                        try emitter.emitMovRegImm64(0xB8, lo);
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0x04, 0x24 }); // mov [rsp], rax
                        if (limbs > 1) {
                            try emitter.emitMovRegImm64(0xB8, hi);
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0x44, 0x24, 0x08 }); // mov [rsp+8], rax
                        }
                        for (2..limbs) |li| {
                            try emitter.emitMovRegImm64(0xB8, sign_ext);
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0x84, 0x24 }); // mov [rsp+disp32], rax
                            try emitter.emitU32(@intCast(li * 8));
                        }
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0xE0 }); // mov rax, rsp
                        try emitter.emitStoreSlot(dst_off);
                    } else {
                        const imm64: u64 = switch (c) {
                            .int_val => |v| @bitCast(@as(i64, @truncate(v))),
                            .bool_val => |v| @intFromBool(v),
                            .float_val => |v| @bitCast(v),
                            .proc_val => |pid| pid,
                            else => 0,
                        };
                        try emitter.emitMovRegImm64(0xB8, imm64);
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .mov => {
                    try emitter.emitLoadSlot(a_off);
                    try emitter.emitStoreSlot(dst_off);
                    try emitter.emitLoadSlot(a_ro_off);
                    try emitter.emitStoreSlot(dst_ro_off);
                },
                .imask => {
                    try emitter.emitLoadSlot(a_off);
                    if (inst.aux > 0 and inst.aux < 64) {
                        const mask: u64 = (@as(u64, 1) << @intCast(inst.aux)) - 1;
                        try emitter.emitMovRegImm64(0xB9, mask); // mov rcx, mask
                        try emitter.emitBytes(&.{ 0x48, 0x21, 0xC8 }); // and rax, rcx
                    }
                    try emitter.emitStoreSlot(dst_off);
                },
                .isext => {
                    try emitter.emitLoadSlot(a_off);
                    if (inst.aux > 0 and inst.aux < 64) {
                        const sh: u8 = @intCast(64 - inst.aux);
                        try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE0, sh }); // shl rax, sh
                        try emitter.emitBytes(&.{ 0x48, 0xC1, 0xF8, sh }); // sar rax, sh
                    }
                    try emitter.emitStoreSlot(dst_off);
                },
                .cast_implicit => {
                    try emitter.emitLoadSlot(a_off);
                    if ((inst.flags & bc.FlagFloat) == 0 and inst.aux > 0 and inst.aux < 64) {
                        if ((inst.flags & bc.FlagSigned) != 0) {
                            const sh: u8 = @intCast(64 - inst.aux);
                            try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE0, sh, 0x48, 0xC1, 0xF8, sh });
                        } else {
                            const mask: u64 = (@as(u64, 1) << @intCast(inst.aux)) - 1;
                            try emitter.emitMovRegImm64(0xB9, mask);
                            try emitter.emitBytes(&.{ 0x48, 0x21, 0xC8 });
                        }
                    }
                    try emitter.emitStoreSlot(dst_off);
                },
                .iadd => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideAddOrSubLimbs(emitter, a_off, b_off, dst_off, limbs, false);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x01, 0xC8 }); // add rax, rcx
                        try emitMaskOrSext(emitter, inst.flags, inst.aux);
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .isub => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideAddOrSubLimbs(emitter, a_off, b_off, dst_off, limbs, true);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x29, 0xC8 }); // sub rax, rcx
                        try emitMaskOrSext(emitter, inst.flags, inst.aux);
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .imul => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideMulLimbs(emitter, a_off, b_off, dst_off, limbs);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x0F, 0xAF, 0xC1 }); // imul rax, rcx
                        try emitMaskOrSext(emitter, inst.flags, inst.aux);
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .ineg => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideNegLimbs(emitter, a_off, dst_off, limbs);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0xF7, 0xD8 }); // neg rax
                        try emitMaskOrSext(emitter, inst.flags, inst.aux);
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .shl => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideShiftLimbs(emitter, a_off, b_off, dst_off, limbs, false, false);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0xD3, 0xE0 }); // shl rax, cl
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .shr => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideShiftLimbs(emitter, a_off, b_off, dst_off, limbs, true, (inst.flags & bc.FlagSigned) != 0);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        if ((inst.flags & bc.FlagSigned) != 0) {
                            try emitter.emitBytes(&.{ 0x48, 0xD3, 0xF8 }); // sar rax, cl
                        } else {
                            try emitter.emitBytes(&.{ 0x48, 0xD3, 0xE8 }); // shr rax, cl
                        }
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .fadd, .fsub, .fmul, .fdiv => {
                    if (inst.aux == 128) {
                        try emitSoftF128BinOp(emitter, a_off, b_off, dst_off, inst.op);
                    } else {
                        // SSE2 scalar double arithmetic
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }); // movq xmm0, rax
                        try emitter.emitLoadSlot(b_off);
                        try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC8 }); // movq xmm1, rax
                        const fop: u8 = switch (inst.op) {
                            .fadd => 0x58,
                            .fsub => 0x5C,
                            .fmul => 0x59,
                            .fdiv => 0x5E,
                            else => unreachable,
                        };
                        try emitter.emitBytes(&.{ 0xF2, 0x0F, fop, 0xC1 }); // addsd/subsd/mulsd/divsd xmm0, xmm1
                        try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .fneg => {
                    if (inst.aux == 128) {
                        try emitSoftF128Neg(emitter, a_off, dst_off);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitMovRegImm64(0xB9, 0x8000000000000000);
                        try emitter.emitBytes(&.{ 0x48, 0x31, 0xC8 }); // xor rax, sign_bit
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .fcvt => {
                    try emitter.emitLoadSlot(a_off);
                    try emitter.emitStoreSlot(dst_off);
                },
                .idiv, .irem => {
                    const ok_lbl = try emitter.newLabel();
                    const done_lbl = try emitter.newLabel();
                    try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, divisor
                    try emitter.emitU32(@bitCast(b_off));
                    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
                    try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                    try emitter.emitRel32Patch(ok_lbl);
                    try emitter.emitMovRegImm64(0xBA, 1); // rdx = 1 (Fail!)
                    try emitter.emit(0xE9);
                    try emitter.emitRel32Patch(done_lbl);
                    emitter.bindLabel(ok_lbl);
                    try emitter.emitLoadSlot(a_off);
                    try emitter.emitBytes(&.{ 0x48, 0x99 }); // cqo
                    try emitter.emitBytes(&.{ 0x48, 0xF7, 0xF9 }); // idiv rcx
                    if (inst.op == .irem) {
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0xD0 }); // mov rax, rdx
                    }
                    try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // rdx = 0 (Ok)
                    try emitter.emitStoreSlot(dst_off);
                    emitter.bindLabel(done_lbl);
                },
                .set_fail => try emitter.emitMovRegImm64(0xBA, 1), // rdx = 1
                .clear_fail => try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }), // rdx = 0
                .jmp => {
                    try emitter.emit(0xE9);
                    const tgt = @min(inst.imm, p.code.len);
                    try emitter.emitRel32Patch(inst_labels[tgt]);
                },
                .jmp_if => {
                    try emitter.emitLoadSlot(a_off);
                    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                    const tgt = @min(inst.imm, p.code.len);
                    if (inst.aux != 0) {
                        try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je
                    } else {
                        try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jne
                    }
                    try emitter.emitRel32Patch(inst_labels[tgt]);
                },
                .jmp_fail => {
                    try emitter.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                    const tgt = @min(inst.imm, p.code.len);
                    try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jnz
                    try emitter.emitRel32Patch(inst_labels[tgt]);
                },
                .panic => {
                    try emitter.emit(0xE9);
                    try emitter.emitRel32Patch(panic_lbl);
                },
                .call_panic, .call_prop => {
                    // Resolve constant proc_val if available; otherwise emit indirect dispatch via jump table.
                    var target_pid: ?u32 = null;
                    var scan = ii;
                    while (scan > 0) {
                        scan -= 1;
                        if (p.code[scan].op == .load_const and p.code[scan].dst == inst.a) {
                            const c = mod.consts[p.code[scan].imm];
                            if (c == .proc_val) target_pid = c.proc_val;
                            break;
                        }
                    }
                    // Load up to 4 args into rdi, rsi, rcx, r8; spill extra args onto the stack.
                    const total_args = inst.aux;
                    const reg_args = @min(total_args, 4);
                    const stack_args: u32 = if (total_args > 4) total_args - 4 else 0;
                    const stack_pad: u32 = if (stack_args % 2 == 1) 8 else 0;
                    if (stack_pad > 0) {
                        try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, @intCast(stack_pad) }); // sub rsp, 8
                    }
                    var sai: u32 = total_args;
                    while (sai > 4) {
                        sai -= 1;
                        const arg_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + sai + 1) * 8));
                        try emitter.emitLoadSlot(arg_off);
                        try emitter.emit(0x50); // push rax
                    }
                    for (0..reg_args) |ai| {
                        const arg_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + @as(u32, @intCast(ai)) + 1) * 8));
                        switch (ai) {
                            0 => try emitter.emitBytes(&.{ 0x48, 0x8B, 0xBD }), // mov rdi, [rbp+off]
                            1 => try emitter.emitBytes(&.{ 0x48, 0x8B, 0xB5 }), // mov rsi, [rbp+off]
                            2 => try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }), // mov rcx, [rbp+off]
                            3 => try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }), // mov r8, [rbp+off]
                            else => unreachable,
                        }
                        try emitter.emitU32(@bitCast(arg_off));
                    }
                    try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx (FF=0)
                    if (target_pid) |tpid| {
                        if (tpid < proc_labels.len) {
                            try emitter.emit(0xE8); // call target_pid
                            try emitter.emitRel32Patch(proc_labels[tpid]);
                        }
                    } else {
                        // Indirect call via proc index dispatch.
                        const done_call = try emitter.newLabel();
                        try emitter.emitLoadSlot(a_off); // rax = proc id
                        for (0..proc_labels.len) |cid| {
                            const next_c = try emitter.newLabel();
                            try emitter.emitMovRegImm64(0xB9, cid);
                            try emitter.emitBytes(&.{ 0x48, 0x39, 0xC8 }); // cmp rax, rcx
                            try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jne next_c
                            try emitter.emitRel32Patch(next_c);
                            try emitter.emit(0xE8); // call proc_labels[cid]
                            try emitter.emitRel32Patch(proc_labels[cid]);
                            try emitter.emit(0xE9);
                            try emitter.emitRel32Patch(done_call);
                            emitter.bindLabel(next_c);
                        }
                        emitter.bindLabel(done_call);
                    }
                    if (stack_args > 0 or stack_pad > 0) {
                        const clean = stack_args * 8 + stack_pad;
                        try emitter.emitBytes(&.{ 0x48, 0x81, 0xC4 }); // add rsp, clean
                        try emitter.emitU32(clean);
                    }
                    try emitter.emitStoreSlot(dst_off);
                    if (inst.op == .call_panic) {
                        try emitter.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                        try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jnz panic_lbl
                        try emitter.emitRel32Patch(panic_lbl);
                    }
                },
                .alloc_stack, .alloc_heap => {
                    if (inst.aux > 1) {
                        const byte_sz: u32 = std.mem.alignForward(u32, inst.aux * 8, 16);
                        try emitter.emitBytes(&.{ 0x48, 0x81, 0xEC }); // sub rsp, byte_sz
                        try emitter.emitU32(byte_sz);
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0xE0 }); // mov rax, rsp
                        try emitter.emitStoreSlot(dst_off);
                    } else {
                        try emitter.emitBytes(&.{ 0x48, 0x8D, 0x85 }); // lea rax, [rbp + dst_off]
                        try emitter.emitU32(@bitCast(dst_off));
                        try emitter.emitStoreSlot(dst_off);
                    }
                    // Initialize READ_ONLY flag for slot.
                    try emitter.emitMovRegImm64(0xB8, if ((inst.flags & bc.FlagReadOnly) != 0) 1 else 0);
                    try emitter.emitStoreSlot(dst_ro_off);
                },
                .set_ro => {
                    try emitter.emitMovRegImm64(0xB8, 1);
                    try emitter.emitStoreSlot(dst_ro_off);
                },
                .set_rw => {
                    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                    try emitter.emitStoreSlot(dst_ro_off);
                },
                .ref => {
                    try emitter.emitLoadSlot(a_off);
                    try emitter.emitStoreSlot(dst_off);
                    // Propagate READ_ONLY flag onto reference!
                    if ((inst.flags & bc.FlagReadOnly) != 0) {
                        try emitter.emitMovRegImm64(0xB8, 1);
                    } else {
                        try emitter.emitLoadSlot(a_ro_off);
                    }
                    try emitter.emitStoreSlot(dst_ro_off);
                },
                .load => {
                    try emitter.emitLoadSlot(a_off);
                    if (inst.aux > 0) {
                        const field_off: u32 = inst.aux * 8;
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x80 }); // mov rax, [rax + field_off]
                        try emitter.emitU32(field_off);
                    }
                    try emitter.emitStoreSlot(dst_off);
                },
                .store => {
                    // Runtime trap check: if target slot is marked READ_ONLY, panic!
                    try emitter.emitLoadSlot(a_ro_off);
                    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                    try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jnz sigsegv_lbl ("panic: write to const memory\n")
                    try emitter.emitRel32Patch(sigsegv_lbl);
                    if (inst.aux > 0) {
                        const field_off: u32 = inst.aux * 8;
                        try emitter.emitLoadSlot(a_off); // rax = base ptr
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, [rbp + b_off]
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x89, 0x88 }); // mov [rax + field_off], rcx
                        try emitter.emitU32(field_off);
                    } else {
                        try emitter.emitLoadSlot(b_off);
                        try emitter.emitStoreSlot(a_off);
                    }
                },
                .load_global => {
                    // mov r11, imm64 (patched to globals_vaddr + inst.aux * 8)
                    try emitter.emitBytes(&.{ 0x49, 0xBB });
                    const p_off = emitter.code.items.len;
                    try emitter.emitBytes(&.{ 0, 0, 0, 0, 0, 0, 0, 0 });
                    try emitter.global_patches.append(allocator, .{ .offset = p_off, .slot_idx = inst.aux });
                    try emitter.emitBytes(&.{ 0x49, 0x8B, 0x03 }); // mov rax, qword ptr [r11]
                    try emitter.emitStoreSlot(dst_off);
                },
                .store_global => {
                    try emitter.emitLoadSlot(a_off);
                    // mov r11, imm64 (patched to globals_vaddr + inst.aux * 8)
                    try emitter.emitBytes(&.{ 0x49, 0xBB });
                    const p_off = emitter.code.items.len;
                    try emitter.emitBytes(&.{ 0, 0, 0, 0, 0, 0, 0, 0 });
                    try emitter.global_patches.append(allocator, .{ .offset = p_off, .slot_idx = inst.aux });
                    try emitter.emitBytes(&.{ 0x49, 0x89, 0x03 }); // mov qword ptr [r11], rax
                },
                .host_call => {
                    const hk: bc.HostCallKind = @enumFromInt(inst.aux);
                    switch (hk) {
                        .println, .print => {
                            // Check if inst.a was loaded from a string constant.
                            const str_const = findConstStringForReg(mod, p.code, ii, inst.a);
                            if (str_const) |sc| {
                                const msg = if (hk == .println)
                                    try std.fmt.allocPrint(allocator, "{s}\n", .{sc})
                                else
                                    sc;
                                const msg_off = try emitter.addRodata(msg);
                                try emitter.emitMovRegImm64(0xB8, 1); // SYS_WRITE
                                try emitter.emitMovRegImm64(0xBF, 1); // STDOUT
                                try emitPicLeaRsi(emitter, allocator, msg_off);
                                try emitter.emitMovRegImm64(0xBA, msg.len);
                                try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                            } else if (emitter.print_int_label) |pil| {
                                try emitter.emitLoadSlot(a_off);
                                try emitter.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax
                                try emitter.emitBytes(&.{ 0xE8 }); // call print_int helper
                                try emitter.emitRel32Patch(pil);
                            }
                        },
                        .monotonic_ns, .realtime_ns => {
                            // clock_gettime(CLOCK_MONOTONIC=1 / CLOCK_REALTIME=0, rsp-16)
                            try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x10 }); // sub rsp, 16
                            try emitter.emitMovRegImm64(0xB8, 228); // SYS_CLOCK_GETTIME
                            try emitter.emitMovRegImm64(0xBF, if (hk == .monotonic_ns) 1 else 0);
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0xE6 }); // mov rsi, rsp
                            try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x04, 0x24 }); // mov rax, [rsp] (tv_sec)
                            try emitter.emitMovRegImm64(0xB9, 1_000_000_000);
                            try emitter.emitBytes(&.{ 0x48, 0x0F, 0xAF, 0xC1 }); // imul rax, rcx
                            try emitter.emitBytes(&.{ 0x48, 0x03, 0x44, 0x24, 0x08 }); // add rax, [rsp+8] (tv_nsec)
                            try emitter.emitBytes(&.{ 0x48, 0x83, 0xC4, 0x10 }); // add rsp, 16
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .rand_u64 => {
                            // getrandom(rsp-8, 8, 0)
                            try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x10 }); // sub rsp, 16
                            try emitter.emitMovRegImm64(0xB8, 318); // SYS_GETRANDOM
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0xE7 }); // mov rdi, rsp
                            try emitter.emitMovRegImm64(0xBE, 8); // mov rsi, 8
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x04, 0x24 }); // mov rax, [rsp]
                            try emitter.emitBytes(&.{ 0x48, 0x83, 0xC4, 0x10 }); // add rsp, 16
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .dynlib_open => {
                            // dynlib_open(path_reg=a) -> handle in dst (rdx=1 if NULL)
                            if (findConstStringForReg(mod, p.code, ii, inst.a)) |sc| {
                                const cstr = try std.fmt.allocPrint(allocator, "{s}\x00", .{sc});
                                const off = try emitter.addRodata(cstr);
                                try emitPicLeaReg(emitter, allocator, 0x3D, off); // lea rdi, [rip + disp32]
                            } else {
                                try emitter.emitLoadSlot(a_off);
                                try emitter.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax
                            }
                            try emitter.emitMovRegImm64(0xBE, 1); // mov rsi, RTLD_LAZY (1)
                            try emitter.emitLoadGotSym(.dlopen);
                            try emitter.emitAlignedCallR11();
                            const ok_lbl = try emitter.newLabel();
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                            try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                            try emitter.emitRel32Patch(ok_lbl);
                            try emitter.emitMovRegImm64(0xBA, 1); // rdx = 1 (fail)
                            emitter.bindLabel(ok_lbl);
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .dynlib_sym => {
                            // dynlib_sym(handle_reg=a, name_reg=b) -> fn_ptr in dst (rdx=1 if NULL)
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax (handle)
                            if (findConstStringForReg(mod, p.code, ii, inst.b)) |sc| {
                                const cstr = try std.fmt.allocPrint(allocator, "{s}\x00", .{sc});
                                const off = try emitter.addRodata(cstr);
                                try emitPicLeaRsi(emitter, allocator, off); // lea rsi, [rip + disp32]
                            } else {
                                try emitter.emitLoadSlot(b_off);
                                try emitter.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // mov rsi, rax (name)
                            }
                            try emitter.emitLoadGotSym(.dlsym);
                            try emitter.emitAlignedCallR11();
                            const ok_lbl = try emitter.newLabel();
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitBytes(&.{ 0x48, 0x85, 0xC0 }); // test rax, rax
                            try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jnz ok_lbl
                            try emitter.emitRel32Patch(ok_lbl);
                            try emitter.emitMovRegImm64(0xBA, 1); // rdx = 1 (fail)
                            emitter.bindLabel(ok_lbl);
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .dynlib_close => {
                            // dynlib_close(handle_reg=a) -> status in dst
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax
                            try emitter.emitLoadGotSym(.dlclose);
                            try emitter.emitAlignedCallR11();
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .dynlib_call => {
                            // System V AMD64 indirect C call: fn_ptr in reg a, arg_count = inst.imm,
                            // args in contiguous registers b .. b + arg_count - 1.
                            const arg_count: u32 = inst.imm;
                            const stack_args: u32 = if (arg_count > 6) arg_count - 6 else 0;
                            try emitter.emitBytes(&.{ 0x41, 0x54 }); // push r12
                            try emitter.emitBytes(&.{ 0x49, 0x89, 0xE4 }); // mov r12, rsp
                            try emitter.emitBytes(&.{ 0x48, 0x83, 0xE4, 0xF0 }); // and rsp, -16
                            if (stack_args % 2 == 1) {
                                try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x08 }); // sub rsp, 8 (padding)
                            }
                            var si: u32 = arg_count;
                            while (si > 6) {
                                si -= 1;
                                const sarg_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + si + 1) * 8));
                                try emitter.emitLoadSlot(sarg_off);
                                try emitter.emit(0x50); // push rax
                            }
                            // Load fn_ptr into r11
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                            // Load first 6 integer args into rdi, rsi, rdx, rcx, r8, r9
                            const reg_args = @min(arg_count, 6);
                            for (0..reg_args) |ai| {
                                const rarg_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + @as(u32, @intCast(ai)) + 1) * 8));
                                try emitter.emitLoadSlot(rarg_off);
                                switch (ai) {
                                    0 => try emitter.emitBytes(&.{ 0x48, 0x89, 0xC7 }), // mov rdi, rax
                                    1 => try emitter.emitBytes(&.{ 0x48, 0x89, 0xC6 }), // mov rsi, rax
                                    2 => try emitter.emitBytes(&.{ 0x48, 0x89, 0xC2 }), // mov rdx, rax
                                    3 => try emitter.emitBytes(&.{ 0x48, 0x89, 0xC1 }), // mov rcx, rax
                                    4 => try emitter.emitBytes(&.{ 0x49, 0x89, 0xC0 }), // mov r8, rax
                                    5 => try emitter.emitBytes(&.{ 0x49, 0x89, 0xC1 }), // mov r9, rax
                                    else => unreachable,
                                }
                            }
                            try emitter.emitBytes(&.{ 0x31, 0xC0 }); // xor eax, eax (0 XMM args)
                            try emitter.emitBytes(&.{ 0x41, 0xFF, 0xD3 }); // call r11
                            try emitter.emitBytes(&.{ 0x4C, 0x89, 0xE4 }); // mov rsp, r12
                            try emitter.emitBytes(&.{ 0x41, 0x5C }); // pop r12
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .dynlib_call_f64 => {
                            // System V AMD64 float call: fn_ptr in reg a, f64 args in b .. b + imm - 1
                            // (up to 8 args in xmm0..xmm7), returns f64 bits in dst (from xmm0).
                            const arg_count: u32 = @min(inst.imm, 8);
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                            for (0..arg_count) |ai| {
                                const rarg_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + @as(u32, @intCast(ai)) + 1) * 8));
                                try emitter.emitLoadSlot(rarg_off);
                                const modrm: u8 = @intCast(0xC0 + (ai << 3)); // movq xmmN, rax
                                try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, modrm });
                            }
                            try emitter.emitAlignedCallR11();
                            try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .alloc_buf => {
                            try emitter.emitMovRegImm64(0xBF, 1); // rdi = 1
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // rsi = size
                            try emitter.emitLoadGotSym(.calloc);
                            try emitter.emitAlignedCallR11();
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_u8 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x0F, 0xB6, 0x00 }); // movzx rax, byte ptr [rax]
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_u16 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x0F, 0xB7, 0x00 }); // movzx rax, word ptr [rax]
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_i16 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x0F, 0xBF, 0x00 }); // movsx rax, word ptr [rax]
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_u32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x8B, 0x00 }); // mov eax, dword ptr [rax]
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_i32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x63, 0x00 }); // movsxd rax, dword ptr [rax]
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_u64, .read_i64, .read_f64 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x00 }); // mov rax, qword ptr [rax]
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .read_f32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0xF3, 0x0F, 0x10, 0x00 }); // movss xmm0, [rax]
                            try emitter.emitBytes(&.{ 0xF3, 0x0F, 0x5A, 0xC0 }); // cvtss2sd xmm0, xmm0
                            try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .write_u8 => {
                            try emitter.emitLoadSlot(a_off); // ptr
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, [rbp + b_off]
                            try emitter.emitU32(@bitCast(b_off));
                            try emitter.emitBytes(&.{ 0x88, 0x08 }); // mov byte ptr [rax], cl
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .write_u16, .write_i16 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                            try emitter.emitU32(@bitCast(b_off));
                            try emitter.emitBytes(&.{ 0x66, 0x89, 0x08 }); // mov word ptr [rax], cx
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .write_u32, .write_i32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                            try emitter.emitU32(@bitCast(b_off));
                            try emitter.emitBytes(&.{ 0x89, 0x08 }); // mov dword ptr [rax], ecx
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .write_u64, .write_i64 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                            try emitter.emitU32(@bitCast(b_off));
                            try emitter.emitBytes(&.{ 0x48, 0x89, 0x08 }); // mov qword ptr [rax], rcx
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .write_f64 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                            try emitter.emitU32(@bitCast(b_off));
                            if ((inst.flags & bc.FlagFloat) != 0) {
                                try emitter.emitBytes(&.{ 0x48, 0x89, 0x08 }); // mov [rax], rcx
                            } else {
                                try emitter.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC1 }); // cvtsi2sd xmm0, rcx
                                try emitter.emitBytes(&.{ 0xF2, 0x0F, 0x11, 0x00 }); // movsd [rax], xmm0
                            }
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .write_f32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                            try emitter.emitU32(@bitCast(b_off));
                            if ((inst.flags & bc.FlagFloat) != 0) {
                                try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC1 }); // movq xmm0, rcx
                            } else {
                                try emitter.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC1 }); // cvtsi2sd xmm0, rcx
                            }
                            try emitter.emitBytes(&.{ 0xF2, 0x0F, 0x5A, 0xC0 }); // cvtsd2ss xmm0, xmm0
                            try emitter.emitBytes(&.{ 0xF3, 0x0F, 0x11, 0x00 }); // movss [rax], xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .mem_copy => {
                            // a = dst, b = src, b+1 = len
                            const len_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + 2) * 8));
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0xBD }); // mov rdi, [rbp + a_off]
                            try emitter.emitU32(@bitCast(a_off));
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0xB5 }); // mov rsi, [rbp + b_off]
                            try emitter.emitU32(@bitCast(b_off));
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, [rbp + len_off]
                            try emitter.emitU32(@bitCast(len_off));
                            try emitter.emitBytes(&.{ 0xF3, 0xA4 }); // rep movsb
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .mem_zero => {
                            // a = dst, b = len
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0xBD }); // mov rdi, [rbp + a_off]
                            try emitter.emitU32(@bitCast(a_off));
                            try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, [rbp + b_off]
                            try emitter.emitU32(@bitCast(b_off));
                            try emitter.emitBytes(&.{ 0x31, 0xC0 }); // xor eax, eax
                            try emitter.emitBytes(&.{ 0xF3, 0xAA }); // rep stosb
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .sext32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x63, 0xC0 }); // movsxd rax, eax
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .f32_to_bits => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }); // movq xmm0, rax
                            try emitter.emitBytes(&.{ 0xF2, 0x0F, 0x5A, 0xC0 }); // cvtsd2ss xmm0, xmm0
                            try emitter.emitBytes(&.{ 0x66, 0x0F, 0x7E, 0xC0 }); // movd eax, xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .bits_to_f32 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x66, 0x0F, 0x6E, 0xC0 }); // movd xmm0, eax
                            try emitter.emitBytes(&.{ 0xF3, 0x0F, 0x5A, 0xC0 }); // cvtss2sd xmm0, xmm0
                            try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .f64_to_bits, .bits_to_f64 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .i64_to_f64 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2A, 0xC0 }); // cvtsi2sd xmm0, rax
                            try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .f64_to_i64 => {
                            try emitter.emitLoadSlot(a_off);
                            try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }); // movq xmm0, rax
                            try emitter.emitBytes(&.{ 0xF2, 0x48, 0x0F, 0x2C, 0xC0 }); // cvttsd2si rax, xmm0
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .str_ptr => {
                            if (findConstStringForReg(mod, p.code, ii, inst.a)) |sc| {
                                const cstr = try std.fmt.allocPrint(allocator, "{s}\x00", .{sc});
                                const off = try emitter.addRodata(cstr);
                                try emitPicLeaReg(emitter, allocator, 0x05, off); // lea rax, [rip + disp32]
                            } else {
                                try emitter.emitLoadSlot(a_off);
                            }
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .str_len => {
                            if (findConstStringForReg(mod, p.code, ii, inst.a)) |sc| {
                                try emitter.emitMovRegImm64(0xB8, sc.len);
                            } else {
                                try emitter.emitLoadSlot(a_off);
                                try emitter.emitBytes(&.{ 0x48, 0x31, 0xC9 }); // xor rcx, rcx
                                const loop_l = try emitter.newLabel();
                                const done_l = try emitter.newLabel();
                                emitter.bindLabel(loop_l);
                                try emitter.emitBytes(&.{ 0x80, 0x3C, 0x08, 0x00 }); // cmp byte ptr [rax+rcx], 0
                                try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je done_l
                                try emitter.emitRel32Patch(done_l);
                                try emitter.emitBytes(&.{ 0x48, 0xFF, 0xC1 }); // inc rcx
                                try emitter.emit(0xE9);
                                try emitter.emitRel32Patch(loop_l);
                                emitter.bindLabel(done_l);
                                try emitter.emitBytes(&.{ 0x48, 0x89, 0xC8 }); // mov rax, rcx
                            }
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .proc_ptr => {
                            if (findConstProcForReg(mod, p.code, ii, inst.a)) |pid| {
                                if (pid < proc_labels.len) {
                                    var t_lbl: ?usize = null;
                                    for (trampolines.items) |te| {
                                        if (te.proc_id == pid) {
                                            t_lbl = te.label;
                                            break;
                                        }
                                    }
                                    if (t_lbl == null) {
                                        const nl = try emitter.newLabel();
                                        try trampolines.append(allocator, .{ .proc_id = pid, .label = nl });
                                        t_lbl = nl;
                                    }
                                    try emitter.emitBytes(&.{ 0x48, 0x8D, 0x05 }); // lea rax, [rip + rel32]
                                    try emitter.emitRel32Patch(t_lbl.?);
                                } else {
                                    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                                }
                            } else {
                                try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 });
                            }
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 });
                            try emitter.emitStoreSlot(dst_off);
                        },
                        .syscall => {
                            // a = syscall number, b .. b + imm - 1 = up to 6 args (rdi, rsi, rdx, r10, r8, r9)
                            const arg_count: u32 = @min(inst.imm, 6);
                            for (0..arg_count) |ai| {
                                const rarg_off: i32 = -@as(i32, @intCast((@as(u32, inst.b) + @as(u32, @intCast(ai)) + 1) * 8));
                                switch (ai) {
                                    0 => try emitter.emitBytes(&.{ 0x48, 0x8B, 0xBD }), // mov rdi, [rbp+off]
                                    1 => try emitter.emitBytes(&.{ 0x48, 0x8B, 0xB5 }), // mov rsi, [rbp+off]
                                    2 => try emitter.emitBytes(&.{ 0x48, 0x8B, 0x95 }), // mov rdx, [rbp+off]
                                    3 => try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x95 }), // mov r10, [rbp+off]
                                    4 => try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }), // mov r8, [rbp+off]
                                    5 => try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x8D }), // mov r9, [rbp+off]
                                    else => unreachable,
                                }
                                try emitter.emitU32(@bitCast(rarg_off));
                            }
                            try emitter.emitLoadSlot(a_off); // rax = sysno
                            try emitter.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                            try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                            try emitter.emitStoreSlot(dst_off);
                        },
                        else => {},
                    }
                },
                .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideCmpLimbs(emitter, a_off, b_off, dst_off, limbs, inst.op, (inst.flags & bc.FlagSigned) != 0);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, [rbp + b_off]
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x39, 0xC8 }); // cmp rax, rcx
                        const setcc: u8 = switch (inst.op) {
                            .cmp_eq => 0x94, // sete
                            .cmp_ne => 0x95, // setne
                            .cmp_lt => 0x9C, // setl
                            .cmp_le => 0x9E, // setle
                            .cmp_gt => 0x9F, // setg
                            .cmp_ge => 0x9D, // setge
                            else => unreachable,
                        };
                        try emitter.emitBytes(&.{ 0x0F, setcc, 0xC0, 0x48, 0x0F, 0xB6, 0xC0 }); // setcc al; movzx rax, al
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .band => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideBitwiseLimbs(emitter, a_off, b_off, dst_off, limbs, 0x23); // and rax, [r9+disp]
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x21, 0xC8 }); // and rax, rcx
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .bor => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideBitwiseLimbs(emitter, a_off, b_off, dst_off, limbs, 0x0B); // or rax, [r9+disp]
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x09, 0xC8 }); // or rax, rcx
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .bxor => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideBitwiseLimbs(emitter, a_off, b_off, dst_off, limbs, 0x33); // xor rax, [r9+disp]
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D });
                        try emitter.emitU32(@bitCast(b_off));
                        try emitter.emitBytes(&.{ 0x48, 0x31, 0xC8 }); // xor rax, rcx
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .bnot => {
                    if (inst.aux > 64) {
                        const limbs: u32 = (inst.aux + 63) / 64;
                        try emitWideNotLimbs(emitter, a_off, dst_off, limbs);
                    } else {
                        try emitter.emitLoadSlot(a_off);
                        try emitter.emitBytes(&.{ 0x48, 0xF7, 0xD0 }); // not rax
                        try emitter.emitStoreSlot(dst_off);
                    }
                },
                .ret => {
                    try emitter.emitLoadSlot(a_off);
                    try emitter.emitBytes(&.{ 0x48, 0x89, 0xEC, 0x5D, 0xC3 }); // mov rsp, rbp; pop rbp; ret
                },
                else => {},
            }
        }
        emitter.bindLabel(inst_labels[p.code.len]);
        try emitter.emitBytes(&.{ 0x48, 0x89, 0xEC, 0x5D, 0xC3 });
        if (proc_sizes) |ps| ps[pi] = emitter.code.items.len - start_off;
    }

    // Emit C-ABI (System V AMD64) callback trampolines for `proc_ptr`.
    // Converts (rdi, rsi, rdx, rcx, r8, r9, [stack]) -> bytecode proc (rdi, rsi, rcx, r8, [stack], rdx=0).
    for (trampolines.items) |te| {
        const pid = te.proc_id;
        const param_count = mod.procs[pid].param_count;
        emitter.bindLabel(te.label);
        try emitter.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5 }); // push rbp; mov rbp, rsp
        const stack_args: u32 = if (param_count > 4) param_count - 4 else 0;
        const stack_pad: u32 = if (stack_args % 2 == 1) 8 else 0;
        if (stack_pad > 0) {
            try emitter.emitBytes(&.{ 0x48, 0x83, 0xEC, 0x08 }); // sub rsp, 8 (16-byte align)
        }
        var si: u32 = param_count;
        while (si > 4) {
            si -= 1;
            if (si == 4) {
                try emitter.emitBytes(&.{ 0x41, 0x50 }); // push r8
            } else if (si == 5) {
                try emitter.emitBytes(&.{ 0x41, 0x51 }); // push r9
            } else {
                const caller_off: u32 = 16 + (si - 6) * 8;
                try emitter.emitBytes(&.{ 0x48, 0x8B, 0x85 }); // mov rax, [rbp + caller_off]
                try emitter.emitU32(caller_off);
                try emitter.emit(0x50); // push rax
            }
        }
        try emitter.emitBytes(&.{ 0x49, 0x89, 0xC8 }); // mov r8, rcx (4th arg)
        try emitter.emitBytes(&.{ 0x48, 0x89, 0xD1 }); // mov rcx, rdx (3rd arg)
        try emitter.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx (FF = 0)
        try emitter.emit(0xE8); // call proc_labels[pid]
        try emitter.emitRel32Patch(proc_labels[pid]);
        try emitter.emitBytes(&.{ 0x48, 0x89, 0xEC, 0x5D, 0xC3 }); // mov rsp, rbp; pop rbp; ret
    }
}

fn findConstProcForReg(mod: bc.BcModule, code: []const bc.Inst, ii: usize, reg: u16) ?u32 {
    var scan = ii;
    while (scan > 0) {
        scan -= 1;
        if (code[scan].op == .load_const and code[scan].dst == reg) {
            const c = mod.consts[code[scan].imm];
            if (c == .proc_val) return c.proc_val;
            return null;
        }
    }
    return null;
}

fn findConstStringForReg(mod: bc.BcModule, code: []const bc.Inst, ii: usize, reg: u16) ?[]const u8 {
    var scan = ii;
    while (scan > 0) {
        scan -= 1;
        if (code[scan].op == .load_const and code[scan].dst == reg) {
            const c = mod.consts[code[scan].imm];
            if (c == .string_val) return c.string_val;
            return null;
        }
    }
    return null;
}

fn emitWideAllocDst(emitter: *Emitter, dst_off: i32, limbs: u32) !void {
    const byte_sz: u32 = std.mem.alignForward(u32, limbs * 8, 16);
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xEC }); // sub rsp, byte_sz
    try emitter.emitU32(byte_sz);
    try emitter.emitBytes(&.{ 0x49, 0x89, 0xE2 }); // mov r10, rsp
    try emitter.emitBytes(&.{ 0x4C, 0x89, 0x95 }); // mov [rbp + dst_off], r10
    try emitter.emitU32(@bitCast(dst_off));
}

fn emitWideAddOrSubLimbs(emitter: *Emitter, a_off: i32, b_off: i32, dst_off: i32, limbs: u32, is_sub: bool) !void {
    // Load a_ptr, b_ptr, allocate fresh dst buffer on stack.
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x8D }); // mov r9, [rbp + b_off]
    try emitter.emitU32(@bitCast(b_off));
    try emitWideAllocDst(emitter, dst_off, limbs);
    try emitter.emit(0xF8); // clc
    const op_byte: u8 = if (is_sub) 0x1B else 0x13; // sbb / adc rax, [r9 + disp32]
    for (0..limbs) |i| {
        const disp: u32 = @intCast(i * 8);
        try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x49, op_byte, 0x81 }); // adc/sbb rax, [r9 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x82 }); // mov [r10 + disp32], rax
        try emitter.emitU32(disp);
    }
}

fn emitWideBitwiseLimbs(emitter: *Emitter, a_off: i32, b_off: i32, dst_off: i32, limbs: u32, op_byte: u8) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x8D }); // mov r9, [rbp + b_off]
    try emitter.emitU32(@bitCast(b_off));
    try emitWideAllocDst(emitter, dst_off, limbs);
    for (0..limbs) |i| {
        const disp: u32 = @intCast(i * 8);
        try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x49, op_byte, 0x81 }); // and/or/xor rax, [r9 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x82 }); // mov [r10 + disp32], rax
        try emitter.emitU32(disp);
    }
}

fn emitWideNotLimbs(emitter: *Emitter, a_off: i32, dst_off: i32, limbs: u32) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitWideAllocDst(emitter, dst_off, limbs);
    for (0..limbs) |i| {
        const disp: u32 = @intCast(i * 8);
        try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x48, 0xF7, 0xD0 }); // not rax
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x82 }); // mov [r10 + disp32], rax
        try emitter.emitU32(disp);
    }
}

fn emitWideNegLimbs(emitter: *Emitter, a_off: i32, dst_off: i32, limbs: u32) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitWideAllocDst(emitter, dst_off, limbs);
    try emitter.emit(0xF9); // stc (initial carry-in = 1 for two's complement ~a + 1)
    for (0..limbs) |i| {
        const disp: u32 = @intCast(i * 8);
        try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x48, 0xF7, 0xD0 }); // not rax (preserves CF)
        try emitter.emitBytes(&.{ 0x48, 0x83, 0xD0, 0x00 }); // adc rax, 0
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x82 }); // mov [r10 + disp32], rax
        try emitter.emitU32(disp);
    }
}

fn emitWideMulLimbs(emitter: *Emitter, a_off: i32, b_off: i32, dst_off: i32, limbs: u32) !void {
    // Schoolbook limbs x limbs -> low `limbs` words unsigned product (identical low bits for signed/unsigned).
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x8D }); // mov r9, [rbp + b_off]
    try emitter.emitU32(@bitCast(b_off));
    try emitWideAllocDst(emitter, dst_off, limbs);
    // Zero dst buffer
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 }); // xor rax, rax
    for (0..limbs) |i| {
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x82 }); // mov [r10 + disp32], rax
        try emitter.emitU32(@intCast(i * 8));
    }
    for (0..limbs) |i| {
        for (0..(limbs - i)) |j| {
            const k = i + j;
            try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8 + i*8]
            try emitter.emitU32(@intCast(i * 8));
            try emitter.emitBytes(&.{ 0x49, 0x8B, 0x89 }); // mov rcx, [r9 + j*8]
            try emitter.emitU32(@intCast(j * 8));
            try emitter.emitBytes(&.{ 0x48, 0xF7, 0xE1 }); // mul rcx -> rdx:rax
            try emitter.emitBytes(&.{ 0x49, 0x01, 0x82 }); // add [r10 + k*8], rax
            try emitter.emitU32(@intCast(k * 8));
            if (k + 1 < limbs) {
                try emitter.emitBytes(&.{ 0x49, 0x11, 0x92 }); // adc [r10 + (k+1)*8], rdx
                try emitter.emitU32(@intCast((k + 1) * 8));
                for ((k + 2)..limbs) |m| {
                    try emitter.emitBytes(&.{ 0x49, 0x83, 0x92 }); // adc qword [r10 + m*8], 0
                    try emitter.emitU32(@intCast(m * 8));
                    try emitter.emit(0x00);
                }
            }
        }
    }
}

fn emitWideShiftLimbs(emitter: *Emitter, a_off: i32, b_off: i32, dst_off: i32, limbs: u32, is_right: bool, is_signed: bool) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitter.emitBytes(&.{ 0x48, 0x8B, 0x8D }); // mov rcx, [rbp + b_off] (shift count)
    try emitter.emitU32(@bitCast(b_off));
    try emitWideAllocDst(emitter, dst_off, limbs);
    // Copy a into dst
    for (0..limbs) |i| {
        const disp: u32 = @intCast(i * 8);
        try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8 + disp32]
        try emitter.emitU32(disp);
        try emitter.emitBytes(&.{ 0x49, 0x89, 0x82 }); // mov [r10 + disp32], rax
        try emitter.emitU32(disp);
    }
    const loop_lbl = try emitter.newLabel();
    const done_lbl = try emitter.newLabel();
    emitter.bindLabel(loop_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
    try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je done_lbl
    try emitter.emitRel32Patch(done_lbl);
    if (!is_right) {
        // shl qword [r10+0], 1; rcl qword [r10+8*i], 1
        for (0..limbs) |i| {
            const disp: u32 = @intCast(i * 8);
            const ext: u8 = if (i == 0) 0xA2 else 0x92; // /4 (shl) or /2 (rcl) with rm=r10 disp32
            try emitter.emitBytes(&.{ 0x49, 0xD1, ext });
            try emitter.emitU32(disp);
        }
    } else {
        var i: usize = limbs;
        while (i > 0) {
            i -= 1;
            const disp: u32 = @intCast(i * 8);
            const ext: u8 = if (i == limbs - 1)
                (if (is_signed) @as(u8, 0xBA) else @as(u8, 0xAA)) // /7 (sar) or /5 (shr)
            else
                0x9A; // /3 (rcr)
            try emitter.emitBytes(&.{ 0x49, 0xD1, ext });
            try emitter.emitU32(disp);
        }
    }
    try emitter.emitBytes(&.{ 0x48, 0xFF, 0xC9 }); // dec rcx
    try emitter.emit(0xE9);
    try emitter.emitRel32Patch(loop_lbl);
    emitter.bindLabel(done_lbl);
}

fn emitWideCmpLimbs(emitter: *Emitter, a_off: i32, b_off: i32, dst_off: i32, limbs: u32, op: bc.Opcode, is_signed: bool) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x8D }); // mov r9, [rbp + b_off]
    try emitter.emitU32(@bitCast(b_off));
    const true_lbl = try emitter.newLabel();
    const false_lbl = try emitter.newLabel();
    const done_lbl = try emitter.newLabel();

    if (op == .cmp_eq or op == .cmp_ne) {
        for (0..limbs) |i| {
            const disp: u32 = @intCast(i * 8);
            try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8+disp]
            try emitter.emitU32(disp);
            try emitter.emitBytes(&.{ 0x49, 0x3B, 0x81 }); // cmp rax, [r9+disp]
            try emitter.emitU32(disp);
            try emitter.emitBytes(&.{ 0x0F, 0x85 }); // jne
            try emitter.emitRel32Patch(if (op == .cmp_eq) false_lbl else true_lbl);
        }
        try emitter.emit(0xE9);
        try emitter.emitRel32Patch(if (op == .cmp_eq) true_lbl else false_lbl);
    } else {
        // Ordered compare from most-significant limb down to limb 0.
        var i: usize = limbs;
        while (i > 0) {
            i -= 1;
            const disp: u32 = @intCast(i * 8);
            const use_signed = is_signed and (i == limbs - 1);
            try emitter.emitBytes(&.{ 0x49, 0x8B, 0x80 }); // mov rax, [r8+disp]
            try emitter.emitU32(disp);
            try emitter.emitBytes(&.{ 0x49, 0x3B, 0x81 }); // cmp rax, [r9+disp]
            try emitter.emitU32(disp);
            const j_lt: u8 = if (use_signed) 0x8C else 0x82; // jl / jb
            const j_gt: u8 = if (use_signed) 0x8F else 0x87; // jg / ja
            switch (op) {
                .cmp_lt, .cmp_le => {
                    try emitter.emitBytes(&.{ 0x0F, j_lt });
                    try emitter.emitRel32Patch(true_lbl);
                    try emitter.emitBytes(&.{ 0x0F, j_gt });
                    try emitter.emitRel32Patch(false_lbl);
                },
                .cmp_gt, .cmp_ge => {
                    try emitter.emitBytes(&.{ 0x0F, j_gt });
                    try emitter.emitRel32Patch(true_lbl);
                    try emitter.emitBytes(&.{ 0x0F, j_lt });
                    try emitter.emitRel32Patch(false_lbl);
                },
                else => unreachable,
            }
        }
        // All limbs equal:
        try emitter.emit(0xE9);
        try emitter.emitRel32Patch(if (op == .cmp_le or op == .cmp_ge) true_lbl else false_lbl);
    }
    emitter.bindLabel(true_lbl);
    try emitter.emitMovRegImm64(0xB8, 1);
    try emitter.emit(0xE9);
    try emitter.emitRel32Patch(done_lbl);
    emitter.bindLabel(false_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0 }); // xor rax, rax
    emitter.bindLabel(done_lbl);
    try emitter.emitStoreSlot(dst_off);
}

fn emitSoftF128Neg(emitter: *Emitter, a_off: i32, dst_off: i32) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitWideAllocDst(emitter, dst_off, 2);
    try emitter.emitBytes(&.{ 0x49, 0x8B, 0x00 }); // mov rax, [r8]
    try emitter.emitBytes(&.{ 0x49, 0x89, 0x02 }); // mov [r10], rax
    try emitter.emitBytes(&.{ 0x49, 0x8B, 0x40, 0x08 }); // mov rax, [r8 + 8]
    try emitter.emitMovRegImm64(0xB9, 0x8000000000000000);
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC8 }); // xor rax, sign_bit
    try emitter.emitBytes(&.{ 0x49, 0x89, 0x42, 0x08 }); // mov [r10 + 8], rax
}

/// Emits inline conversion from IEEE-754 binary128 (lo in r11, hi in rax) -> binary64 bits in rax.
/// Clobbers: rcx, rdx, r11, rax.
fn emitF128ToF64Bits(emitter: *Emitter) !void {
    const zero_lbl = try emitter.newLabel();
    const inf_lbl = try emitter.newLabel();
    const done_lbl = try emitter.newLabel();
    // rdx = sign (bit 63)
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xC2 }); // mov rdx, rax
    try emitter.emitMovRegImm64(0xB9, 0x8000000000000000);
    try emitter.emitBytes(&.{ 0x48, 0x21, 0xCA }); // and rdx, rcx
    // rcx = exp128 = (hi >> 48) & 0x7FFF
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, rax
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE9, 48 }); // shr rcx, 48
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xE1, 0xFF, 0x7F, 0x00, 0x00 }); // and rcx, 0x7FFF
    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
    try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je zero_lbl
    try emitter.emitRel32Patch(zero_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xF9, 0xFF, 0x7F, 0x00, 0x00 }); // cmp rcx, 0x7FFF
    try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je inf_lbl
    try emitter.emitRel32Patch(inf_lbl);
    // exp64 = exp128 - 16383 + 1023 = exp128 - 15360
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xE9, 0x00, 0x3C, 0x00, 0x00 }); // sub rcx, 15360
    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
    try emitter.emitBytes(&.{ 0x0F, 0x8E }); // jle zero_lbl
    try emitter.emitRel32Patch(zero_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xF9, 0xFF, 0x07, 0x00, 0x00 }); // cmp rcx, 0x7FF
    try emitter.emitBytes(&.{ 0x0F, 0x8D }); // jge inf_lbl
    try emitter.emitRel32Patch(inf_lbl);
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE1, 52 }); // shl rcx, 52
    // mant64 = ((hi & 0x0000FFFFFFFFFFFF) << 4) | (lo >> 60)
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE0, 16 }); // shl rax, 16
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE8, 12 }); // shr rax, 12  (== (hi & 48b) << 4)
    try emitter.emitBytes(&.{ 0x49, 0xC1, 0xEB, 60 }); // shr r11, 60
    try emitter.emitBytes(&.{ 0x4C, 0x09, 0xD8 }); // or rax, r11
    try emitter.emitBytes(&.{ 0x48, 0x09, 0xC8 }); // or rax, rcx
    try emitter.emitBytes(&.{ 0x48, 0x09, 0xD0 }); // or rax, rdx
    try emitter.emit(0xE9);
    try emitter.emitRel32Patch(done_lbl);
    emitter.bindLabel(zero_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xD0 }); // mov rax, rdx
    try emitter.emit(0xE9);
    try emitter.emitRel32Patch(done_lbl);
    emitter.bindLabel(inf_lbl);
    try emitter.emitMovRegImm64(0xB8, 0x7FF0000000000000);
    try emitter.emitBytes(&.{ 0x48, 0x09, 0xD0 }); // or rax, rdx
    emitter.bindLabel(done_lbl);
}

/// Emits inline conversion from IEEE-754 binary64 bits in rax -> binary128 (lo in r11, hi in rax).
/// Clobbers: rcx, rdx, r11, rax.
fn emitF64BitsToF128(emitter: *Emitter) !void {
    const zero_lbl = try emitter.newLabel();
    const inf_lbl = try emitter.newLabel();
    const done_lbl = try emitter.newLabel();
    // rdx = sign (bit 63)
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xC2 }); // mov rdx, rax
    try emitter.emitMovRegImm64(0xB9, 0x8000000000000000);
    try emitter.emitBytes(&.{ 0x48, 0x21, 0xCA }); // and rdx, rcx
    // rcx = exp64 = (rax >> 52) & 0x7FF
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, rax
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE9, 52 }); // shr rcx, 52
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xE1, 0xFF, 0x07, 0x00, 0x00 }); // and rcx, 0x7FF
    try emitter.emitBytes(&.{ 0x48, 0x85, 0xC9 }); // test rcx, rcx
    try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je zero_lbl
    try emitter.emitRel32Patch(zero_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xF9, 0xFF, 0x07, 0x00, 0x00 }); // cmp rcx, 0x7FF
    try emitter.emitBytes(&.{ 0x0F, 0x84 }); // je inf_lbl
    try emitter.emitRel32Patch(inf_lbl);
    // exp128 = exp64 + 15360
    try emitter.emitBytes(&.{ 0x48, 0x81, 0xC1, 0x00, 0x3C, 0x00, 0x00 }); // add rcx, 15360
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE1, 48 }); // shl rcx, 48
    // mant64 = rax & 0x000FFFFFFFFFFFFF
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE0, 12 }); // shl rax, 12
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE8, 12 }); // shr rax, 12
    // lo = mant64 << 60
    try emitter.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
    try emitter.emitBytes(&.{ 0x49, 0xC1, 0xE3, 60 }); // shl r11, 60
    // hi = sign | (exp128 << 48) | (mant64 >> 4)
    try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE8, 4 }); // shr rax, 4
    try emitter.emitBytes(&.{ 0x48, 0x09, 0xC8 }); // or rax, rcx
    try emitter.emitBytes(&.{ 0x48, 0x09, 0xD0 }); // or rax, rdx
    try emitter.emit(0xE9);
    try emitter.emitRel32Patch(done_lbl);
    emitter.bindLabel(zero_lbl);
    try emitter.emitBytes(&.{ 0x4D, 0x31, 0xDB }); // xor r11, r11
    try emitter.emitBytes(&.{ 0x48, 0x89, 0xD0 }); // mov rax, rdx
    try emitter.emit(0xE9);
    try emitter.emitRel32Patch(done_lbl);
    emitter.bindLabel(inf_lbl);
    try emitter.emitBytes(&.{ 0x4D, 0x31, 0xDB }); // xor r11, r11
    try emitter.emitMovRegImm64(0xB8, 0x7FFF000000000000);
    try emitter.emitBytes(&.{ 0x48, 0x09, 0xD0 }); // or rax, rdx
    emitter.bindLabel(done_lbl);
}

fn emitSoftF128BinOp(emitter: *Emitter, a_off: i32, b_off: i32, dst_off: i32, op: bc.Opcode) !void {
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x85 }); // mov r8, [rbp + a_off]
    try emitter.emitU32(@bitCast(a_off));
    try emitter.emitBytes(&.{ 0x4C, 0x8B, 0x8D }); // mov r9, [rbp + b_off]
    try emitter.emitU32(@bitCast(b_off));
    try emitWideAllocDst(emitter, dst_off, 2);

    // Convert a -> xmm0
    try emitter.emitBytes(&.{ 0x4D, 0x8B, 0x18 }); // mov r11, [r8]
    try emitter.emitBytes(&.{ 0x49, 0x8B, 0x40, 0x08 }); // mov rax, [r8 + 8]
    try emitF128ToF64Bits(emitter);
    try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }); // movq xmm0, rax

    // Convert b -> xmm1
    try emitter.emitBytes(&.{ 0x4D, 0x8B, 0x19 }); // mov r11, [r9]
    try emitter.emitBytes(&.{ 0x49, 0x8B, 0x41, 0x08 }); // mov rax, [r9 + 8]
    try emitF128ToF64Bits(emitter);
    try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x6E, 0xC8 }); // movq xmm1, rax

    const fop: u8 = switch (op) {
        .fadd => 0x58,
        .fsub => 0x5C,
        .fmul => 0x59,
        .fdiv => 0x5E,
        else => unreachable,
    };
    try emitter.emitBytes(&.{ 0xF2, 0x0F, fop, 0xC1 }); // addsd/subsd/mulsd/divsd xmm0, xmm1
    try emitter.emitBytes(&.{ 0x66, 0x48, 0x0F, 0x7E, 0xC0 }); // movq rax, xmm0
    try emitF64BitsToF128(emitter);
    try emitter.emitBytes(&.{ 0x4D, 0x89, 0x1A }); // mov [r10], r11
    try emitter.emitBytes(&.{ 0x49, 0x89, 0x42, 0x08 }); // mov [r10 + 8], rax
}

fn emitMaskOrSext(emitter: *Emitter, flags: u8, bits: u32) !void {
    if (bits == 0 or bits >= 64) return;
    if ((flags & bc.FlagSigned) != 0) {
        const sh: u8 = @intCast(64 - bits);
        try emitter.emitBytes(&.{ 0x48, 0xC1, 0xE0, sh, 0x48, 0xC1, 0xF8, sh }); // shl/sar rax, sh
    } else {
        const mask: u64 = (@as(u64, 1) << @intCast(bits)) - 1;
        try emitter.emitMovRegImm64(0xB9, mask);
        try emitter.emitBytes(&.{ 0x48, 0x21, 0xC8 }); // and rax, rcx
    }
}

/// Emits a valid ELF64 shared library (`.so`, `ET_DYN`, `EM_X86_64`) containing
/// compiled position-independent `.text`, `.rodata`, `.dynsym`/`.dynstr`, `.hash`,
/// `PT_DYNAMIC` (zero `libc.so.6` dependency), plus non-`SHF_ALLOC` `.hashed.bc` and
/// `.hashed.meta` sections (spec §11.1, §13).
pub fn emitHashedSharedLibSo(
    allocator: std.mem.Allocator,
    bc_bytes: []const u8,
    meta_bytes: []const u8,
) ![]u8 {
    return emitHashedSharedLibSoWithExports(allocator, bc_bytes, meta_bytes, &.{});
}

pub fn emitHashedSharedLibSoWithExports(
    allocator: std.mem.Allocator,
    bc_bytes: []const u8,
    meta_bytes: []const u8,
    export_names: []const []const u8,
) ![]u8 {
    const bc_mod = elf_sections.deserializeBytecode(allocator, bc_bytes) catch {
        const empty_mod: bc.BcModule = .{ .procs = &.{}, .consts = &.{}, .entry_proc_id = 0 };
        return emitHashedSharedLibSoWithProcs(allocator, empty_mod, bc_bytes, meta_bytes, export_names, &.{});
    };
    return emitHashedSharedLibSoWithProcs(allocator, bc_mod, bc_bytes, meta_bytes, export_names, &.{});
}

pub fn emitHashedSharedLibSoWithProcs(
    allocator: std.mem.Allocator,
    bc_mod: bc.BcModule,
    bc_bytes: []const u8,
    meta_bytes: []const u8,
    export_names: []const []const u8,
    export_proc_ids: []const u32,
) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    // Compile bytecode procedures into position-independent x86_64 machine code in `.text`.
    var emitter = Emitter.init(allocator, &.{});
    emitter.source_name = "sharedlib.hbc";

    const proc_labels = try allocator.alloc(usize, bc_mod.procs.len);
    const proc_offsets = try allocator.alloc(usize, bc_mod.procs.len);
    const proc_sizes = try allocator.alloc(usize, bc_mod.procs.len);
    for (0..bc_mod.procs.len) |i| {
        proc_labels[i] = try emitter.newLabel();
        proc_offsets[i] = 0;
        proc_sizes[i] = 0;
    }

    const sigsegv_lbl = try emitter.newLabel();
    const panic_lbl = try emitter.newLabel();
    emitter.bindLabel(sigsegv_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0xC3 }); // xor rax, rax; ret
    emitter.bindLabel(panic_lbl);
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0xC3 }); // xor rax, rax; ret

    const fallback_off = emitter.code.items.len;
    try emitter.emitBytes(&.{ 0x48, 0x31, 0xC0, 0xC3 }); // xor rax, rax; ret (4-byte stub for non-proc exports)
    const fallback_sz: usize = 4;

    if (bc_mod.procs.len > 0) {
        try compileBytecodeProcs(allocator, bc_mod, &emitter, proc_labels, proc_offsets, proc_sizes, sigsegv_lbl, panic_lbl);
    }

    // Patch RIP-relative jumps and rodata addresses (rodata immediately follows .text).
    for (emitter.rel32_patches.items) |p| {
        const target = emitter.labels.items[p.target_label].offset orelse unreachable;
        const rel: i32 = @intCast(@as(i64, @intCast(target)) - @as(i64, @intCast(p.offset + 4)));
        std.mem.writeInt(i32, emitter.code.items[p.offset..][0..4], rel, .little);
    }
    for (emitter.pic_rodata_patches.items) |p| {
        const target: i64 = @intCast(emitter.code.items.len + p.rodata_offset);
        const rip: i64 = @intCast(p.offset + 4);
        std.mem.writeInt(i32, emitter.code.items[p.offset..][0..4], @intCast(target - rip), .little);
    }

    const text_bytes = emitter.code.items;
    const rodata_bytes = emitter.rodata.items;

    // Build .dynstr and .dynsym (Elf64_Sym = 24 bytes each).
    var dynstr: std.ArrayListUnmanaged(u8) = .empty;
    defer dynstr.deinit(allocator);
    try dynstr.append(allocator, 0); // index 0 = ""

    var dynsym: std.ArrayListUnmanaged(u8) = .empty;
    defer dynsym.deinit(allocator);
    try dynsym.appendNTimes(allocator, 0, 24); // STN_UNDEF

    // Layout: ELF header (64) + 2 phdrs (PT_LOAD + PT_DYNAMIC = 112) = 176 bytes.
    const num_phdrs: u16 = 2;
    const off_text: u64 = 64 + @as(u64, num_phdrs) * 56;
    const off_rodata: u64 = off_text + text_bytes.len;
    const off_dynsym_raw: u64 = off_rodata + rodata_bytes.len;
    const dynsym_pad: usize = @intCast((8 - (off_dynsym_raw % 8)) % 8);
    const off_dynsym: u64 = off_dynsym_raw + dynsym_pad;

    // Populate .dynsym entries pointing at real compiled procedure offsets/sizes in .text.
    var n_syms: u32 = 1;
    if (export_names.len > 0) {
        for (export_names, 0..) |nm, idx| {
            var sym_off: usize = fallback_off;
            var sym_sz: usize = fallback_sz;
            if (idx < export_proc_ids.len and export_proc_ids[idx] < bc_mod.procs.len) {
                const pid = export_proc_ids[idx];
                sym_off = proc_offsets[pid];
                sym_sz = proc_sizes[pid];
            } else {
                // Match by procedure name inside bc_mod.procs
                for (bc_mod.procs, 0..) |bp, bpi| {
                    if (std.mem.eql(u8, bp.name, nm)) {
                        sym_off = proc_offsets[bpi];
                        sym_sz = proc_sizes[bpi];
                        break;
                    }
                } else if (bc_mod.entry_proc_id < bc_mod.procs.len) {
                    sym_off = proc_offsets[bc_mod.entry_proc_id];
                    sym_sz = proc_sizes[bc_mod.entry_proc_id];
                }
            }
            const name_off: u32 = @intCast(dynstr.items.len);
            try dynstr.appendSlice(allocator, nm);
            try dynstr.append(allocator, 0);
            try appendU32(&dynsym, allocator, name_off); // st_name
            try dynsym.append(allocator, 0x12); // st_info = STB_GLOBAL | STT_FUNC
            try dynsym.append(allocator, 0); // st_other = STV_DEFAULT
            try appendU16(&dynsym, allocator, 1); // st_shndx = .text (1)
            try appendU64(&dynsym, allocator, off_text + sym_off); // st_value
            try appendU64(&dynsym, allocator, sym_sz); // st_size
            n_syms += 1;
        }
    } else {
        for (bc_mod.procs, 0..) |bp, bpi| {
            const name_off: u32 = @intCast(dynstr.items.len);
            try dynstr.appendSlice(allocator, bp.name);
            try dynstr.append(allocator, 0);
            try appendU32(&dynsym, allocator, name_off);
            try dynsym.append(allocator, 0x12);
            try dynsym.append(allocator, 0);
            try appendU16(&dynsym, allocator, 1);
            try appendU64(&dynsym, allocator, off_text + proc_offsets[bpi]);
            try appendU64(&dynsym, allocator, proc_sizes[bpi]);
            n_syms += 1;
        }
    }

    // Minimal SysV DT_HASH (nbucket=1, nchain=n_syms)
    var hash_sec: std.ArrayListUnmanaged(u8) = .empty;
    defer hash_sec.deinit(allocator);
    try appendU32(&hash_sec, allocator, 1);
    try appendU32(&hash_sec, allocator, n_syms);
    try appendU32(&hash_sec, allocator, if (n_syms > 1) 1 else 0);
    try appendU32(&hash_sec, allocator, 0); // chain[0]
    if (n_syms > 1) {
        for (1..(n_syms - 1)) |i| {
            try appendU32(&hash_sec, allocator, @intCast(i + 1));
        }
        try appendU32(&hash_sec, allocator, 0); // chain[last]
    }

    const off_dynstr: u64 = off_dynsym + dynsym.items.len;
    const off_hash_raw: u64 = off_dynstr + dynstr.items.len;
    const hash_pad: usize = @intCast((4 - (off_hash_raw % 4)) % 4);
    const off_hash: u64 = off_hash_raw + hash_pad;
    const off_dynamic_raw: u64 = off_hash + hash_sec.items.len;
    const dyn_pad: usize = @intCast((8 - (off_dynamic_raw % 8)) % 8);
    const off_dynamic: u64 = off_dynamic_raw + dyn_pad;

    // Minimal .dynamic (zero DT_NEEDED => zero libc.so.6 dependency!)
    var dynamic: std.ArrayListUnmanaged(u8) = .empty;
    defer dynamic.deinit(allocator);
    try appendU64(&dynamic, allocator, 4); // DT_HASH
    try appendU64(&dynamic, allocator, off_hash);
    try appendU64(&dynamic, allocator, 5); // DT_STRTAB
    try appendU64(&dynamic, allocator, off_dynstr);
    try appendU64(&dynamic, allocator, 6); // DT_SYMTAB
    try appendU64(&dynamic, allocator, off_dynsym);
    try appendU64(&dynamic, allocator, 10); // DT_STRSZ
    try appendU64(&dynamic, allocator, dynstr.items.len);
    try appendU64(&dynamic, allocator, 11); // DT_SYMENT
    try appendU64(&dynamic, allocator, 24);
    try appendU64(&dynamic, allocator, 0); // DT_NULL
    try appendU64(&dynamic, allocator, 0);

    const off_bc: u64 = off_dynamic + dynamic.items.len;
    const off_meta: u64 = off_bc + bc_bytes.len;
    const shstrtab = "\x00.text\x00.rodata\x00.dynsym\x00.dynstr\x00.hash\x00.dynamic\x00.hashed.bc\x00.hashed.meta\x00.shstrtab\x00";
    const off_shstr: u64 = off_meta + meta_bytes.len;
    const shoff_raw: u64 = off_shstr + shstrtab.len;
    const pad: usize = @intCast((8 - (shoff_raw % 8)) % 8);
    const shoff: u64 = shoff_raw + pad;

    // ELF64 header (ET_DYN = 3, EM_X86_64 = 0x3E)
    try out.appendSlice(allocator, &.{ 0x7F, 'E', 'L', 'F', 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
    try appendU16(&out, allocator, 3); // ET_DYN
    try appendU16(&out, allocator, 0x3E); // EM_X86_64
    try appendU32(&out, allocator, 1);
    try appendU64(&out, allocator, off_text);
    try appendU64(&out, allocator, 64); // e_phoff
    try appendU64(&out, allocator, shoff);
    try appendU32(&out, allocator, 0);
    try appendU16(&out, allocator, 64);
    try appendU16(&out, allocator, 56);
    try appendU16(&out, allocator, num_phdrs); // PT_LOAD + PT_DYNAMIC
    try appendU16(&out, allocator, 64);
    try appendU16(&out, allocator, 10); // NULL, .text, .rodata, .dynsym, .dynstr, .hash, .dynamic, .hashed.bc, .hashed.meta, .shstrtab
    try appendU16(&out, allocator, 9); // e_shstrndx

    // Phdr 0: PT_LOAD covering .text/.rodata/.dynsym/.dynstr/.hash/.dynamic (PF_R | PF_X = 5).
    // .hashed.bc and .hashed.meta are NOT mapped into RAM!
    try appendU32(&out, allocator, 1); // PT_LOAD
    try appendU32(&out, allocator, 5); // PF_R | PF_X
    try appendU64(&out, allocator, 0);
    try appendU64(&out, allocator, 0);
    try appendU64(&out, allocator, 0);
    try appendU64(&out, allocator, off_bc);
    try appendU64(&out, allocator, off_bc);
    try appendU64(&out, allocator, 0x1000);

    // Phdr 1: PT_DYNAMIC (PF_R = 4)
    try appendU32(&out, allocator, 2); // PT_DYNAMIC
    try appendU32(&out, allocator, 4); // PF_R
    try appendU64(&out, allocator, off_dynamic);
    try appendU64(&out, allocator, off_dynamic);
    try appendU64(&out, allocator, off_dynamic);
    try appendU64(&out, allocator, dynamic.items.len);
    try appendU64(&out, allocator, dynamic.items.len);
    try appendU64(&out, allocator, 8);

    try out.appendSlice(allocator, text_bytes);
    try out.appendSlice(allocator, rodata_bytes);
    try out.appendNTimes(allocator, 0, dynsym_pad);
    try out.appendSlice(allocator, dynsym.items);
    try out.appendSlice(allocator, dynstr.items);
    try out.appendNTimes(allocator, 0, hash_pad);
    try out.appendSlice(allocator, hash_sec.items);
    try out.appendNTimes(allocator, 0, dyn_pad);
    try out.appendSlice(allocator, dynamic.items);
    try out.appendSlice(allocator, bc_bytes);
    try out.appendSlice(allocator, meta_bytes);
    try out.appendSlice(allocator, shstrtab);
    try out.appendNTimes(allocator, 0, pad);

    const emitSoShdr = struct {
        fn f(o: *std.ArrayListUnmanaged(u8), a: std.mem.Allocator, nm: u32, ty: u32, fl: u64, ad: u64, of: u64, sz: u64, link: u32, info: u32, align_v: u64, entsize: u64) !void {
            try appendU32(o, a, nm);
            try appendU32(o, a, ty);
            try appendU64(o, a, fl);
            try appendU64(o, a, ad);
            try appendU64(o, a, of);
            try appendU64(o, a, sz);
            try appendU32(o, a, link);
            try appendU32(o, a, info);
            try appendU64(o, a, align_v);
            try appendU64(o, a, entsize);
        }
    }.f;

    try emitSoShdr(&out, allocator, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0); // 0: NULL
    try emitSoShdr(&out, allocator, 1, 1, 6, off_text, off_text, text_bytes.len, 0, 0, 16, 0); // 1: .text
    try emitSoShdr(&out, allocator, 7, 1, 2, off_rodata, off_rodata, rodata_bytes.len, 0, 0, 1, 0); // 2: .rodata
    try emitSoShdr(&out, allocator, 15, 11, 2, off_dynsym, off_dynsym, dynsym.items.len, 4, 1, 8, 24); // 3: .dynsym
    try emitSoShdr(&out, allocator, 23, 3, 2, off_dynstr, off_dynstr, dynstr.items.len, 0, 0, 1, 0); // 4: .dynstr
    try emitSoShdr(&out, allocator, 31, 5, 2, off_hash, off_hash, hash_sec.items.len, 3, 0, 4, 4); // 5: .hash
    try emitSoShdr(&out, allocator, 37, 6, 2, off_dynamic, off_dynamic, dynamic.items.len, 4, 0, 8, 16); // 6: .dynamic
    try emitSoShdr(&out, allocator, 46, 1, 0, 0, off_bc, bc_bytes.len, 0, 0, 1, 0); // 7: .hashed.bc (sh_flags=0!)
    try emitSoShdr(&out, allocator, 57, 1, 0, 0, off_meta, meta_bytes.len, 0, 0, 1, 0); // 8: .hashed.meta (sh_flags=0!)
    try emitSoShdr(&out, allocator, 70, 3, 0, 0, off_shstr, shstrtab.len, 0, 0, 1, 0); // 9: .shstrtab

    return try out.toOwnedSlice(allocator);
}

test "compile Hello World to valid Linux x86_64 ELF64 binary" {
    const lexer = @import("lexer.zig");
    const parser_mod = @import("parser.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\! const who = "Hashed";
        \\println("Hello, ${! who}!");
        \\assert (10 + 5 == 15);
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    const prog = try p.parseProgram();

    var mod: module.Module = .{
        .name = "hello",
        .path = "hello.hd",
        .is_dir = false,
        .source = src,
        .program = prog,
    };

    var out_aw: std.Io.Writer.Allocating = .init(alloc);
    defer out_aw.deinit();
    var err_aw: std.Io.Writer.Allocating = .init(alloc);
    defer err_aw.deinit();

    const elf = try compileModuleToElf64(alloc, &mod, &out_aw.writer, &err_aw.writer, null);
    try std.testing.expectEqualStrings("\x7FELF", elf[0..4]);
    try std.testing.expectEqual(@as(u8, 2), elf[4]); // 64-bit
    try std.testing.expectEqual(@as(u16, 0x3E), std.mem.readInt(u16, elf[18..20], .little)); // x86_64
    // Verify ELF64 section headers (including DWARF v4 .debug_* and .symtab)
    try std.testing.expectEqual(@as(u16, 10), std.mem.readInt(u16, elf[60..62], .little));
    try std.testing.expect(std.mem.indexOf(u8, elf, ".debug_info") != null);
    try std.testing.expect(std.mem.indexOf(u8, elf, ".debug_line") != null);
    try std.testing.expect(std.mem.indexOf(u8, elf, ".debug_abbrev") != null);
    try std.testing.expect(std.mem.indexOf(u8, elf, ".symtab") != null);
}

test "compile bytecode module to native x86_64 ELF64 and emit non-SHF_ALLOC .so" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0 },
        .{ .op = .load_const, .dst = 1, .imm = 1 },
        .{ .op = .iadd, .dst = 2, .a = 0, .b = 1, .aux = 64 },
        .{ .op = .imask, .dst = 2, .a = 2, .aux = 7 },
        .{ .op = .ret, .a = 2 },
    };
    const consts = [_]bc.ConstEntry{ .{ .int_val = 127 }, .{ .int_val = 5 } };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "__entry", .param_count = 0, .reg_count = 3, .code = &code }};
    const bc_mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const native = try compileBytecodeToElf64(alloc, bc_mod);
    try std.testing.expectEqualStrings("\x7FELF", native[0..4]);
    try std.testing.expectEqual(@as(u16, 0x3E), std.mem.readInt(u16, native[18..20], .little));

    const bc_bytes = try elf_sections.serializeBytecode(alloc, bc_mod, true);
    const meta_bytes = try elf_sections.serializeMeta(alloc, .{ .module_name = "hashed_std" });
    const so_bytes = try emitHashedSharedLibSo(alloc, bc_bytes, meta_bytes);
    try std.testing.expectEqual(@as(u16, 3), std.mem.readInt(u16, so_bytes[16..18], .little)); // ET_DYN
    const secs = try elf_sections.extractHashedSections(so_bytes);
    try std.testing.expect(secs.bc != null);
    try std.testing.expect(secs.meta != null);
}
