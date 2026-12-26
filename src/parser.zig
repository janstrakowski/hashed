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

    /// Accepts an identifier or any contextual keyword in positions where keywords have no special meaning.
    fn expectWord(self: *Parser, msg: []const u8) ParseError!lexer.Token {
        if (!lexer.Lexer.isWord(self.peek().tag)) {
            return self.fail(msg, error.ExpectedIdentifier);
        }
        return self.advance();
    }

    fn allocExpr(self: *Parser, value: ast.Expr) ParseError!*ast.Expr {
        const node = try self.allocator.create(ast.Expr);
        node.* = value;
        return node;
    }

    fn allocType(self: *Parser, value: ast.TypeExpr) ParseError!*ast.TypeExpr {
        const node = try self.allocator.create(ast.TypeExpr);
        node.* = value;
        return node;
    }

    pub fn parseProgram(self: *Parser) ParseError!ast.Program {
        var nostdlib = false;
        var links: std.ArrayListUnmanaged(ast.LibDirective) = .empty;
        var includes: std.ArrayListUnmanaged(ast.LibDirective) = .empty;
        var build_blocks: std.ArrayListUnmanaged(*ast.Expr) = .empty;
        var exprs: std.ArrayListUnmanaged(*ast.Expr) = .empty;

        while (self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            if (self.peek().tag == .kw_nostdlib) {
                _ = self.advance();
                nostdlib = true;
                if (self.peek().tag == .semicolon) _ = self.advance();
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
            .nostdlib = nostdlib,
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
        if (lexer.Lexer.isWord(tok.tag)) {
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

    fn parseBlockBody(self: *Parser, end_tag: lexer.Tag) ParseError!*ast.Expr {
        var items: std.ArrayListUnmanaged(*ast.Expr) = .empty;

        while (self.peek().tag != end_tag and self.peek().tag != .eof) {
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
                continue;
            }
            const item = try self.parseExpr();
            try items.append(self.allocator, item);
            if (self.peek().tag == .semicolon) {
                _ = self.advance();
            } else if (self.peek().tag != end_tag) {
                return self.fail("expected ';' or closing brace in block", error.UnexpectedToken);
            }
        }

        return self.allocExpr(.{ .block = try items.toOwnedSlice(self.allocator) });
    }

    fn parseBlock(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.l_brace, "expected '{'");
        const blk_expr = try self.parseBlockBody(.r_brace);
        _ = try self.expect(.r_brace, "expected '}'");
        return blk_expr;
    }

    /// Parses a statement or expression (Level 10).
    pub fn parseExpr(self: *Parser) ParseError!*ast.Expr {
        switch (self.peek().tag) {
            .kw_const => return self.parseDecl(.@"const"),
            .kw_var => return self.parseDecl(.@"var"),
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

        // Try AssignStmt: AssignTarget { ',' AssignTarget } '=' Expr
        if (try self.tryParseAssignStmt()) |assign_expr| {
            return assign_expr;
        }

        return self.parseCheck();
    }

    fn tryParseAssignStmt(self: *Parser) ParseError!?*ast.Expr {
        const saved_pos = self.pos;
        const saved_err = self.error_msg;
        const saved_line = self.error_line;
        const saved_col = self.error_col;

        // Quick reject if starting token cannot start an AssignTarget.
        const first_tag = self.peek().tag;
        if (first_tag != .drop_token and
            first_tag != .ident and
            first_tag != .l_paren and
            first_tag != .kw_else and
            first_tag != .kw_link and
            first_tag != .kw_include and
            first_tag != .kw_nostdlib)
        {
            return null;
        }

        var targets: std.ArrayListUnmanaged(ast.AssignTarget) = .empty;
        while (true) {
            if (self.peek().tag == .drop_token) {
                _ = self.advance();
                try targets.append(self.allocator, .drop);
            } else {
                const target_expr = self.parsePostfix() catch {
                    self.pos = saved_pos;
                    self.error_msg = saved_err;
                    self.error_line = saved_line;
                    self.error_col = saved_col;
                    return null;
                };
                try targets.append(self.allocator, .{ .expr = target_expr });
            }
            if (self.peek().tag == .comma) {
                _ = self.advance();
                continue;
            }
            break;
        }

        if (self.peek().tag != .eq) {
            // Not an assignment; backtrack and parse as expression.
            self.pos = saved_pos;
            self.error_msg = saved_err;
            self.error_line = saved_line;
            self.error_col = saved_col;
            return null;
        }

        _ = self.advance(); // '='
        const value = try self.parseExpr();
        return try self.allocExpr(.{ .assign = .{
            .targets = try targets.toOwnedSlice(self.allocator),
            .value = value,
        } });
    }

    fn parseBindTarget(self: *Parser) ParseError!ast.BindTarget {
        var name: ?[]const u8 = null;
        if (self.peek().tag == .drop_token) {
            _ = self.advance();
            name = null;
        } else {
            const tok = try self.expectWord("expected identifier or '_' in declaration");
            name = tok.slice(self.source);
        }
        var type_expr: ?*ast.TypeExpr = null;
        if (self.peek().tag == .colon) {
            _ = self.advance();
            type_expr = try self.parseTypeExpr();
        }
        return .{ .name = name, .type_expr = type_expr };
    }

    fn parseDecl(self: *Parser, kind: ast.DeclKind) ParseError!*ast.Expr {
        _ = self.advance(); // 'const' or 'var'
        var targets: std.ArrayListUnmanaged(ast.BindTarget) = .empty;
        try targets.append(self.allocator, try self.parseBindTarget());
        while (self.peek().tag == .comma) {
            _ = self.advance();
            try targets.append(self.allocator, try self.parseBindTarget());
        }
        var value: ?*ast.Expr = null;
        if (self.peek().tag == .eq) {
            _ = self.advance();
            value = try self.parseExpr();
        } else if (targets.items.len == 1 and targets.items[0].type_expr == null) {
            return self.fail(
                if (kind == .@"const")
                    "const declaration must have a type annotation or an initial value"
                else
                    "var declaration must have a type annotation or an initial value",
                error.InvalidVarDecl,
            );
        }
        return self.allocExpr(.{ .decl = .{
            .kind = kind,
            .targets = try targets.toOwnedSlice(self.allocator),
            .value = value,
        } });
    }

    fn parseSetAssign(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_set, "expected 'set'");
        var targets: std.ArrayListUnmanaged(ast.AssignTarget) = .empty;
        while (true) {
            if (self.peek().tag == .drop_token) {
                _ = self.advance();
                try targets.append(self.allocator, .drop);
            } else {
                const target_expr = try self.parsePostfix();
                try targets.append(self.allocator, .{ .expr = target_expr });
            }
            if (self.peek().tag == .comma) {
                _ = self.advance();
                continue;
            }
            break;
        }
        _ = try self.expect(.eq, "expected '=' in set assignment");
        const value = try self.parseExpr();
        return self.allocExpr(.{ .assign = .{
            .targets = try targets.toOwnedSlice(self.allocator),
            .value = value,
        } });
    }

    /// Parses a TypeExpr per spec §4:
    ///   TypeExpr    = ProcType | PostfixType ;
    ///   ProcType    = TypeList '->' ReturnSpec ;
    ///   PostfixType = PrimaryType { '::' Ident | '(' [ ArgList ] ')' | '[' [ Expr | '&' ] ']' } ;
    ///   PrimaryType = '&' TypeExpr | '!' Expr | '(' TypeExpr ')' | Ident ;
    pub fn parseTypeExpr(self: *Parser) ParseError!*ast.TypeExpr {
        const first = try self.parsePostfixType();
        if (self.peek().tag == .arrow) {
            _ = self.advance(); // '->'
            const params = try self.allocator.alloc(*ast.TypeExpr, 1);
            params[0] = first;
            const returns = try self.parseReturnSpec();
            return self.allocType(.{ .proc_type = .{
                .params = params,
                .returns = returns,
            } });
        }

        // Check for multi-param proc type `T1, T2 -> R1, R2` using backtracking.
        if (self.peek().tag == .comma) {
            const saved_pos = self.pos;
            const saved_err = self.error_msg;
            const saved_line = self.error_line;
            const saved_col = self.error_col;

            var params: std.ArrayListUnmanaged(*ast.TypeExpr) = .empty;
            try params.append(self.allocator, first);
            var ok = true;
            while (self.peek().tag == .comma) {
                _ = self.advance();
                const next_t = self.parsePostfixType() catch {
                    ok = false;
                    break;
                };
                try params.append(self.allocator, next_t);
            }
            if (ok and self.peek().tag == .arrow) {
                _ = self.advance(); // '->'
                const returns = try self.parseReturnSpec();
                return self.allocType(.{ .proc_type = .{
                    .params = try params.toOwnedSlice(self.allocator),
                    .returns = returns,
                } });
            }
            // Restore; comma belongs to enclosing construct (e.g. `const a: T, b: U = ...`).
            self.pos = saved_pos;
            self.error_msg = saved_err;
            self.error_line = saved_line;
            self.error_col = saved_col;
        }

        return first;
    }

    fn parsePostfixType(self: *Parser) ParseError!*ast.TypeExpr {
        var ty = try self.parsePrimaryType();
        while (true) {
            if (self.peek().tag == .colon_colon) {
                _ = self.advance();
                const name_tok = try self.expectWord("expected associated constant name after '::'");
                ty = try self.allocType(.{ .assoc = .{
                    .target = ty,
                    .name = name_tok.slice(self.source),
                } });
            } else if (self.peek().tag == .l_paren) {
                _ = self.advance();
                var args: std.ArrayListUnmanaged(ast.CallArg) = .empty;
                while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
                    if (lexer.Lexer.isWord(self.peek().tag) and self.peekAt(1).tag == .eq) {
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
                _ = try self.expect(.r_paren, "expected ')' in type application");
                ty = try self.allocType(.{ .apply = .{
                    .callee = ty,
                    .args = try args.toOwnedSlice(self.allocator),
                } });
            } else if (self.peek().tag == .l_bracket) {
                _ = self.advance(); // '['
                if (self.peek().tag == .r_bracket) {
                    _ = self.advance();
                    ty = try self.allocType(.{ .slice = ty });
                } else if (self.peek().tag == .amp and self.peekAt(1).tag == .r_bracket) {
                    _ = self.advance(); // '&'
                    _ = self.advance(); // ']'
                    ty = try self.allocType(.{ .multi_ptr = ty });
                } else {
                    const len_expr = try self.parseExpr();
                    _ = try self.expect(.r_bracket, "expected ']' in array type");
                    ty = try self.allocType(.{ .array = .{
                        .elem = ty,
                        .len = len_expr,
                    } });
                }
            } else {
                break;
            }
        }
        return ty;
    }

    fn parsePrimaryType(self: *Parser) ParseError!*ast.TypeExpr {
        const tok = self.peek();
        switch (tok.tag) {
            .amp => {
                _ = self.advance();
                const inner = try self.parseTypeExpr();
                return self.allocType(.{ .ref = inner });
            },
            .bang => {
                _ = self.advance();
                const inner = try self.parsePostfix();
                return self.allocType(.{ .comptime_type = inner });
            },
            .l_paren => {
                _ = self.advance();
                if (self.peek().tag == .r_paren) {
                    _ = self.advance();
                    return self.allocType(.{ .ident = "unit" });
                }
                const inner = try self.parseTypeExpr();
                _ = try self.expect(.r_paren, "expected ')' in type expression");
                return inner;
            },
            else => {
                if (lexer.Lexer.isWord(tok.tag)) {
                    _ = self.advance();
                    return self.allocType(.{ .ident = tok.slice(self.source) });
                }
                return self.fail("expected type expression", error.UnexpectedToken);
            },
        }
    }

    fn parseReturnSpec(self: *Parser) ParseError![]const ast.ProcReturn {
        var returns: std.ArrayListUnmanaged(ast.ProcReturn) = .empty;
        while (true) {
            if (self.peek().tag == .l_brace or
                self.peek().tag == .eq or
                self.peek().tag == .semicolon or
                self.peek().tag == .r_paren or
                self.peek().tag == .r_brace or
                self.peek().tag == .eof)
            {
                break;
            }
            if (lexer.Lexer.isWord(self.peek().tag) and self.peekAt(1).tag == .colon) {
                const name_tok = self.advance();
                _ = self.advance(); // ':'
                const ty = try self.parsePostfixType();
                try returns.append(self.allocator, .{
                    .name = name_tok.slice(self.source),
                    .type_expr = ty,
                });
            } else {
                const ty = try self.parsePostfixType();
                try returns.append(self.allocator, .{
                    .name = null,
                    .type_expr = ty,
                });
            }
            if (self.peek().tag == .comma) {
                _ = self.advance();
            } else {
                break;
            }
        }
        return returns.toOwnedSlice(self.allocator);
    }

    /// Parses:
    ///   proc { ... }
    ///   proc (a: T, b: U = def) -> R1, R2 { ... }
    ///   proc name(a: T, b: U) -> r1: R1, r2: R2 { ... }  (desugared to const name : sig = proc ...)
    fn parseProc(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_proc, "expected 'proc'");
        var opt_name: ?[]const u8 = null;
        if (lexer.Lexer.isWord(self.peek().tag) and self.peek().tag != .kw_proc) {
            opt_name = self.advance().slice(self.source);
        }

        var params: std.ArrayListUnmanaged(ast.ProcParam) = .empty;
        if (self.peek().tag == .l_paren) {
            _ = self.advance();
            while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
                const pname_tok = try self.expectWord("expected parameter name in proc");
                var ptype: ?*ast.TypeExpr = null;
                if (self.peek().tag == .colon) {
                    _ = self.advance();
                    ptype = try self.parseTypeExpr();
                }
                var default_val: ?*ast.Expr = null;
                if (self.peek().tag == .eq) {
                    _ = self.advance();
                    default_val = try self.parseExpr();
                }
                try params.append(self.allocator, .{
                    .name = pname_tok.slice(self.source),
                    .type_expr = ptype,
                    .default = default_val,
                });
                if (self.peek().tag == .comma) {
                    _ = self.advance();
                } else {
                    break;
                }
            }
            _ = try self.expect(.r_paren, "expected ')' after proc parameters");
        }

        var returns: []const ast.ProcReturn = &.{};
        if (self.peek().tag == .arrow) {
            _ = self.advance();
            returns = try self.parseReturnSpec();
        }

        const body = try self.parseBlock();
        const param_slice = try params.toOwnedSlice(self.allocator);
        const proc_node = try self.allocExpr(.{ .proc_lit = .{
            .params = param_slice,
            .returns = returns,
            .body = body,
        } });

        if (opt_name) |name| {
            var proc_type_expr: ?*ast.TypeExpr = null;
            var all_typed = true;
            for (param_slice) |p| {
                if (p.type_expr == null) {
                    all_typed = false;
                    break;
                }
            }
            if (all_typed and (param_slice.len > 0 or returns.len > 0)) {
                const p_types = try self.allocator.alloc(*ast.TypeExpr, param_slice.len);
                for (param_slice, 0..) |p, i| p_types[i] = p.type_expr.?;
                proc_type_expr = try self.allocType(.{ .proc_type = .{
                    .params = p_types,
                    .returns = returns,
                } });
            }
            const targets = try self.allocator.alloc(ast.BindTarget, 1);
            targets[0] = .{ .name = name, .type_expr = proc_type_expr };
            return self.allocExpr(.{ .decl = .{
                .kind = .@"const",
                .targets = targets,
                .value = proc_node,
            } });
        }

        return proc_node;
    }

    fn parseAssert(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_assert, "expected 'assert'");
        const cond = try self.parseExpr();
        var msg: ?*ast.Expr = null;
        if (self.peek().tag == .comma) {
            _ = self.advance();
            msg = try self.parseExpr();
        }
        return self.allocExpr(.{ .assert_expr = .{
            .cond = cond,
            .msg = msg,
        } });
    }

    fn parseFail(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_fail, "expected 'fail'");
        return self.allocExpr(.fail_expr);
    }

    fn parsePanic(self: *Parser) ParseError!*ast.Expr {
        _ = try self.expect(.kw_panic, "expected 'panic'");
        const msg = if (canStartExpr(self.peek().tag)) try self.parseExpr() else null;
        return self.allocExpr(.{ .panic_expr = msg });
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
            .eof, .semicolon, .r_brace, .r_paren, .r_bracket, .comma, .interp_end => false,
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

    /// Level 9: `check` and `logic` (binds looser than `or` / `xor`).
    fn parseCheck(self: *Parser) ParseError!*ast.Expr {
        switch (self.peek().tag) {
            .kw_check => {
                _ = self.advance();
                const inner = try self.parseCheck();
                return self.allocExpr(.{ .check_expr = inner });
            },
            .kw_logic => {
                _ = self.advance();
                const inner = try self.parseCheck();
                return self.allocExpr(.{ .logic_expr = inner });
            },
            else => return self.parseOrXor(),
        }
    }

    /// Level 8: `or`, `xor`.
    fn parseOrXor(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseAnd();
        while (self.peek().tag == .kw_or or self.peek().tag == .kw_xor) {
            const op: ast.BinaryOp = if (self.advance().tag == .kw_or) .@"or" else .xor;
            const right = try self.parseAnd();
            left = try self.allocExpr(.{ .binary = .{ .op = op, .left = left, .right = right } });
        }
        return left;
    }

    /// Level 7: `and`.
    fn parseAnd(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseComparison();
        while (self.peek().tag == .kw_and) {
            _ = self.advance();
            const right = try self.parseComparison();
            left = try self.allocExpr(.{ .binary = .{ .op = .@"and", .left = left, .right = right } });
        }
        return left;
    }

    /// Level 6: `==`, `!=`, `<`, `>`, `<=`, `>=`.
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

    /// Level 5: `+`, `-`.
    fn parseTerm(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseFactor();
        while (self.peek().tag == .plus or self.peek().tag == .minus) {
            const op: ast.BinaryOp = if (self.advance().tag == .plus) .add else .sub;
            const right = try self.parseFactor();
            left = try self.allocExpr(.{ .binary = .{ .op = op, .left = left, .right = right } });
        }
        return left;
    }

    /// Level 4: `*`, `/`, `%`.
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

    /// Level 3: `!`, `not`, `-`, `+`, `&`.
    fn parseUnary(self: *Parser) ParseError!*ast.Expr {
        switch (self.peek().tag) {
            .bang => {
                _ = self.advance();
                const inner = try self.parseExpr();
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
            .amp => {
                _ = self.advance();
                const operand = try self.parseUnary();
                return self.allocExpr(.{ .ref_expr = operand });
            },
            else => return self.parseCast(),
        }
    }

    /// Level 2: `expr : TypeExpr` (left-to-right).
    fn parseCast(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePostfix();
        while (self.peek().tag == .colon) {
            _ = self.advance();
            const target = try self.parseTypeExpr();
            expr = try self.allocExpr(.{ .cast_expr = .{
                .expr = expr,
                .target = target,
            } });
        }
        return expr;
    }

    /// Level 1: `::`, `.:`, `.ident`, `(...)`, `[...]`.
    fn parsePostfix(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePrimary();
        while (true) {
            if (self.peek().tag == .l_paren) {
                expr = try self.parseCall(expr, false);
            } else if (self.peek().tag == .l_bracket) {
                expr = try self.parseCall(expr, true);
            } else if (self.peek().tag == .colon_colon) {
                _ = self.advance();
                const name_tok = try self.expectWord("expected associated constant name after '::'");
                expr = try self.allocExpr(.{ .assoc_access = .{
                    .target = expr,
                    .name = name_tok.slice(self.source),
                    .is_val = false,
                } });
            } else if (self.peek().tag == .dot_colon) {
                _ = self.advance();
                const name_tok = try self.expectWord("expected associated constant name after '.:'");
                expr = try self.allocExpr(.{ .assoc_access = .{
                    .target = expr,
                    .name = name_tok.slice(self.source),
                    .is_val = true,
                } });
            } else if (self.peek().tag == .dot) {
                _ = self.advance();
                const field_tok = try self.expectWord("expected field name after '.'");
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
            if (lexer.Lexer.isWord(self.peek().tag) and self.peekAt(1).tag == .eq) {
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
            .ident, .kw_else, .kw_link, .kw_include, .kw_nostdlib => {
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
                    const expr = try self.parseBlockBody(.interp_end);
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

        // Structs take precedence over assignment inside (...); contextual keywords allowed as field names.
        if (lexer.Lexer.isWord(self.peek().tag) and self.peekAt(1).tag == .eq) {
            var fields: std.ArrayListUnmanaged(ast.Field) = .empty;
            while (self.peek().tag != .r_paren and self.peek().tag != .eof) {
                const name_tok = try self.expectWord("expected field name in struct literal");
                _ = try self.expect(.eq, "expected '=' in struct literal");
                const val = try self.parseCheck();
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
        var exp_str = text[e_idx + 1 ..];
        const mantissa = try std.fmt.parseFloat(f64, mantissa_str);
        var sign: f64 = 1.0;
        if (exp_str.len > 0 and exp_str[0] == '-') {
            sign = -1.0;
            exp_str = exp_str[1..];
        } else if (exp_str.len > 0 and exp_str[0] == '+') {
            exp_str = exp_str[1..];
        }
        const exp: f64 = if (exp_str.len == 0) sign else sign * @as(f64, @floatFromInt(try std.fmt.parseInt(u32, exp_str, 10)));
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
    var exp_str = body[p_idx + 1 ..];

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

    var sign: f64 = 1.0;
    if (exp_str.len > 0 and exp_str[0] == '-') {
        sign = -1.0;
        exp_str = exp_str[1..];
    } else if (exp_str.len > 0 and exp_str[0] == '+') {
        exp_str = exp_str[1..];
    }

    const exp_val: f64 = if (exp_str.len == 0)
        sign
    else blk: {
        var e: i64 = 0;
        for (exp_str) |c| {
            e = e * 16 + @as(i64, lexer.hexVal(c));
        }
        break :blk sign * @as(f64, @floatFromInt(e));
    };

    return (int_val + frac_val) * std.math.pow(f64, 2.0, exp_val);
}

fn formatTypeToSlice(alloc: std.mem.Allocator, ty: *const ast.TypeExpr) ![]const u8 {
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try ty.format(&w);
    return try alloc.dupe(u8, w.buffered());
}

test "parse literals, empty prefixes, float defaults and signed exponents" {
    try std.testing.expectEqual(@as(i128, 0), try parseIntLiteral("0b"));
    try std.testing.expectEqual(@as(i128, 10), try parseIntLiteral("0b1010"));
    try std.testing.expectEqual(@as(i128, 0), try parseIntLiteral("0o"));
    try std.testing.expectEqual(@as(i128, 493), try parseIntLiteral("0o755"));
    try std.testing.expectEqual(@as(i128, 0), try parseIntLiteral("0x"));
    try std.testing.expectEqual(@as(i128, 0xAF), try parseIntLiteral("0xAF"));
    try std.testing.expectApproxEqAbs(@as(f64, 15.0), try parseDecFloatLiteral("1.5e"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), try parseDecFloatLiteral("1.5e-1"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), try parseHexFloatLiteral("0x1.8p"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 12.0), try parseHexFloatLiteral("0x1.8p3"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), try parseHexFloatLiteral("0x1.8p-1"), 1e-9);
}

test "parse struct precedence, tuples, calls, control flow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\nostdlib;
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

    try std.testing.expect(prog.nostdlib);
    try std.testing.expectEqual(@as(usize, 1), prog.build_blocks.len);
    try std.testing.expectEqual(@as(usize, 5), prog.exprs.len);
    try std.testing.expect(prog.exprs[0].decl.value.?.* == .struct_lit);
    try std.testing.expect(prog.exprs[1].decl.value.?.* == .tuple);
    try std.testing.expect(prog.exprs[2].decl.value.?.* == .comptime_expr);
    try std.testing.expect(prog.exprs[3].* == .call);
    try std.testing.expect(prog.exprs[4].* == .loop_expr);
}

test "parse procedures, multiple returns, failable calls, logic/check, assert/fail/panic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\proc divmod(a: int, b: int = 1) -> q: int, r: int {
        \\    check b != 0 and a >= 0;
        \\    return a / b, a % b;
        \\}
        \\const f: int, int -> int, int = divmod;
        \\const q, _ = divmod[10, 3];
        \\const ok = logic divmod[10, 0];
        \\assert q == 3, "bad quotient";
        \\if false { fail; }
        \\panic "boom";
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 7), prog.exprs.len);
    try std.testing.expect(prog.exprs[0].* == .decl);
    const proc_lit = prog.exprs[0].decl.value.?.proc_lit;
    try std.testing.expectEqual(@as(usize, 2), proc_lit.returns.len);
    try std.testing.expect(proc_lit.params[1].default != null);
    // `check b != 0 and a >= 0` binds looser than `and`
    const check_node = proc_lit.body.block[0];
    try std.testing.expect(check_node.* == .check_expr);
    try std.testing.expect(check_node.check_expr.* == .binary);
    try std.testing.expectEqual(ast.BinaryOp.@"and", check_node.check_expr.binary.op);

    try std.testing.expectEqualStrings("int, int -> int, int", try formatTypeToSlice(alloc, prog.exprs[1].decl.targets[0].type_expr.?));
    try std.testing.expect(prog.exprs[2].decl.targets[1].name == null); // drop '_'
    try std.testing.expect(prog.exprs[2].decl.value.?.call.propagate == true);
    try std.testing.expect(prog.exprs[3].decl.value.?.* == .logic_expr);
    try std.testing.expect(prog.exprs[4].* == .assert_expr);
    try std.testing.expect(prog.exprs[4].assert_expr.msg != null);
    try std.testing.expect(prog.exprs[5].if_expr.then_branch.block[0].* == .fail_expr);
    try std.testing.expect(prog.exprs[6].* == .panic_expr);
}

test "parse contextual keywords, ::, .:, cast, postfix assign, and block interpolation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\const x = obj.if;
        \\const y = T::set;
        \\const z = v.:var : i32;
        \\const s = (var = 1, loop = 2);
        \\arr(0) = 42;
        \\s.var = 7;
        \\_ = foo(if = 3);
        \\const msg = "sum=${const a = 1; a + 2}";
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 8), prog.exprs.len);
    try std.testing.expectEqualStrings("if", prog.exprs[0].decl.value.?.field_access.field);
    try std.testing.expectEqualStrings("set", prog.exprs[1].decl.value.?.assoc_access.name);
    try std.testing.expect(!prog.exprs[1].decl.value.?.assoc_access.is_val);
    try std.testing.expect(prog.exprs[2].decl.value.?.* == .cast_expr);
    try std.testing.expect(prog.exprs[2].decl.value.?.cast_expr.expr.assoc_access.is_val);
    try std.testing.expectEqualStrings("var", prog.exprs[3].decl.value.?.struct_lit[0].name);
    try std.testing.expect(prog.exprs[4].* == .assign);
    try std.testing.expect(prog.exprs[4].assign.targets[0].expr.* == .call);
    try std.testing.expect(prog.exprs[5].* == .assign);
    try std.testing.expect(prog.exprs[5].assign.targets[0].expr.* == .field_access);
    try std.testing.expect(prog.exprs[6].assign.targets[0] == .drop);
    try std.testing.expectEqualStrings("if", prog.exprs[6].assign.value.call.args[0].name.?);
    const interp = prog.exprs[7].decl.value.?.string[1].expr;
    try std.testing.expect(interp.* == .block);
    try std.testing.expectEqual(@as(usize, 2), interp.block.len);
}

test "parse slice, fixed array, ref, multi-ptr, assoc, and comptime type expressions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const src =
        \\var s: int[] = (1, 2, 3);
        \\var a: int[4] = (1, 2, 3, 4);
        \\var r: &int = &s;
        \\var mp: int[&] = s;
        \\var xs: List(int);
        \\var ys: !List(string);
        \\var m: Map(string, int);
        \\var z: Outer::Inner;
    ;
    const tokens = try lexer.Lexer.tokenizeAll(alloc, src);
    var parser = Parser.init(alloc, src, tokens);
    const prog = try parser.parseProgram();

    try std.testing.expectEqual(@as(usize, 8), prog.exprs.len);
    try std.testing.expectEqualStrings("int[]", try formatTypeToSlice(alloc, prog.exprs[0].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("int[4]", try formatTypeToSlice(alloc, prog.exprs[1].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("&int", try formatTypeToSlice(alloc, prog.exprs[2].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("int[&]", try formatTypeToSlice(alloc, prog.exprs[3].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("List(int)", try formatTypeToSlice(alloc, prog.exprs[4].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("!List(string)", try formatTypeToSlice(alloc, prog.exprs[5].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("Map(string, int)", try formatTypeToSlice(alloc, prog.exprs[6].decl.targets[0].type_expr.?));
    try std.testing.expectEqualStrings("Outer::Inner", try formatTypeToSlice(alloc, prog.exprs[7].decl.targets[0].type_expr.?));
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
