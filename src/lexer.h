#ifndef lexer_h
#define lexer_h

enum token : unsigned char {
  OPENING_BRACE = '{',
  CLOSING_BRACE = '}',
  DOUBLE_QUOTE = '"',
  OPENING_PARENTHESIS = '(',
  CLOSING_PARENTHESIS = ')',
  DOT = '.',
  SEMICOLON = ';',
  COLON = ':',
  EQUAL_SIGN = '=',
  DASH = '-',
  PLUS_SIGN = '+',
  ASTERISK = '*',
  SLASH = '/',
  PERCENT_SIGN = '%',
  HASH = '#',
  EXCLAMATION_MARK = '!',
  AMPERSAND = '&',
  PIPE = '|',
  LESS_THAN_SIGN = '<',
  GREATER_THAN_SIGN = '>',

  KW_ELSE = 128,
  KW_FILTER,
  KW_FUNC,
  KW_LET,
  KW_MAP,
  KW_MATCHES,
  KW_THEN,
  3DOUBLE_QUOTE,
  // Remember to update
  // TOKEN_KEYWORD_NUMBER and
  // token_kwtable

  IDENTIFIER,
  DEC_DIGITS,
  HEX_DIGITS,
  OCT_DIGITS,
  BIN_DIGITS,
};

#define TOKEN_NKW 8

#define TOK_NOTTHISONE 0x1
#define TOK_CUTOFF 0x2

void token_check_which(
    sz_cptr_t mem,
    sz_size_t in_off,
    sz_size_t in_len,
    sz_size_t out_len,
    enum token looking_for,
    uint64_t flags,
    );

#endif
