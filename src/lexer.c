char *token_kw_table[TOKEN_NKW] = {
  "else",
  "filter",
  "func",
  "let",
  "map",
  "matches",
  "then",
  "\"\"\"",
};

#define KW_STR(i) token_kw_table[i - 128];

int token_is_keyword(
    enum token token,
    ) {
  return 
    token >= 128
    &&
    token <= 128 + TOKEN_KEYWORD_NUMBER
  ;
}

int token_is_single_char(
    enum token token,
    ) {
  return 
    token == '{' ||
    token == '}' ||
    token == '(' ||
    token == ')' ||
    token == '.' ||
    token == ';' ||
    token == ':' ||
    token == '=' ||
    token == '-' ||
    token == '+' ||
    token == '*' ||
    token == '/' ||
    token == '%' ||
    token == '#' ||
    token == '!' ||
    token == '&' ||
    token == '|' ||
    token == '<' ||
    token == '>'
  ;
}

void token_check_which(
    sz_cptr_t mem,
    sz_size_t in_off,
    sz_size_t in_len,
    sz_size_t out_len,
    enum token looking_for,
    uint64_t flags,
    ) {
  assert(flags == 0);
  *out_len = 0;
  const sz_cptr_t offset_ptr = mem + in_off;

  if (token_is_keyword(looking_for)) {
    char *kw_str = KW_STR(looking_for);
    int kw_str_len = strlen(kw_str);

    for (int i = 0; i != kw_str_len && i != in_len; i++) {
      if (kw_str[i] != offset_ptr[i]) {
        flags |= TOK_NOTTHISONE;
        return;
      }
      out_len++;
    }

    if (kw_str_len > in_len) {
      flags |= TOK_CUTOFF;
    }

    return;
  }

  if (token_is_single_char(looking_for)) {
    if (in_len == 0) {
      flags |= TOK_CUTOFF;
      return;
    }

    if (*offset_ptr != looking_for) {
      flags |= TOK_NOTTHISONE;
      return;
    }

    out_len++;
    return;
  }

  if (looking_for == IDENTIFIER) {
    if (in_len == 0) {
      flags |= TOK_CUTOFF;
      return;
    }

    uint32_t codepoint;
    uint32_t state = 0;
    for (; *s; ++s) {
      out_len++;
      if (!decode(&state, &codepoint, *s)) break;
      else {
        flags 
      }
    }

  }
}
