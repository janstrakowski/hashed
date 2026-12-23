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
        var links: std.ArrayListUnmanaged(ast.LibDirective) = .empty;
        var includes: std.ArrayListUnmanaged(ast.LibDirective) = .empty;
        var build_blocks: std.ArrayListUnmanaged(*ast.Expr) = .empty;
        var exprs: std.ArrayListUnmanaged(*ast.Expr) = .empty;

        while (self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            if (self.peek().tag == .kw_link or self.peek().tag == .kw_include) {
                const is_link = self.advance().tag == .kw_link;
                const spec = try self.parseLibSpec();
                if (is_link) {
                    try links.append(self.allocator, .{ .spec = spec });
                } else {
                    try includes.append(self.allocator, .{ .spec = spec });
                }
                if (self.peek().tag == .semicolon) _ = self.advance();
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
            .links = try links.toOwnedSlice(self.allocator),
            .includes = try includes.toOwnedSlice(self.allocator),
            .build_blocks = try build_blocks.toOwnedSlice(self.allocator),
            .exprs = try exprs.toOwnedSlice(self.allocator),
        };
    }

    fn parseLibSpec(self: *Parser) ParseError![]const u8 {
        const tok = self.peek();
        if (tok.tag == .string_start) {
            _ = self.advance();
            var buf: std.ArrayListUnmanaged(u8) = .empty;
            while (true) {
                const t = self.peek();
                switch (t.tag) {
                    .string_chunk => {
                        _ = self.advance();
                        const chunk = try lexer.unescapeStringChunk(self.allocator, t.slice(self.source));
                        try buf.appendSlice(self.allocator, chunk);
                    },
                    .string_end => {
                        _ = self.advance();
                        break;
                    },
                    else => return self.fail("expected string literal in link/include directive", error.UnexpectedToken),
                }
            }
            return try buf.toOwnedSlice(self.allocator);
        }
        if (tok.tag == .ident) {
            _ = self.advance();
            return tok.slice(self.source);
        }
        return self.fail("expected library name or string after link/include", error.UnexpectedToken);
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
            .kw_assert => return self.parseAssert(),
            .kw_fail => return self.parseFail(),
            .kw_panic => return self.parsePanic(),
            .kw_proc => return self.parseProc(),
            else => {},
        }

        // Plain assignment outside struct literals: ident = expr OR ident, ident, ... = expr
        if (self.peek().tag == .ident and self.peekAt(1).tag == .eq) {
            const name_tok = self.advance();
            _ = self.advance(); // '='
            const value = try self.parseExpr();
            return self.allocExpr(.{ .assign = .{
                .name = name_tok.slice(self.source),
                .value = value,
            } });
        }
        if (self.isMultiAssignStart()) {
            var names: std.ArrayListUnmanaged([]const u8) = .empty;
            try names.append(self.allocator, self.advance().slice(self.source));
            while (self.peek().tag == .comma) {
                _ = self.advance();
                const name_tok = try self.expect(.ident, "expected identifier in multi-assignment");
                try names.append(self.allocator, name_tok.slice(self.source));
            }
            _ = try self.expect(.eq, "expected '=' in multi-assignment");
            const value = try self.parseExpr();
            return self.allocExpr(.{ .multi_assign = .{
                .names = try names.toOwnedSlice(self.allocator),
                .value = value,
            } });
        }

        return self.parseOrXor();
    }

    fn isMultiAssignStart(self: *const Parser) bool {
        var i = self.pos;
        if (self.tokens[i].tag != .ident) return false;
        i += 1;
        if (i >= self.tokens.len or self.tokens[i].tag != .comma) return false;
        while (i < self.tokens.len and self.tokens[i].tag == .comma) {
            i += 1;
            if (i >= self.tokens.len or self.tokens[i].tag != .ident) return false;
            i += 1;
        }
        return i < self.tokens.len and self.tokens[i].tag == .eq;
    }

    /// Parses a type expression slice up to '=' (or terminator), including procedure types `a, b -> c, d`.
    fn parseTypeAnnotation(self: *Parser) ParseError![]const u8 {
        const start_tok = self.peek();
        var end_idx = start_tok.end;
        var paren_depth: usize = 0;

        // Allow higher-order comptime type expression `! expr`
        if (self.peek().tag == .bang) {
            end_idx = self.advance().end; // '!'
            if (self.peek().tag == .ident) {
                end_idx = self.advance().end;
            } else if (self.peek().tag == .l_paren) {
                paren_depth = 1;
                end_idx = self.advance().end;
                while (paren_depth > 0 and self.peek().tag != .eof) {
                    const t = self.advance();
                    end_idx = t.end;
                    if (t.tag == .l_paren) paren_depth += 1;
                    if (t.tag == .r_paren) paren_depth -= 1;
                }
            } else {
                return self.fail("expected type expression after '!'", error.UnexpectedToken);
            }
            // Optional call suffix on `! foo(T)`
            if (self.peek().tag == .l_paren) {
                paren_depth = 1;
                end_idx = self.advance().end;
                while (paren_depth > 0 and self.peek().tag != .eof) {
                    const t = self.advance();
                    end_idx = t.end;
                    if (t.tag == .l_paren) paren_depth += 1;
                    if (t.tag == .r_paren) paren_depth -= 1;
                }
            }
            return self.source[start_tok.start..end_idx];
        }
        if (self.peek().tag == .amp) {
            end_idx = self.advance().end;
        }
        if (self.peek().tag == .l_paren) {
            paren_depth = 1;
            end_idx = self.advance().end;
            while (paren_depth > 0 and self.peek().tag != .eof) {
                const t = self.advance();
                end_idx = t.end;
                if (t.tag == .l_paren) paren_depth += 1;
                if (t.tag == .r_paren) paren_depth -= 1;
            }
        } else if (self.peek().tag == .ident) {
            end_idx = self.advance().end;
            // Allow type-procedure call syntax: `List(int)`, `Map(string, int)`
            if (self.peek().tag == .l_paren) {
                paren_depth = 1;
                end_idx = self.advance().end;
                while (paren_depth > 0 and self.peek().tag != .eof) {
                    const t = self.advance();
                    end_idx = t.end;
                    if (t.tag == .l_paren) paren_depth += 1;
                    if (t.tag == .r_paren) paren_depth -= 1;
                }
            }
        } else {
            return self.fail("expected type name after ':'", error.UnexpectedToken);
        }

        // Allow slice `a[]`, fixed-size array `a[n]`, and multi-item pointer `a[&]` suffixes
        while (self.peek().tag == .l_bracket) {
            end_idx = self.advance().end; // '['
            while (self.peek().tag != .r_bracket and self.peek().tag != .eof) {
                end_idx = self.advance().end;
            }
            if (self.peek().tag == .r_bracket) {
                end_idx = self.advance().end;
            } else {
                return self.fail("expected ']' in type annotation", error.UnexpectedToken);
            }
        }

        // Allow procedure type suffix: `, T...` and/or `-> R1, R2...`
        while (self.peek().tag == .comma and self.peekAt(1).tag == .ident) {
            // Only consume comma-separated types if followed by `->`
            var look = self.pos;
            var found_arrow = false;
            while (look < self.tokens.len) : (look += 1) {
                const tag = self.tokens[look].tag;
                if (tag == .arrow) {
                    found_arrow = true;
                    break;
                }
                if (tag == .eq or tag == .semicolon or tag == .r_brace or tag == .eof) break;
            }
            if (!found_arrow) break;
            _ = self.advance(); // ','
            end_idx = self.advance().end; // ident
        }

        if (self.peek().tag == .arrow) {
            end_idx = self.advance().end; // '->'
            while (self.peek().tag == .ident) {
                end_idx = self.advance().end;
                if (self.peek().tag == .colon and self.peekAt(1).tag == .ident) {
                    _ = self.advance();
                    end_idx = self.advance().end;
                }
                if (self.peek().tag == .comma) {
                    _ = self.advance();
                } else {
                    break;
                }
            }
        }

        return self.source[start_tok.start..end_idx];
    }

    fn parseConstDecl(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_const, "expected 'const'");
        const first_tok = try self.expect(.ident, "expected identifier after 'const'");
        if (self.peek().tag == .comma) {
            var names: std.ArrayListUnmanaged([]const u8) = .empty;
            try names.append(self.allocator, first_tok.slice(self.source));
            while (self.peek().tag == .comma) {
                _ = self.advance();
                const name_tok = try self.expect(.ident, "expected identifier in multi-const declaration");
                try names.append(self.allocator, name_tok.slice(self.source));
            }
            _ = try self.expect(.eq, "const declaration requires '= value'");
            const value = try self.parseExpr();
            return self.allocExpr(.{ .multi_const_decl = .{
                .names = try names.toOwnedSlice(self.allocator),
                .value = value,
            } });
        }
        var type_name: ?[]const u8 = null;
        if (self.peek().tag == .colon) {
            _ = self.advance();
            type_name = try self.parseTypeAnnotation();
        }
        _ = try self.expect(.eq, "const declaration requires '= value'");
        const value = try self.parseExpr();
        return self.allocExpr(.{ .const_decl = .{
            .name = first_tok.slice(self.source),
            .type_name = type_name,
            .value = value,
        } });
    }

    fn parseVarDecl(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_var, "expected 'var'");
        const first_tok = try self.expect(.ident, "expected identifier after 'var'");
        if (self.peek().tag == .comma) {
            var names: std.ArrayListUnmanaged([]const u8) = .empty;
            try names.append(self.allocator, first_tok.slice(self.source));
            while (self.peek().tag == .comma) {
                _ = self.advance();
                const name_tok = try self.expect(.ident, "expected identifier in multi-var declaration");
                try names.append(self.allocator, name_tok.slice(self.source));
            }
            _ = try self.expect(.eq, "multi-var declaration requires '= value'");
            const value = try self.parseExpr();
            return self.allocExpr(.{ .multi_var_decl = .{
                .names = try names.toOwnedSlice(self.allocator),
                .value = value,
            } });
        }
        var type_name: ?[]const u8 = null;
        if (self.peek().tag == .colon) {
            _ = self.advance();
            type_name = try self.parseTypeAnnotation();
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
            .name = first_tok.slice(self.source),
            .type_name = type_name,
            .value = value,
        } });
    }

    fn parseSetAssign(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_set, "expected 'set'");
        const first_tok = try self.expect(.ident, "expected identifier after 'set'");
        if (self.peek().tag == .comma) {
            var names: std.ArrayListUnmanaged([]const u8) = .empty;
            try names.append(self.allocator, first_tok.slice(self.source));
            while (self.peek().tag == .comma) {
                _ = self.advance();
                const name_tok = try self.expect(.ident, "expected identifier in multi-set assignment");
                try names.append(self.allocator, name_tok.slice(self.source));
            }
            _ = try self.expect(.eq, "expected '=' in set assignment");
            const value = try self.parseExpr();
            return self.allocExpr(.{ .multi_assign = .{
                .names = try names.toOwnedSlice(self.allocator),
                .value = value,
            } });
        }
        _ = try self.expect(.eq, "expected '=' in set assignment");
        const value = try self.parseExpr();
        return self.allocExpr(.{ .assign = .{
            .name = first_tok.slice(self.source),
            .value = value,
        } });
    }

    /// Parses:
    ///   proc { ... }
    ///   proc (a: T, b: U) -> R1, R2 { ... }
    ///   proc name(a: T, b: U) -> r1: R1, r2: R2 { ... }  (desugared to const name : sig = proc ...)
    fn parseProc(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_proc, "expected 'proc'");
        var opt_name: ?[]const u8 = null;
        if (self.peek().tag == .ident) {
            opt_name = self.advance().slice(self.source);
        }

        const sig_start = self.peek().start;
        var sig_end = sig_start;

        var params: std.ArrayListUnmanaged(ast.ProcParam) = .empty;
        if (self.peek().tag == .l_paren) {
            _ = self.advance();
            while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
                const pname_tok = try self.expect(.ident, "expected parameter name in proc");
                var ptype: ?[]const u8 = null;
                if (self.peek().tag == .colon) {
                    _ = self.advance();
                    const ptype_tok = try self.expect(.ident, "expected parameter type after ':'");
                    ptype = ptype_tok.slice(self.source);
                }
                try params.append(self.allocator, .{
                    .name = pname_tok.slice(self.source),
                    .type_name = ptype,
                });
                if (self.peek().tag == .comma) {
                    _ = self.advance();
                } else {
                    break;
                }
            }
            const rp = try self.expect(.r_paren, "expected ')' after proc parameters");
            sig_end = rp.end;
        }

        var returns: std.ArrayListUnmanaged(ast.ProcReturn) = .empty;
        if (self.peek().tag == .arrow) {
            _ = self.advance();
            while (self.peek().tag == .ident) {
                const first_tok = self.advance();
                if (self.peek().tag == .colon) {
                    _ = self.advance();
                    const t_tok = try self.expect(.ident, "expected return type after ':'");
                    sig_end = t_tok.end;
                    try returns.append(self.allocator, .{
                        .name = first_tok.slice(self.source),
                        .type_name = t_tok.slice(self.source),
                    });
                } else {
                    sig_end = first_tok.end;
                    try returns.append(self.allocator, .{
                        .name = null,
                        .type_name = first_tok.slice(self.source),
                    });
                }
                if (self.peek().tag == .comma) {
                    _ = self.advance();
                } else {
                    break;
                }
            }
        }

        const body = try self.parseBlock();
        const proc_node = try self.allocExpr(.{ .proc_lit = .{
            .params = try params.toOwnedSlice(self.allocator),
            .returns = try returns.toOwnedSlice(self.allocator),
            .body = body,
        } });

        if (opt_name) |name| {
            const sig = if (sig_end > sig_start) self.source[sig_start..sig_end] else null;
            return self.allocExpr(.{ .const_decl = .{
                .name = name,
                .type_name = sig,
                .value = proc_node,
            } });
        }

        return proc_node;
    }

    /// Parses `assert expr` or `assert expr, msg_expr` as syntax sugar for `assert(expr)` / `assert(expr, msg_expr)`.
    fn parseAssert(self: *Parser) ParseError!*ast.Expr {
        const kw = try self.expect(.kw_assert, "expected 'assert'");
        const cond = try self.parseExpr();
        var args: std.ArrayListUnmanaged(ast.CallArg) = .empty;
        try args.append(self.allocator, .{ .value = cond });
        if (self.peek().tag == .comma) {
            _ = self.advance();
            const msg = try self.parseExpr();
            try args.append(self.allocator, .{ .value = msg });
        }
        const callee = try self.allocExpr(.{ .ident = kw.slice(self.source) });
        return self.allocExpr(.{ .call = .{
            .callee = callee,
            .args = try args.toOwnedSlice(self.allocator),
            .propagate = false,
        } });
    }

    fn parseFail(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_fail, "expected 'fail'");
        const val = if (canStartExpr(self.peek().tag)) try self.parseExpr() else null;
        return self.allocExpr(.{ .fail_expr = val });
    }

    /// Parses `panic`, `panic msg`, `panic()`, or `panic(msg)` as call to `panic`.
    fn parsePanic(self: *Parser) ParseError!*ast.Expr {
        const kw = try self.expect(.kw_panic, "expected 'panic'");
        const callee = try self.allocExpr(.{ .ident = kw.slice(self.source) });
        if (self.peek().tag == .l_paren) {
            return self.parseCall(callee, false);
        }
        var args: std.ArrayListUnmanaged(ast.CallArg) = .empty;
        if (canStartExpr(self.peek().tag)) {
            try args.append(self.allocator, .{ .value = try self.parseExpr() });
        }
        return self.allocExpr(.{ .call = .{
            .callee = callee,
            .args = try args.toOwnedSlice(self.allocator),
            .propagate = false,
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
        var vals: std.ArrayListUnmanaged(*ast.Expr) = .empty;
        if (canStartExpr(self.peek().tag)) {
            try vals.append(self.allocator, try self.parseExpr());
            while (self.peek().tag == .comma) {
                _ = self.advance();
                if (!canStartExpr(self.peek().tag)) break;
                try vals.append(self.allocator, try self.parseExpr());
            }
        }
        return self.allocExpr(.{ .ret = try vals.toOwnedSlice(self.allocator) });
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
                const inner = try self.parseExpr();
                return self.allocExpr(.{ .comptime_expr = inner });
            },
            .kw_logic => {
                _ = self.advance();
                const inner = try self.parseUnary();
                return self.allocExpr(.{ .logic_expr = inner });
            },
            .kw_check => {
                _ = self.advance();
                const inner = try self.parseUnary();
                return self.allocExpr(.{ .check_expr = inner });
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
            .amp => {
                _ = self.advance();
                const operand = try self.parseUnary();
                return self.allocExpr(.{ .ref_expr = operand });
            },
            else => return self.parsePostfix(),
        }
    }

    fn parsePostfix(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePrimary();
        while (true) {
            if (self.peek().tag == .l_paren) {
                expr = try self.parseCall(expr, false);
            } else if (self.peek().tag == .l_bracket) {
                expr = try self.parseCall(expr, true);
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

    fn parseCall(self: *Parser, callee: *ast.Expr, propagate: bool) ParseError!*ast.Expr {
        const open_tag: lexer.Tag = if (propagate) .l_bracket else .l_paren;
        const close_tag: lexer.Tag = if (propagate) .r_bracket else .r_paren;
        _ = try self.expect(open_tag, if (propagate) "expected '['" else "expected '('");
        var args: std.ArrayListUnmanaged(ast.CallArg) = .empty;
        while (self.peek().tag != close_tag and self.peek().tag != .eof) {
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
        _ = try self.expect(close_tag, if (propagate) "expected ']' after arguments" else "expected ')' after arguments");
        return self.allocExpr(.{ .call = .{
            .callee = callee,
            .args = try args.toOwnedSlice(self.allocator),
            .propagate = propagate,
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
            .kw_proc => return self.parseProc(),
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
                const val = try self.parseOrXor();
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

test "parse procedures, multiple returns, failable calls, logic/check, assert sugar" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\proc divmod(a: int, b: int) -> q: int, r: int {
        \\    check (b != 0);
        \\    return a / b, a % b;
        \\}
        \\const f: int, int -> int, int = divmod;
        \\const q, r = divmod[10, 3];
        \\const ok = logic divmod[10, 0];
        \\assert q == 3, "bad quotient";
        \\assert ok == false;
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 6), prog.exprs.len);
    // `proc divmod(...)` desugars to `const divmod : ... = proc ...`
    try std.testing.expect(prog.exprs[0].* == .const_decl);
    try std.testing.expect(prog.exprs[0].const_decl.value.* == .proc_lit);
    try std.testing.expectEqual(@as(usize, 2), prog.exprs[0].const_decl.value.proc_lit.returns.len);
    try std.testing.expect(prog.exprs[1].* == .const_decl);
    try std.testing.expectEqualStrings("int, int -> int, int", prog.exprs[1].const_decl.type_name.?);
    try std.testing.expect(prog.exprs[2].* == .multi_const_decl);
    try std.testing.expect(prog.exprs[2].multi_const_decl.value.call.propagate == true);
    try std.testing.expect(prog.exprs[3].const_decl.value.* == .logic_expr);
    // `assert q == 3, "bad quotient"` desugars to call `assert(q == 3, "bad quotient")`
    try std.testing.expect(prog.exprs[4].* == .call);
    try std.testing.expectEqual(@as(usize, 2), prog.exprs[4].call.args.len);
    try std.testing.expect(prog.exprs[5].* == .call);
    try std.testing.expectEqual(@as(usize, 1), prog.exprs[5].call.args.len);
}

test "parse slice, fixed array, ref, multi-ptr types, and panic sugar" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\var s: int[] = (1, 2, 3);
        \\var a: int[4] = (1, 2, 3, 4);
        \\var r: &int = &s;
        \\var mp: int[&] = s;
        \\panic;
        \\panic "boom";
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 6), prog.exprs.len);
    try std.testing.expectEqualStrings("int[]", prog.exprs[0].var_decl.type_name.?);
    try std.testing.expectEqualStrings("int[4]", prog.exprs[1].var_decl.type_name.?);
    try std.testing.expectEqualStrings("&int", prog.exprs[2].var_decl.type_name.?);
    try std.testing.expect(prog.exprs[2].var_decl.value.?.* == .ref_expr);
    try std.testing.expectEqualStrings("int[&]", prog.exprs[3].var_decl.type_name.?);
    try std.testing.expect(prog.exprs[4].* == .call);
    try std.testing.expectEqual(@as(usize, 0), prog.exprs[4].call.args.len);
    try std.testing.expect(prog.exprs[5].* == .call);
    try std.testing.expectEqual(@as(usize, 1), prog.exprs[5].call.args.len);
}

test "parse higher-order type expressions: ! expr and type proc calls" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\proc List(T: type) -> type { return T; }
        \\var xs: List(int) = (1, 2, 3);
        \\var ys: ! List(string) = ("a", "b");
        \\var m: Map(string, int) = (a = 1);
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 4), prog.exprs.len);
    try std.testing.expectEqualStrings("List(int)", prog.exprs[1].var_decl.type_name.?);
    try std.testing.expectEqualStrings("! List(string)", prog.exprs[2].var_decl.type_name.?);
    try std.testing.expectEqualStrings("Map(string, int)", prog.exprs[3].var_decl.type_name.?);
}

test "parse top-level link and include file constructs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\link "libcrypto.so.3";
        \\include "libfoo.a";
        \\const x = 1;
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 1), prog.links.len);
    try std.testing.expectEqualStrings("libcrypto.so.3", prog.links[0].spec);
    try std.testing.expectEqual(@as(usize, 1), prog.includes.len);
    try std.testing.expectEqualStrings("libfoo.a", prog.includes[0].spec);
    try std.testing.expectEqual(@as(usize, 1), prog.exprs.len);
}
