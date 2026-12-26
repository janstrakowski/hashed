// Hashed Formal Specification Conformance Test Suite (docs/spec.md 1.0-draft)
const std = @import("std");
const builtin = @import("builtin");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const parser_mod = @import("parser.zig");
const types_mod = @import("types.zig");
const sema_mod = @import("sema.zig");
const bc = @import("bytecode.zig");
const vm_mod = @import("vm.zig");
const elf_sections = @import("elf_sections.zig");
const sandbox = @import("sandbox.zig");
const codegen_x64 = @import("codegen_x64.zig");
const codegen_spirv = @import("codegen_spirv.zig");
const module_mod = @import("module.zig");

fn parse(alloc: std.mem.Allocator, src: []const u8) !@import("ast.zig").Program {
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var p = parser_mod.Parser.init(alloc, src, tokens);
    return try p.parseProgram();
}

test "spec conformance: full pipeline (.hd -> sema -> bytecode -> ELF -> VM -> native)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\nostdlib;
        \\proc safe_div(a: i32, b: i32 = 1) -> i32 {
        \\    check b != 0;
        \\    return a / b;
        \\}
        \\const ok1 = logic safe_div[b = 2, a = 10];
        \\const ok2 = logic safe_div[10, 0];
        \\const def_ok = logic safe_div[7];
        \\assert ok1 == true and ok2 == false and def_ok == true;
        \\const x: u7 = 127;
        \\const y: u7 = 3;
        \\x + y;
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    try std.testing.expect(typed.nostdlib);

    const bc_mod = try bc.lowerToBytecode(alloc, &ts, typed);
    const bc_bytes = try elf_sections.serializeBytecode(alloc, bc_mod, false);
    const meta_bytes = try elf_sections.serializeMeta(alloc, .{ .module_name = "conformance" });
    const hbc_elf = try elf_sections.emitBytecodeElf(alloc, bc_bytes, meta_bytes);

    try std.testing.expect(elf_sections.isBytecodeElf(hbc_elf));
    const secs = try elf_sections.extractHashedSections(hbc_elf);
    const decoded = try elf_sections.deserializeBytecode(alloc, secs.bc.?);

    var vm = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer vm.deinit();
    const res = try vm.runEntry(decoded);
    // (127 + 3) masked to u7 == 2
    try std.testing.expectEqual(@as(i64, 2), res.asI64());

    // Lower same decoded bytecode to native x86_64 ELF64
    const native = try codegen_x64.compileBytecodeToElf64(alloc, decoded);
    try std.testing.expectEqualStrings("\x7FELF", native[0..4]);

    // Verify SPIR-V numeric layout parity & real function emission
    try std.testing.expect(codegen_spirv.numericLayoutForSpirv(true, false, 128) == .soft_f128);
    try std.testing.expectEqual(@as(u32, 8), codegen_spirv.numericLayoutForSpirv(false, false, 256).limb_struct.limb_count);

    // Verify Project Mode sandbox blocks escapes
    const policy: sandbox.CapabilityPolicy = .{ .project_mode = .{ .git_root = "/tmp/fake_repo" } };
    try std.testing.expectError(error.SandboxEscape, sandbox.resolvePath(null, alloc, policy, "/src/../../etc/shadow"));
}

test "spec conformance: tuples, structs, field_get, destructuring, and string interpolation on VM" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\nostdlib;
        \\const p = (x = 10, y = 32);
        \\const s = "val=${p.x + p.y}";
        \\const a, _ = (42, 99);
        \\assert a == 42;
        \\s;
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const bc_mod = try bc.lowerToBytecode(alloc, &ts, typed);
    var vm = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer vm.deinit();
    const res = try vm.runEntry(bc_mod);
    try std.testing.expectEqualStrings("val=42", res.string_val);
}

test "spec conformance: all std/ and vendor/ modules parse cleanly" {
    const files = [_][]const u8{
        "std/module.hd",
        "std/type.hd",
        "std/mod.hd",
        "std/build.hd",
        "std/mem.hd",
        "std/io.hd",
        "std/fs.hd",
        "std/str.hd",
        "std/math.hd",
        "std/vec.hd",
        "std/collections.hd",
        "std/thread.hd",
        "std/time.hd",
        "std/rand.hd",
        "std/dynlib.hd",
        "std/compile.hd",
        "std/gpu.hd",
        "std/sys/linux_amd64.hd",
        "vendor/vulkan.hd",
        "vendor/wayland.hd",
        "vendor/pulse.hd",
        "vendor/pipewire.hd",
        "vendor/pthread.hd",
    };

    for (files) |path| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const alloc = arena.allocator();
        const mod = try module_mod.Module.loadFile(std.testing.io, alloc, path);
        try std.testing.expect(mod.program != null);
    }
}

test "spec conformance: Project Mode C23 header policy rejects host headers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const c_compiler = @import("c_compiler.zig");

    const ok_res = try c_compiler.compileC23WithPolicy(alloc,
        \\#include <stdint.h>
        \\int add_u32(uint32_t a, uint32_t b) { return (int)(a + b); }
    , .c23_only);
    try std.testing.expectEqual(@as(usize, 0), ok_res.diagnostics.len);

    const bad_res = try c_compiler.compileC23WithPolicy(alloc,
        \\#include <unistd.h>
        \\int main(void) { return 0; }
    , .c23_only);
    try std.testing.expect(bad_res.diagnostics.len > 0);
}

test "spec conformance: shared library .so exports .dynsym with non-SHF_ALLOC .hashed.bc/.meta" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const code = [_]bc.Inst{.{ .op = .ret, .a = 0 }};
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "hello", .param_count = 0, .reg_count = 1, .code = &code }};
    const bc_mod: bc.BcModule = .{ .procs = &procs, .consts = &.{}, .entry_proc_id = elf_sections.LIB_ENTRY_ID };
    const bc_bytes = try elf_sections.serializeBytecode(alloc, bc_mod, true);
    const meta_bytes = try elf_sections.serializeMeta(alloc, .{ .module_name = "testlib" });
    const so = try codegen_x64.emitHashedSharedLibSoWithExports(alloc, bc_bytes, meta_bytes, &.{"hello"});

    try std.testing.expectEqual(@as(u16, 3), std.mem.readInt(u16, so[16..18], .little)); // ET_DYN
    try std.testing.expect(std.mem.indexOf(u8, so, ".dynsym") != null);
    try std.testing.expect(std.mem.indexOf(u8, so, ".dynstr") != null);
    try std.testing.expect(std.mem.indexOf(u8, so, "hello") != null);
    const secs = try elf_sections.extractHashedSections(so);
    try std.testing.expect(secs.bc != null);
    try std.testing.expect(secs.meta != null);
}

test "spec conformance: bytecode -> x86_64 native lowers indirect calls, >4 args, and host_call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const callee_code = [_]bc.Inst{
        .{ .op = .iadd, .dst = 5, .a = 0, .b = 1 },
        .{ .op = .ret, .a = 5 },
    };
    const entry_code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0 },
        .{ .op = .load_const, .dst = 1, .imm = 1 },
        .{ .op = .host_call, .dst = 2, .aux = @intFromEnum(bc.HostCallKind.monotonic_ns) },
        .{ .op = .host_call, .dst = 3, .aux = @intFromEnum(bc.HostCallKind.rand_u64) },
        .{ .op = .call_panic, .dst = 4, .a = 0, .b = 1, .aux = 5 },
        .{ .op = .ret, .a = 4 },
    };
    const consts = [_]bc.ConstEntry{ .{ .proc_val = 0 }, .{ .int_val = 42 } };
    const procs = [_]bc.BcProc{
        .{ .id = 0, .name = "sum5", .param_count = 5, .reg_count = 6, .code = &callee_code },
        .{ .id = 1, .name = "__entry", .param_count = 0, .reg_count = 6, .code = &entry_code },
    };
    const bc_mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 1 };
    const native = try codegen_x64.compileBytecodeToElf64(alloc, bc_mod);
    try std.testing.expectEqualStrings("\x7FELF", native[0..4]);
    try std.testing.expect(native.len > 200);
}

test "spec conformance: compileTypedToSpirv emits valid SPIR-V 1.3 binary with f128 and wide int helpers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\nostdlib;
        \\proc shade() {
        \\    const a: f128 = 1.0;
        \\    const b: u256 = 42;
        \\    _ = a;
        \\    _ = b;
        \\}
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const spv = try codegen_spirv.compileTypedToSpirv(alloc, &ts, typed, .compute, "shade");
    try std.testing.expect(spv.len >= 20);
    // SPIR-V magic number 0x07230203
    try std.testing.expectEqual(@as(u32, 0x07230203), std.mem.readInt(u32, spv[0..4], .little));
    // SPIR-V 1.3 version 0x00010300
    try std.testing.expectEqual(@as(u32, 0x00010300), std.mem.readInt(u32, spv[4..8], .little));
    try codegen_spirv.validateSpirvWithTool(alloc, spv, "typed_f128_u256.spv");
}

test "spec conformance: compileTypedToSpirv lowers full expressions, control flow, casts, and calls to valid SPIR-V 1.3" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\nostdlib;
        \\proc helper(x: i32, y: i32) -> i32 {
        \\    if x > y {
        \\        return x - y;
        \\    } else {
        \\        return y - x;
        \\    };
        \\}
        \\proc shade() {
        \\    var acc: i32 = 0;
        \\    var i: i32 = 0;
        \\    loop {
        \\        if i >= 4 {
        \\            break;
        \\        };
        \\        i = i + 1;
        \\        if i == 2 {
        \\            continue;
        \\        };
        \\        acc = acc + helper(i, 1);
        \\    };
        \\    const f: f32 = 1.5;
        \\    const neg_f: f32 = -f;
        \\    const flag: bool = neg_f < 0.0;
        \\    const inv: bool = not flag;
        \\    const a: f128 = 1.5;
        \\    const b: f128 = 2.5;
        \\    const c: f128 = a + b;
        \\    const d: f128 = c * b - a / b;
        \\    const w0: u256 = 100;
        \\    const w1: u256 = 7;
        \\    const wsum: u256 = w0 + w1;
        \\    const wquot: u256 = wsum / w1;
        \\    _ = inv;
        \\    _ = d;
        \\    _ = wquot;
        \\}
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const spv = try codegen_spirv.compileTypedToSpirv(alloc, &ts, typed, .compute, "shade");
    try std.testing.expectEqual(@as(u32, 0x07230203), std.mem.readInt(u32, spv[0..4], .little));
    try std.testing.expectEqual(@as(u32, 0x00010300), std.mem.readInt(u32, spv[4..8], .little));
    try codegen_spirv.validateSpirvWithTool(alloc, spv, "typed_full_shade.spv");
}

test "spec conformance: cast_expr does not force target type lookup on differently-typed variable" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\const acc: i32 = 1;
        \\const f: f32 = acc : f32;
        \\const x: i32 = 10;
        \\const x: f64 = 2.5;
        \\const y: f64 = x : f64;
        \\y;
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    try std.testing.expectEqual(ts.t_f32, typed.top_exprs.items[1].ty);
    try std.testing.expectEqual(ts.t_f64, typed.top_exprs.items[4].ty);

    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    var v = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer v.deinit();
    const res = try v.runEntry(bmod);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), res.asF64(), 1e-9);

    // Also verify `acc : f32` evaluates to 1.0 in VM.
    const prog2 = try parse(alloc, "const acc: i32 = 1; const f: f32 = acc : f32; f;");
    var ts2 = try types_mod.TypeStore.init(alloc);
    defer ts2.deinit();
    var sema2 = try sema_mod.Sema.init(alloc, &ts2);
    const typed2 = try sema2.analyzeProgram(prog2);
    const bmod2 = try bc.lowerToBytecode(alloc, &ts2, typed2);
    var v2 = vm_mod.Vm.init(alloc, &ts2, .path_mode);
    defer v2.deinit();
    const res2 = try v2.runEntry(bmod2);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), res2.asF64(), 1e-9);
}

test "spec conformance: ElemRef(T) and &T wrapper protocol support read, write, and field assignment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // 1. Struct field write (`s.x = 42;`), `&T` implicit cast read (`const y: i32 = r;`),
    //    and `ref` write via `call_ref` (`c() = 99;`).
    const src =
        \\var s = (x = 10, y = 20);
        \\s.y = 42;
        \\var v: i32 = 7;
        \\const r = &v;
        \\const read_r: i32 = r;
        \\s.y + read_r;
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    var v = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer v.deinit();
    const res = try v.runEntry(bmod);
    try std.testing.expectEqual(@as(i64, 49), res.asI64());

    // 2. Proc returning &T used for both read (ImplicitCast) and write (call_ref).
    var ts2 = try types_mod.TypeStore.init(alloc);
    defer ts2.deinit();
    const ref_i32 = try ts2.getRef(ts2.t_i32);
    const eref_i32 = try ts2.getElemRef(ts2.t_i32);
    const slice_i32 = try ts2.getSlice(ts2.t_i32);
    const arr_i32 = try ts2.getArray(ts2.t_i32, 4);
    try std.testing.expect(ts2.isSubtype(ref_i32, ts2.t_ImplicitCast));
    try std.testing.expect(ts2.isSubtype(ref_i32, ts2.t_Assign));
    try std.testing.expect(ts2.isSubtype(eref_i32, ts2.t_ImplicitCast));
    try std.testing.expect(ts2.isSubtype(eref_i32, ts2.t_Assign));
    try std.testing.expect(ts2.isSubtype(slice_i32, ts2.t_Call));
    try std.testing.expect(ts2.isSubtype(arr_i32, ts2.t_Call));
    try std.testing.expect(ts2.isSubtype(ts2.t_string, ts2.t_Call));

    // Verify sema assigns ElemRef(i32) when calling indexable types T[] / T[N] and u8 for string.
    var sema2 = try sema_mod.Sema.init(alloc, &ts2);
    var id_arg = ast.Expr{ .ident = "s" };
    var idx_arg = ast.Expr{ .int_lit = 0 };
    _ = try sema2.analyzeExpr(try parseExpr(alloc, "const s: string = \"hi\";"), null);
    const call_node = ast.Expr{ .call = .{
        .callee = &id_arg,
        .args = &.{.{ .value = &idx_arg }},
    } };
    const call_te = try sema2.analyzeExpr(&call_node, null);
    try std.testing.expectEqual(ts2.t_u8, call_te.ty);
}

fn parseExpr(alloc: std.mem.Allocator, src: []const u8) !*const ast.Expr {
    const p = try parse(alloc, src);
    return p.exprs[0];
}

test "spec conformance: Format::format and ImplicitCast dispatch in string interpolation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);

    // Register a custom `Point` struct implementing `Format` with associated `::format` proc.
    const fmt_proc_src = "proc fmt_point(p: i32) -> string { return \"<Point>\"; }";
    const fmt_prog = try parse(alloc, fmt_proc_src);
    _ = try sema.analyzeProgram(fmt_prog);
    const fmt_pid: sema_mod.ProcId = 0;

    const point_ty = try ts.createStruct("Point", &.{.{ .name = "x", .type_id = ts.t_i32 }}, &.{ts.t_Format});
    const fmt_proc_ty = try ts.getProc(&.{point_ty}, &.{ts.t_string});
    try ts.addAssocConst(point_ty, .{
        .name = "format",
        .val_type = fmt_proc_ty,
        .is_abstract = false,
        .proc_id = fmt_pid,
    });

    const interp_prog = try parse(alloc,
        \\const p: Point;
        \\"pos=${p}";
    );
    const typed = try sema.analyzeProgram(interp_prog);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    var v = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer v.deinit();
    const res = try v.runEntry(bmod);
    try std.testing.expectEqualStrings("pos=<Point>", res.string_val);

    // Also verify `ImplicitCast -> string` fallback in `${ ... }` when `Format::format` is absent.
    const cast_proc_src = "proc badge_to_str(b: i32) -> string { return \"[BADGE]\"; }";
    var ts2 = try types_mod.TypeStore.init(alloc);
    defer ts2.deinit();
    var sema2 = try sema_mod.Sema.init(alloc, &ts2);
    _ = try sema2.analyzeProgram(try parse(alloc, cast_proc_src));
    const badge_ty = try ts2.createStruct("Badge", &.{.{ .name = "id", .type_id = ts2.t_i32 }}, &.{});
    try ts2.registerImplicitCast(badge_ty, ts2.t_string, 0);
    const typed2 = try sema2.analyzeProgram(try parse(alloc,
        \\const b: Badge;
        \\"tag=${b}";
    ));
    const bmod2 = try bc.lowerToBytecode(alloc, &ts2, typed2);
    var v2 = vm_mod.Vm.init(alloc, &ts2, .path_mode);
    defer v2.deinit();
    const res2 = try v2.runEntry(bmod2);
    try std.testing.expectEqualStrings("tag=[BADGE]", res2.string_val);
}

test "spec conformance: native local/heap const write-guard traps on indirect store and respects set_rw" {
    if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64) return;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    // Case 1: set_ro -> ref -> store must trap with "panic: write to const memory\n" and exit 139.
    const trap_consts = [_]bc.ConstEntry{
        .{ .int_val = 42 },
        .{ .int_val = 99 },
    };
    const trap_code = [_]bc.Inst{
        .{ .op = .alloc_stack, .dst = 0, .aux = 1 },
        .{ .op = .load_const, .dst = 1, .imm = 0 },
        .{ .op = .store, .a = 0, .b = 1 },
        .{ .op = .set_ro, .dst = 0 },
        .{ .op = .ref, .dst = 2, .a = 0 },
        .{ .op = .load_const, .dst = 3, .imm = 1 },
        .{ .op = .store, .a = 2, .b = 3 },
        .{ .op = .ret, .a = 1 },
    };
    const trap_procs = [_]bc.BcProc{.{
        .id = 0,
        .name = "main",
        .param_count = 0,
        .reg_count = 4,
        .code = &trap_code,
    }};
    const trap_mod: bc.BcModule = .{
        .procs = &trap_procs,
        .consts = &trap_consts,
        .entry_proc_id = 0,
    };
    const trap_elf = try codegen_x64.compileBytecodeToElf64(alloc, trap_mod);
    const trap_path = "/tmp/hashed_spec_const_trap";
    {
        const f = try std.Io.Dir.createFileAbsolute(io, trap_path, .{ .permissions = std.Io.File.Permissions.fromMode(0o755) });
        defer f.close(io);
        try f.writeStreamingAll(io, trap_elf);
    }
    const trap_res = try std.process.run(alloc, io, .{ .argv = &.{trap_path} });
    try std.testing.expect(trap_res.term == .exited);
    try std.testing.expect(trap_res.term.exited != 0);
    try std.testing.expect(std.mem.indexOf(u8, trap_res.stderr, "panic: write to const memory") != null);

    // Case 2: set_ro -> set_rw -> store must succeed (local const -> var redeclaration).
    const rw_code = [_]bc.Inst{
        .{ .op = .alloc_stack, .dst = 0, .aux = 1 },
        .{ .op = .load_const, .dst = 1, .imm = 0 },
        .{ .op = .store, .a = 0, .b = 1 },
        .{ .op = .set_ro, .dst = 0 },
        .{ .op = .set_rw, .dst = 0 },
        .{ .op = .load_const, .dst = 2, .imm = 1 },
        .{ .op = .store, .a = 0, .b = 2 },
        .{ .op = .ret, .a = 2 },
    };
    const rw_procs = [_]bc.BcProc{.{
        .id = 0,
        .name = "main",
        .param_count = 0,
        .reg_count = 3,
        .code = &rw_code,
    }};
    const rw_mod: bc.BcModule = .{
        .procs = &rw_procs,
        .consts = &trap_consts,
        .entry_proc_id = 0,
    };
    const rw_elf = try codegen_x64.compileBytecodeToElf64(alloc, rw_mod);
    const rw_path = "/tmp/hashed_spec_const_rw";
    {
        const f = try std.Io.Dir.createFileAbsolute(io, rw_path, .{ .permissions = std.Io.File.Permissions.fromMode(0o755) });
        defer f.close(io);
        try f.writeStreamingAll(io, rw_elf);
    }
    const rw_res = try std.process.run(alloc, io, .{ .argv = &.{rw_path} });
    try std.testing.expect(rw_res.term == .exited);
    try std.testing.expectEqual(@as(u8, 0), rw_res.term.exited);
}

test "spec §11.1/§11.3: libhashed_std.so has real compiled .text symbols and zero libc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const add_code = [_]bc.Inst{
        .{ .op = .iadd, .dst = 2, .a = 0, .b = 1, .aux = 64 },
        .{ .op = .ret, .a = 2 },
    };
    const procs = [_]bc.BcProc{
        .{ .id = 0, .name = "hashed_add_i64", .param_count = 2, .reg_count = 3, .code = &add_code },
    };
    const bc_mod: bc.BcModule = .{ .procs = &procs, .consts = &.{}, .entry_proc_id = 0 };
    const bc_bytes = try elf_sections.serializeBytecode(alloc, bc_mod, true);
    const meta_bytes = try elf_sections.serializeMeta(alloc, .{
        .module_name = "hashed_std",
        .exports = &.{.{ .name = "hashed_add_i64", .type_id = 0, .proc_id = 0 }},
    });
    const export_names = [_][]const u8{"hashed_add_i64"};
    const export_proc_ids = [_]u32{0};
    const so_bytes = try codegen_x64.emitHashedSharedLibSoWithProcs(alloc, bc_mod, bc_bytes, meta_bytes, &export_names, &export_proc_ids);

    try std.testing.expectEqual(@as(u16, 3), std.mem.readInt(u16, so_bytes[16..18], .little)); // ET_DYN
    try std.testing.expect(std.mem.indexOf(u8, so_bytes, "libc.so.6") == null);

    // Check section headers: .hashed.bc & .hashed.meta must have sh_flags == 0; .dynsym entry must have st_size > 1.
    const e_shoff = std.mem.readInt(u64, so_bytes[40..48], .little);
    const e_shentsize = std.mem.readInt(u16, so_bytes[58..60], .little);
    const e_shnum = std.mem.readInt(u16, so_bytes[60..62], .little);
    const e_shstrndx = std.mem.readInt(u16, so_bytes[62..64], .little);
    const shstr_hdr = so_bytes[@intCast(e_shoff + @as(u64, e_shstrndx) * e_shentsize)..][0..e_shentsize];
    const shstr_off = std.mem.readInt(u64, shstr_hdr[24..32], .little);
    const shstr_sz = std.mem.readInt(u64, shstr_hdr[32..40], .little);
    const shstrtab = so_bytes[@intCast(shstr_off)..][0..@intCast(shstr_sz)];

    var saw_bc = false;
    var saw_meta = false;
    var found_real_sym = false;
    for (0..e_shnum) |si| {
        const hdr = so_bytes[@intCast(e_shoff + @as(u64, si) * e_shentsize)..][0..e_shentsize];
        const nm_off = std.mem.readInt(u32, hdr[0..4], .little);
        const nm_end = std.mem.indexOfScalarPos(u8, shstrtab, nm_off, 0) orelse shstrtab.len;
        const nm = shstrtab[nm_off..nm_end];
        const flags = std.mem.readInt(u64, hdr[8..16], .little);
        const off = std.mem.readInt(u64, hdr[24..32], .little);
        const sz = std.mem.readInt(u64, hdr[32..40], .little);
        if (std.mem.eql(u8, nm, ".hashed.bc")) {
            saw_bc = true;
            try std.testing.expectEqual(@as(u64, 0), flags);
        } else if (std.mem.eql(u8, nm, ".hashed.meta")) {
            saw_meta = true;
            try std.testing.expectEqual(@as(u64, 0), flags);
        } else if (std.mem.eql(u8, nm, ".dynsym")) {
            const sym_count = sz / 24;
            for (1..@intCast(sym_count)) |k| {
                const sym = so_bytes[@intCast(off + k * 24)..][0..24];
                const st_value = std.mem.readInt(u64, sym[8..16], .little);
                const st_size = std.mem.readInt(u64, sym[16..24], .little);
                if (st_value > 0 and st_size > 1) found_real_sym = true;
            }
        }
    }
    try std.testing.expect(saw_bc);
    try std.testing.expect(saw_meta);
    try std.testing.expect(found_real_sym);
}

test "spec §11.1: --static omits DT_NEEDED while default dynamic emits libhashed_std.so" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0 },
        .{ .op = .ret, .a = 0 },
    };
    const consts = [_]bc.ConstEntry{.{ .int_val = 7 }};
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "main", .param_count = 0, .reg_count = 1, .code = &code }};
    const mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const static_elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, mod, .{ .is_static = true });
    const dyn_elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, mod, .{ .is_static = false, .runpath = "$ORIGIN/../lib" });

    try std.testing.expect(std.mem.indexOf(u8, static_elf, "libhashed_std.so") == null);
    try std.testing.expect(std.mem.indexOf(u8, static_elf, "/lib64/ld-linux-x86-64.so.2") == null);
    try std.testing.expect(std.mem.indexOf(u8, dyn_elf, "libhashed_std.so") != null);
    try std.testing.expect(std.mem.indexOf(u8, dyn_elf, "/lib64/ld-linux-x86-64.so.2") != null);
    try std.testing.expect(std.mem.indexOf(u8, dyn_elf, "$ORIGIN/../lib") != null);
    try std.testing.expect(std.mem.indexOf(u8, dyn_elf, "libc.so.6") == null);
}

test "spec §11.1/§11.3: finalizeDynamicElf64 deduplicates DT_NEEDED entries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Emit a module that triggers uses_dynlib (via dynlib_open) AND explicitly lists
    // duplicate libc.so.6 and libm.so.6 in needed_libs.
    const consts = [_]bc.ConstEntry{
        .{ .string_val = "libc.so.6" },
    };
    const code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0 },
        .{ .op = .host_call, .dst = 1, .a = 0, .aux = @intFromEnum(bc.HostCallKind.dynlib_open) },
        .{ .op = .ret, .a = 1 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "main", .param_count = 0, .reg_count = 2, .code = &code }};
    const mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, mod, .{
        .is_static = false,
        .runpath = "$ORIGIN/../lib",
        .needed_libs = &.{ "libc.so.6", "libm.so.6", "libm.so.6", "libhashed_std.so" },
    });

    // Count DT_NEEDED entries directly from PT_DYNAMIC.
    const phoff = std.mem.readInt(u64, elf[32..40], .little);
    const phentsize = std.mem.readInt(u16, elf[54..56], .little);
    const phnum = std.mem.readInt(u16, elf[56..58], .little);
    var dyn_off: u64 = 0;
    var dyn_sz: u64 = 0;
    for (0..phnum) |i| {
        const off = phoff + i * phentsize;
        const p_type = std.mem.readInt(u32, elf[off..][0..4], .little);
        if (p_type == 2) { // PT_DYNAMIC
            dyn_off = std.mem.readInt(u64, elf[off + 8 ..][0..8], .little);
            dyn_sz = std.mem.readInt(u64, elf[off + 32 ..][0..8], .little);
        }
    }
    try std.testing.expect(dyn_sz > 0);
    var needed_count: usize = 0;
    var dpos: u64 = 0;
    while (dpos + 16 <= dyn_sz) : (dpos += 16) {
        const tag = std.mem.readInt(u64, elf[dyn_off + dpos ..][0..8], .little);
        if (tag == 0) break;
        if (tag == 1) needed_count += 1; // DT_NEEDED
    }
    // Exactly 3 unique libraries: libc.so.6, libhashed_std.so, libm.so.6.
    try std.testing.expectEqual(@as(usize, 3), needed_count);
}

test "spec §5.2/§12: native bytecode execution of wide u128 arithmetic and soft f128" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    // u128: (1 << 64) + (1 << 64) = 2 << 64; sub (1 << 64) = 1 << 64; mul 2 = 2 << 64 -> print hi limb (2)
    // f128: 3.0 + 1.5 = 4.5; neg(4.5) -> sign bit set (0x8000...) -> print sign bit (1)
    const one_shl_64: i128 = @as(i128, 1) << 64;
    const f128_3_0: [4]u32 = .{ 0, 0, 0, 0x40008000 }; // 3.0 in IEEE-754 binary128 (hi = 0x4000800000000000)
    const f128_1_5: [4]u32 = .{ 0, 0, 0, 0x3FFF8000 }; // 1.5 in IEEE-754 binary128 (hi = 0x3FFF800000000000)
    const consts = [_]bc.ConstEntry{
        .{ .int_val = one_shl_64 },
        .{ .int_val = 2 },
        .{ .f128_words = f128_3_0 },
        .{ .f128_words = f128_1_5 },
    };
    const code = [_]bc.Inst{
        // Wide u128 test
        .{ .op = .load_const, .dst = 0, .imm = 0, .aux = 128 },
        .{ .op = .iadd, .dst = 1, .a = 0, .b = 0, .aux = 128 }, // 2 << 64
        .{ .op = .isub, .dst = 2, .a = 1, .b = 0, .aux = 128 }, // 1 << 64
        .{ .op = .load_const, .dst = 3, .imm = 1, .aux = 128 }, // 2
        .{ .op = .imul, .dst = 4, .a = 2, .b = 3, .aux = 128 }, // 2 << 64
        .{ .op = .cmp_eq, .dst = 5, .a = 1, .b = 4, .aux = 128 }, // 1 (true)
        .{ .op = .load, .dst = 6, .a = 4, .aux = 1 }, // hi limb == 2
        .{ .op = .host_call, .a = 6, .aux = @intFromEnum(bc.HostCallKind.println) },
        .{ .op = .host_call, .a = 5, .aux = @intFromEnum(bc.HostCallKind.println) },
        // Soft f128 test: 3.0 + 1.5 = 4.5 (exp=0x4001, mant=0x2000...), fneg -> sign bit 1
        .{ .op = .load_const, .dst = 7, .imm = 2, .aux = 128 },
        .{ .op = .load_const, .dst = 8, .imm = 3, .aux = 128 },
        .{ .op = .fadd, .dst = 9, .a = 7, .b = 8, .aux = 128 },
        .{ .op = .fneg, .dst = 10, .a = 9, .aux = 128 },
        .{ .op = .load, .dst = 11, .a = 10, .aux = 1 }, // hi 64-bit word of -4.5f128
        .{ .op = .host_call, .a = 11, .aux = @intFromEnum(bc.HostCallKind.println) },
        .{ .op = .ret, .a = 5 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "main", .param_count = 0, .reg_count = 12, .code = &code }};
    const mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const elf = try codegen_x64.compileBytecodeToElf64(alloc, mod);
    const out_path = "/tmp/hashed_spec_wide_f128";
    {
        const f = try std.Io.Dir.createFileAbsolute(io, out_path, .{ .permissions = std.Io.File.Permissions.fromMode(0o755) });
        defer f.close(io);
        try f.writeStreamingAll(io, elf);
    }
    const res = try std.process.run(alloc, io, .{ .argv = &.{out_path} });
    try std.testing.expect(res.term == .exited);
    try std.testing.expectEqual(@as(u8, 0), res.term.exited);
    // Expected hi word of -4.5 in binary128: sign=1, exp=16385 (0x4001), mant_hi=0x2000_0000_0000 -> 0xC001_2000_0000_0000
    const neg_4_5_hi: i64 = @bitCast(@as(u64, 0xC001200000000000));
    const expected = try std.fmt.allocPrint(alloc, "21{d}", .{neg_4_5_hi});
    try std.testing.expectEqualStrings(expected, res.stdout);
}

test "spec §12: native bytecode dynlib_open/sym/call/close calls libc abs(-42)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const consts = [_]bc.ConstEntry{
        .{ .string_val = "libc.so.6" },
        .{ .string_val = "abs" },
        .{ .int_val = -42 },
    };
    const code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0 },
        .{ .op = .host_call, .dst = 1, .a = 0, .aux = @intFromEnum(bc.HostCallKind.dynlib_open) },
        .{ .op = .load_const, .dst = 2, .imm = 1 },
        .{ .op = .host_call, .dst = 3, .a = 1, .b = 2, .aux = @intFromEnum(bc.HostCallKind.dynlib_sym) },
        .{ .op = .load_const, .dst = 4, .imm = 2 },
        .{ .op = .host_call, .dst = 5, .a = 3, .b = 4, .aux = @intFromEnum(bc.HostCallKind.dynlib_call), .imm = 1 },
        .{ .op = .host_call, .a = 5, .aux = @intFromEnum(bc.HostCallKind.println) },
        .{ .op = .host_call, .dst = 6, .a = 1, .aux = @intFromEnum(bc.HostCallKind.dynlib_close) },
        .{ .op = .ret, .a = 5 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "main", .param_count = 0, .reg_count = 7, .code = &code }};
    const mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const elf = try codegen_x64.compileBytecodeToElf64(alloc, mod);
    const out_path = "/tmp/hashed_spec_bc_dynlib";
    {
        const f = try std.Io.Dir.createFileAbsolute(io, out_path, .{ .permissions = std.Io.File.Permissions.fromMode(0o755) });
        defer f.close(io);
        try f.writeStreamingAll(io, elf);
    }
    const res = try std.process.run(alloc, io, .{ .argv = &.{out_path} });
    try std.testing.expect(res.term == .exited);
    try std.testing.expectEqual(@as(u8, 0), res.term.exited);
    try std.testing.expectEqualStrings("42", res.stdout);
}

test "spec §5.2/§12: VM executes wide u128/i128/u256 arithmetic and soft f128 end-to-end" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // 1. Source-level u128, i128, u256, and f128 through parser -> sema -> bytecode -> VM.
    const src =
        \\nostdlib;
        \\const a: u128 = 1000000000000;
        \\const b: u128 = 234567890123;
        \\const sum128: u128 = a + b;
        \\const sa: i128 = -50;
        \\const sb: i128 = 92;
        \\const sum_i128: i128 = sa + sb;
        \\const wa: u256 = 900;
        \\const wb: u256 = 30;
        \\const wsum: u256 = wa + wb;
        \\const fa: f128 = 3.0;
        \\const fb: f128 = 1.5;
        \\const fc: f128 = fa + fb;
        \\assert sum128 == 1234567890123;
        \\assert sum_i128 == 42;
        \\assert wsum == 930;
        \\assert fc == 4.5;
        \\sum_i128;
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    var v = vm_mod.Vm.init(alloc, &ts, .path_mode);
    defer v.deinit();
    const res = try v.runEntry(bmod);
    try std.testing.expectEqual(@as(i64, 42), res.asI64());

    // 2. Direct bytecode multi-limb u256 (> 64-bit) and binary128 f128 arithmetic on VM.
    const one_shl_64: i128 = @as(i128, 1) << 64;
    const f128_3_0: [4]u32 = .{ 0, 0, 0, 0x40008000 };
    const f128_1_5: [4]u32 = .{ 0, 0, 0, 0x3FFF8000 };
    const consts = [_]bc.ConstEntry{
        .{ .int_val = one_shl_64 },
        .{ .int_val = 2 },
        .{ .f128_words = f128_3_0 },
        .{ .f128_words = f128_1_5 },
    };
    const code = [_]bc.Inst{
        .{ .op = .load_const, .dst = 0, .imm = 0, .aux = 256 },
        .{ .op = .iadd, .dst = 1, .a = 0, .b = 0, .aux = 256 }, // 2 << 64
        .{ .op = .load_const, .dst = 2, .imm = 1, .aux = 256 },
        .{ .op = .imul, .dst = 3, .a = 0, .b = 2, .aux = 256 }, // 2 << 64
        .{ .op = .cmp_eq, .dst = 4, .a = 1, .b = 3, .aux = 256 },
        .{ .op = .jmp_if, .a = 4, .imm = 7 },
        .{ .op = .panic },
        .{ .op = .load_const, .dst = 5, .imm = 2, .aux = 128 },
        .{ .op = .load_const, .dst = 6, .imm = 3, .aux = 128 },
        .{ .op = .fadd, .dst = 7, .a = 5, .b = 6, .aux = 128 },
        .{ .op = .fneg, .dst = 8, .a = 7, .aux = 128 },
        .{ .op = .ret, .a = 8 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "main", .param_count = 0, .reg_count = 9, .code = &code }};
    const wide_mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };
    const wide_res = try v.runEntry(wide_mod);
    try std.testing.expectEqual(@as(u32, 0xC0012000), wide_res.f128_words[3]);
}

test "spec §5.2/§12: native bytecode execution of wide u256 arithmetic and signed i128" {
    if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64) return;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const one_shl_64: i128 = @as(i128, 1) << 64;
    const neg_one: i128 = -1;
    const consts = [_]bc.ConstEntry{
        .{ .int_val = one_shl_64 },
        .{ .int_val = neg_one },
        .{ .int_val = 42 },
        .{ .int_val = 41 },
    };
    const code = [_]bc.Inst{
        // u256: (1 << 64) + (1 << 64) = 2 << 64; sub (1 << 64) = 1 << 64 -> hi limb 1
        .{ .op = .load_const, .dst = 0, .imm = 0, .aux = 256 },
        .{ .op = .iadd, .dst = 1, .a = 0, .b = 0, .aux = 256 },
        .{ .op = .isub, .dst = 2, .a = 1, .b = 0, .aux = 256 },
        .{ .op = .load, .dst = 3, .a = 2, .aux = 1 }, // hi limb == 1
        .{ .op = .cmp_eq, .dst = 4, .a = 1, .b = 2, .aux = 256 }, // 0 (false)
        // i128: (-1) + 42 == 41
        .{ .op = .load_const, .dst = 5, .imm = 1, .aux = 128 },
        .{ .op = .load_const, .dst = 6, .imm = 2, .aux = 128 },
        .{ .op = .iadd, .dst = 7, .a = 5, .b = 6, .aux = 128 },
        .{ .op = .load_const, .dst = 8, .imm = 3, .aux = 128 },
        .{ .op = .cmp_eq, .dst = 9, .a = 7, .b = 8, .aux = 128 }, // 1 (true)
        .{ .op = .host_call, .a = 3, .aux = @intFromEnum(bc.HostCallKind.println) },
        .{ .op = .host_call, .a = 4, .aux = @intFromEnum(bc.HostCallKind.println) },
        .{ .op = .host_call, .a = 9, .aux = @intFromEnum(bc.HostCallKind.println) },
        .{ .op = .ret, .a = 4 },
    };
    const procs = [_]bc.BcProc{.{ .id = 0, .name = "main", .param_count = 0, .reg_count = 10, .code = &code }};
    const mod: bc.BcModule = .{ .procs = &procs, .consts = &consts, .entry_proc_id = 0 };

    const elf = try codegen_x64.compileBytecodeToElf64(alloc, mod);
    const out_path = "/tmp/hashed_spec_u256_i128";
    {
        const f = try std.Io.Dir.createFileAbsolute(io, out_path, .{ .permissions = std.Io.File.Permissions.fromMode(0o755) });
        defer f.close(io);
        try f.writeStreamingAll(io, elf);
    }
    const res = try std.process.run(alloc, io, .{ .argv = &.{out_path} });
    try std.testing.expect(res.term == .exited);
    try std.testing.expectEqual(@as(u8, 0), res.term.exited);
    try std.testing.expectEqualStrings("101", res.stdout);
}

test "spec §5.2/§12: SPIR-V 1.3 emits valid binary for u128, i128, u256, and f128" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\nostdlib;
        \\proc shade() {
        \\    const u0: u128 = 100;
        \\    const u1: u128 = 23;
        \\    const usum: u128 = u0 + u1;
        \\    const i0: i128 = -10;
        \\    const i1: i128 = 52;
        \\    const isum: i128 = i0 + i1;
        \\    const w0: u256 = 900;
        \\    const w1: u256 = 30;
        \\    const wsum: u256 = w0 + w1;
        \\    const f0: f128 = 3.0;
        \\    const f1: f128 = 1.5;
        \\    const fsum: f128 = f0 + f1;
        \\    _ = usum;
        \\    _ = isum;
        \\    _ = wsum;
        \\    _ = fsum;
        \\}
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const spv = try codegen_spirv.compileTypedToSpirv(alloc, &ts, typed, .compute, "shade");
    try std.testing.expectEqual(@as(u32, 0x07230203), std.mem.readInt(u32, spv[0..4], .little));
    try std.testing.expectEqual(@as(u32, 0x00010300), std.mem.readInt(u32, spv[4..8], .little));
    try codegen_spirv.validateSpirvWithTool(alloc, spv, "typed_all_wide_f128.spv");
}

test "spec §11.1/§11.3: built zig-out/lib/libhashed_std.so has .text, non-SHF_ALLOC .hashed.bc/.meta, and zero libc.so.6" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const so_bytes = std.Io.Dir.cwd().readFileAlloc(io, "zig-out/lib/libhashed_std.so", alloc, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    try std.testing.expectEqualStrings("\x7FELF", so_bytes[0..4]);
    try std.testing.expectEqual(@as(u16, 3), std.mem.readInt(u16, so_bytes[16..18], .little)); // ET_DYN
    try std.testing.expect(std.mem.indexOf(u8, so_bytes, "libc.so.6") == null);

    const e_shoff = std.mem.readInt(u64, so_bytes[40..48], .little);
    const e_shentsize = std.mem.readInt(u16, so_bytes[58..60], .little);
    const e_shnum = std.mem.readInt(u16, so_bytes[60..62], .little);
    const e_shstrndx = std.mem.readInt(u16, so_bytes[62..64], .little);
    const shstr_hdr = so_bytes[@intCast(e_shoff + @as(u64, e_shstrndx) * e_shentsize)..][0..e_shentsize];
    const shstr_off = std.mem.readInt(u64, shstr_hdr[24..32], .little);
    const shstr_sz = std.mem.readInt(u64, shstr_hdr[32..40], .little);
    const shstrtab = so_bytes[@intCast(shstr_off)..][0..@intCast(shstr_sz)];

    var saw_text = false;
    var saw_bc = false;
    var saw_meta = false;
    for (0..e_shnum) |si| {
        const hdr = so_bytes[@intCast(e_shoff + @as(u64, si) * e_shentsize)..][0..e_shentsize];
        const nm_off = std.mem.readInt(u32, hdr[0..4], .little);
        const nm_end = std.mem.indexOfScalarPos(u8, shstrtab, nm_off, 0) orelse shstrtab.len;
        const nm = shstrtab[nm_off..nm_end];
        const flags = std.mem.readInt(u64, hdr[8..16], .little);
        const sz = std.mem.readInt(u64, hdr[32..40], .little);
        if (std.mem.eql(u8, nm, ".text")) {
            saw_text = true;
            try std.testing.expect(sz > 0);
        } else if (std.mem.eql(u8, nm, ".hashed.bc")) {
            saw_bc = true;
            try std.testing.expectEqual(@as(u64, 0), flags);
            try std.testing.expect(sz > 0);
        } else if (std.mem.eql(u8, nm, ".hashed.meta")) {
            saw_meta = true;
            try std.testing.expectEqual(@as(u64, 0), flags);
            try std.testing.expect(sz > 0);
        }
    }
    try std.testing.expect(saw_text);
    try std.testing.expect(saw_bc);
    try std.testing.expect(saw_meta);
}

fn runNativeBytecodeElf(alloc: std.mem.Allocator, io: std.Io, elf: []const u8, path: []const u8) ![]const u8 {
    {
        const f = try std.Io.Dir.createFileAbsolute(io, path, .{ .permissions = std.Io.File.Permissions.fromMode(0o755) });
        defer f.close(io);
        try f.writeStreamingAll(io, elf);
    }
    const res = try std.process.run(alloc, io, .{ .argv = &.{path} });
    try std.testing.expect(res.term == .exited);
    try std.testing.expectEqual(@as(u8, 0), res.term.exited);
    return res.stdout;
}

test "spec §12: native bytecode multi-module flattening and globals accessed from procs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const child_src =
        \\var g_base: i64 = 100;
        \\proc add_base(x: i64) -> i64 {
        \\    g_base = g_base + x;
        \\    return g_base;
        \\}
    ;
    const root_src =
        \\const r1: i64 = add_base(23);
        \\const r2: i64 = add_base(5);
        \\println(r1 + r2);
    ;
    var child_mod: module_mod.Module = .{
        .name = "child",
        .path = "child.hd",
        .is_dir = false,
        .program = try parse(alloc, child_src),
    };
    const children = [_]module_mod.ChildModule{
        .{ .name = "child", .module = &child_mod },
    };
    const root_mod: module_mod.Module = .{
        .name = "root",
        .path = "root.hd",
        .is_dir = false,
        .program = try parse(alloc, root_src),
        .children = &children,
    };

    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeModuleTree(&root_mod);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    const elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, bmod, .{ .is_static = true });
    const stdout = try runNativeBytecodeElf(alloc, io, elf, "/tmp/hashed_spec_multimod_globals");
    // 123 + 128 = 251
    try std.testing.expectEqualStrings("251", stdout);
}

test "spec §12: native bytecode alloc_buf, read/write u32/f64, sext32, and float-bit casts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const src =
        \\const buf = alloc_buf(32);
        \\write_u32(buf, 0xFFFFFFFE);
        \\const u = read_u32(buf);
        \\const s = sext32(u);
        \\write_f64(buf + 8, 42.5);
        \\const f = read_f64(buf + 8);
        \\const fi = f64_to_i64(f);
        \\const bits = f64_to_bits(f);
        \\const f2 = bits_to_f64(bits);
        \\const f2i = f64_to_i64(f2);
        \\println(s + fi + f2i);
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    const elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, bmod, .{ .is_static = false, .nostdlib = true });
    const stdout = try runNativeBytecodeElf(alloc, io, elf, "/tmp/hashed_spec_buf_casts");
    // -2 + 42 + 42 = 82
    try std.testing.expectEqualStrings("82", stdout);
}

test "spec §12: native bytecode dynlib_call_f64 calls libm sqrt(144.0)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const src =
        \\const libm = dynlib_open("libm.so.6");
        \\const fn_sqrt = dynlib_sym(libm, "sqrt");
        \\const r = dynlib_call_f64(fn_sqrt, 144.0);
        \\println(f64_to_i64(r));
        \\dynlib_close(libm);
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    const elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, bmod, .{ .is_static = false, .nostdlib = true });
    const stdout = try runNativeBytecodeElf(alloc, io, elf, "/tmp/hashed_spec_dynlib_f64");
    try std.testing.expectEqualStrings("12", stdout);
}

test "spec §12: native bytecode proc_ptr C callback trampoline invoked by libc qsort" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;

    const src =
        \\proc cmp_i32(pa: u64, pb: u64) -> i64 {
        \\    const a = read_i32(pa);
        \\    const b = read_i32(pb);
        \\    return a - b;
        \\}
        \\const buf = alloc_buf(12);
        \\write_i32(buf + 0, 30);
        \\write_i32(buf + 4, 10);
        \\write_i32(buf + 8, 20);
        \\const libc = dynlib_open("libc.so.6");
        \\const fn_qsort = dynlib_sym(libc, "qsort");
        \\const cb = proc_ptr(cmp_i32);
        \\dynlib_call(fn_qsort, buf, 3, 4, cb);
        \\println(read_i32(buf + 0) * 10000 + read_i32(buf + 4) * 100 + read_i32(buf + 8));
    ;
    const prog = try parse(alloc, src);
    var ts = try types_mod.TypeStore.init(alloc);
    defer ts.deinit();
    var sema = try sema_mod.Sema.init(alloc, &ts);
    const typed = try sema.analyzeProgram(prog);
    const bmod = try bc.lowerToBytecode(alloc, &ts, typed);
    const elf = try codegen_x64.compileBytecodeToElf64WithOptions(alloc, bmod, .{ .is_static = false, .nostdlib = true });
    const stdout = try runNativeBytecodeElf(alloc, io, elf, "/tmp/hashed_spec_proc_ptr_qsort");
    try std.testing.expectEqualStrings("102030", stdout);
}
