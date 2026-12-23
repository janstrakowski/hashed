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

    pub fn emitExpr(self: *Emitter, expr: *const ast.Expr) CodegenError!void {
        self.last_is_string = false;
        self.last_str_len_static = null;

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
                try self.emitBytes(&.{ 0x48, 0x31, 0xD2 });
            },
            .const_decl => |d| {
                try self.emitExpr(d.value);
                const is_str = self.last_is_string;
                const loc = try self.allocLocal(d.name, is_str);
                try self.emitStoreSlot(loc.slot);
                if (is_str) try self.emitStoreRcxSlot(loc.str_len_slot);
            },
            .var_decl => |d| {
                if (d.value) |v| {
                    try self.emitExpr(v);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
                const is_str = self.last_is_string;
                const loc = try self.allocLocal(d.name, is_str);
                try self.emitStoreSlot(loc.slot);
                if (is_str) try self.emitStoreRcxSlot(loc.str_len_slot);
            },
            .assign => |a| {
                try self.emitExpr(a.value);
                const loc = self.findLocal(a.name) orelse return error.UndefinedVariable;
                try self.emitStoreSlot(loc.slot);
                if (loc.is_string) try self.emitStoreRcxSlot(loc.str_len_slot);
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
                if (vals.len > 0) {
                    try self.emitExpr(vals[0]);
                } else {
                    try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                }
                // Top-level return exits with rax
                try self.emitBytes(&.{ 0x48, 0x89, 0xC7 }); // mov rdi, rax
                try self.emitMovRegImm64(0xB8, 60); // sys_exit
                try self.emitBytes(&.{ 0x0F, 0x05 });
            },
            .call => |c| {
                if (c.callee.* == .ident) {
                    const name = c.callee.ident;
                    if (std.mem.eql(u8, name, "print") or std.mem.eql(u8, name, "println")) {
                        for (c.args) |arg| {
                            try self.emitExpr(arg.value);
                            if (self.last_is_string) {
                                // rax = ptr, rcx = len
                                try self.emitBytes(&.{ 0x48, 0x89, 0xC6 }); // mov rsi, rax
                                try self.emitBytes(&.{ 0x48, 0x89, 0xCA }); // mov rdx, rcx
                                try self.emitMovRegImm64(0xB8, 1); // sys_write
                                try self.emitMovRegImm64(0xBF, 1); // stdout
                                try self.emitBytes(&.{ 0x0F, 0x05 }); // syscall
                            } else {
                                // Minimal integer print fallback: skip or print decimal digit if small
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
                            const msg = "panic: assertion failed\n";
                            const off = try self.addRodata(msg);
                            try self.emitWriteFd(2, off, msg.len);
                            try self.emitExit(1);
                            self.bindLabel(ok_lbl);
                        }
                        try self.emitBytes(&.{ 0x48, 0x31, 0xC0, 0x48, 0x31, 0xD2 });
                        return;
                    }
                    if (std.mem.eql(u8, name, "syscall")) {
                        // Direct Linux x86_64 syscall(num, a1, a2, a3, a4, a5, a6)
                        const n = @min(c.args.len, 7);
                        for (0..n) |i| {
                            try self.emitExpr(c.args[i].value);
                            try self.emit(0x50); // push rax
                        }
                        // Pop in reverse order into registers: rax, rdi, rsi, rdx, r10, r8, r9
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
                }
                return error.UnsupportedExpr;
            },
            else => return error.UnsupportedExpr,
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
