const std = @import("std");

pub const CConstField = struct {
    name: []const u8,
    value: CConstVal,
};

pub const CConstVal = union(enum) {
    unit,
    int: i128,
    float: f64,
    bool: bool,
    string: []const u8,
    struct_val: []const CConstField,

    pub fn format(self: CConstVal, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .unit => try w.writeAll("()"),
            .int => |v| try w.print("{d}", .{v}),
            .float => |v| try w.print("{d}", .{v}),
            .bool => |v| try w.writeAll(if (v) "true" else "false"),
            .string => |s| try w.writeAll(s),
            .struct_val => |fields| {
                try w.writeByte('(');
                for (fields, 0..) |f, i| {
                    if (i > 0) try w.writeAll(", ");
                    try w.print("{s} = ", .{f.name});
                    try f.value.format(w);
                }
                try w.writeByte(')');
            },
        }
    }
};

/// C23 header search policy (spec §2.2 & §9.4).
/// Project Mode exposes ONLY ISO/IEC 9899:2024 (C23) standard headers and project-local headers.
pub const HeaderPolicy = enum {
    c23_only,
    host_and_c23,
};

pub const c23_std_headers = [_][]const u8{
    "stddef.h",    "stdint.h",   "stdbool.h", "limits.h",
    "float.h",     "stdarg.h",   "stdbit.h",  "stdckdint.h",
    "string.h",    "stdlib.h",   "stdio.h",   "math.h",
    "ctype.h",     "errno.h",    "inttypes.h","stdalign.h",
    "stdnoreturn.h","uchar.h",   "wchar.h",   "time.h",
    "assert.h",    "complex.h",  "fenv.h",    "iso646.h",
    "locale.h",    "setjmp.h",   "signal.h",  "stdatomic.h",
    "tgmath.h",    "threads.h",  "wctype.h",
};

pub fn isC23StdHeader(name: []const u8) bool {
    for (c23_std_headers) |h| {
        if (std.mem.eql(u8, h, name)) return true;
    }
    return false;
}

pub fn allowIncludeHeader(policy: HeaderPolicy, header_name: []const u8) bool {
    if (policy == .host_and_c23) return true;
    return isC23StdHeader(header_name);
}

pub const CTypeKind = enum {
    void,
    bool,
    char,
    schar,
    uchar,
    short,
    ushort,
    int,
    uint,
    long,
    ulong,
    llong,
    ullong,
    float,
    double,
    pointer,
    array,
    struct_type,
    union_type,
    enum_type,
    nullptr_t,
    named,
};

pub const CType = struct {
    kind: CTypeKind,
    name: []const u8,
    is_const: bool = false,
    is_unsigned: bool = false,
    pointer_depth: usize = 0,
    array_len: ?usize = null,

    pub fn hashedTypeName(self: CType) []const u8 {
        if (self.pointer_depth > 0 and (self.kind == .char or self.kind == .schar or self.kind == .uchar)) {
            return "string";
        }
        if (self.pointer_depth > 0) return "ptr";
        return switch (self.kind) {
            .void => "unit",
            .bool => "bool",
            .char, .schar, .uchar, .short, .ushort, .int, .uint, .long, .ulong, .llong, .ullong, .enum_type => "int",
            .float, .double => "float",
            .nullptr_t => "unit",
            .struct_type, .union_type => self.name,
            .array => "tuple",
            .pointer => "ptr",
            .named => self.name,
        };
    }

    pub fn byteSize(self: CType) usize {
        if (self.pointer_depth > 0) return 8;
        const base: usize = switch (self.kind) {
            .void => 0,
            .bool, .char, .schar, .uchar => 1,
            .short, .ushort => 2,
            .int, .uint, .float, .enum_type => 4,
            .long, .ulong, .llong, .ullong, .double, .nullptr_t => 8,
            .pointer => 8,
            .array, .struct_type, .union_type, .named => 8,
        };
        return if (self.array_len) |n| base * n else base;
    }
};

pub const CField = struct {
    name: []const u8,
    ctype: CType,
};

pub const CAggregate = struct {
    is_union: bool,
    name: []const u8,
    fields: []const CField,
};

pub const CEnumVariant = struct {
    name: []const u8,
    val: i128,
};

pub const CEnum = struct {
    name: []const u8,
    underlying: ?[]const u8 = null, // C23: enum E : uint8_t { ... }
    variants: []const CEnumVariant,
};

pub const CTypedef = struct {
    name: []const u8,
    target: CType,
};

pub const CGlobal = struct {
    name: []const u8,
    ctype: CType,
    is_const: bool,
    is_constexpr: bool,
    val: CConstVal,
};

pub const CFunc = struct {
    name: []const u8,
    return_type: CType,
    params: []const CField,
    has_body: bool,
};

pub const Diagnostic = struct {
    line: usize,
    message: []const u8,
};

pub const CompileResult = struct {
    unit: CUnit,
    diagnostics: []const Diagnostic = &.{},
};

pub const CUnit = struct {
    typedefs: []const CTypedef = &.{},
    structs: []const CAggregate = &.{},
    unions: []const CAggregate = &.{},
    enums: []const CEnum = &.{},
    globals: []const CGlobal = &.{},
    functions: []const CFunc = &.{},

    pub fn dump(self: *const CUnit, w: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.typedefs) |td| {
            try w.print("typedef {s} = {s}\n", .{ td.name, td.target.hashedTypeName() });
        }
        for (self.structs) |s| {
            try w.print("struct {s} {{\n", .{s.name});
            for (s.fields) |f| {
                try w.print("  {s}: {s}\n", .{ f.name, f.ctype.hashedTypeName() });
            }
            try w.writeAll("}\n");
        }
        for (self.unions) |u| {
            try w.print("union {s} {{\n", .{u.name});
            for (u.fields) |f| {
                try w.print("  {s}: {s}\n", .{ f.name, f.ctype.hashedTypeName() });
            }
            try w.writeAll("}\n");
        }
        for (self.enums) |e| {
            try w.print("enum {s}", .{e.name});
            if (e.underlying) |ul| try w.print(" : {s}", .{ul});
            try w.writeAll(" {\n");
            for (e.variants) |v| {
                try w.print("  {s} = {d}\n", .{ v.name, v.val });
            }
            try w.writeAll("}\n");
        }
        for (self.globals) |g| {
            try w.print("global {s}{s}: {s} = ", .{
                if (g.is_constexpr) "constexpr " else if (g.is_const) "const " else "",
                g.name,
                g.ctype.hashedTypeName(),
            });
            try g.val.format(w);
            try w.writeByte('\n');
        }
        for (self.functions) |f| {
            try w.print("func {s}(", .{f.name});
            for (f.params, 0..) |p, i| {
                if (i > 0) try w.writeAll(", ");
                try w.print("{s}: {s}", .{ p.name, p.ctype.hashedTypeName() });
            }
            try w.print(") -> {s}{s}\n", .{
                f.return_type.hashedTypeName(),
                if (f.has_body) " { ... }" else ";",
            });
        }
    }

    /// Converts C types, structs, unions, enums, and globals into a Hashed module struct value.
    pub fn toHashedStruct(self: *const CUnit, allocator: std.mem.Allocator) !CConstVal {
        var fields: std.ArrayListUnmanaged(CConstField) = .empty;

        for (self.typedefs) |td| {
            try fields.append(allocator, .{
                .name = td.name,
                .value = .{ .string = td.target.hashedTypeName() },
            });
        }

        for (self.structs) |s| {
            if (s.name.len == 0) continue;
            const desc = try allocator.alloc(CConstField, s.fields.len);
            for (s.fields, 0..) |f, i| {
                desc[i] = .{ .name = f.name, .value = .{ .string = f.ctype.hashedTypeName() } };
            }
            try fields.append(allocator, .{
                .name = s.name,
                .value = .{ .struct_val = desc },
            });
        }

        for (self.unions) |u| {
            if (u.name.len == 0) continue;
            const desc = try allocator.alloc(CConstField, u.fields.len);
            for (u.fields, 0..) |f, i| {
                desc[i] = .{ .name = f.name, .value = .{ .string = f.ctype.hashedTypeName() } };
            }
            try fields.append(allocator, .{
                .name = u.name,
                .value = .{ .struct_val = desc },
            });
        }

        for (self.enums) |e| {
            for (e.variants) |v| {
                try fields.append(allocator, .{
                    .name = v.name,
                    .value = .{ .int = v.val },
                });
            }
            if (e.name.len > 0) {
                const desc = try allocator.alloc(CConstField, e.variants.len);
                for (e.variants, 0..) |v, i| {
                    desc[i] = .{ .name = v.name, .value = .{ .int = v.val } };
                }
                try fields.append(allocator, .{
                    .name = e.name,
                    .value = .{ .struct_val = desc },
                });
            }
        }

        for (self.globals) |g| {
            try fields.append(allocator, .{
                .name = g.name,
                .value = g.val,
            });
        }

        return .{ .struct_val = try fields.toOwnedSlice(allocator) };
    }
};

// ---------------- C23 Lexer ----------------

const TokTag = enum {
    eof,
    ident,
    int_lit,
    float_lit,
    string_lit,
    char_lit,

    l_brace,
    r_brace,
    l_paren,
    r_paren,
    l_bracket,
    r_bracket,
    semicolon,
    comma,
    colon,
    star,
    eq,
    plus,
    minus,
    slash,
    percent,
    amp,
    pipe,
    caret,
    tilde,
    bang,
    lt,
    gt,
    lt_lt,
    gt_gt,
    dot,
    ellipsis,
};

const Tok = struct {
    tag: TokTag,
    text: []const u8,
    line: usize = 1,
};

const PPState = struct {
    macros: std.StringHashMapUnmanaged([]const u8) = .empty,
    cond_stack: std.ArrayListUnmanaged(bool) = .empty,
    cond_taken: std.ArrayListUnmanaged(bool) = .empty,
    included_stdatomic: bool = false,
    included_stdckdint: bool = false,
    header_policy: HeaderPolicy = .host_and_c23,
    diagnostics: *std.ArrayListUnmanaged(Diagnostic),
};

const max_macro_depth: usize = 32;

fn addDiag(allocator: std.mem.Allocator, diags: *std.ArrayListUnmanaged(Diagnostic), line: usize, comptime fmt: []const u8, args: anytype) !void {
    const msg = try std.fmt.allocPrint(allocator, fmt, args);
    try diags.append(allocator, .{ .line = line, .message = msg });
}

fn isValidC23IdentNonAscii(cp: u21) bool {
    // Allow common Unicode letters used in valid C23 identifiers (Latin-1/Extended,
    // Greek, Cyrillic, CJK, mathematical/combining marks allowed by UAX #31).
    // Reject emoji, pictographs, dingbats, symbols, and non-printable/format control chars
    // such as U+1F477 (👷) or U+1F600..U+1FAFF.
    if (cp >= 0x1F000 and cp <= 0x1FAFF) return false; // emojis, playing cards, pictographs
    if (cp >= 0x2600 and cp <= 0x27BF) return false; // misc symbols & dingbats
    if (cp >= 0x2000 and cp <= 0x206F) return false; // general punctuation & invisible format chars
    if (cp >= 0x2190 and cp <= 0x23FF) return false; // arrows, math operators, misc technical
    if (cp == 0xFEFF or cp == 0xFFFD) return false;
    // Allow Latin Extended, Greek, Cyrillic, Hebrew, Arabic, Devanagari, CJK, Hangul, Hiragana, Katakana, etc.
    if (cp >= 0x00C0 and cp <= 0x024F) return true;
    if (cp >= 0x0370 and cp <= 0x052F) return true;
    if (cp >= 0x0590 and cp <= 0x06FF) return true;
    if (cp >= 0x0900 and cp <= 0x0DFF) return true;
    if (cp >= 0x3040 and cp <= 0x30FF) return true;
    if (cp >= 0x3400 and cp <= 0x9FFF) return true;
    if (cp >= 0xAC00 and cp <= 0xD7AF) return true;
    if (cp >= 0xF900 and cp <= 0xFAFF) return true;
    return false;
}

fn decodeUtf8At(bytes: []const u8, i: usize) ?struct { cp: u21, len: usize } {
    if (i >= bytes.len) return null;
    const seq_len = std.unicode.utf8ByteSequenceLength(bytes[i]) catch return null;
    if (i + seq_len > bytes.len) return null;
    const cp = std.unicode.utf8Decode(bytes[i .. i + seq_len]) catch return null;
    return .{ .cp = cp, .len = seq_len };
}

fn tokenizeC23WithState(
    allocator: std.mem.Allocator,
    source: []const u8,
    pp: *PPState,
    tokens: *std.ArrayListUnmanaged(Tok),
    depth: usize,
    base_line: usize,
) !void {
    if (depth > max_macro_depth) return;

    var i: usize = 0;
    var line: usize = base_line;
    var at_line_start = true;

    while (i < source.len) {
        const c = source[i];

        // Skip whitespace
        if (c == ' ' or c == '\t' or c == '\r') {
            i += 1;
            continue;
        }
        if (c == '\n') {
            i += 1;
            line += 1;
            at_line_start = true;
            continue;
        }

        // Line continuation outside directives
        if (c == '\\' and i + 1 < source.len and source[i + 1] == '\n') {
            i += 2;
            line += 1;
            continue;
        }

        // Line comment //
        if (c == '/' and i + 1 < source.len and source[i + 1] == '/') {
            i += 2;
            while (i < source.len and source[i] != '\n') : (i += 1) {}
            continue;
        }

        // Block comment /* ... */
        if (c == '/' and i + 1 < source.len and source[i + 1] == '*') {
            i += 2;
            while (i + 1 < source.len and !(source[i] == '*' and source[i + 1] == '/')) : (i += 1) {
                if (source[i] == '\n') line += 1;
            }
            if (i + 1 < source.len) i += 2;
            continue;
        }

        // Preprocessor directives at line start (only at top level, not macro expansion)
        if (depth == 0 and at_line_start and c == '#') {
            i += 1;
            const dir_line = line;
            var dir_buf: std.ArrayListUnmanaged(u8) = .empty;
            while (i < source.len) {
                if (source[i] == '\\' and i + 1 < source.len and source[i + 1] == '\n') {
                    i += 2;
                    line += 1;
                    try dir_buf.append(allocator, ' ');
                    continue;
                }
                if (source[i] == '\\' and i + 2 < source.len and source[i + 1] == '\r' and source[i + 2] == '\n') {
                    i += 3;
                    line += 1;
                    try dir_buf.append(allocator, ' ');
                    continue;
                }
                if (source[i] == '\n') break;
                try dir_buf.append(allocator, source[i]);
                i += 1;
            }
            const directive_line = std.mem.trim(u8, dir_buf.items, " \t\r");
            try handlePreprocessor(allocator, directive_line, dir_line, pp);
            continue;
        }
        at_line_start = false;

        // If inside a false #ifdef/#ifndef/#if branch, skip until newline
        if (depth == 0 and !isCondActive(pp.cond_stack.items)) {
            i += 1;
            continue;
        }

        // C23 [[attribute]] syntax: skip attributes cleanly
        if (c == '[' and i + 1 < source.len and source[i + 1] == '[') {
            i += 2;
            var bracket_depth: usize = 2;
            while (i < source.len and bracket_depth > 0) : (i += 1) {
                if (source[i] == '\n') line += 1;
                if (source[i] == '[') {
                    bracket_depth += 1;
                } else if (source[i] == ']') {
                    bracket_depth -= 1;
                }
            }
            continue;
        }

        // String literal
        if (c == '"') {
            i += 1;
            const start = i;
            while (i < source.len and source[i] != '"') : (i += 1) {
                if (source[i] == '\n') line += 1;
                if (source[i] == '\\' and i + 1 < source.len) i += 1;
            }
            const text = source[start..i];
            if (i < source.len) i += 1;
            try tokens.append(allocator, .{ .tag = .string_lit, .text = text, .line = line });
            continue;
        }

        // Char literal
        if (c == '\'') {
            i += 1;
            const start = i;
            while (i < source.len and source[i] != '\'') : (i += 1) {
                if (source[i] == '\n') line += 1;
                if (source[i] == '\\' and i + 1 < source.len) i += 1;
            }
            const text = source[start..i];
            if (i < source.len) i += 1;
            try tokens.append(allocator, .{ .tag = .char_lit, .text = text, .line = line });
            continue;
        }

        // Numbers (supports C23 0b binary, 0x hex, octal, decimal, ' digit separators, wb/uwb, float suffixes)
        if (std.ascii.isDigit(c)) {
            const start = i;
            var is_float = false;
            if (c == '0' and i + 1 < source.len and (source[i + 1] == 'x' or source[i + 1] == 'X' or source[i + 1] == 'b' or source[i + 1] == 'B')) {
                i += 2;
            }
            while (i < source.len) : (i += 1) {
                const d = source[i];
                if (std.ascii.isAlphanumeric(d) or d == '_' or d == '\'') continue;
                if (d == '.') {
                    is_float = true;
                    continue;
                }
                break;
            }
            try tokens.append(allocator, .{
                .tag = if (is_float) .float_lit else .int_lit,
                .text = source[start..i],
                .line = line,
            });
            continue;
        }

        // Check non-ASCII UTF-8 bytes outside strings/comments (C23 N2836 / N2939 UAX #31 identifier validation)
        if (c >= 0x80) {
            if (decodeUtf8At(source, i)) |dec| {
                if (!isValidC23IdentNonAscii(dec.cp)) {
                    try addDiag(allocator, pp.diagnostics, line, "character U+{X} not allowed in an identifier", .{dec.cp});
                }
                i += dec.len;
            } else {
                try addDiag(allocator, pp.diagnostics, line, "invalid UTF-8 byte sequence 0x{X:0>2}", .{c});
                i += 1;
            }
            continue;
        }

        // Identifiers & keywords (with simple object-like macro expansion)
        if (std.ascii.isAlphabetic(c) or c == '_') {
            const start = i;
            while (i < source.len) {
                const ch = source[i];
                if (std.ascii.isAlphanumeric(ch) or ch == '_') {
                    i += 1;
                } else if (ch >= 0x80) {
                    if (decodeUtf8At(source, i)) |dec| {
                        if (!isValidC23IdentNonAscii(dec.cp)) {
                            try addDiag(allocator, pp.diagnostics, line, "character U+{X} not allowed in an identifier", .{dec.cp});
                            break;
                        }
                        i += dec.len;
                    } else {
                        break;
                    }
                } else {
                    break;
                }
            }
            const ident = source[start..i];
            if (pp.macros.get(ident)) |replacement| {
                if (replacement.len > 0) {
                    try tokenizeC23WithState(allocator, replacement, pp, tokens, depth + 1, line);
                }
            } else {
                try tokens.append(allocator, .{ .tag = .ident, .text = ident, .line = line });
            }
            continue;
        }

        // Multi-char operators
        if (c == '.' and i + 2 < source.len and source[i + 1] == '.' and source[i + 2] == '.') {
            try tokens.append(allocator, .{ .tag = .ellipsis, .text = "...", .line = line });
            i += 3;
            continue;
        }
        if (c == '<' and i + 1 < source.len and source[i + 1] == '<') {
            try tokens.append(allocator, .{ .tag = .lt_lt, .text = "<<", .line = line });
            i += 2;
            continue;
        }
        if (c == '>' and i + 1 < source.len and source[i + 1] == '>') {
            try tokens.append(allocator, .{ .tag = .gt_gt, .text = ">>", .line = line });
            i += 2;
            continue;
        }

        const tag: TokTag = switch (c) {
            '{' => .l_brace,
            '}' => .r_brace,
            '(' => .l_paren,
            ')' => .r_paren,
            '[' => .l_bracket,
            ']' => .r_bracket,
            ';' => .semicolon,
            ',' => .comma,
            ':' => .colon,
            '*' => .star,
            '=' => .eq,
            '+' => .plus,
            '-' => .minus,
            '/' => .slash,
            '%' => .percent,
            '&' => .amp,
            '|' => .pipe,
            '^' => .caret,
            '~' => .tilde,
            '!' => .bang,
            '<' => .lt,
            '>' => .gt,
            '.' => .dot,
            else => {
                i += 1;
                continue;
            },
        };
        try tokens.append(allocator, .{ .tag = tag, .text = source[i .. i + 1], .line = line });
        i += 1;
    }

    if (depth == 0) {
        try tokens.append(allocator, .{ .tag = .eof, .text = "", .line = line });
    }
}

fn isCondActive(stack: []const bool) bool {
    for (stack) |b| {
        if (!b) return false;
    }
    return true;
}

fn stripLineComment(line: []const u8) []const u8 {
    if (std.mem.indexOf(u8, line, "//")) |idx| {
        return std.mem.trim(u8, line[0..idx], " \t\r");
    }
    if (std.mem.indexOf(u8, line, "/*")) |idx| {
        return std.mem.trim(u8, line[0..idx], " \t\r");
    }
    return std.mem.trim(u8, line, " \t\r");
}

fn checkVaOptTokenPasting(allocator: std.mem.Allocator, body: []const u8, line: usize, pp: *PPState) !void {
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, body, search, "__VA_OPT__")) |idx| {
        search = idx + "__VA_OPT__".len;
        var j = search;
        while (j < body.len and (body[j] == ' ' or body[j] == '\t')) : (j += 1) {}
        if (j >= body.len or body[j] != '(') continue;
        j += 1;
        while (j < body.len and (body[j] == ' ' or body[j] == '\t')) : (j += 1) {}
        if (j + 1 < body.len and body[j] == '#' and body[j + 1] == '#') {
            try addDiag(allocator, pp.diagnostics, line, "'##' cannot appear at start of __VA_OPT__ argument", .{});
            return;
        }
        // Scan until matching ')' to check for trailing '##'
        var pdepth: usize = 1;
        const inner_start = j;
        while (j < body.len and pdepth > 0) : (j += 1) {
            if (body[j] == '(') pdepth += 1 else if (body[j] == ')') pdepth -= 1;
        }
        if (pdepth == 0 and j > inner_start) {
            const inner = std.mem.trim(u8, body[inner_start .. j - 1], " \t");
            if (std.mem.endsWith(u8, inner, "##")) {
                try addDiag(allocator, pp.diagnostics, line, "'##' cannot appear at end of __VA_OPT__ argument", .{});
                return;
            }
        }
    }
}

fn evalPPExpr(allocator: std.mem.Allocator, raw_expr: []const u8, line: usize, pp: *PPState) !bool {
    const expr = stripLineComment(raw_expr);
    if (expr.len == 0) return false;

    // Check for oversized integer literals in #if expressions (C23 N3035)
    var i: usize = 0;
    while (i < expr.len) {
        if (std.ascii.isDigit(expr[i])) {
            const start = i;
            if (expr[i] == '0' and i + 1 < expr.len and (expr[i + 1] == 'x' or expr[i + 1] == 'X' or expr[i + 1] == 'b' or expr[i + 1] == 'B')) {
                i += 2;
            }
            while (i < expr.len and (std.ascii.isAlphanumeric(expr[i]) or expr[i] == '_' or expr[i] == '\'')) : (i += 1) {}
            const lit = expr[start..i];
            if (parseCIntU128(lit)) |uval| {
                if (uval > std.math.maxInt(u64)) {
                    try addDiag(allocator, pp.diagnostics, line, "integer literal is too large to be represented in any integer type in #if expression", .{});
                }
            } else |_| {
                try addDiag(allocator, pp.diagnostics, line, "integer literal is too large to be represented in any integer type in #if expression", .{});
            }
            continue;
        }
        i += 1;
    }

    if (std.mem.eql(u8, expr, "0")) return false;
    if (std.mem.eql(u8, expr, "1")) return true;
    if (std.mem.startsWith(u8, expr, "__STDC_VERSION__")) {
        // In C23 mode __STDC_VERSION__ is 202311L
        if (std.mem.indexOf(u8, expr, "<=") != null and std.mem.indexOf(u8, expr, "201710") != null) {
            return false;
        }
        if (std.mem.indexOf(u8, expr, ">=") != null and std.mem.indexOf(u8, expr, "202311") != null) {
            return true;
        }
        if (std.mem.indexOf(u8, expr, "<") != null and std.mem.indexOf(u8, expr, "202311") != null) {
            return false;
        }
        return true;
    }
    if (std.mem.startsWith(u8, expr, "defined(") or std.mem.startsWith(u8, expr, "defined ")) {
        const rest = if (std.mem.startsWith(u8, expr, "defined("))
            std.mem.trim(u8, expr["defined(".len..], " \t)")
        else
            std.mem.trim(u8, expr["defined ".len..], " \t");
        return pp.macros.contains(rest);
    }
    if (std.mem.startsWith(u8, expr, "!defined(")) {
        const rest = std.mem.trim(u8, expr["!defined(".len..], " \t)");
        return !pp.macros.contains(rest);
    }
    return false;
}

fn handlePreprocessor(
    allocator: std.mem.Allocator,
    line_raw: []const u8,
    line_num: usize,
    pp: *PPState,
) !void {
    const line = std.mem.trim(u8, line_raw, " \t\r");
    if (std.mem.startsWith(u8, line, "endif")) {
        if (pp.cond_stack.items.len > 0) _ = pp.cond_stack.pop();
        if (pp.cond_taken.items.len > 0) _ = pp.cond_taken.pop();
        return;
    }
    if (std.mem.startsWith(u8, line, "else")) {
        if (pp.cond_stack.items.len > 0 and pp.cond_taken.items.len > 0) {
            const top = &pp.cond_stack.items[pp.cond_stack.items.len - 1];
            const taken = &pp.cond_taken.items[pp.cond_taken.items.len - 1];
            top.* = !taken.*;
            taken.* = true;
        }
        return;
    }
    if (std.mem.startsWith(u8, line, "elif ")) {
        if (pp.cond_stack.items.len > 0 and pp.cond_taken.items.len > 0) {
            const top = &pp.cond_stack.items[pp.cond_stack.items.len - 1];
            const taken = &pp.cond_taken.items[pp.cond_taken.items.len - 1];
            if (taken.*) {
                top.* = false;
            } else {
                const cond = try evalPPExpr(allocator, line[5..], line_num, pp);
                top.* = cond;
                if (cond) taken.* = true;
            }
        }
        return;
    }
    if (std.mem.startsWith(u8, line, "ifdef ")) {
        const name = stripLineComment(line[6..]);
        const active = pp.macros.contains(name);
        try pp.cond_stack.append(allocator, active);
        try pp.cond_taken.append(allocator, active);
        return;
    }
    if (std.mem.startsWith(u8, line, "ifndef ")) {
        const name = stripLineComment(line[7..]);
        const active = !pp.macros.contains(name);
        try pp.cond_stack.append(allocator, active);
        try pp.cond_taken.append(allocator, active);
        return;
    }
    if (std.mem.startsWith(u8, line, "if ") or std.mem.startsWith(u8, line, "if(")) {
        const rest = if (std.mem.startsWith(u8, line, "if ")) line[3..] else line[2..];
        const parent_active = isCondActive(pp.cond_stack.items);
        const active = if (parent_active) try evalPPExpr(allocator, rest, line_num, pp) else false;
        try pp.cond_stack.append(allocator, active);
        try pp.cond_taken.append(allocator, active);
        return;
    }
    if (!isCondActive(pp.cond_stack.items)) return;

    if (std.mem.startsWith(u8, line, "error")) {
        const msg = std.mem.trim(u8, line[5..], " \t");
        try addDiag(allocator, pp.diagnostics, line_num, "#error {s}", .{msg});
        return;
    }
    if (std.mem.startsWith(u8, line, "include")) {
        const rest = std.mem.trim(u8, line[7..], " \t");
        if (rest.len >= 2 and rest[0] == '<') {
            if (std.mem.indexOfScalarPos(u8, rest, 1, '>')) |end| {
                const hname = rest[1..end];
                if (!allowIncludeHeader(pp.header_policy, hname)) {
                    try addDiag(allocator, pp.diagnostics, line_num, "header <{s}> is not permitted in Project Mode (C23 standard headers only)", .{hname});
                }
            }
        }
        if (std.mem.indexOf(u8, line, "stdatomic.h") != null) pp.included_stdatomic = true;
        if (std.mem.indexOf(u8, line, "stdckdint.h") != null) pp.included_stdckdint = true;
        return;
    }
    if (std.mem.startsWith(u8, line, "define ")) {
        const rest = std.mem.trim(u8, line[7..], " \t");
        var sp: usize = 0;
        while (sp < rest.len and rest[sp] != ' ' and rest[sp] != '\t' and rest[sp] != '(') : (sp += 1) {}
        const name = rest[0..sp];
        // Function-like macro: check C23 __VA_OPT__ rules (N3033)
        if (sp < rest.len and rest[sp] == '(') {
            if (std.mem.indexOfScalarPos(u8, rest, sp, ')')) |rparen| {
                const body = std.mem.trim(u8, rest[rparen + 1 ..], " \t");
                try checkVaOptTokenPasting(allocator, body, line_num, pp);
            }
            return;
        }
        const body = stripLineComment(rest[sp..]);
        try pp.macros.put(allocator, name, body);
    }
}

// ---------------- C23 Parser, Constant Evaluator & Semantic Validator ----------------

const IntRange = struct {
    min: i128,
    max: u128,
};

fn intRangeForTypeName(type_name: []const u8) ?IntRange {
    const map = std.StaticStringMap(IntRange).initComptime(.{
        .{ "bool", IntRange{ .min = 0, .max = 1 } },
        .{ "_Bool", IntRange{ .min = 0, .max = 1 } },
        .{ "char", IntRange{ .min = -128, .max = 127 } },
        .{ "signed char", IntRange{ .min = -128, .max = 127 } },
        .{ "unsigned char", IntRange{ .min = 0, .max = 255 } },
        .{ "int8_t", IntRange{ .min = -128, .max = 127 } },
        .{ "uint8_t", IntRange{ .min = 0, .max = 255 } },
        .{ "short", IntRange{ .min = -32768, .max = 32767 } },
        .{ "unsigned short", IntRange{ .min = 0, .max = 65535 } },
        .{ "int16_t", IntRange{ .min = -32768, .max = 32767 } },
        .{ "uint16_t", IntRange{ .min = 0, .max = 65535 } },
        .{ "int", IntRange{ .min = std.math.minInt(i32), .max = std.math.maxInt(i32) } },
        .{ "unsigned int", IntRange{ .min = 0, .max = std.math.maxInt(u32) } },
        .{ "unsigned", IntRange{ .min = 0, .max = std.math.maxInt(u32) } },
        .{ "int32_t", IntRange{ .min = std.math.minInt(i32), .max = std.math.maxInt(i32) } },
        .{ "uint32_t", IntRange{ .min = 0, .max = std.math.maxInt(u32) } },
        .{ "long", IntRange{ .min = std.math.minInt(i64), .max = std.math.maxInt(i64) } },
        .{ "unsigned long", IntRange{ .min = 0, .max = std.math.maxInt(u64) } },
        .{ "int64_t", IntRange{ .min = std.math.minInt(i64), .max = std.math.maxInt(i64) } },
        .{ "uint64_t", IntRange{ .min = 0, .max = std.math.maxInt(u64) } },
        .{ "long long", IntRange{ .min = std.math.minInt(i64), .max = std.math.maxInt(i64) } },
        .{ "unsigned long long", IntRange{ .min = 0, .max = std.math.maxInt(u64) } },
    });
    return map.get(type_name);
}

fn intRangeForCType(ctype: CType) ?IntRange {
    if (ctype.pointer_depth > 0 or ctype.array_len != null) return null;
    if (ctype.is_unsigned) {
        return switch (ctype.kind) {
            .char, .uchar => .{ .min = 0, .max = 255 },
            .short, .ushort => .{ .min = 0, .max = 65535 },
            .int, .uint => .{ .min = 0, .max = std.math.maxInt(u32) },
            .long, .ulong, .llong, .ullong => .{ .min = 0, .max = std.math.maxInt(u64) },
            else => null,
        };
    }
    return switch (ctype.kind) {
        .bool => .{ .min = 0, .max = 1 },
        .char, .schar => .{ .min = -128, .max = 127 },
        .uchar => .{ .min = 0, .max = 255 },
        .short => .{ .min = -32768, .max = 32767 },
        .ushort => .{ .min = 0, .max = 65535 },
        .int => .{ .min = std.math.minInt(i32), .max = std.math.maxInt(i32) },
        .uint => .{ .min = 0, .max = std.math.maxInt(u32) },
        .long, .llong => .{ .min = std.math.minInt(i64), .max = std.math.maxInt(i64) },
        .ulong, .ullong => .{ .min = 0, .max = std.math.maxInt(u64) },
        else => null,
    };
}

fn valueFitsInRange(v: i128, range: IntRange) bool {
    if (v < range.min) return false;
    if (v >= 0 and @as(u128, @intCast(v)) > range.max) return false;
    return true;
}

const max_c23_array_elems: u128 = 0x1FFF_FFFF_FFFF_FFFF;

const CParser = struct {
    allocator: std.mem.Allocator,
    tokens: []const Tok,
    pos: usize = 0,
    typedefs: std.ArrayListUnmanaged(CTypedef) = .empty,
    array_typedefs: std.StringHashMapUnmanaged(void) = .empty,
    structs: std.ArrayListUnmanaged(CAggregate) = .empty,
    unions: std.ArrayListUnmanaged(CAggregate) = .empty,
    enums: std.ArrayListUnmanaged(CEnum) = .empty,
    globals: std.ArrayListUnmanaged(CGlobal) = .empty,
    functions: std.ArrayListUnmanaged(CFunc) = .empty,
    const_env: std.StringHashMapUnmanaged(CConstVal) = .empty,
    diagnostics: *std.ArrayListUnmanaged(Diagnostic),
    included_stdatomic: bool = false,

    fn peek(self: *const CParser) Tok {
        if (self.pos >= self.tokens.len) return .{ .tag = .eof, .text = "", .line = 1 };
        return self.tokens[self.pos];
    }

    fn advance(self: *CParser) Tok {
        const t = self.peek();
        if (self.pos < self.tokens.len) self.pos += 1;
        return t;
    }

    fn diag(self: *CParser, line: usize, comptime fmt: []const u8, args: anytype) !void {
        try addDiag(self.allocator, self.diagnostics, line, fmt, args);
    }

    fn parseAll(self: *CParser) !CUnit {
        while (self.peek().tag != .eof) {
            const start_pos = self.pos;
            const tok = self.peek();
            if (tok.tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            if (tok.tag == .ident and std.mem.eql(u8, tok.text, "typedef")) {
                try self.parseTypedef();
            } else {
                try self.parseDeclaration();
            }
            // Guarantee forward progress on any malformed input
            if (self.pos == start_pos and self.peek().tag != .eof) {
                _ = self.advance();
            }
        }
        return .{
            .typedefs = try self.typedefs.toOwnedSlice(self.allocator),
            .structs = try self.structs.toOwnedSlice(self.allocator),
            .unions = try self.unions.toOwnedSlice(self.allocator),
            .enums = try self.enums.toOwnedSlice(self.allocator),
            .globals = try self.globals.toOwnedSlice(self.allocator),
            .functions = try self.functions.toOwnedSlice(self.allocator),
        };
    }

    fn parseTypedef(self: *CParser) !void {
        _ = self.advance(); // 'typedef'
        const base_type = try self.parseTypeSpec();
        if (self.peek().tag == .ident) {
            const alias_name = self.advance().text;
            try self.typedefs.append(self.allocator, .{ .name = alias_name, .target = base_type });
            if (self.peek().tag == .l_bracket) {
                try self.array_typedefs.put(self.allocator, alias_name, {});
            }
            // If typedef wraps an anonymous struct/union/enum, record name on the last aggregate.
            if (base_type.kind == .struct_type and self.structs.items.len > 0 and self.structs.items[self.structs.items.len - 1].name.len == 0) {
                self.structs.items[self.structs.items.len - 1].name = alias_name;
            } else if (base_type.kind == .union_type and self.unions.items.len > 0 and self.unions.items[self.unions.items.len - 1].name.len == 0) {
                self.unions.items[self.unions.items.len - 1].name = alias_name;
            } else if (base_type.kind == .enum_type and self.enums.items.len > 0 and self.enums.items[self.enums.items.len - 1].name.len == 0) {
                self.enums.items[self.enums.items.len - 1].name = alias_name;
            }
        }
        self.skipToSemicolon();
    }

    fn parseDeclaration(self: *CParser) !void {
        var is_constexpr = false;
        var is_const = false;
        var is_auto = false;
        var is_atomic = false;

        while (self.peek().tag == .ident) {
            const w = self.peek().text;
            if (std.mem.eql(u8, w, "static") or std.mem.eql(u8, w, "extern") or
                std.mem.eql(u8, w, "inline") or std.mem.eql(u8, w, "volatile") or
                std.mem.eql(u8, w, "register") or std.mem.eql(u8, w, "thread_local") or
                std.mem.eql(u8, w, "_Thread_local") or std.mem.eql(u8, w, "restrict"))
            {
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "alignas") or std.mem.eql(u8, w, "_Alignas")) {
                _ = self.advance();
                if (self.peek().tag == .l_paren) self.skipBalancedParens();
            } else if (std.mem.eql(u8, w, "_Atomic")) {
                is_atomic = true;
                _ = self.advance();
                if (self.peek().tag == .l_paren) {
                    _ = self.advance();
                    if (self.peek().tag == .ident and self.array_typedefs.contains(self.peek().text)) {
                        try self.diag(self.peek().line, "_Atomic cannot be applied to array type '{s}'", .{self.peek().text});
                    }
                    while (self.peek().tag != .r_paren and self.peek().tag != .eof) _ = self.advance();
                    if (self.peek().tag == .r_paren) _ = self.advance();
                }
            } else if (std.mem.eql(u8, w, "constexpr")) {
                is_constexpr = true;
                is_const = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "const")) {
                is_const = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "auto")) {
                is_auto = true;
                _ = self.advance();
            } else {
                break;
            }
        }

        if (is_atomic and self.peek().tag == .ident and self.array_typedefs.contains(self.peek().text)) {
            try self.diag(self.peek().line, "_Atomic cannot be applied to array type '{s}'", .{self.peek().text});
        }

        var ctype = try self.parseTypeSpec();
        if (is_const) ctype.is_const = true;

        // Standalone struct/union/enum declaration ending with `;`
        if (self.peek().tag == .semicolon) {
            _ = self.advance();
            return;
        }

        // Pointer stars on declarator
        while (self.peek().tag == .star) {
            _ = self.advance();
            ctype.pointer_depth += 1;
        }

        // C23 N2930: typeof_unqual / typeof must be followed by '('
        if (is_auto and self.peek().tag != .ident) {
            try self.diag(self.peek().line, "expected identifier in 'auto' declaration", .{});
            self.skipToSemicolon();
            return;
        }

        if (self.peek().tag != .ident) {
            self.skipToSemicolon();
            return;
        }
        const name_tok = self.advance();
        const name = name_tok.text;

        // C23 N2930: `int typeof_unqual;` is an error because typeof_unqual is a keyword
        if (std.mem.eql(u8, name, "typeof_unqual") and self.peek().tag != .l_paren) {
            try self.diag(name_tok.line, "expected '(' after 'typeof_unqual'", .{});
            self.skipToSemicolon();
            return;
        }

        // Function declaration / definition
        if (self.peek().tag == .l_paren) {
            const params = try self.parseFuncParams();
            var has_body = false;
            if (self.peek().tag == .l_brace) {
                has_body = true;
                try self.scanFunctionBody(params);
            } else if (self.peek().tag == .semicolon) {
                _ = self.advance();
            }
            try self.functions.append(self.allocator, .{
                .name = name,
                .return_type = ctype,
                .params = params,
                .has_body = has_body,
            });
            return;
        }

        // Optional array suffix [N]
        if (self.peek().tag == .l_bracket) {
            _ = self.advance();
            if (self.peek().tag == .int_lit) {
                const len_tok = self.advance();
                if (parseCIntU128(len_tok.text)) |uval| {
                    if (uval > max_c23_array_elems) {
                        try self.diag(len_tok.line, "array is too large ({d} elements)", .{uval});
                    } else {
                        ctype.array_len = @intCast(uval);
                    }
                } else |_| {
                    try self.diag(len_tok.line, "array size is too large to represent", .{});
                }
            }
            while (self.peek().tag != .r_bracket and self.peek().tag != .eof) _ = self.advance();
            if (self.peek().tag == .r_bracket) _ = self.advance();
        }

        // Optional initializer
        var init_val: CConstVal = defaultValueFor(ctype);
        if (self.peek().tag == .eq) {
            _ = self.advance();
            if (is_auto and self.peek().tag == .l_brace) {
                try self.diag(self.peek().line, "cannot use 'auto' with initializer list in C", .{});
            }
            if (self.peek().tag == .ident and std.mem.eql(u8, self.peek().text, "ATOMIC_VAR_INIT") and self.included_stdatomic) {
                try self.diag(self.peek().line, "use of undeclared identifier 'ATOMIC_VAR_INIT' (removed in C23)", .{});
            }
            init_val = try self.parseConstExpr();
            // C23 N3018: constexpr integer representability check
            if (is_constexpr and init_val == .int) {
                if (intRangeForCType(ctype)) |range| {
                    if (!valueFitsInRange(init_val.int, range)) {
                        try self.diag(name_tok.line, "constexpr initializer evaluates to {d} which is not exactly representable in type '{s}'", .{ init_val.int, ctype.name });
                    }
                }
            }
        } else if (is_auto) {
            try self.diag(name_tok.line, "'auto' declaration requires an initializer", .{});
        }

        self.skipToSemicolon();

        try self.globals.append(self.allocator, .{
            .name = name,
            .ctype = ctype,
            .is_const = is_const,
            .is_constexpr = is_constexpr,
            .val = init_val,
        });
        try self.const_env.put(self.allocator, name, init_val);
    }

    fn parseTypeSpec(self: *CParser) error{OutOfMemory}!CType {
        var is_const = false;
        var is_unsigned = false;
        var kind: CTypeKind = .int;
        var name: []const u8 = "int";
        var saw_spec = false;

        while (self.peek().tag == .ident) {
            const tok = self.peek();
            const w = tok.text;
            if (std.mem.eql(u8, w, "const")) {
                is_const = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "alignas") or std.mem.eql(u8, w, "_Alignas")) {
                _ = self.advance();
                if (self.peek().tag == .l_paren) self.skipBalancedParens();
            } else if (std.mem.eql(u8, w, "unsigned")) {
                is_unsigned = true;
                saw_spec = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "signed")) {
                saw_spec = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "typeof") or std.mem.eql(u8, w, "typeof_unqual")) {
                _ = self.advance();
                if (self.peek().tag != .l_paren) {
                    try self.diag(tok.line, "expected '(' after '{s}'", .{w});
                } else {
                    self.skipBalancedParens();
                }
                kind = .named;
                name = w;
                saw_spec = true;
                break;
            } else if (std.mem.eql(u8, w, "struct") or std.mem.eql(u8, w, "union")) {
                const is_union = std.mem.eql(u8, w, "union");
                _ = self.advance();
                var saw_alignas = false;
                while (self.peek().tag == .ident and (std.mem.eql(u8, self.peek().text, "alignas") or std.mem.eql(u8, self.peek().text, "_Alignas"))) {
                    saw_alignas = true;
                    _ = self.advance();
                    if (self.peek().tag == .l_paren) self.skipBalancedParens();
                }
                var agg_name: []const u8 = "";
                if (self.peek().tag == .ident) {
                    agg_name = self.advance().text;
                }
                if (saw_alignas) {
                    // C23 N2934: alignas / _Alignas is not permitted between struct/union and tag name
                    try self.diag(tok.line, "alignment specifier not permitted here on '{s} {s}'", .{ w, agg_name });
                }
                if (self.peek().tag == .l_brace) {
                    const fields = try self.parseAggregateFields();
                    if (agg_name.len > 0) {
                        const list = if (is_union) self.unions.items else self.structs.items;
                        for (list) |existing| {
                            if (std.mem.eql(u8, existing.name, agg_name)) {
                                if (!aggregatesCompatible(existing.fields, fields)) {
                                    try self.diag(tok.line, "type '{s} {s}' has incompatible definitions", .{ w, agg_name });
                                }
                                break;
                            }
                        }
                    }
                    if (is_union) {
                        try self.unions.append(self.allocator, .{ .is_union = true, .name = agg_name, .fields = fields });
                    } else {
                        try self.structs.append(self.allocator, .{ .is_union = false, .name = agg_name, .fields = fields });
                    }
                }
                kind = if (is_union) .union_type else .struct_type;
                name = agg_name;
                saw_spec = true;
                break;
            } else if (std.mem.eql(u8, w, "enum")) {
                _ = self.advance();
                var enum_name: []const u8 = "";
                if (self.peek().tag == .ident) {
                    enum_name = self.advance().text;
                }
                var underlying: ?[]const u8 = null;
                if (self.peek().tag == .colon) {
                    _ = self.advance();
                    underlying = try self.parseUnderlyingTypeName();
                }
                if (enum_name.len > 0) {
                    for (self.enums.items) |existing| {
                        if (std.mem.eql(u8, existing.name, enum_name)) {
                            if (existing.underlying) |old_u| {
                                if (underlying) |new_u| {
                                    if (!std.mem.eql(u8, old_u, new_u)) {
                                        try self.diag(tok.line, "enumeration redeclared with different underlying type '{s}' (was '{s}')", .{ new_u, old_u });
                                    }
                                }
                            } else if (underlying != null) {
                                try self.diag(tok.line, "enumeration previously declared with nonfixed underlying type", .{});
                            }
                            break;
                        }
                    }
                }
                if (self.peek().tag == .l_brace) {
                    const variants = try self.parseEnumVariants(underlying);
                    try self.enums.append(self.allocator, .{
                        .name = enum_name,
                        .underlying = underlying,
                        .variants = variants,
                    });
                } else {
                    if (enum_name.len > 0) {
                        try self.enums.append(self.allocator, .{
                            .name = enum_name,
                            .underlying = underlying,
                            .variants = &.{},
                        });
                    }
                    // C23 N3030: non-defining enum with fixed underlying type must be standalone (followed by ';')
                    if (underlying != null and self.peek().tag != .semicolon) {
                        try self.diag(tok.line, "non-defining declaration of enumeration with a fixed underlying type is only permitted as a standalone declaration", .{});
                    }
                }
                kind = .enum_type;
                name = enum_name;
                saw_spec = true;
                break;
            } else if (mapBuiltinType(w)) |mapped| {
                kind = mapped;
                name = w;
                saw_spec = true;
                _ = self.advance();
            } else if (!saw_spec) {
                kind = .named;
                name = self.advance().text;
                saw_spec = true;
                break;
            } else {
                break;
            }
        }

        var ctype: CType = .{
            .kind = kind,
            .name = name,
            .is_const = is_const,
            .is_unsigned = is_unsigned,
        };
        while (self.peek().tag == .star) {
            _ = self.advance();
            ctype.pointer_depth += 1;
        }
        return ctype;
    }

    fn parseUnderlyingTypeName(self: *CParser) ![]const u8 {
        var parts: std.ArrayListUnmanaged(u8) = .empty;
        while (self.peek().tag == .ident) {
            const w = self.peek().text;
            if (std.mem.eql(u8, w, "const") or std.mem.eql(u8, w, "volatile")) {
                // C23 N3030: qualifiers on enum underlying type are stripped
                _ = self.advance();
                continue;
            }
            if (std.mem.eql(u8, w, "_Atomic")) {
                // C23 N3030: _Atomic is stripped from enum underlying type
                _ = self.advance();
                if (self.peek().tag == .l_paren) {
                    _ = self.advance(); // '('
                    const inner = try self.parseUnderlyingTypeName();
                    if (parts.items.len > 0 and inner.len > 0) try parts.append(self.allocator, ' ');
                    try parts.appendSlice(self.allocator, inner);
                    if (self.peek().tag == .r_paren) _ = self.advance();
                }
                continue;
            }
            if (std.mem.eql(u8, w, "unsigned") or std.mem.eql(u8, w, "signed") or
                std.mem.eql(u8, w, "long") or std.mem.eql(u8, w, "short") or
                std.mem.eql(u8, w, "int") or std.mem.eql(u8, w, "char") or
                std.mem.eql(u8, w, "bool") or std.mem.eql(u8, w, "_Bool") or
                std.mem.startsWith(u8, w, "int") or std.mem.startsWith(u8, w, "uint"))
            {
                if (parts.items.len > 0) try parts.append(self.allocator, ' ');
                try parts.appendSlice(self.allocator, w);
                _ = self.advance();
            } else {
                break;
            }
        }
        return try parts.toOwnedSlice(self.allocator);
    }

    fn parseAggregateFields(self: *CParser) error{OutOfMemory}![]const CField {
        _ = self.advance(); // '{'
        var fields: std.ArrayListUnmanaged(CField) = .empty;
        while (self.peek().tag != .r_brace and self.peek().tag != .eof) {
            const loop_start = self.pos;
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            const base_ftype = try self.parseTypeSpec();
            while (self.peek().tag != .semicolon and self.peek().tag != .r_brace and self.peek().tag != .eof) {
                var ftype = base_ftype;
                while (self.peek().tag == .star) {
                    _ = self.advance();
                    ftype.pointer_depth += 1;
                }
                if (self.peek().tag == .ident) {
                    const fname = self.advance().text;
                    // C23 N2934: alignas / _Alignas after member declarator is invalid
                    if (self.peek().tag == .ident and (std.mem.eql(u8, self.peek().text, "alignas") or std.mem.eql(u8, self.peek().text, "_Alignas"))) {
                        try self.diag(self.peek().line, "expected ';' at end of declaration list (misplaced '{s}')", .{self.peek().text});
                    }
                    if (self.peek().tag == .l_bracket) {
                        _ = self.advance();
                        if (self.peek().tag == .int_lit) {
                            const len_val = parseCInt(self.advance().text) catch 0;
                            if (len_val >= 0) ftype.array_len = @intCast(len_val);
                        }
                        while (self.peek().tag != .r_bracket and self.peek().tag != .eof) _ = self.advance();
                        if (self.peek().tag == .r_bracket) _ = self.advance();
                    }
                    try fields.append(self.allocator, .{ .name = fname, .ctype = ftype });
                }
                if (self.peek().tag == .comma) {
                    _ = self.advance();
                    continue;
                }
                break;
            }
            self.skipToSemicolon();
            if (self.pos == loop_start and self.peek().tag != .eof) {
                _ = self.advance();
            }
        }
        if (self.peek().tag == .r_brace) _ = self.advance();
        return try fields.toOwnedSlice(self.allocator);
    }

    fn parseEnumVariants(self: *CParser, underlying: ?[]const u8) ![]const CEnumVariant {
        _ = self.advance(); // '{'
        var variants: std.ArrayListUnmanaged(CEnumVariant) = .empty;
        var next_val: i128 = 0;
        const range = if (underlying) |ul| intRangeForTypeName(ul) else null;
        while (self.peek().tag != .r_brace and self.peek().tag != .eof) {
            if (self.peek().tag != .ident) {
                _ = self.advance();
                continue;
            }
            const vtok = self.advance();
            const vname = vtok.text;
            if (self.peek().tag == .eq) {
                _ = self.advance();
                const ev = try self.parseConstExpr();
                if (ev == .int) next_val = ev.int;
            }
            if (range) |r| {
                if (!valueFitsInRange(next_val, r)) {
                    try self.diag(vtok.line, "enumerator value {d} is not representable in the underlying type '{s}'", .{ next_val, underlying.? });
                }
            }
            try variants.append(self.allocator, .{ .name = vname, .val = next_val });
            try self.const_env.put(self.allocator, vname, .{ .int = next_val });
            next_val += 1;
            if (self.peek().tag == .comma) _ = self.advance();
        }
        if (self.peek().tag == .r_brace) _ = self.advance();
        return try variants.toOwnedSlice(self.allocator);
    }

    fn parseFuncParams(self: *CParser) ![]const CField {
        _ = self.advance(); // '('
        var params: std.ArrayListUnmanaged(CField) = .empty;
        while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
            const loop_start = self.pos;
            if (self.peek().tag == .ellipsis) {
                _ = self.advance();
                break;
            }
            var ptype = try self.parseTypeSpec();
            if (ptype.kind == .void and ptype.pointer_depth == 0 and self.peek().tag == .r_paren) {
                break;
            }
            while (self.peek().tag == .star) {
                _ = self.advance();
                ptype.pointer_depth += 1;
            }
            var pname: []const u8 = "_";
            if (self.peek().tag == .ident) {
                pname = self.advance().text;
            }
            // Skip array/function-pointer parameter suffixes cleanly with guaranteed progress
            while (self.peek().tag == .l_bracket or self.peek().tag == .l_paren) {
                if (self.peek().tag == .l_bracket) {
                    self.skipBalancedBrackets();
                } else {
                    self.skipBalancedParens();
                }
            }
            try params.append(self.allocator, .{ .name = pname, .ctype = ptype });
            if (self.peek().tag == .comma) _ = self.advance();
            if (self.pos == loop_start and self.peek().tag != .eof) {
                _ = self.advance();
            }
        }
        if (self.peek().tag == .r_paren) _ = self.advance();
        return try params.toOwnedSlice(self.allocator);
    }

    fn scanFunctionBody(self: *CParser, params: []const CField) !void {
        if (self.peek().tag != .l_brace) return;
        var locals: std.StringHashMapUnmanaged(CType) = .empty;
        var local_array_typedefs: std.StringHashMapUnmanaged(void) = .empty;
        var local_structs: std.ArrayListUnmanaged(CAggregate) = .empty;
        var local_unions: std.ArrayListUnmanaged(CAggregate) = .empty;
        for (params) |p| {
            try locals.put(self.allocator, p.name, p.ctype);
        }

        var depth: usize = 0;
        while (self.peek().tag != .eof) {
            const t = self.advance();
            if (t.tag == .l_brace) {
                depth += 1;
                continue;
            }
            if (t.tag == .r_brace) {
                if (depth > 0) depth -= 1;
                if (depth == 0) break;
                continue;
            }
            if (t.tag == .ident) {
                if (std.mem.eql(u8, t.text, "typedef")) {
                    // Track local array typedefs for _Atomic array check (N2607)
                    _ = try self.parseTypeSpec();
                    if (self.peek().tag == .ident) {
                        const alias = self.advance().text;
                        if (self.peek().tag == .l_bracket) {
                            try local_array_typedefs.put(self.allocator, alias, {});
                        }
                    }
                    self.skipToSemicolon();
                } else if (std.mem.eql(u8, t.text, "struct") or std.mem.eql(u8, t.text, "union")) {
                    const is_union = std.mem.eql(u8, t.text, "union");
                    var saw_alignas = false;
                    while (self.peek().tag == .ident and (std.mem.eql(u8, self.peek().text, "alignas") or std.mem.eql(u8, self.peek().text, "_Alignas"))) {
                        saw_alignas = true;
                        _ = self.advance();
                        if (self.peek().tag == .l_paren) self.skipBalancedParens();
                    }
                    var agg_name: []const u8 = "";
                    if (self.peek().tag == .ident) {
                        agg_name = self.advance().text;
                    }
                    if (self.peek().tag == .l_brace) {
                        const fields = try self.parseAggregateFields();
                        if (agg_name.len > 0) {
                            const list = if (is_union) local_unions.items else local_structs.items;
                            for (list) |existing| {
                                if (std.mem.eql(u8, existing.name, agg_name)) {
                                    if (!aggregatesCompatible(existing.fields, fields)) {
                                        try self.diag(t.line, "type '{s} {s}' has incompatible definitions", .{ t.text, agg_name });
                                    }
                                    break;
                                }
                            }
                        }
                        if (is_union) {
                            try local_unions.append(self.allocator, .{ .is_union = true, .name = agg_name, .fields = fields });
                        } else {
                            try local_structs.append(self.allocator, .{ .is_union = false, .name = agg_name, .fields = fields });
                        }
                    } else if (saw_alignas) {
                        try self.diag(t.line, "alignment specifier not permitted on forward declaration of '{s} {s}'", .{ t.text, agg_name });
                    }
                } else if (std.mem.eql(u8, t.text, "constexpr")) {
                    // C23 N3018: check local constexpr integer representability
                    const ctype = try self.parseTypeSpec();
                    if (self.peek().tag == .ident) {
                        const vtok = self.advance();
                        if (self.peek().tag == .eq) {
                            _ = self.advance();
                            const init_val = try self.parseConstExpr();
                            if (init_val == .int) {
                                if (intRangeForCType(ctype)) |range| {
                                    if (!valueFitsInRange(init_val.int, range)) {
                                        try self.diag(vtok.line, "constexpr initializer evaluates to {d} which is not exactly representable in type '{s}'", .{ init_val.int, ctype.name });
                                    }
                                }
                            }
                        }
                    }
                } else if (std.mem.eql(u8, t.text, "typeof_unqual") and self.peek().tag != .l_paren) {
                    try self.diag(t.line, "expected '(' after 'typeof_unqual'", .{});
                } else if (std.mem.eql(u8, t.text, "ATOMIC_VAR_INIT") and self.included_stdatomic) {
                    try self.diag(t.line, "use of undeclared identifier 'ATOMIC_VAR_INIT' (removed in C23)", .{});
                } else if (std.mem.eql(u8, t.text, "_Atomic")) {
                    if (self.peek().tag == .ident and (self.array_typedefs.contains(self.peek().text) or local_array_typedefs.contains(self.peek().text))) {
                        try self.diag(self.peek().line, "_Atomic cannot be applied to array type '{s}'", .{self.peek().text});
                    } else if (self.peek().tag == .l_paren and self.pos + 1 < self.tokens.len) {
                        const inner = self.tokens[self.pos + 1];
                        if (inner.tag == .ident and (self.array_typedefs.contains(inner.text) or local_array_typedefs.contains(inner.text))) {
                            try self.diag(inner.line, "_Atomic cannot be applied to array type '{s}'", .{inner.text});
                        }
                    }
                } else if (std.mem.eql(u8, t.text, "ckd_add") or std.mem.eql(u8, t.text, "ckd_sub") or std.mem.eql(u8, t.text, "ckd_mul")) {
                    // C23 N2683: validate checked integer operation arguments
                    if (self.peek().tag == .l_paren) {
                        _ = self.advance(); // '('
                        var arg_idx: usize = 0;
                        while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
                            const at = self.advance();
                            if (at.tag == .comma) {
                                arg_idx += 1;
                                continue;
                            }
                            if (at.tag == .ident) {
                                if (locals.get(at.text)) |lt| {
                                    if (arg_idx >= 1 and (lt.kind == .char or lt.kind == .bool or lt.kind == .enum_type)) {
                                        try self.diag(at.line, "operand argument to checked integer operation must be an integer type other than plain 'char', 'bool', or enum", .{});
                                    }
                                }
                            }
                        }
                        if (self.peek().tag == .r_paren) _ = self.advance();
                    }
                } else if (mapBuiltinType(t.text)) |bk| {
                    // Track simple local variable declarations for ckd_* validation
                    if (self.peek().tag == .ident) {
                        const vname = self.peek().text;
                        try locals.put(self.allocator, vname, .{ .kind = bk, .name = t.text });
                    }
                }
            }
        }
    }

    fn parseConstExpr(self: *CParser) error{OutOfMemory}!CConstVal {
        return self.parseConstAdd();
    }

    fn parseConstAdd(self: *CParser) error{OutOfMemory}!CConstVal {
        var left = try self.parseConstMul();
        while (self.peek().tag == .plus or self.peek().tag == .minus or
            self.peek().tag == .pipe or self.peek().tag == .caret or self.peek().tag == .lt_lt or self.peek().tag == .gt_gt)
        {
            const op = self.advance().tag;
            const right = try self.parseConstMul();
            if (left == .int and right == .int) {
                left = .{ .int = switch (op) {
                    .plus => left.int +| right.int,
                    .minus => left.int -| right.int,
                    .pipe => left.int | right.int,
                    .caret => left.int ^ right.int,
                    .lt_lt => left.int << @intCast(@as(u6, @truncate(@as(u128, @bitCast(right.int))))),
                    .gt_gt => left.int >> @intCast(@as(u6, @truncate(@as(u128, @bitCast(right.int))))),
                    else => left.int,
                } };
            } else if ((left == .float or left == .int) and (right == .float or right == .int)) {
                const lf: f64 = if (left == .float) left.float else @floatFromInt(left.int);
                const rf: f64 = if (right == .float) right.float else @floatFromInt(right.int);
                left = .{ .float = if (op == .plus) lf + rf else lf - rf };
            }
        }
        return left;
    }

    fn parseConstMul(self: *CParser) error{OutOfMemory}!CConstVal {
        var left = try self.parseConstPrimary();
        while (self.peek().tag == .star or self.peek().tag == .slash or self.peek().tag == .percent or self.peek().tag == .amp) {
            const op = self.advance().tag;
            const right = try self.parseConstPrimary();
            if (left == .int and right == .int) {
                left = .{ .int = switch (op) {
                    .star => left.int *| right.int,
                    .slash => if (right.int != 0) @divTrunc(left.int, right.int) else 0,
                    .percent => if (right.int != 0) @rem(left.int, right.int) else 0,
                    .amp => left.int & right.int,
                    else => left.int,
                } };
            }
        }
        return left;
    }

    fn parseConstPrimary(self: *CParser) error{OutOfMemory}!CConstVal {
        const tok = self.peek();
        switch (tok.tag) {
            .minus => {
                _ = self.advance();
                const v = try self.parseConstPrimary();
                return switch (v) {
                    .int => |i| .{ .int = 0 -| i },
                    .float => |f| .{ .float = -f },
                    else => v,
                };
            },
            .tilde => {
                _ = self.advance();
                const v = try self.parseConstPrimary();
                return if (v == .int) .{ .int = ~v.int } else v;
            },
            .int_lit => {
                _ = self.advance();
                return .{ .int = parseCInt(tok.text) catch 0 };
            },
            .float_lit => {
                _ = self.advance();
                return .{ .float = parseCFloat(tok.text) catch 0.0 };
            },
            .string_lit => {
                _ = self.advance();
                return .{ .string = tok.text };
            },
            .char_lit => {
                _ = self.advance();
                return .{ .int = if (tok.text.len > 0) @as(i128, tok.text[0]) else 0 };
            },
            .ident => {
                _ = self.advance();
                if (std.mem.eql(u8, tok.text, "true")) return .{ .bool = true };
                if (std.mem.eql(u8, tok.text, "false")) return .{ .bool = false };
                if (std.mem.eql(u8, tok.text, "nullptr")) return .unit;
                if (self.const_env.get(tok.text)) |val| return val;
                return .unit;
            },
            .l_paren => {
                _ = self.advance();
                const inner = try self.parseConstExpr();
                if (self.peek().tag == .r_paren) _ = self.advance();
                return inner;
            },
            else => {
                _ = self.advance();
                return .unit;
            },
        }
    }

    fn skipToSemicolon(self: *CParser) void {
        while (self.peek().tag != .semicolon and self.peek().tag != .eof) {
            if (self.peek().tag == .l_brace) {
                self.skipBalancedBraces();
            } else {
                _ = self.advance();
            }
        }
        if (self.peek().tag == .semicolon) _ = self.advance();
    }

    fn skipBalancedBraces(self: *CParser) void {
        if (self.peek().tag != .l_brace) return;
        var depth: usize = 0;
        while (self.peek().tag != .eof) {
            const t = self.advance();
            if (t.tag == .l_brace) {
                depth += 1;
            } else if (t.tag == .r_brace) {
                depth -= 1;
                if (depth == 0) break;
            }
        }
    }

    fn skipBalancedParens(self: *CParser) void {
        if (self.peek().tag != .l_paren) return;
        var depth: usize = 0;
        while (self.peek().tag != .eof) {
            const t = self.advance();
            if (t.tag == .l_paren) {
                depth += 1;
            } else if (t.tag == .r_paren) {
                depth -= 1;
                if (depth == 0) break;
            }
        }
    }

    fn skipBalancedBrackets(self: *CParser) void {
        if (self.peek().tag != .l_bracket) return;
        var depth: usize = 0;
        while (self.peek().tag != .eof) {
            const t = self.advance();
            if (t.tag == .l_bracket) {
                depth += 1;
            } else if (t.tag == .r_bracket) {
                depth -= 1;
                if (depth == 0) break;
            }
        }
    }
};

fn aggregatesCompatible(a: []const CField, b: []const CField) bool {
    if (a.len != b.len) return false;
    for (a, b) |fa, fb| {
        if (!std.mem.eql(u8, fa.name, fb.name)) return false;
        if (fa.ctype.kind != fb.ctype.kind) return false;
        if (fa.ctype.pointer_depth != fb.ctype.pointer_depth) return false;
    }
    return true;
}

fn mapBuiltinType(w: []const u8) ?CTypeKind {
    const map = std.StaticStringMap(CTypeKind).initComptime(.{
        .{ "void", .void },
        .{ "bool", .bool },
        .{ "_Bool", .bool },
        .{ "char", .char },
        .{ "short", .short },
        .{ "int", .int },
        .{ "long", .long },
        .{ "float", .float },
        .{ "double", .double },
        .{ "int8_t", .schar },
        .{ "uint8_t", .uchar },
        .{ "int16_t", .short },
        .{ "uint16_t", .ushort },
        .{ "int32_t", .int },
        .{ "uint32_t", .uint },
        .{ "int64_t", .llong },
        .{ "uint64_t", .ullong },
        .{ "size_t", .ulong },
        .{ "ssize_t", .long },
        .{ "nullptr_t", .nullptr_t },
    });
    return map.get(w);
}

fn defaultValueFor(ctype: CType) CConstVal {
    return switch (ctype.kind) {
        .bool => .{ .bool = false },
        .float, .double => .{ .float = 0.0 },
        .void, .nullptr_t => .unit,
        else => if (ctype.pointer_depth > 0 and ctype.kind == .char)
            .{ .string = "" }
        else
            .{ .int = 0 },
    };
}

fn parseCIntU128(raw: []const u8) !u128 {
    var buf: [128]u8 = undefined;
    var n: usize = 0;
    for (raw) |c| {
        if (c == '\'' or c == 'u' or c == 'U' or c == 'l' or c == 'L' or c == 'w' or c == 'W' or c == 'b' or c == 'B') {
            // Preserve 'b'/'B' for 0b binary prefix
            if ((c == 'b' or c == 'B') and n == 1 and buf[0] == '0') {
                buf[n] = c;
                n += 1;
            }
            continue;
        }
        if (n >= buf.len) break;
        buf[n] = c;
        n += 1;
    }
    const clean = buf[0..n];
    if (clean.len == 0) return 0;
    if (std.mem.startsWith(u8, clean, "0x") or std.mem.startsWith(u8, clean, "0X")) {
        return std.fmt.parseInt(u128, clean[2..], 16);
    }
    if (std.mem.startsWith(u8, clean, "0b") or std.mem.startsWith(u8, clean, "0B")) {
        return std.fmt.parseInt(u128, clean[2..], 2);
    }
    if (clean.len > 1 and clean[0] == '0') {
        return std.fmt.parseInt(u128, clean[1..], 8);
    }
    return std.fmt.parseInt(u128, clean, 10);
}

fn parseCInt(raw: []const u8) !i128 {
    const u = try parseCIntU128(raw);
    if (u > std.math.maxInt(i128)) return error.Overflow;
    return @intCast(u);
}

fn parseCFloat(raw: []const u8) !f64 {
    var buf: [128]u8 = undefined;
    var n: usize = 0;
    for (raw) |c| {
        if (c == '\'' or c == 'f' or c == 'F' or c == 'l' or c == 'L') continue;
        if (n >= buf.len) break;
        buf[n] = c;
        n += 1;
    }
    return std.fmt.parseFloat(f64, buf[0..n]);
}

pub fn compileC23WithDiagnostics(allocator: std.mem.Allocator, source: []const u8) !CompileResult {
    return compileC23WithPolicy(allocator, source, .host_and_c23);
}

pub fn compileC23WithPolicy(allocator: std.mem.Allocator, source: []const u8, policy: HeaderPolicy) !CompileResult {
    var diags: std.ArrayListUnmanaged(Diagnostic) = .empty;
    var pp = PPState{
        .header_policy = policy,
        .diagnostics = &diags,
    };
    var tokens: std.ArrayListUnmanaged(Tok) = .empty;
    try tokenizeC23WithState(allocator, source, &pp, &tokens, 0, 1);

    var parser = CParser{
        .allocator = allocator,
        .tokens = tokens.items,
        .diagnostics = &diags,
        .included_stdatomic = pp.included_stdatomic,
    };
    const unit = try parser.parseAll();
    return .{
        .unit = unit,
        .diagnostics = try diags.toOwnedSlice(allocator),
    };
}

pub fn compileC23(allocator: std.mem.Allocator, source: []const u8) !CUnit {
    const res = try compileC23WithDiagnostics(allocator, source);
    return res.unit;
}

test "compile C23 structs, unions, enums, constexpr globals, and macros" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\#define ANSWER 42
        \\#ifdef UNDEFINED_FLAG
        \\int skipped = 999;
        \\#endif
        \\[[nodiscard]] typedef int my_int;
        \\struct Vec2 {
        \\    double x;
        \\    double y;
        \\};
        \\union Value {
        \\    int i;
        \\    float f;
        \\};
        \\enum Color : uint8_t {
        \\    RED = 1,
        \\    GREEN,
        \\    BLUE = 0b100,
        \\};
        \\constexpr int answer = ANSWER;
        \\const int masked = 1'000 + 24;
        \\bool ok = true;
        \\const char *greeting = "hello C23";
        \\int add(int a, int b) { return a + b; }
    ;

    const res = try compileC23WithDiagnostics(alloc, src);
    try std.testing.expectEqual(@as(usize, 0), res.diagnostics.len);
    const unit = res.unit;
    try std.testing.expectEqual(@as(usize, 1), unit.typedefs.len);
    try std.testing.expectEqual(@as(usize, 1), unit.structs.len);
    try std.testing.expectEqual(@as(usize, 1), unit.unions.len);
    try std.testing.expectEqual(@as(usize, 1), unit.enums.len);
    try std.testing.expectEqualStrings("uint8_t", unit.enums[0].underlying.?);
    try std.testing.expectEqual(@as(i128, 2), unit.enums[0].variants[1].val);
    try std.testing.expectEqual(@as(i128, 4), unit.enums[0].variants[2].val);
    try std.testing.expectEqual(@as(usize, 4), unit.globals.len);
    try std.testing.expectEqual(@as(i128, 42), unit.globals[0].val.int);
    try std.testing.expectEqual(@as(i128, 1024), unit.globals[1].val.int);
    try std.testing.expectEqual(true, unit.globals[2].val.bool);
    try std.testing.expectEqualStrings("hello C23", unit.globals[3].val.string);
    try std.testing.expectEqual(@as(usize, 1), unit.functions.len);
    try std.testing.expectEqualStrings("add", unit.functions[0].name);
}

test "C23 semantic diagnostics catch invalid constructs without hanging" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Enum overflow + different underlying type
    {
        const res = try compileC23WithDiagnostics(alloc,
            \\enum E : uint8_t { A = 300 };
            \\enum E : int;
        );
        try std.testing.expect(res.diagnostics.len >= 2);
    }

    // Array too large (N2838)
    {
        const res = try compileC23WithDiagnostics(alloc,
            \\char buf[0xFFFF'FFFF'FFFF'FFFFwb];
        );
        try std.testing.expect(res.diagnostics.len >= 1);
    }

    // __VA_OPT__(##) (N3033)
    {
        const res = try compileC23WithDiagnostics(alloc,
            \\#define H1(X, ...) X __VA_OPT__(##) __VA_ARGS__
        );
        try std.testing.expect(res.diagnostics.len >= 1);
    }

    // constexpr negative in unsigned (N3018)
    {
        const res = try compileC23WithDiagnostics(alloc,
            \\constexpr unsigned int x = -1;
        );
        try std.testing.expect(res.diagnostics.len >= 1);
    }

    // Parameter array / function-pointer syntax does not hang
    {
        const res = try compileC23WithDiagnostics(alloc,
            \\void foo(int argc, char *argv[]) {}
            \\int g(char *para [f((int [27]){ 0 })]) { return 0; }
        );
        try std.testing.expectEqual(@as(usize, 0), res.diagnostics.len);
    }
}

test "C23 conformance suite (tests/c23)" {
    const pass_files = [_][]const u8{
        "tests/c23/pass/n2322.c",
        "tests/c23/pass/n2350.c",
        "tests/c23/pass/n2412.c",
        "tests/c23/pass/n2508.c",
        "tests/c23/pass/n2549.c",
        "tests/c23/pass/n2670.c",
        "tests/c23/pass/n2683_2.c",
        "tests/c23/pass/n2819.c",
        "tests/c23/pass/n2826.c",
        "tests/c23/pass/n2900_n3011.c",
        "tests/c23/pass/n2900_n3011_2.c",
        "tests/c23/pass/n2927.c",
        "tests/c23/pass/n2927_2.c",
        "tests/c23/pass/n2940.c",
        "tests/c23/pass/n3029.c",
        "tests/c23/pass/n3030_1.c",
        "tests/c23/pass/n3033.c",
        "tests/c23/pass/n3037_1.c",
    };

    const fail_files = [_][]const u8{
        "tests/c23/fail/n2359.c",
        "tests/c23/fail/n2607.c",
        "tests/c23/fail/n2683.c",
        "tests/c23/fail/n2836_n2939.c",
        "tests/c23/fail/n2838.c",
        "tests/c23/fail/n2886.c",
        "tests/c23/fail/n2930.c",
        "tests/c23/fail/n2934.c",
        "tests/c23/fail/n3006.c",
        "tests/c23/fail/n3007.c",
        "tests/c23/fail/n3017.c",
        "tests/c23/fail/n3018.c",
        "tests/c23/fail/n3030.c",
        "tests/c23/fail/n3033_2.c",
        "tests/c23/fail/n3035.c",
    };

    for (pass_files) |path| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const alloc = arena.allocator();
        const src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, alloc, .unlimited);
        const res = try compileC23WithDiagnostics(alloc, src);
        try std.testing.expectEqual(@as(usize, 0), res.diagnostics.len);
    }

    for (fail_files) |path| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const alloc = arena.allocator();
        const src = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, alloc, .unlimited);
        const res = try compileC23WithDiagnostics(alloc, src);
        try std.testing.expect(res.diagnostics.len > 0);
    }

    // Verify hermetic C23 header policy (spec §2.2.1 rule 4).
    try std.testing.expect(allowIncludeHeader(.c23_only, "stdint.h"));
    try std.testing.expect(allowIncludeHeader(.c23_only, "stdbit.h"));
    try std.testing.expect(allowIncludeHeader(.c23_only, "stdckdint.h"));
    try std.testing.expect(!allowIncludeHeader(.c23_only, "unistd.h"));
    try std.testing.expect(!allowIncludeHeader(.c23_only, "sys/socket.h"));
    try std.testing.expect(allowIncludeHeader(.host_and_c23, "unistd.h"));

    // Actually reject non-C23 #include in preprocessor under c23_only policy!
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const r_bad = try compileC23WithPolicy(arena.allocator(), "#include <unistd.h>\nint x = 1;\n", .c23_only);
        try std.testing.expect(r_bad.diagnostics.len > 0);
        const r_ok = try compileC23WithPolicy(arena.allocator(), "#include <stdint.h>\nint x = 1;\n", .c23_only);
        try std.testing.expectEqual(@as(usize, 0), r_ok.diagnostics.len);
    }
}
