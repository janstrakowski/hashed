const std = @import("std");
const bc = @import("bytecode.zig");
const types_mod = @import("types.zig");

pub const BC_MAGIC = "HASHEDBC";
pub const META_MAGIC = "HASHMETA";
pub const SPEC_MAJOR: u16 = 1;
pub const SPEC_MINOR: u16 = 0;
pub const LIB_ENTRY_ID: u32 = 0xFFFFFFFF;

/// Custom ELF OSABI byte identifying architecture-independent Hashed Bytecode ELFs (binfmt_misc).
pub const ELFOSABI_HASHED: u8 = 0x48; // 'H'
pub const ET_EXEC: u16 = 2;
pub const EM_NONE: u16 = 0;
pub const SHT_PROGBITS: u32 = 1;
pub const SHT_STRTAB: u32 = 3;

/// Spec §11.1 `.hashed.bc` binary header (48 bytes packed little-endian).
pub const BcHeader = struct {
    magic: [8]u8 = BC_MAGIC.*,
    spec_major: u16 = SPEC_MAJOR,
    spec_minor: u16 = SPEC_MINOR,
    flags: u32 = 0,
    entry_proc_id: u32 = LIB_ENTRY_ID,
    const_pool_off: u64 = 0,
    code_off: u64 = 0,
    code_len: u64 = 0,

    pub const SIZE: usize = 44;

    pub fn writeTo(self: BcHeader, out: *std.ArrayListUnmanaged(u8), alloc: std.mem.Allocator) !void {
        try out.appendSlice(alloc, &self.magic);
        try appendInt(u16, out, alloc, self.spec_major);
        try appendInt(u16, out, alloc, self.spec_minor);
        try appendInt(u32, out, alloc, self.flags);
        try appendInt(u32, out, alloc, self.entry_proc_id);
        try appendInt(u64, out, alloc, self.const_pool_off);
        try appendInt(u64, out, alloc, self.code_off);
        try appendInt(u64, out, alloc, self.code_len);
    }

    pub fn parse(bytes: []const u8) !BcHeader {
        if (bytes.len < SIZE) return error.InvalidBytecodeHeader;
        if (!std.mem.eql(u8, bytes[0..8], BC_MAGIC)) return error.InvalidBytecodeMagic;
        return .{
            .magic = bytes[0..8].*,
            .spec_major = readInt(u16, bytes[8..10]),
            .spec_minor = readInt(u16, bytes[10..12]),
            .flags = readInt(u32, bytes[12..16]),
            .entry_proc_id = readInt(u32, bytes[16..20]),
            .const_pool_off = readInt(u64, bytes[20..28]),
            .code_off = readInt(u64, bytes[28..36]),
            .code_len = readInt(u64, bytes[36..44]),
        };
    }
};

pub const MetaExport = struct {
    name: []const u8,
    type_id: types_mod.TypeId,
    proc_id: u32 = LIB_ENTRY_ID,
};

pub const MetaTypeEntry = struct {
    id: types_mod.TypeId,
    name: []const u8,
    is_abstract: bool,
    supers: []const types_mod.TypeId,
};

pub const MetaData = struct {
    module_name: []const u8,
    exports: []const MetaExport = &.{},
    types: []const MetaTypeEntry = &.{},
    dynsyms: []const []const u8 = &.{},
};

pub fn serializeBytecode(allocator: std.mem.Allocator, mod: bc.BcModule, is_lib: bool) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    // Reserve header
    try out.appendNTimes(allocator, 0, BcHeader.SIZE);

    // Constant pool
    const const_pool_off: u64 = out.items.len;
    try appendInt(u32, &out, allocator, @intCast(mod.consts.len));
    for (mod.consts) |c| {
        switch (c) {
            .unit => try out.append(allocator, 0),
            .bool_val => |v| {
                try out.append(allocator, 1);
                try out.append(allocator, @intFromBool(v));
            },
            .int_val => |v| {
                try out.append(allocator, 2);
                try appendInt(i128, &out, allocator, v);
            },
            .float_val => |v| {
                try out.append(allocator, 3);
                try appendInt(u64, &out, allocator, @bitCast(v));
            },
            .string_val => |s| {
                try out.append(allocator, 4);
                try appendInt(u32, &out, allocator, @intCast(s.len));
                try out.appendSlice(allocator, s);
            },
            .type_val => |t| {
                try out.append(allocator, 5);
                try appendInt(u32, &out, allocator, t);
            },
            .proc_val => |p| {
                try out.append(allocator, 6);
                try appendInt(u32, &out, allocator, p);
            },
            .f128_words => |w| {
                try out.append(allocator, 7);
                for (w) |word| try appendInt(u32, &out, allocator, word);
            },
        }
    }

    // Code section (procedures + instructions)
    const code_off: u64 = out.items.len;
    try appendInt(u32, &out, allocator, @intCast(mod.procs.len));
    for (mod.procs) |p| {
        try appendInt(u32, &out, allocator, p.id);
        try appendInt(u32, &out, allocator, @intCast(p.name.len));
        try out.appendSlice(allocator, p.name);
        try appendInt(u16, &out, allocator, p.param_count);
        try appendInt(u16, &out, allocator, p.reg_count);
        try appendInt(u32, &out, allocator, @intCast(p.code.len));
        for (p.code) |inst| {
            try out.append(allocator, @intFromEnum(inst.op));
            try out.append(allocator, inst.flags);
            try appendInt(u16, &out, allocator, inst.dst);
            try appendInt(u16, &out, allocator, inst.a);
            try appendInt(u16, &out, allocator, inst.b);
            try appendInt(u32, &out, allocator, inst.aux);
            try appendInt(u32, &out, allocator, inst.imm);
        }
    }
    const code_len: u64 = out.items.len - code_off;

    // Back-patch header
    var hdr_buf: std.ArrayListUnmanaged(u8) = .empty;
    defer hdr_buf.deinit(allocator);
    const hdr: BcHeader = .{
        .entry_proc_id = if (is_lib) LIB_ENTRY_ID else mod.entry_proc_id,
        .const_pool_off = const_pool_off,
        .code_off = code_off,
        .code_len = code_len,
    };
    try hdr.writeTo(&hdr_buf, allocator);
    @memcpy(out.items[0..BcHeader.SIZE], hdr_buf.items);

    return try out.toOwnedSlice(allocator);
}

pub fn deserializeBytecode(allocator: std.mem.Allocator, bytes: []const u8) !bc.BcModule {
    const hdr = try BcHeader.parse(bytes);
    var pos: usize = @intCast(hdr.const_pool_off);
    if (pos + 4 > bytes.len) return error.InvalidBytecode;
    const const_count = readInt(u32, bytes[pos .. pos + 4]);
    pos += 4;

    const consts = try allocator.alloc(bc.ConstEntry, const_count);
    for (0..const_count) |i| {
        if (pos >= bytes.len) return error.InvalidBytecode;
        const tag = bytes[pos];
        pos += 1;
        consts[i] = switch (tag) {
            0 => .unit,
            1 => blk: {
                const v = bytes[pos] != 0;
                pos += 1;
                break :blk .{ .bool_val = v };
            },
            2 => blk: {
                const v = readInt(i128, bytes[pos .. pos + 16]);
                pos += 16;
                break :blk .{ .int_val = v };
            },
            3 => blk: {
                const bits = readInt(u64, bytes[pos .. pos + 8]);
                pos += 8;
                break :blk .{ .float_val = @bitCast(bits) };
            },
            4 => blk: {
                const slen = readInt(u32, bytes[pos .. pos + 4]);
                pos += 4;
                const s = try allocator.dupe(u8, bytes[pos .. pos + slen]);
                pos += slen;
                break :blk .{ .string_val = s };
            },
            5 => blk: {
                const t = readInt(u32, bytes[pos .. pos + 4]);
                pos += 4;
                break :blk .{ .type_val = t };
            },
            6 => blk: {
                const p = readInt(u32, bytes[pos .. pos + 4]);
                pos += 4;
                break :blk .{ .proc_val = p };
            },
            7 => blk: {
                var w: [4]u32 = undefined;
                for (0..4) |j| {
                    w[j] = readInt(u32, bytes[pos .. pos + 4]);
                    pos += 4;
                }
                break :blk .{ .f128_words = w };
            },
            else => return error.InvalidBytecode,
        };
    }

    pos = @intCast(hdr.code_off);
    const proc_count = readInt(u32, bytes[pos .. pos + 4]);
    pos += 4;
    const procs = try allocator.alloc(bc.BcProc, proc_count);
    for (0..proc_count) |i| {
        const id = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const nlen = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const name = try allocator.dupe(u8, bytes[pos .. pos + nlen]);
        pos += nlen;
        const param_count = readInt(u16, bytes[pos .. pos + 2]);
        pos += 2;
        const reg_count = readInt(u16, bytes[pos .. pos + 2]);
        pos += 2;
        const inst_count = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const code = try allocator.alloc(bc.Inst, inst_count);
        for (0..inst_count) |j| {
            const op: bc.Opcode = @enumFromInt(bytes[pos]);
            const flags = bytes[pos + 1];
            const dst = readInt(u16, bytes[pos + 2 .. pos + 4]);
            const a = readInt(u16, bytes[pos + 4 .. pos + 6]);
            const b = readInt(u16, bytes[pos + 6 .. pos + 8]);
            const aux = readInt(u32, bytes[pos + 8 .. pos + 12]);
            const imm = readInt(u32, bytes[pos + 12 .. pos + 16]);
            pos += 16;
            code[j] = .{ .op = op, .flags = flags, .dst = dst, .a = a, .b = b, .aux = aux, .imm = imm };
        }
        procs[i] = .{ .id = id, .name = name, .param_count = param_count, .reg_count = reg_count, .code = code };
    }

    return .{
        .procs = procs,
        .consts = consts,
        .entry_proc_id = hdr.entry_proc_id,
    };
}

pub fn serializeMeta(allocator: std.mem.Allocator, meta: MetaData) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, META_MAGIC);
    try appendInt(u16, &out, allocator, SPEC_MAJOR);
    try appendInt(u16, &out, allocator, SPEC_MINOR);
    try appendInt(u32, &out, allocator, @intCast(meta.module_name.len));
    try out.appendSlice(allocator, meta.module_name);

    try appendInt(u32, &out, allocator, @intCast(meta.exports.len));
    for (meta.exports) |ex| {
        try appendInt(u32, &out, allocator, @intCast(ex.name.len));
        try out.appendSlice(allocator, ex.name);
        try appendInt(u32, &out, allocator, ex.type_id);
        try appendInt(u32, &out, allocator, ex.proc_id);
    }

    try appendInt(u32, &out, allocator, @intCast(meta.types.len));
    for (meta.types) |t| {
        try appendInt(u32, &out, allocator, t.id);
        try appendInt(u32, &out, allocator, @intCast(t.name.len));
        try out.appendSlice(allocator, t.name);
        try out.append(allocator, @intFromBool(t.is_abstract));
        try appendInt(u32, &out, allocator, @intCast(t.supers.len));
        for (t.supers) |sup| try appendInt(u32, &out, allocator, sup);
    }

    try appendInt(u32, &out, allocator, @intCast(meta.dynsyms.len));
    for (meta.dynsyms) |ds| {
        try appendInt(u32, &out, allocator, @intCast(ds.len));
        try out.appendSlice(allocator, ds);
    }

    return try out.toOwnedSlice(allocator);
}

pub fn deserializeMeta(allocator: std.mem.Allocator, bytes: []const u8) !MetaData {
    if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..8], META_MAGIC)) return error.InvalidMeta;
    var pos: usize = 12;
    const mn_len = readInt(u32, bytes[pos .. pos + 4]);
    pos += 4;
    const module_name = try allocator.dupe(u8, bytes[pos .. pos + mn_len]);
    pos += mn_len;

    const ex_count = readInt(u32, bytes[pos .. pos + 4]);
    pos += 4;
    const exports = try allocator.alloc(MetaExport, ex_count);
    for (0..ex_count) |i| {
        const nl = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const name = try allocator.dupe(u8, bytes[pos .. pos + nl]);
        pos += nl;
        const tid = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const pid = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        exports[i] = .{ .name = name, .type_id = tid, .proc_id = pid };
    }

    const ty_count = readInt(u32, bytes[pos .. pos + 4]);
    pos += 4;
    const types = try allocator.alloc(MetaTypeEntry, ty_count);
    for (0..ty_count) |i| {
        const id = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const nl = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const name = try allocator.dupe(u8, bytes[pos .. pos + nl]);
        pos += nl;
        const is_abs = bytes[pos] != 0;
        pos += 1;
        const sc = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        const supers = try allocator.alloc(types_mod.TypeId, sc);
        for (0..sc) |j| {
            supers[j] = readInt(u32, bytes[pos .. pos + 4]);
            pos += 4;
        }
        types[i] = .{ .id = id, .name = name, .is_abstract = is_abs, .supers = supers };
    }

    const ds_count = readInt(u32, bytes[pos .. pos + 4]);
    pos += 4;
    const dynsyms = try allocator.alloc([]const u8, ds_count);
    for (0..ds_count) |i| {
        const nl = readInt(u32, bytes[pos .. pos + 4]);
        pos += 4;
        dynsyms[i] = try allocator.dupe(u8, bytes[pos .. pos + nl]);
        pos += nl;
    }

    return .{
        .module_name = module_name,
        .exports = exports,
        .types = types,
        .dynsyms = dynsyms,
    };
}

/// Emits an architecture-independent Hashed Bytecode ELF64 (`e_type = ET_EXEC`, `e_machine = EM_NONE`,
/// `EI_OSABI = ELFOSABI_HASHED`) containing non-`SHF_ALLOC` `.hashed.bc` and `.hashed.meta` (spec §11.2).
pub fn emitBytecodeElf(allocator: std.mem.Allocator, bc_bytes: []const u8, meta_bytes: []const u8) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    const shstrtab = "\x00.hashed.bc\x00.hashed.meta\x00.shstrtab\x00";
    const name_bc: u32 = 1;
    const name_meta: u32 = 12;
    const name_shstr: u32 = 25;

    const ehdr_size: u64 = 64;
    const off_bc: u64 = ehdr_size;
    const off_meta: u64 = off_bc + bc_bytes.len;
    const off_shstr: u64 = off_meta + meta_bytes.len;
    const shoff_unaligned: u64 = off_shstr + shstrtab.len;
    const pad: usize = @intCast((8 - (shoff_unaligned % 8)) % 8);
    const shoff: u64 = shoff_unaligned + pad;

    // ELF64 header (64 bytes)
    try out.appendSlice(allocator, &.{
        0x7F, 'E', 'L', 'F',
        2, // ELFCLASS64
        1, // ELFDATA2LSB
        1, // EV_CURRENT
        ELFOSABI_HASHED, // EI_OSABI = 'H' (binfmt_misc match)
        0, 0, 0, 0, 0, 0, 0, 0,
    });
    try appendInt(u16, &out, allocator, ET_EXEC);
    try appendInt(u16, &out, allocator, EM_NONE); // architecture-independent!
    try appendInt(u32, &out, allocator, 1); // e_version
    try appendInt(u64, &out, allocator, 0); // e_entry
    try appendInt(u64, &out, allocator, 0); // e_phoff
    try appendInt(u64, &out, allocator, shoff); // e_shoff
    try appendInt(u32, &out, allocator, 0); // e_flags
    try appendInt(u16, &out, allocator, 64); // e_ehsize
    try appendInt(u16, &out, allocator, 0); // e_phentsize
    try appendInt(u16, &out, allocator, 0); // e_phnum
    try appendInt(u16, &out, allocator, 64); // e_shentsize
    try appendInt(u16, &out, allocator, 4); // e_shnum (NULL, .hashed.bc, .hashed.meta, .shstrtab)
    try appendInt(u16, &out, allocator, 3); // e_shstrndx

    try out.appendSlice(allocator, bc_bytes);
    try out.appendSlice(allocator, meta_bytes);
    try out.appendSlice(allocator, shstrtab);
    try out.appendNTimes(allocator, 0, pad);

    // Section 0: SHT_NULL
    try appendShdr(&out, allocator, 0, 0, 0, 0, 0);
    // Section 1: .hashed.bc (sh_flags = 0, non-SHF_ALLOC!)
    try appendShdr(&out, allocator, name_bc, SHT_PROGBITS, 0, off_bc, bc_bytes.len);
    // Section 2: .hashed.meta (sh_flags = 0, non-SHF_ALLOC!)
    try appendShdr(&out, allocator, name_meta, SHT_PROGBITS, 0, off_meta, meta_bytes.len);
    // Section 3: .shstrtab
    try appendShdr(&out, allocator, name_shstr, SHT_STRTAB, 0, off_shstr, shstrtab.len);

    return try out.toOwnedSlice(allocator);
}

fn appendShdr(out: *std.ArrayListUnmanaged(u8), alloc: std.mem.Allocator, name: u32, sh_type: u32, flags: u64, off: u64, size: u64) !void {
    try appendInt(u32, out, alloc, name);
    try appendInt(u32, out, alloc, sh_type);
    try appendInt(u64, out, alloc, flags);
    try appendInt(u64, out, alloc, 0); // sh_addr
    try appendInt(u64, out, alloc, off);
    try appendInt(u64, out, alloc, size);
    try appendInt(u32, out, alloc, 0); // sh_link
    try appendInt(u32, out, alloc, 0); // sh_info
    try appendInt(u64, out, alloc, 1); // sh_addralign
    try appendInt(u64, out, alloc, 0); // sh_entsize
}

pub const HashedSections = struct {
    bc: ?[]const u8 = null,
    meta: ?[]const u8 = null,
};

pub fn isBytecodeElf(bytes: []const u8) bool {
    if (bytes.len < 64) return false;
    if (!std.mem.eql(u8, bytes[0..4], "\x7FELF")) return false;
    return bytes[7] == ELFOSABI_HASHED and readInt(u16, bytes[16..18]) == ET_EXEC and readInt(u16, bytes[18..20]) == EM_NONE;
}

/// Extracts `.hashed.bc` and `.hashed.meta` slices from any ELF64 file.
pub fn extractHashedSections(bytes: []const u8) !HashedSections {
    if (bytes.len < 64 or !std.mem.eql(u8, bytes[0..4], "\x7FELF")) return error.NotElf;
    const shoff: usize = @intCast(readInt(u64, bytes[40..48]));
    const shentsize: usize = readInt(u16, bytes[58..60]);
    const shnum: usize = readInt(u16, bytes[60..62]);
    const shstrndx: usize = readInt(u16, bytes[62..64]);
    if (shoff == 0 or shstrndx >= shnum or shentsize < 64) return .{};

    const str_sh = shoff + shstrndx * shentsize;
    if (str_sh + 64 > bytes.len) return error.InvalidElf;
    const str_off: usize = @intCast(readInt(u64, bytes[str_sh + 24 .. str_sh + 32]));
    const str_sz: usize = @intCast(readInt(u64, bytes[str_sh + 32 .. str_sh + 40]));
    if (str_off + str_sz > bytes.len) return error.InvalidElf;
    const strtab = bytes[str_off .. str_off + str_sz];

    var res: HashedSections = .{};
    for (0..shnum) |i| {
        const sh = shoff + i * shentsize;
        if (sh + 64 > bytes.len) break;
        const name_off = readInt(u32, bytes[sh .. sh + 4]);
        const off: usize = @intCast(readInt(u64, bytes[sh + 24 .. sh + 32]));
        const sz: usize = @intCast(readInt(u64, bytes[sh + 32 .. sh + 40]));
        if (name_off >= strtab.len or off + sz > bytes.len) continue;
        const name_end = std.mem.indexOfScalarPos(u8, strtab, name_off, 0) orelse strtab.len;
        const name = strtab[name_off..name_end];
        if (std.mem.eql(u8, name, ".hashed.bc")) {
            res.bc = bytes[off .. off + sz];
        } else if (std.mem.eql(u8, name, ".hashed.meta")) {
            res.meta = bytes[off .. off + sz];
        }
    }
    return res;
}

pub fn inspectElf(allocator: std.mem.Allocator, bytes: []const u8, w: *std.Io.Writer) !void {
    const secs = try extractHashedSections(bytes);
    try w.print("ELF: bytecode_elf={} size={d} bytes\n", .{ isBytecodeElf(bytes), bytes.len });
    if (secs.bc) |bc_bytes| {
        const hdr = try BcHeader.parse(bc_bytes);
        try w.print(".hashed.bc: {d} bytes, spec={d}.{d}, entry_proc={d}, code_len={d}\n", .{
            bc_bytes.len, hdr.spec_major, hdr.spec_minor, hdr.entry_proc_id, hdr.code_len,
        });
        const mod = try deserializeBytecode(allocator, bc_bytes);
        try bc.disassemble(mod, w);
    } else {
        try w.writeAll(".hashed.bc: (absent)\n");
    }
    if (secs.meta) |meta_bytes| {
        const meta = try deserializeMeta(allocator, meta_bytes);
        try w.print(".hashed.meta: {d} bytes, module={s}, exports={d}, types={d}, dynsyms={d}\n", .{
            meta_bytes.len, meta.module_name, meta.exports.len, meta.types.len, meta.dynsyms.len,
        });
    } else {
        try w.writeAll(".hashed.meta: (absent)\n");
    }
}

fn appendInt(comptime T: type, out: *std.ArrayListUnmanaged(u8), alloc: std.mem.Allocator, val: T) !void {
    var buf: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buf, val, .little);
    try out.appendSlice(alloc, &buf);
}

fn readInt(comptime T: type, slice: []const u8) T {
    return std.mem.readInt(T, slice[0..@sizeOf(T)], .little);
}

test "elf_sections: bytecode ELF64 round-trip and non-SHF_ALLOC verification" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0 },
        .{ .op = .ret, .a = 0 },
    };
    const consts = [_]bc.ConstEntry{.{ .int_val = 42 }};
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "__entry", .param_count = 0, .reg_count = 1, .code = &code }};
    const mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const bc_bytes = try serializeBytecode(alloc, mod, false);
    const meta_bytes = try serializeMeta(alloc, .{
        .module_name = "demo",
        .exports = &.{.{ .name = "answer", .type_id = 1, .proc_id = 0 }},
    });
    const elf = try emitBytecodeElf(alloc, bc_bytes, meta_bytes);

    try std.testing.expect(isBytecodeElf(elf));
    const secs = try extractHashedSections(elf);
    try std.testing.expect(secs.bc != null);
    try std.testing.expect(secs.meta != null);

    const decoded = try deserializeBytecode(alloc, secs.bc.?);
    try std.testing.expectEqual(@as(u32, 0), decoded.entry_proc_id);
    try std.testing.expectEqual(@as(i128, 42), decoded.consts[0].int_val);
    try std.testing.expectEqual(bc.Opcode.ret, decoded.procs[0].code[1].op);

    const dmeta = try deserializeMeta(alloc, secs.meta.?);
    try std.testing.expectEqualStrings("demo", dmeta.module_name);
    try std.testing.expectEqualStrings("answer", dmeta.exports[0].name);

    // Verify sh_flags == 0 (non-SHF_ALLOC) for both .hashed.bc and .hashed.meta
    const shoff: usize = @intCast(readInt(u64, elf[40..48]));
    const bc_flags = readInt(u64, elf[shoff + 64 + 8 .. shoff + 64 + 16]);
    const meta_flags = readInt(u64, elf[shoff + 128 + 8 .. shoff + 128 + 16]);
    try std.testing.expectEqual(@as(u64, 0), bc_flags);
    try std.testing.expectEqual(@as(u64, 0), meta_flags);
}
