const std = @import("std");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");

pub const ParseError = error{
    UnexpectedToken,
    ExpectedIdentifier,
    ExpectedValue,
    InvalidVarDecl,
    InvalidNumber,
    InvalidEscape,
    OutOfMemory,
};

pub const Parser = struct {
    allocator: std.mem.Allocator,
    source: []const u8,
    tokens: []const lexer.Token,
    pos: usize = 0,
    error_msg: ?[]const u8 = null,
    error_line: usize = 0,
    error_col: usize = 0,

    pub fn init(allocator: std.mem.Allocator, source: []const u8, tokens: []const lexer.Token) Parser {
        return .{
            .allocator = allocator,
            .source = source,
            .tokens = tokens,
        };
    }

    fn peek(self: *const Parser) lexer.Token {
        if (self.pos >= self.tokens.len) {
            return self.tokens[self.tokens.len - 1];
        }
        return self.tokens[self.pos];
    }

    fn peekAt(self: *const Parser, offset: usize) lexer.Token {
        const i = self.pos + offset;
        if (i >= self.tokens.len) {
            return self.tokens[self.tokens.len - 1];
        }
        return self.tokens[i];
    }

    fn advance(self: *Parser) lexer.Token {
        const tok = self.peek();
        if (self.pos < self.tokens.len) self.pos += 1;
        return tok;
    }

    fn fail(self: *Parser, msg: []const u8, err: ParseError) ParseError {
        const tok = self.peek();
        self.error_msg = msg;
        self.error_line = tok.line;
        self.error_col = tok.col;
        return err;
    }

    fn expect(self: *Parser, tag: lexer.Tag, msg: []const u8) ParseError!lexer.Token {
        if (self.peek().tag != tag) {
            return self.fail(msg, error.UnexpectedToken);
        }
        return self.advance();
    }

    fn allocExpr(self: *Parser, value: ast.Expr) ParseError!*ast.Expr {
        const node = try self.allocator.create(ast.Expr);
        node.* = value;
        return node;
    }

    pub fn parseProgram(self: *Parser) ParseError!ast.Program {
        var build_blocks: std.ArrayListUnmanaged(*ast.Expr) = .empty;
        var exprs: std.ArrayListUnmanaged(*ast.Expr) = .empty;

        while (self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            if (self.peek().tag == .kw_build) {
                const bb = try self.parseBuildBlock();
                try build_blocks.append(self.allocator, bb);
                if (self.peek().tag == .semicolon) _ = self.advance();
                continue;
            }
            const expr = try self.parseExpr();
            try exprs.append(self.allocator, expr);
            if (self.peek().tag == .semicolon) _ = self.advance();
        }

        return .{
            .build_blocks = try build_blocks.toOwnedSlice(self.allocator),
            .exprs = try exprs.toOwnedSlice(self.allocator),
        };
    }

    fn parseBuildBlock(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_build, "expected 'build'");
        const body = try self.parseBlock();
        return self.allocExpr(.{ .build_block = body });
    }

    fn parseBlock(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.l_brace, "expected '{'");
        var items: std.ArrayListUnmanaged(*ast.Expr) = .empty;

        while (self.peek().tag != .r_brace and self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            const item = try self.parseExpr();
            try items.append(self.allocator, item);
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
            } else if (self.peek().tag != .r_brace) {
                return self.fail("expected ';' or '}' in block", error.UnexpectedToken);
            }
        }

        _ = try self.expect(.r_brace, "expected '}'");
        return self.allocExpr(.{ .block = try items.toOwnedSlice(self.allocator) });
    }

    pub fn parseExpr(self: *Parser) ParseError!*ast.Expr {
        switch (self.peek().tag) {
            .kw_const => return self.parseConstDecl(),
            .kw_var => return self.parseVarDecl(),
            .kw_set => return self.parseSetAssign(),
            .kw_return => return self.parseReturn(),
            .kw_break => return self.parseBreak(),
            .kw_continue => return self.parseContinue(),
            .kw_escape => return self.parseEscape(),
            .kw_build => return self.parseBuildBlock(),
            else => {},
        }

        // Plain assignment outside struct literals: ident = expr
        if (self.peek().tag == .ident and self.peekAt(1).tag == .eq) {
            const name_tok = self.advance();
            _ = self.advance(); // '='
            const value = try self.parseExpr();
            return self.allocExpr(.{ .assign = .{
                .name = name_tok.slice(self.source),
                .value = value,
            } });
        }

        return self.parseOrXor();
    }

    fn parseConstDecl(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_const, "expected 'const'");
        const name_tok = try self.expect(.ident, "expected identifier after 'const'");
        var type_name: ?[]const u8 = null;
        if (self.peek().tag == .colon) {
            _ = self.advance();
            const type_tok = try self.expect(.ident, "expected type name after ':'");
            type_name = type_tok.slice(self.source);
        }
        _ = try self.expect(.eq, "const declaration requires '= value'");
        const value = try self.parseExpr();
        return self.allocExpr(.{ .const_decl = .{
            .name = name_tok.slice(self.source),
            .type_name = type_name,
            .value = value,
        } });
    }

    fn parseVarDecl(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_var, "expected 'var'");
        const name_tok = try self.expect(.ident, "expected identifier after 'var'");
        var type_name: ?[]const u8 = null;
        if (self.peek().tag == .colon) {
            _ = self.advance();
            const type_tok = try self.expect(.ident, "expected type name after ':'");
            type_name = type_tok.slice(self.source);
        }
        var value: ?*ast.Expr = null;
        if (self.peek().tag == .eq) {
            _ = self.advance();
            value = try self.parseExpr();
        }
        if (type_name == null and value == null) {
            return self.fail("var declaration must have a type annotation or an initial value", error.InvalidVarDecl);
        }
        return self.allocExpr(.{ .var_decl = .{
            .name = name_tok.slice(self.source),
            .type_name = type_name,
            .value = value,
        } });
    }

    fn parseSetAssign(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_set, "expected 'set'");
        const name_tok = try self.expect(.ident, "expected identifier after 'set'");
        _ = try self.expect(.eq, "expected '=' in set assignment");
        const value = try self.parseExpr();
        return self.allocExpr(.{ .assign = .{
            .name = name_tok.slice(self.source),
            .value = value,
        } });
    }

    fn parseCarets(self: *Parser) usize {
        var count: usize = 0;
        while (self.peek().tag == .caret) {
            _ = self.advance();
            count += 1;
        }
        return count;
    }

    fn canStartExpr(tag: lexer.Tag) bool {
        return switch (tag) {
            .eof, .semicolon, .r_brace, .r_paren, .comma, .interp_end => false,
            else => true,
        };
    }

    fn parseReturn(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_return, "expected 'return'");
        const val = if (canStartExpr(self.peek().tag)) try self.parseExpr() else null;
        return self.allocExpr(.{ .ret = val });
    }

    fn parseBreak(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_break, "expected 'break'");
        const level = self.parseCarets();
        const val = if (canStartExpr(self.peek().tag)) try self.parseExpr() else null;
        return self.allocExpr(.{ .brk = .{ .level = level, .value = val } });
    }

    fn parseContinue(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_continue, "expected 'continue'");
        const level = self.parseCarets();
        return self.allocExpr(.{ .cont = level });
    }

    fn parseEscape(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_escape, "expected 'escape'");
        const level = self.parseCarets();
        const val = if (canStartExpr(self.peek().tag)) try self.parseExpr() else null;
        return self.allocExpr(.{ .escape = .{ .level = level, .value = val } });
    }

    fn parseOrXor(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseAnd();
        while (self.peek().tag == .kw_or or self.peek().tag == .kw_xor) {
            const op: ast.BinaryOp = if (self.advance().tag == .kw_or) .@"or" else .xor;
            const right = try self.parseAnd();
            left = try self.allocExpr(.{ .binary = .{ .op = op, .left = left, .right = right } });
        }
        return left;
    }

    fn parseAnd(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseComparison();
        while (self.peek().tag == .kw_and) {
            _ = self.advance();
            const right = try self.parseComparison();
            left = try self.allocExpr(.{ .binary = .{ .op = .@"and", .left = left, .right = right } });
        }
        return left;
    }

    fn parseComparison(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseTerm();
        while (true) {
            const op: ast.BinaryOp = switch (self.peek().tag) {
                .eq_eq => .eq,
                .bang_eq => .neq,
                .lt => .lt,
                .gt => .gt,
                .lt_eq => .lte,
                .gt_eq => .gte,
                else => break,
            };
            _ = self.advance();
            const right = try self.parseTerm();
            left = try self.allocExpr(.{ .binary = .{ .op = op, .left = left, .right = right } });
        }
        return left;
    }

    fn parseTerm(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseFactor();
        while (self.peek().tag == .plus or self.peek().tag == .minus) {
            const op: ast.BinaryOp = if (self.advance().tag == .plus) .add else .sub;
            const right = try self.parseFactor();
            left = try self.allocExpr(.{ .binary = .{ .op = op, .left = left, .right = right } });
        }
        return left;
    }

    fn parseFactor(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseUnary();
        while (self.peek().tag == .star or self.peek().tag == .slash or self.peek().tag == .percent) {
            const op: ast.BinaryOp = switch (self.advance().tag) {
                .star => .mul,
                .slash => .div,
                .percent => .mod,
                else => unreachable,
            };
            const right = try self.parseUnary();
            left = try self.allocExpr(.{ .binary = .{ .op = op, .left = left, .right = right } });
        }
        return left;
    }

    fn parseUnary(self: *Parser) ParseError!*ast.Expr {
        switch (self.peek().tag) {
            .bang => {
                _ = self.advance();
                const inner = try self.parseUnary();
                return self.allocExpr(.{ .comptime_expr = inner });
            },
            .kw_not => {
                _ = self.advance();
                const operand = try self.parseUnary();
                return self.allocExpr(.{ .unary = .{ .op = .not, .operand = operand } });
            },
            .minus => {
                _ = self.advance();
                const operand = try self.parseUnary();
                return self.allocExpr(.{ .unary = .{ .op = .neg, .operand = operand } });
            },
            .plus => {
                _ = self.advance();
                const operand = try self.parseUnary();
                return self.allocExpr(.{ .unary = .{ .op = .pos, .operand = operand } });
            },
            else => return self.parsePostfix(),
        }
    }

    fn parsePostfix(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePrimary();
        while (true) {
            if (self.peek().tag == .l_paren) {
                expr = try self.parseCall(expr);
            } else if (self.peek().tag == .dot) {
                _ = self.advance();
                const field_tok = try self.expect(.ident, "expected field name after '.'");
                expr = try self.allocExpr(.{ .field_access = .{
                    .target = expr,
                    .field = field_tok.slice(self.source),
                } });
            } else {
                break;
            }
        }
        return expr;
    }

    fn parseCall(self: *Parser, callee: *ast.Expr) ParseError!*ast.Expr {
        _ = try self.expect(.l_paren, "expected '('");
        var args: std.ArrayListUnmanaged(ast.CallArg) = .empty;
        while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
            if (self.peek().tag == .ident and self.peekAt(1).tag == .eq) {
                const name_tok = self.advance();
                _ = self.advance(); // '='
                const val = try self.parseExpr();
                try args.append(self.allocator, .{
                    .name = name_tok.slice(self.source),
                    .value = val,
                });
            } else {
                const val = try self.parseExpr();
                try args.append(self.allocator, .{ .value = val });
            }
            if (self.peek().tag == .comma) {
                _ = self.advance();
            } else {
                break;
            }
        }
        _ = try self.expect(.r_paren, "expected ')' after arguments");
        return self.allocExpr(.{ .call = .{
            .callee = callee,
            .args = try args.toOwnedSlice(self.allocator),
        } });
    }

    fn parsePrimary(self: *Parser) ParseError!*ast.Expr {
        const tok = self.peek();
        switch (tok.tag) {
            .int_lit => {
                _ = self.advance();
                const v = parseIntLiteral(tok.slice(self.source)) catch {
                    return self.fail("invalid integer literal", error.InvalidNumber);
                };
                return self.allocExpr(.{ .int_lit = v });
            },
            .float_lit => {
                _ = self.advance();
                const v = parseDecFloatLiteral(tok.slice(self.source)) catch {
                    return self.fail("invalid float literal", error.InvalidNumber);
                };
                return self.allocExpr(.{ .float_lit = v });
            },
            .hex_float_lit => {
                _ = self.advance();
                const v = parseHexFloatLiteral(tok.slice(self.source)) catch {
                    return self.fail("invalid hex float literal", error.InvalidNumber);
                };
                return self.allocExpr(.{ .float_lit = v });
            },
            .kw_true => {
                _ = self.advance();
                return self.allocExpr(.{ .bool_lit = true });
            },
            .kw_false => {
                _ = self.advance();
                return self.allocExpr(.{ .bool_lit = false });
            },
            .ident => {
                _ = self.advance();
                return self.allocExpr(.{ .ident = tok.slice(self.source) });
            },
            .string_start => return self.parseString(),
            .l_brace => return self.parseBlock(),
            .l_paren => return self.parseParenTupleOrStruct(),
            .kw_if => return self.parseIf(),
            .kw_loop => return self.parseLoop(),
            else => return self.fail("unexpected token in expression", error.UnexpectedToken),
        }
    }

    fn parseString(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.string_start, "expected string start");
        var parts: std.ArrayListUnmanaged(ast.StringPart) = .empty;
        while (true) {
            const tok = self.peek();
            switch (tok.tag) {
                .string_chunk => {
                    _ = self.advance();
                    const text = try lexer.unescapeStringChunk(self.allocator, tok.slice(self.source));
                    try parts.append(self.allocator, .{ .text = text });
                },
                .interp_start => {
                    _ = self.advance();
                    const expr = try self.parseExpr();
                    _ = try self.expect(.interp_end, "expected '}' to close string interpolation");
                    try parts.append(self.allocator, .{ .expr = expr });
                },
                .string_end => {
                    _ = self.advance();
                    break;
                },
                else => return self.fail("unterminated or invalid string literal", error.UnexpectedToken),
            }
        }
        return self.allocExpr(.{ .string = try parts.toOwnedSlice(self.allocator) });
    }

    /// Parses (), (expr), (a, b, ...), or (a = b, c = d, ...).
    /// Struct syntax takes precedence over assignment inside (...).
    fn parseParenTupleOrStruct(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.l_paren, "expected '('");
        if (self.peek().tag == .r_paren) {
            _ = self.advance();
            return self.allocExpr(.unit);
        }

        // Structs take precedence over assignment inside (...)
        if (self.peek().tag == .ident and self.peekAt(1).tag == .eq) {
            var fields: std.ArrayListUnmanaged(ast.Field) = .empty;
            while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
                const name_tok = try self.expect(.ident, "expected field name in struct literal");
                _ = try self.expect(.eq, "expected '=' in struct literal");
                const val = try self.parseExpr();
                try fields.append(self.allocator, .{
                    .name = name_tok.slice(self.source),
                    .value = val,
                });
                if (self.peek().tag == .comma) {
                    _ = self.advance();
                } else {
                    break;
                }
            }
            _ = try self.expect(.r_paren, "expected ')' after struct literal");
            return self.allocExpr(.{ .struct_lit = try fields.toOwnedSlice(self.allocator) });
        }

        // Grouping (expr) or tuple (a, b, ...) / (a,)
        const first = try self.parseExpr();
        if (self.peek().tag != .comma) {
            _ = try self.expect(.r_paren, "expected ')'");
            return first;
        }

        var items: std.ArrayListUnmanaged(*ast.Expr) = .empty;
        try items.append(self.allocator, first);
        while (self.peek().tag == .comma) {
            _ = self.advance();
            if (self.peek().tag == .r_paren) break; // trailing comma
            try items.append(self.allocator, try self.parseExpr());
        }
        _ = try self.expect(.r_paren, "expected ')' after tuple");
        return self.allocExpr(.{ .tuple = try items.toOwnedSlice(self.allocator) });
    }

    fn parseIf(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_if, "expected 'if'");
        const cond = try self.parseExpr();
        const then_branch = try self.parseBlock();
        var else_branch: ?*ast.Expr = null;
        if (self.peek().tag == .kw_else) {
            _ = self.advance();
            if (self.peek().tag == .kw_if) {
                else_branch = try self.parseIf();
            } else {
                else_branch = try self.parseBlock();
            }
        }
        return self.allocExpr(.{ .if_expr = .{
            .cond = cond,
            .then_branch = then_branch,
            .else_branch = else_branch,
        } });
    }

    fn parseLoop(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_loop, "expected 'loop'");
        const body = try self.parseBlock();
        return self.allocExpr(.{ .loop_expr = body });
    }
};

pub fn parseIntLiteral(text: []const u8) !i128 {
    if (std.mem.startsWith(u8, text, "0b")) {
        const digits = text[2..];
        if (digits.len == 0) return 0;
        return try std.fmt.parseInt(i128, digits, 2);
    }
    if (std.mem.startsWith(u8, text, "0o")) {
        const digits = text[2..];
        if (digits.len == 0) return 0;
        return try std.fmt.parseInt(i128, digits, 8);
    }
    if (std.mem.startsWith(u8, text, "0x")) {
        const digits = text[2..];
        if (digits.len == 0) return 0;
        return try std.fmt.parseInt(i128, digits, 16);
    }
    return try std.fmt.parseInt(i128, text, 10);
}

pub fn parseDecFloatLiteral(text: []const u8) !f64 {
    if (std.mem.indexOfScalar(u8, text, 'e')) |e_idx| {
        const mantissa_str = text[0..e_idx];
        const exp_str = text[e_idx + 1 ..];
        const mantissa = try std.fmt.parseFloat(f64, mantissa_str);
        const exp: f64 = if (exp_str.len == 0) 1.0 else @floatFromInt(try std.fmt.parseInt(u32, exp_str, 10));
        return mantissa * std.math.pow(f64, 10.0, exp);
    }
    return try std.fmt.parseFloat(f64, text);
}

pub fn parseHexFloatLiteral(text: []const u8) !f64 {
    if (!std.mem.startsWith(u8, text, "0x")) return error.InvalidNumber;
    const body = text[2..];
    const dot_idx = std.mem.indexOfScalar(u8, body, '.') orelse return error.InvalidNumber;
    const p_idx = std.mem.indexOfScalarPos(u8, body, dot_idx + 1, 'p') orelse return error.InvalidNumber;

    const int_str = body[0..dot_idx];
    const frac_str = body[dot_idx + 1 .. p_idx];
    const exp_str = body[p_idx + 1 ..];

    var int_val: f64 = 0.0;
    for (int_str) |c| {
        int_val = int_val * 16.0 + @as(f64, @floatFromInt(lexer.hexVal(c)));
    }

    var frac_val: f64 = 0.0;
    var scale: f64 = 16.0;
    for (frac_str) |c| {
        frac_val += @as(f64, @floatFromInt(lexer.hexVal(c))) / scale;
        scale *= 16.0;
    }

    const exp_val: f64 = if (exp_str.len == 0)
        1.0
    else blk: {
        var e: i64 = 0;
        for (exp_str) |c| {
            e = e * 16 + @as(i64, lexer.hexVal(c));
        }
        break :blk @floatFromInt(e);
    };

    return (int_val + frac_val) * std.math.pow(f64, 2.0, exp_val);
}

test "parse literals, empty prefixes, float defaults" {
    try std.testing.expectEqual(@as(i128, 0), try parseIntLiteral("0b"));
    try std.testing.expectEqual(@as(i128, 10), try parseIntLiteral("0b1010"));
    try std.testing.expectEqual(@as(i128, 0), try parseIntLiteral("0o"));
    try std.testing.expectEqual(@as(i128, 493), try parseIntLiteral("0o755"));
    try std.testing.expectEqual(@as(i128, 0), try parseIntLiteral("0x"));
    try std.testing.expectEqual(@as(i128, 0xAF), try parseIntLiteral("0xAF"));
    try std.testing.expectApproxEqAbs(@as(f64, 15.0), try parseDecFloatLiteral("1.5e"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), try parseHexFloatLiteral("0x1.8p"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 12.0), try parseHexFloatLiteral("0x1.8p3"), 1e-9);
}

test "parse struct precedence, tuples, calls, control flow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\build { const name = "demo"; }
        \\const s = (a = 1, b = 2,);
        \\const t = (1, 2, 3,);
        \\const x = ! (1 + 2);
        \\foo(b = 10, 20);
        \\loop { if true { break^ 42; } else { continue; } }
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 1), prog.build_blocks.len);
    try std.testing.expectEqual(@as(usize, 5), prog.exprs.len);
    try std.testing.expect(prog.exprs[0].const_decl.value.* == .struct_lit);
    try std.testing.expect(prog.exprs[1].const_decl.value.* == .tuple);
    try std.testing.expect(prog.exprs[2].const_decl.value.* == .comptime_expr);
    try std.testing.expect(prog.exprs[3].* == .call);
    try std.testing.expect(prog.exprs[4].* == .loop_expr);
}
