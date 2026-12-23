const std = @import("std");
const ast = @import("ast.zig");
const value = @import("value.zig");
const eval = @import("eval.zig");
const module = @import("module.zig");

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

const Label = struct {
    offset: ?usize = null,
};

const Local = struct {
    name: []const u8,
    slot: i32, // negative offset in bytes from rbp: [rbp + slot]
    is_string: bool = false,
    str_len_slot: i32 = 0,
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
};

const LoopCtx = struct {
    start_label: usize,
    end_label: usize,
};

const BlockCtx = struct {
    end_label: usize,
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
    locals: std.ArrayListUnmanaged(Local) = .empty,
    loops: std.ArrayListUnmanaged(LoopCtx) = .empty,
    blocks: std.ArrayListUnmanaged(BlockCtx) = .empty,
    next_slot: i32 = 0,
    comptime_values: *const std.AutoHashMapUnmanaged(*const ast.Expr, value.Value),
    // Tracks whether the most recently emitted expression produced a string (len in rcx)
    last_is_string: bool = false,
    last_str_len_static: ?usize = null,
    last_is_array: bool = false,
    last_arr_len: usize = 0,
    last_struct_fields: []const []const u8 = &.{},
    procs: std.ArrayListUnmanaged(ProcDef) = .empty,
    print_int_label: ?usize = null,
    in_proc: bool = false,
    proc_epilogue_label: ?usize = null,
    proc_return_fields: []const []const u8 = &.{},

    pub fn init(
        allocator: std.mem.Allocator,
        comptime_values: *const std.AutoHashMapUnmanaged(*const ast.Expr, value.Value),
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

    fn emitValueLiteral(self: *Emitter, v: value.Value) !void {
        self.last_is_string = false;
        self.last_str_len_static = null;
        switch (v) {
            .unit => try self.emitBytes(&.{ 0x48, 0x31, 0xC0 }), // xor rax, rax
            .int => |iv| try self.emitMovRaxImm64(@bitCast(@as(i64, @intCast(iv)))),
            .bool => |bv| try self.emitMovRaxImm64(if (bv) 1 else 0),
            .string => |s| {
                const off = try self.addRodata(s);
                try self.emitLoadRodata(off);
                try self.emitMovRegImm64(0xB9, @intCast(s.len)); // mov rcx, len
                self.last_is_string = true;
                self.last_str_len_static = s.len;
            },
            .float => |fv| {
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

    fn emitProcBody(self: *Emitter, pd: ProcDef) !void {
        const skip_lbl = try self.newLabel();
        try self.emit(0xE9); // jmp skip_lbl (don't fall into proc body)
        try self.emitRel32Patch(skip_lbl);

        self.bindLabel(pd.label);
        // Save caller state
        const saved_locals = self.locals;
        const saved_next_slot = self.next_slot;
        const saved_in_proc = self.in_proc;
        const saved_epilogue = self.proc_epilogue_label;
        const saved_ret_fields = self.proc_return_fields;
        const saved_loops = self.loops;
        const saved_blocks = self.blocks;

        self.locals = .empty;
        self.next_slot = 0;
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

        // Prologue: push rbp; mov rbp, rsp; sub rsp, 512
        try self.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC });
        try self.emitU32(512);

        // Spill register params (rdi, rsi, rdx, rcx, r8, r9) into local slots
        for (pd.params, 0..) |p, i| {
            const loc = try self.allocLocal(p.name, false);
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

        self.bindLabel(epilogue_lbl);
        // Epilogue: mov rsp, rbp; pop rbp; ret
        try self.emitBytes(&.{ 0x48, 0x89, 0xEC, 0x5D, 0xC3 });

        // Restore caller state
        self.locals = saved_locals;
        self.next_slot = saved_next_slot;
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
                const iv: i64 = @intFromFloat(v);
                try self.emitMovRaxImm64(@bitCast(iv));
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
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
                                var aw: std.Io.Writer.Allocating = .init(self.allocator);
                                defer aw.deinit();
                                cv.format(&aw.writer) catch return error.OutOfMemory;
                                try buf.appendSlice(self.allocator, aw.written());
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
                try self.emitLoadRodata(off);
                try self.emitMovRegImm64(0xB9, @intCast(str.len)); // mov rcx, len
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx
                self.last_is_string = true;
                self.last_str_len_static = str.len;
            },
            .ident => |name| {
                const loc = self.findLocal(name) orelse return error.UndefinedVariable;
                try self.emitLoadSlot(loc.slot);
                if (loc.is_string) {
                    try self.emitLoadRcxSlot(loc.str_len_slot);
                    self.last_is_string = true;
                }
                if (loc.is_array) {
                    self.last_is_array = true;
                    self.last_arr_len = loc.arr_len;
                }
                if (loc.struct_fields.len > 0) {
                    self.last_struct_fields = loc.struct_fields;
                }
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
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
            .index_expr => |ix| try self.emitIndexAccess(ix.target, ix.key),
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
            .const_decl => |d| {
                if (d.value.* == .proc_lit) {
                    const lbl = try self.newLabel();
                    const pd: ProcDef = .{
                        .name = d.name,
                        .label = lbl,
                        .params = d.value.proc_lit.params,
                        .returns = d.value.proc_lit.returns,
                        .body = d.value.proc_lit.body,
                    };
                    try self.procs.append(self.allocator, pd);
                    try self.emitProcBody(pd);
                    var loc = try self.allocLocal(d.name, false);
                    loc.is_proc = true;
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                    return;
                }
                try self.emitExpr(d.value);
                const is_str = self.last_is_string;
                const is_arr = self.last_is_array;
                const arr_len = self.last_arr_len;
                const sf = self.last_struct_fields;
                const loc = try self.allocLocal(d.name, is_str);
                for (self.locals.items) |*l| {
                    if (std.mem.eql(u8, l.name, d.name)) {
                        l.is_array = is_arr;
                        l.arr_len = arr_len;
                        l.struct_fields = sf;
                    }
                }
                try self.emitStoreSlot(loc.slot);
                if (is_str) try self.emitStoreRcxSlot(loc.str_len_slot);
            },
            .multi_const_decl => |d| {
                try self.emitExpr(d.value);
                // rax points to tuple/struct buffer of 8-byte slots
                try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                for (d.names, 0..) |name, i| {
                    const loc = try self.allocLocal(name, false);
                    // mov rax, [r11 + i*8]
                    try self.emitBytes(&.{ 0x49, 0x8B, 0x83 });
                    try self.emitU32(@intCast(i * 8));
                    try self.emitStoreSlot(loc.slot);
                }
            },
            .var_decl => |d| {
                if (d.value) |v| {
                    try self.emitExpr(v);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
                const is_str = self.last_is_string;
                const is_arr = self.last_is_array;
                const arr_len = self.last_arr_len;
                const sf = self.last_struct_fields;
                const loc = try self.allocLocal(d.name, is_str);
                for (self.locals.items) |*l| {
                    if (std.mem.eql(u8, l.name, d.name)) {
                        l.is_array = is_arr;
                        l.arr_len = arr_len;
                        l.struct_fields = sf;
                    }
                }
                try self.emitStoreSlot(loc.slot);
                if (is_str) try self.emitStoreRcxSlot(loc.str_len_slot);
            },
            .multi_var_decl => |d| {
                try self.emitExpr(d.value);
                try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                for (d.names, 0..) |name, i| {
                    const loc = try self.allocLocal(name, false);
                    try self.emitBytes(&.{ 0x49, 0x8B, 0x83 });
                    try self.emitU32(@intCast(i * 8));
                    try self.emitStoreSlot(loc.slot);
                }
            },
            .assign => |a| {
                try self.emitExpr(a.value);
                const loc = self.findLocal(a.name) orelse return error.UndefinedVariable;
                try self.emitStoreSlot(loc.slot);
                if (loc.is_string) try self.emitStoreRcxSlot(loc.str_len_slot);
            },
            .multi_assign => |a| {
                try self.emitExpr(a.value);
                try self.emitBytes(&.{ 0x49, 0x89, 0xC3 }); // mov r11, rax
                for (a.names, 0..) |name, i| {
                    const loc = self.findLocal(name) orelse return error.UndefinedVariable;
                    try self.emitBytes(&.{ 0x49, 0x8B, 0x83 });
                    try self.emitU32(@intCast(i * 8));
                    try self.emitStoreSlot(loc.slot);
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
                switch (u.op) {
                    .neg => try self.emitBytes(&.{ 0x48, 0xF7, 0xD8 }), // neg rax
                    .pos => {},
                    .not => try self.emitBytes(&.{ 0x48, 0xF7, 0xD0 }), // not rax
                }
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .binary => |b| {
                try self.emitExpr(b.left);
                try self.emit(0x50); // push rax
                try self.emitExpr(b.right);
                try self.emitBytes(&.{ 0x48, 0x89, 0xC1 }); // mov rcx, rax (right)
                try self.emit(0x58); // pop rax (left)
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 }); // xor rdx, rdx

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
            .if_expr => |ie| {
                const else_lbl = try self.newLabel();
                const end_lbl = try self.newLabel();
                try self.emitExpr(ie.cond);
                try self.emitBytes(&.{ 0x48, 0x85, 0xD2 }); // test rdx, rdx
                try self.emitBytes(&.{ 0x0F, 0x85 }); // jnz else_lbl (on failure)
                try self.emitRel32Patch(else_lbl);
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
                            try self.emitPanicMsg("panic: assertion failed\n");
                            self.bindLabel(ok_lbl);
                        }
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
        const rodata_offset: u64 = CODE_OFFSET + self.code.items.len;
        const rodata_vaddr: u64 = LOAD_ADDR + rodata_offset;
        const total_size: u64 = rodata_offset + self.rodata.items.len;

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

        var elf = try self.allocator.alloc(u8, @intCast(total_size));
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
        std.mem.writeInt(u64, elf[24..32], LOAD_ADDR + CODE_OFFSET, .little); // e_entry
        std.mem.writeInt(u64, elf[32..40], ELF_HEADER_SIZE, .little); // e_phoff
        std.mem.writeInt(u16, elf[52..54], ELF_HEADER_SIZE, .little); // e_ehsize
        std.mem.writeInt(u16, elf[54..56], PHDR_SIZE, .little); // e_phentsize
        std.mem.writeInt(u16, elf[56..58], 1, .little); // e_phnum

        // Program header (PT_LOAD, PF_R | PF_X)
        const ph = elf[ELF_HEADER_SIZE..][0..PHDR_SIZE];
        std.mem.writeInt(u32, ph[0..4], 1, .little); // PT_LOAD
        std.mem.writeInt(u32, ph[4..8], 5, .little); // PF_R | PF_X
        std.mem.writeInt(u64, ph[8..16], 0, .little); // p_offset
        std.mem.writeInt(u64, ph[16..24], LOAD_ADDR, .little); // p_vaddr
        std.mem.writeInt(u64, ph[24..32], LOAD_ADDR, .little); // p_paddr
        std.mem.writeInt(u64, ph[32..40], total_size, .little); // p_filesz
        std.mem.writeInt(u64, ph[40..48], total_size, .little); // p_memsz
        std.mem.writeInt(u64, ph[48..56], 0x1000, .little); // p_align

        @memcpy(elf[@intCast(CODE_OFFSET)..][0..self.code.items.len], self.code.items);
        @memcpy(elf[@intCast(rodata_offset)..][0..self.rodata.items.len], self.rodata.items);

        return elf;
    }
};

pub fn compileModuleToElf64(
    allocator: std.mem.Allocator,
    mod: *const module.Module,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
) ![]u8 {
    // 1. Run global build { ... } blocks and `!` comptime pass first
    var ev = eval.Evaluator.init(allocator, stdout, stderr);
    try mod.runBuilds(&ev);

    const root_ct_env = try ev.allocEnv(null);
    try eval.Evaluator.initGlobals(root_ct_env);
    if (mod.program) |prog| {
        for (prog.exprs) |expr| {
            try ev.runComptimePass(expr, root_ct_env);
        }
    }

    // 2. Emit x86_64 code
    var emitter = Emitter.init(allocator, &ev.comptime_values);
    // Function prologue: push rbp; mov rbp, rsp; sub rsp, 1024
    try emitter.emitBytes(&.{ 0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC });
    try emitter.emitU32(1024);

    // Emit runtime decimal integer printing helper
    try emitter.emitPrintIntHelper();

    if (mod.program) |prog| {
        for (prog.exprs) |expr| {
            try emitter.emitExpr(expr);
        }
    }

    // Exit cleanly with status 0
    try emitter.emitExit(0);
    return try emitter.finalizeElf64();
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

    const elf = try compileModuleToElf64(alloc, &mod, &out_aw.writer, &err_aw.writer);
    try std.testing.expectEqualStrings("\x7FELF", elf[0..4]);
    try std.testing.expectEqual(@as(u8, 2), elf[4]); // 64-bit
    try std.testing.expectEqual(@as(u16, 0x3E), std.mem.readInt(u16, elf[18..20], .little)); // x86_64
}
