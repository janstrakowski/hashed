const std = @import("std");
const value = @import("value.zig");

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
    val: value.Value,
};

pub const CFunc = struct {
    name: []const u8,
    return_type: CType,
    params: []const CField,
    has_body: bool,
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
    pub fn toHashedStruct(self: *const CUnit, allocator: std.mem.Allocator) !value.Value {
        var fields: std.ArrayListUnmanaged(value.StructField) = .empty;

        for (self.typedefs) |td| {
            try fields.append(allocator, .{
                .name = td.name,
                .value = .{ .string = td.target.hashedTypeName() },
            });
        }

        for (self.structs) |s| {
            if (s.name.len == 0) continue;
            const desc = try allocator.alloc(value.StructField, s.fields.len);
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
            const desc = try allocator.alloc(value.StructField, u.fields.len);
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
                const desc = try allocator.alloc(value.StructField, e.variants.len);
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
};

fn tokenizeC23(allocator: std.mem.Allocator, source: []const u8) ![]Tok {
    var tokens: std.ArrayListUnmanaged(Tok) = .empty;
    var macros: std.StringHashMapUnmanaged([]const u8) = .empty;
    var cond_stack: std.ArrayListUnmanaged(bool) = .empty;

    var i: usize = 0;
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
            at_line_start = true;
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
            while (i + 1 < source.len and !(source[i] == '*' and source[i + 1] == '/')) : (i += 1) {}
            if (i + 1 < source.len) i += 2;
            continue;
        }

        // Preprocessor directives at line start
        if (at_line_start and c == '#') {
            i += 1;
            const line_start = i;
            while (i < source.len and source[i] != '\n') : (i += 1) {}
            const directive_line = std.mem.trim(u8, source[line_start..i], " \t\r");
            try handlePreprocessor(allocator, directive_line, &macros, &cond_stack);
            continue;
        }
        at_line_start = false;

        // If inside a false #ifdef/#ifndef branch, skip until newline
        if (!isCondActive(cond_stack.items)) {
            i += 1;
            continue;
        }

        // C23 [[attribute]] syntax: skip attributes cleanly
        if (c == '[' and i + 1 < source.len and source[i + 1] == '[') {
            i += 2;
            while (i + 1 < source.len and !(source[i] == ']' and source[i + 1] == ']')) : (i += 1) {}
            if (i + 1 < source.len) i += 2;
            continue;
        }

        // String literal
        if (c == '"') {
            i += 1;
            const start = i;
            while (i < source.len and source[i] != '"') : (i += 1) {
                if (source[i] == '\\' and i + 1 < source.len) i += 1;
            }
            const text = source[start..i];
            if (i < source.len) i += 1;
            try tokens.append(allocator, .{ .tag = .string_lit, .text = text });
            continue;
        }

        // Char literal
        if (c == '\'') {
            i += 1;
            const start = i;
            while (i < source.len and source[i] != '\'') : (i += 1) {
                if (source[i] == '\\' and i + 1 < source.len) i += 1;
            }
            const text = source[start..i];
            if (i < source.len) i += 1;
            try tokens.append(allocator, .{ .tag = .char_lit, .text = text });
            continue;
        }

        // Numbers (supports C23 0b binary, 0x hex, octal, decimal, ' digit separators, float suffixes)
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
            });
            continue;
        }

        // Identifiers & keywords (with simple object-like macro expansion)
        if (std.ascii.isAlphabetic(c) or c == '_') {
            const start = i;
            while (i < source.len and (std.ascii.isAlphanumeric(source[i]) or source[i] == '_')) : (i += 1) {}
            const ident = source[start..i];
            if (macros.get(ident)) |replacement| {
                const expanded = try tokenizeC23(allocator, replacement);
                for (expanded) |et| {
                    if (et.tag == .eof) break;
                    try tokens.append(allocator, et);
                }
            } else {
                try tokens.append(allocator, .{ .tag = .ident, .text = ident });
            }
            continue;
        }

        // Multi-char operators
        if (c == '.' and i + 2 < source.len and source[i + 1] == '.' and source[i + 2] == '.') {
            try tokens.append(allocator, .{ .tag = .ellipsis, .text = "..." });
            i += 3;
            continue;
        }
        if (c == '<' and i + 1 < source.len and source[i + 1] == '<') {
            try tokens.append(allocator, .{ .tag = .lt_lt, .text = "<<" });
            i += 2;
            continue;
        }
        if (c == '>' and i + 1 < source.len and source[i + 1] == '>') {
            try tokens.append(allocator, .{ .tag = .gt_gt, .text = ">>" });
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
        try tokens.append(allocator, .{ .tag = tag, .text = source[i .. i + 1] });
        i += 1;
    }

    try tokens.append(allocator, .{ .tag = .eof, .text = "" });
    return try tokens.toOwnedSlice(allocator);
}

fn isCondActive(stack: []const bool) bool {
    for (stack) |b| {
        if (!b) return false;
    }
    return true;
}

fn handlePreprocessor(
    allocator: std.mem.Allocator,
    line: []const u8,
    macros: *std.StringHashMapUnmanaged([]const u8),
    cond_stack: *std.ArrayListUnmanaged(bool),
) !void {
    if (std.mem.startsWith(u8, line, "endif")) {
        if (cond_stack.items.len > 0) _ = cond_stack.pop();
        return;
    }
    if (std.mem.startsWith(u8, line, "else")) {
        if (cond_stack.items.len > 0) {
            const top = &cond_stack.items[cond_stack.items.len - 1];
            top.* = !top.*;
        }
        return;
    }
    if (std.mem.startsWith(u8, line, "ifdef ")) {
        const name = std.mem.trim(u8, line[6..], " \t");
        try cond_stack.append(allocator, macros.contains(name));
        return;
    }
    if (std.mem.startsWith(u8, line, "ifndef ")) {
        const name = std.mem.trim(u8, line[7..], " \t");
        try cond_stack.append(allocator, !macros.contains(name));
        return;
    }
    if (!isCondActive(cond_stack.items)) return;

    if (std.mem.startsWith(u8, line, "define ")) {
        const rest = std.mem.trim(u8, line[7..], " \t");
        var sp: usize = 0;
        while (sp < rest.len and rest[sp] != ' ' and rest[sp] != '\t') : (sp += 1) {}
        const name = rest[0..sp];
        // Skip function-like macros for minimal C23 subset
        if (std.mem.indexOfScalar(u8, name, '(') != null) return;
        const body = std.mem.trim(u8, rest[sp..], " \t");
        try macros.put(allocator, name, body);
    }
}

// ---------------- C23 Parser & Constant Evaluator ----------------

const CParser = struct {
    allocator: std.mem.Allocator,
    tokens: []const Tok,
    pos: usize = 0,
    typedefs: std.ArrayListUnmanaged(CTypedef) = .empty,
    structs: std.ArrayListUnmanaged(CAggregate) = .empty,
    unions: std.ArrayListUnmanaged(CAggregate) = .empty,
    enums: std.ArrayListUnmanaged(CEnum) = .empty,
    globals: std.ArrayListUnmanaged(CGlobal) = .empty,
    functions: std.ArrayListUnmanaged(CFunc) = .empty,
    const_env: std.StringHashMapUnmanaged(value.Value) = .empty,

    fn peek(self: *const CParser) Tok {
        if (self.pos >= self.tokens.len) return .{ .tag = .eof, .text = "" };
        return self.tokens[self.pos];
    }

    fn advance(self: *CParser) Tok {
        const t = self.peek();
        if (self.pos < self.tokens.len) self.pos += 1;
        return t;
    }

    fn parseAll(self: *CParser) !CUnit {
        while (self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            if (self.peek().tag == .ident and std.mem.eql(u8, self.peek().text, "typedef")) {
                try self.parseTypedef();
                continue;
            }
            try self.parseDeclaration();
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

        while (self.peek().tag == .ident) {
            const w = self.peek().text;
            if (std.mem.eql(u8, w, "static") or std.mem.eql(u8, w, "extern") or
                std.mem.eql(u8, w, "inline") or std.mem.eql(u8, w, "volatile") or
                std.mem.eql(u8, w, "register") or std.mem.eql(u8, w, "thread_local") or
                std.mem.eql(u8, w, "_Thread_local") or std.mem.eql(u8, w, "restrict"))
            {
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "constexpr")) {
                is_constexpr = true;
                is_const = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "const")) {
                is_const = true;
                _ = self.advance();
            } else {
                break;
            }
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

        if (self.peek().tag != .ident) {
            self.skipToSemicolon();
            return;
        }
        const name = self.advance().text;

        // Function declaration / definition
        if (self.peek().tag == .l_paren) {
            const params = try self.parseFuncParams();
            var has_body = false;
            if (self.peek().tag == .l_brace) {
                has_body = true;
                self.skipBalancedBraces();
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
                const len_val = parseCInt(self.advance().text) catch 0;
                if (len_val >= 0) ctype.array_len = @intCast(len_val);
            }
            while (self.peek().tag != .r_bracket and self.peek().tag != .eof) _ = self.advance();
            if (self.peek().tag == .r_bracket) _ = self.advance();
        }

        // Optional initializer
        var init_val: value.Value = defaultValueFor(ctype);
        if (self.peek().tag == .eq) {
            _ = self.advance();
            init_val = try self.parseConstExpr();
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
            const w = self.peek().text;
            if (std.mem.eql(u8, w, "const")) {
                is_const = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "unsigned")) {
                is_unsigned = true;
                saw_spec = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "signed")) {
                saw_spec = true;
                _ = self.advance();
            } else if (std.mem.eql(u8, w, "struct") or std.mem.eql(u8, w, "union")) {
                const is_union = std.mem.eql(u8, w, "union");
                _ = self.advance();
                var agg_name: []const u8 = "";
                if (self.peek().tag == .ident) {
                    agg_name = self.advance().text;
                }
                if (self.peek().tag == .l_brace) {
                    const fields = try self.parseAggregateFields();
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
                    if (self.peek().tag == .ident) underlying = self.advance().text;
                }
                if (self.peek().tag == .l_brace) {
                    const variants = try self.parseEnumVariants();
                    try self.enums.append(self.allocator, .{
                        .name = enum_name,
                        .underlying = underlying,
                        .variants = variants,
                    });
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

    fn parseAggregateFields(self: *CParser) error{OutOfMemory}![]const CField {
        _ = self.advance(); // '{'
        var fields: std.ArrayListUnmanaged(CField) = .empty;
        while (self.peek().tag != .r_brace and self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            var ftype = try self.parseTypeSpec();
            while (self.peek().tag == .star) {
                _ = self.advance();
                ftype.pointer_depth += 1;
            }
            if (self.peek().tag == .ident) {
                const fname = self.advance().text;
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
            self.skipToSemicolon();
        }
        if (self.peek().tag == .r_brace) _ = self.advance();
        return try fields.toOwnedSlice(self.allocator);
    }

    fn parseEnumVariants(self: *CParser) ![]const CEnumVariant {
        _ = self.advance(); // '{'
        var variants: std.ArrayListUnmanaged(CEnumVariant) = .empty;
        var next_val: i128 = 0;
        while (self.peek().tag != .r_brace and self.peek().tag != .eof) {
            if (self.peek().tag != .ident) {
                _ = self.advance();
                continue;
            }
            const vname = self.advance().text;
            if (self.peek().tag == .eq) {
                _ = self.advance();
                const ev = try self.parseConstExpr();
                if (ev == .int) next_val = ev.int;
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
            try params.append(self.allocator, .{ .name = pname, .ctype = ptype });
            if (self.peek().tag == .comma) _ = self.advance();
        }
        if (self.peek().tag == .r_paren) _ = self.advance();
        return try params.toOwnedSlice(self.allocator);
    }

    fn parseConstExpr(self: *CParser) error{OutOfMemory}!value.Value {
        return self.parseConstAdd();
    }

    fn parseConstAdd(self: *CParser) error{OutOfMemory}!value.Value {
        var left = try self.parseConstMul();
        while (self.peek().tag == .plus or self.peek().tag == .minus or
            self.peek().tag == .pipe or self.peek().tag == .caret or self.peek().tag == .lt_lt or self.peek().tag == .gt_gt)
        {
            const op = self.advance().tag;
            const right = try self.parseConstMul();
            if (left == .int and right == .int) {
                left = .{ .int = switch (op) {
                    .plus => left.int + right.int,
                    .minus => left.int - right.int,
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

    fn parseConstMul(self: *CParser) error{OutOfMemory}!value.Value {
        var left = try self.parseConstPrimary();
        while (self.peek().tag == .star or self.peek().tag == .slash or self.peek().tag == .percent or self.peek().tag == .amp) {
            const op = self.advance().tag;
            const right = try self.parseConstPrimary();
            if (left == .int and right == .int) {
                left = .{ .int = switch (op) {
                    .star => left.int * right.int,
                    .slash => if (right.int != 0) @divTrunc(left.int, right.int) else 0,
                    .percent => if (right.int != 0) @rem(left.int, right.int) else 0,
                    .amp => left.int & right.int,
                    else => left.int,
                } };
            }
        }
        return left;
    }

    fn parseConstPrimary(self: *CParser) error{OutOfMemory}!value.Value {
        const tok = self.peek();
        switch (tok.tag) {
            .minus => {
                _ = self.advance();
                const v = try self.parseConstPrimary();
                return switch (v) {
                    .int => |i| .{ .int = -i },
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
};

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

fn defaultValueFor(ctype: CType) value.Value {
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

fn stripCNumDecorations(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    for (raw) |c| {
        if (c == '\'' or c == 'u' or c == 'U' or c == 'l' or c == 'L') continue;
        try out.append(allocator, c);
    }
    return try out.toOwnedSlice(allocator);
}

fn parseCInt(raw: []const u8) !i128 {
    var buf: [128]u8 = undefined;
    var n: usize = 0;
    for (raw) |c| {
        if (c == '\'' or c == 'u' or c == 'U' or c == 'l' or c == 'L') continue;
        if (n >= buf.len) break;
        buf[n] = c;
        n += 1;
    }
    const clean = buf[0..n];
    if (clean.len == 0) return 0;
    if (std.mem.startsWith(u8, clean, "0x") or std.mem.startsWith(u8, clean, "0X")) {
        return std.fmt.parseInt(i128, clean[2..], 16);
    }
    if (std.mem.startsWith(u8, clean, "0b") or std.mem.startsWith(u8, clean, "0B")) {
        return std.fmt.parseInt(i128, clean[2..], 2);
    }
    if (clean.len > 1 and clean[0] == '0') {
        return std.fmt.parseInt(i128, clean[1..], 8);
    }
    return std.fmt.parseInt(i128, clean, 10);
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

pub fn compileC23(allocator: std.mem.Allocator, source: []const u8) !CUnit {
    const tokens = try tokenizeC23(allocator, source);
    var parser = CParser{
        .allocator = allocator,
        .tokens = tokens,
    };
    return try parser.parseAll();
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

    const unit = try compileC23(alloc, src);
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
