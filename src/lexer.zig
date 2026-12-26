const std = @import("std");

pub const Tag = enum {
    eof,
    invalid,

    // Identifiers & literals
    ident,
    int_lit,
    float_lit,
    hex_float_lit,

    // Strings (supports ${expr} interpolation)
    string_start,
    string_chunk,
    string_end,
    interp_start,
    interp_end,

    // Keywords (contextual)
    kw_const,
    kw_var,
    kw_set,
    kw_loop,
    kw_if,
    kw_else,
    kw_return,
    kw_break,
    kw_continue,
    kw_escape,
    kw_build,
    kw_proc,
    kw_logic,
    kw_check,
    kw_assert,
    kw_fail,
    kw_panic,
    kw_link,
    kw_include,
    kw_nostdlib,
    kw_or,
    kw_and,
    kw_not,
    kw_xor,
    kw_true,
    kw_false,

    // Drop placeholder '_'
    drop_token,

    // Operators
    star,
    slash,
    percent,
    plus,
    minus,
    arrow,
    eq_eq,
    bang_eq,
    lt,
    gt,
    lt_eq,
    gt_eq,
    eq,
    bang,
    caret,
    dot,
    dot_colon,
    colon_colon,
    amp,

    // Punctuation
    colon,
    semicolon,
    comma,
    l_paren,
    r_paren,
    l_bracket,
    r_bracket,
    l_brace,
    r_brace,
};

pub const Token = struct {
    tag: Tag,
    start: usize,
    end: usize,
    line: usize,
    col: usize,

    pub fn slice(self: Token, source: []const u8) []const u8 {
        return source[self.start..self.end];
    }
};

const InterpFrame = struct {
    brace_depth: usize,
};

pub const Lexer = struct {
    source: []const u8,
    index: usize = 0,
    line: usize = 1,
    col: usize = 1,
    in_string: bool = false,
    pending_string_end: bool = false,
    interp_stack: std.ArrayListUnmanaged(InterpFrame) = .empty,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, source: []const u8) Lexer {
        return .{
            .source = source,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Lexer) void {
        self.interp_stack.deinit(self.allocator);
    }

    fn peek(self: *const Lexer) ?u8 {
        if (self.index >= self.source.len) return null;
        return self.source[self.index];
    }

    fn peekAt(self: *const Lexer, offset: usize) ?u8 {
        const i = self.index + offset;
        if (i >= self.source.len) return null;
        return self.source[i];
    }

    fn advance(self: *Lexer) ?u8 {
        if (self.index >= self.source.len) return null;
        const c = self.source[self.index];
        self.index += 1;
        if (c == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        return c;
    }

    pub fn isWord(tag: Tag) bool {
        return switch (tag) {
            .ident,
            .kw_const,
            .kw_var,
            .kw_set,
            .kw_loop,
            .kw_if,
            .kw_else,
            .kw_return,
            .kw_break,
            .kw_continue,
            .kw_escape,
            .kw_build,
            .kw_proc,
            .kw_logic,
            .kw_check,
            .kw_assert,
            .kw_fail,
            .kw_panic,
            .kw_link,
            .kw_include,
            .kw_nostdlib,
            .kw_or,
            .kw_and,
            .kw_not,
            .kw_xor,
            .kw_true,
            .kw_false,
            => true,
            else => false,
        };
    }

    fn skipWhitespaceAndComments(self: *Lexer) !void {
        while (self.index < self.source.len) {
            if (decodeUtf8At(self.source, self.index)) |decoded| {
                if (isUnicodeWhiteSpace(decoded.cp)) {
                    for (0..decoded.len) |_| _ = self.advance();
                    continue;
                }
            }
            const c = self.source[self.index];
            if (c == '/') {
                if (self.peekAt(1) == '/') {
                    while (self.peek()) |cc| {
                        _ = self.advance();
                        if (cc == '\n') break;
                    }
                    continue;
                } else if (self.peekAt(1) == '*') {
                    _ = self.advance(); // /
                    _ = self.advance(); // *
                    var depth: usize = 1;
                    while (depth > 0) {
                        const cc = self.peek() orelse return error.UnterminatedBlockComment;
                        if (cc == '/' and self.peekAt(1) == '*') {
                            _ = self.advance();
                            _ = self.advance();
                            depth += 1;
                        } else if (cc == '*' and self.peekAt(1) == '/') {
                            _ = self.advance();
                            _ = self.advance();
                            depth -= 1;
                        } else {
                            _ = self.advance();
                        }
                    }
                    continue;
                }
            }
            break;
        }
    }

    pub fn next(self: *Lexer) !Token {
        if (self.pending_string_end) {
            self.pending_string_end = false;
            return .{
                .tag = .string_end,
                .start = self.index,
                .end = self.index,
                .line = self.line,
                .col = self.col,
            };
        }

        if (self.in_string) {
            return self.lexStringChunk();
        }

        try self.skipWhitespaceAndComments();

        const start = self.index;
        const line = self.line;
        const col = self.col;

        const c = self.peek() orelse {
            return .{ .tag = .eof, .start = start, .end = start, .line = line, .col = col };
        };

        // String literal start
        if (c == '"') {
            _ = self.advance();
            self.in_string = true;
            return .{ .tag = .string_start, .start = start, .end = self.index, .line = line, .col = col };
        }

        // Numbers
        if (std.ascii.isDigit(c)) {
            return self.lexNumber(start, line, col);
        }

        // Identifiers & keywords (UTF-8 XID_START)
        if (decodeUtf8At(self.source, self.index)) |decoded| {
            if (isXidStart(decoded.cp)) {
                return self.lexIdent(start, line, col);
            }
        }

        // Single/two-char punctuation & operators
        _ = self.advance();
        const tag: Tag = switch (c) {
            '*' => .star,
            '/' => .slash,
            '%' => .percent,
            '+' => .plus,
            '-' => if (self.peek() == '>') blk: {
                _ = self.advance();
                break :blk .arrow;
            } else .minus,
            ':' => if (self.peek() == ':') blk: {
                _ = self.advance();
                break :blk .colon_colon;
            } else .colon,
            ';' => .semicolon,
            ',' => .comma,
            '(' => .l_paren,
            ')' => .r_paren,
            '[' => .l_bracket,
            ']' => .r_bracket,
            '^' => .caret,
            '.' => if (self.peek() == ':') blk: {
                _ = self.advance();
                break :blk .dot_colon;
            } else .dot,
            '&' => .amp,
            '{' => blk: {
                if (self.interp_stack.items.len > 0) {
                    self.interp_stack.items[self.interp_stack.items.len - 1].brace_depth += 1;
                }
                break :blk .l_brace;
            },
            '}' => blk: {
                if (self.interp_stack.items.len > 0) {
                    const top = &self.interp_stack.items[self.interp_stack.items.len - 1];
                    if (top.brace_depth == 0) {
                        _ = self.interp_stack.pop();
                        self.in_string = true;
                        break :blk .interp_end;
                    } else {
                        top.brace_depth -= 1;
                    }
                }
                break :blk .r_brace;
            },
            '=' => if (self.peek() == '=') blk: {
                _ = self.advance();
                break :blk .eq_eq;
            } else .eq,
            '!' => if (self.peek() == '=') blk: {
                _ = self.advance();
                break :blk .bang_eq;
            } else .bang,
            '<' => if (self.peek() == '=') blk: {
                _ = self.advance();
                break :blk .lt_eq;
            } else .lt,
            '>' => if (self.peek() == '=') blk: {
                _ = self.advance();
                break :blk .gt_eq;
            } else .gt,
            else => .invalid,
        };

        return .{ .tag = tag, .start = start, .end = self.index, .line = line, .col = col };
    }

    fn lexStringChunk(self: *Lexer) !Token {
        const start = self.index;
        const line = self.line;
        const col = self.col;

        while (self.peek()) |c| {
            if (c == '"') {
                if (self.index > start) {
                    return .{ .tag = .string_chunk, .start = start, .end = self.index, .line = line, .col = col };
                }
                _ = self.advance();
                self.in_string = false;
                return .{ .tag = .string_end, .start = start, .end = self.index, .line = line, .col = col };
            }
            if (c == '$' and self.peekAt(1) == '{') {
                if (self.index > start) {
                    return .{ .tag = .string_chunk, .start = start, .end = self.index, .line = line, .col = col };
                }
                _ = self.advance(); // $
                _ = self.advance(); // {
                self.in_string = false;
                try self.interp_stack.append(self.allocator, .{ .brace_depth = 0 });
                return .{ .tag = .interp_start, .start = start, .end = self.index, .line = line, .col = col };
            }
            if (c == '\\') {
                _ = self.advance(); // backslash
                if (self.peek()) |esc| {
                    _ = self.advance();
                    if (esc == '{') {
                        while (self.peek()) |hc| {
                            _ = self.advance();
                            if (hc == '}') break;
                        }
                    }
                }
                continue;
            }
            _ = self.advance();
        }

        // Unterminated string
        self.in_string = false;
        return .{ .tag = .invalid, .start = start, .end = self.index, .line = line, .col = col };
    }

    fn lexNumber(self: *Lexer, start: usize, line: usize, col: usize) Token {
        const first = self.advance().?;
        if (first == '0') {
            if (self.peek()) |prefix| {
                if (prefix == 'b') {
                    _ = self.advance();
                    while (self.peek()) |d| {
                        if (d == '0' or d == '1') {
                            _ = self.advance();
                        } else break;
                    }
                    return .{ .tag = .int_lit, .start = start, .end = self.index, .line = line, .col = col };
                } else if (prefix == 'o') {
                    _ = self.advance();
                    while (self.peek()) |d| {
                        if (d >= '0' and d <= '7') {
                            _ = self.advance();
                        } else break;
                    }
                    return .{ .tag = .int_lit, .start = start, .end = self.index, .line = line, .col = col };
                } else if (prefix == 'x') {
                    _ = self.advance();
                    while (self.peek()) |d| {
                        if (isUpperHexDigit(d)) {
                            _ = self.advance();
                        } else break;
                    }
                    // Hex float: 0xHEX.HEXpHEX (p lowercase, HEX uppercase, empty exp -> 1, base 2)
                    if (self.peek() == '.') {
                        if (self.peekAt(1)) |next_c| {
                            if (isUpperHexDigit(next_c)) {
                                _ = self.advance(); // .
                                while (self.peek()) |d| {
                                    if (isUpperHexDigit(d)) {
                                        _ = self.advance();
                                    } else break;
                                }
                                if (self.peek() == 'p') {
                                    _ = self.advance(); // p
                                    if (self.peek() == '+' or self.peek() == '-') {
                                        _ = self.advance();
                                    }
                                    while (self.peek()) |d| {
                                        if (isUpperHexDigit(d)) {
                                            _ = self.advance();
                                        } else break;
                                    }
                                    return .{ .tag = .hex_float_lit, .start = start, .end = self.index, .line = line, .col = col };
                                }
                            }
                        }
                    }
                    return .{ .tag = .int_lit, .start = start, .end = self.index, .line = line, .col = col };
                }
            }
        }

        // Decimal integer part
        while (self.peek()) |d| {
            if (std.ascii.isDigit(d)) {
                _ = self.advance();
            } else break;
        }

        // Decimal float: [0-9]+.[0-9]+ (optional e[0-9]*, empty exp -> 1)
        if (self.peek() == '.') {
            if (self.peekAt(1)) |next_c| {
                if (std.ascii.isDigit(next_c)) {
                    _ = self.advance(); // .
                    while (self.peek()) |d| {
                        if (std.ascii.isDigit(d)) {
                            _ = self.advance();
                        } else break;
                    }
                    if (self.peek() == 'e') {
                        _ = self.advance(); // e (lowercase only)
                        if (self.peek() == '+' or self.peek() == '-') {
                            _ = self.advance();
                        }
                        while (self.peek()) |d| {
                            if (std.ascii.isDigit(d)) {
                                _ = self.advance();
                            } else break;
                        }
                    }
                    return .{ .tag = .float_lit, .start = start, .end = self.index, .line = line, .col = col };
                }
            }
        }

        return .{ .tag = .int_lit, .start = start, .end = self.index, .line = line, .col = col };
    }

    fn lexIdent(self: *Lexer, start: usize, line: usize, col: usize) Token {
        while (decodeUtf8At(self.source, self.index)) |decoded| {
            if (!isXidContinue(decoded.cp)) break;
            for (0..decoded.len) |_| {
                _ = self.advance();
            }
        }
        const text = self.source[start..self.index];
        const tag: Tag = if (std.mem.eql(u8, text, "_")) .drop_token else keywordTag(text);
        return .{
            .tag = tag,
            .start = start,
            .end = self.index,
            .line = line,
            .col = col,
        };
    }

    pub fn tokenizeAll(allocator: std.mem.Allocator, source: []const u8) ![]Token {
        if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidUtf8;
        var lexer = Lexer.init(allocator, source);
        defer lexer.deinit();
        var tokens: std.ArrayListUnmanaged(Token) = .empty;
        errdefer tokens.deinit(allocator);
        while (true) {
            const tok = try lexer.next();
            try tokens.append(allocator, tok);
            if (tok.tag == .eof) break;
        }
        return try tokens.toOwnedSlice(allocator);
    }
};

pub fn isUpperHexDigit(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'A' and c <= 'F');
}

pub fn hexVal(c: u8) u8 {
    if (c >= '0' and c <= '9') return c - '0';
    return c - 'A' + 10;
}

pub fn keywordTag(text: []const u8) Tag {
    const map = std.StaticStringMap(Tag).initComptime(.{
        .{ "const", .kw_const },
        .{ "var", .kw_var },
        .{ "set", .kw_set },
        .{ "loop", .kw_loop },
        .{ "if", .kw_if },
        .{ "else", .kw_else },
        .{ "return", .kw_return },
        .{ "break", .kw_break },
        .{ "continue", .kw_continue },
        .{ "escape", .kw_escape },
        .{ "build", .kw_build },
        .{ "proc", .kw_proc },
        .{ "logic", .kw_logic },
        .{ "check", .kw_check },
        .{ "assert", .kw_assert },
        .{ "fail", .kw_fail },
        .{ "panic", .kw_panic },
        .{ "link", .kw_link },
        .{ "include", .kw_include },
        .{ "nostdlib", .kw_nostdlib },
        .{ "or", .kw_or },
        .{ "and", .kw_and },
        .{ "not", .kw_not },
        .{ "xor", .kw_xor },
        .{ "true", .kw_true },
        .{ "false", .kw_false },
    });
    return map.get(text) orelse .ident;
}

const DecodedUtf8 = struct {
    cp: u21,
    len: usize,
};

fn decodeUtf8At(src: []const u8, index: usize) ?DecodedUtf8 {
    if (index >= src.len) return null;
    const seq_len = std.unicode.utf8ByteSequenceLength(src[index]) catch return null;
    if (index + seq_len > src.len) return null;
    const cp = std.unicode.utf8Decode(src[index .. index + seq_len]) catch return null;
    return .{ .cp = cp, .len = seq_len };
}

/// Checks Unicode White_Space binary property (spec §3.1).
pub fn isUnicodeWhiteSpace(cp: u21) bool {
    return (cp >= 0x0009 and cp <= 0x000D) or
        cp == 0x0020 or
        cp == 0x0085 or
        cp == 0x00A0 or
        cp == 0x1680 or
        (cp >= 0x2000 and cp <= 0x200A) or
        cp == 0x2028 or
        cp == 0x2029 or
        cp == 0x202F or
        cp == 0x205F or
        cp == 0x3000;
}

/// Checks Unicode XID_Start (ASCII fast-path + common Unicode letter blocks).
pub fn isXidStart(cp: u21) bool {
    if (cp < 0x80) {
        return (cp >= 'a' and cp <= 'z') or (cp >= 'A' and cp <= 'Z') or cp == '_';
    }
    return (cp >= 0x00C0 and cp <= 0x00D6) or
        (cp >= 0x00D8 and cp <= 0x00F6) or
        (cp >= 0x00F8 and cp <= 0x02FF) or
        (cp >= 0x0370 and cp <= 0x037D) or
        (cp >= 0x037F and cp <= 0x1FFF) or
        (cp >= 0x2070 and cp <= 0x218F) or
        (cp >= 0x2C00 and cp <= 0x2FEF) or
        (cp >= 0x3001 and cp <= 0xD7FF) or
        (cp >= 0xF900 and cp <= 0xFDCF) or
        (cp >= 0xFDF0 and cp <= 0xFFFD) or
        (cp >= 0x10000 and cp <= 0xEFFFF);
}

/// Checks Unicode XID_Continue (XID_Start plus digits and combining marks).
pub fn isXidContinue(cp: u21) bool {
    if (cp < 0x80) {
        return (cp >= 'a' and cp <= 'z') or
            (cp >= 'A' and cp <= 'Z') or
            (cp >= '0' and cp <= '9') or
            cp == '_';
    }
    return isXidStart(cp) or
        (cp >= 0x0300 and cp <= 0x036F) or
        (cp >= 0x203F and cp <= 0x2040);
}

pub fn unescapeStringChunk(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (c != '\\') {
            try out.append(allocator, c);
            i += 1;
            continue;
        }
        i += 1;
        if (i >= raw.len) return error.InvalidEscape;
        const esc = raw[i];
        i += 1;
        switch (esc) {
            'a' => try out.append(allocator, 0x07),
            'b' => try out.append(allocator, 0x08),
            'e' => try out.append(allocator, 0x1B),
            'f' => try out.append(allocator, 0x0C),
            'n' => try out.append(allocator, '\n'),
            'r' => try out.append(allocator, '\r'),
            't' => try out.append(allocator, '\t'),
            'v' => try out.append(allocator, 0x0B),
            '\\' => try out.append(allocator, '\\'),
            '"' => try out.append(allocator, '"'),
            '0' => try out.append(allocator, 0x00),
            '$' => try out.append(allocator, '$'),
            '{' => {
                var val: u21 = 0;
                while (i < raw.len and raw[i] != '}') : (i += 1) {
                    const hc = raw[i];
                    if (!isUpperHexDigit(hc)) return error.InvalidEscape;
                    val = val * 16 + hexVal(hc);
                }
                if (i >= raw.len or raw[i] != '}') return error.InvalidEscape;
                i += 1; // consume '}'
                var utf8_buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(val, &utf8_buf) catch return error.InvalidEscape;
                try out.appendSlice(allocator, utf8_buf[0..n]);
            },
            else => return error.InvalidEscape,
        }
    }
    return try out.toOwnedSlice(allocator);
}

test "lex numbers: dec, bin, oct, upper hex, dec float, hex float" {
    const src = "0b 0b1010 0o 0o755 0x 0xAF 0xFa 123 1.5 1.5e 1.5e12 0x1.8p 0x1.8p3";
    const tokens = try Lexer.tokenizeAll(std.testing.allocator, src);
    defer std.testing.allocator.free(tokens);

    const expected = [_]struct { tag: Tag, text: []const u8 }{
        .{ .tag = .int_lit, .text = "0b" },
        .{ .tag = .int_lit, .text = "0b1010" },
        .{ .tag = .int_lit, .text = "0o" },
        .{ .tag = .int_lit, .text = "0o755" },
        .{ .tag = .int_lit, .text = "0x" },
        .{ .tag = .int_lit, .text = "0xAF" },
        .{ .tag = .int_lit, .text = "0xF" },
        .{ .tag = .ident, .text = "a" },
        .{ .tag = .int_lit, .text = "123" },
        .{ .tag = .float_lit, .text = "1.5" },
        .{ .tag = .float_lit, .text = "1.5e" },
        .{ .tag = .float_lit, .text = "1.5e12" },
        .{ .tag = .hex_float_lit, .text = "0x1.8p" },
        .{ .tag = .hex_float_lit, .text = "0x1.8p3" },
        .{ .tag = .eof, .text = "" },
    };

    try std.testing.expectEqual(expected.len, tokens.len);
    for (expected, tokens) |exp, tok| {
        try std.testing.expectEqual(exp.tag, tok.tag);
        try std.testing.expectEqualStrings(exp.text, tok.slice(src));
    }
}

test "lex strings with interpolation and escapes" {
    const src = "\"hi ${1 + 2} \\{41}\\{} \\$\\n\"";
    const tokens = try Lexer.tokenizeAll(std.testing.allocator, src);
    defer std.testing.allocator.free(tokens);

    const tags = [_]Tag{
        .string_start,
        .string_chunk,
        .interp_start,
        .int_lit,
        .plus,
        .int_lit,
        .interp_end,
        .string_chunk,
        .string_end,
        .eof,
    };
    try std.testing.expectEqual(tags.len, tokens.len);
    for (tags, tokens) |expected_tag, tok| {
        try std.testing.expectEqual(expected_tag, tok.tag);
    }

    const unesc = try unescapeStringChunk(std.testing.allocator, " \\{41}\\{} \\$\\n");
    defer std.testing.allocator.free(unesc);
    try std.testing.expectEqualStrings(" A\x00 $\n", unesc);
}

test "lex unicode identifier and keywords" {
    const src = "const café = break^ escape^^ !build";
    const tokens = try Lexer.tokenizeAll(std.testing.allocator, src);
    defer std.testing.allocator.free(tokens);

    const tags = [_]Tag{
        .kw_const,
        .ident,
        .eq,
        .kw_break,
        .caret,
        .kw_escape,
        .caret,
        .caret,
        .bang,
        .kw_build,
        .eof,
    };
    try std.testing.expectEqual(tags.len, tokens.len);
    for (tags, tokens) |expected_tag, tok| {
        try std.testing.expectEqual(expected_tag, tok.tag);
    }
}

test "lex nested block comments, drop token, ::, .:, unicode whitespace, nostdlib" {
    const src = "/* outer /* inner */ still comment */\u{00A0}_ _a __x T::c v.:c nostdlib";
    const tokens = try Lexer.tokenizeAll(std.testing.allocator, src);
    defer std.testing.allocator.free(tokens);

    const expected = [_]Tag{
        .drop_token,
        .ident,
        .ident,
        .ident,
        .colon_colon,
        .ident,
        .ident,
        .dot_colon,
        .ident,
        .kw_nostdlib,
        .eof,
    };
    try std.testing.expectEqual(expected.len, tokens.len);
    for (expected, tokens) |exp, tok| {
        try std.testing.expectEqual(exp, tok.tag);
    }

    try std.testing.expectError(
        error.UnterminatedBlockComment,
        Lexer.tokenizeAll(std.testing.allocator, "/* outer /* inner */"),
    );
    try std.testing.expectError(
        error.InvalidUtf8,
        Lexer.tokenizeAll(std.testing.allocator, "\xff\xfe"),
    );
}
