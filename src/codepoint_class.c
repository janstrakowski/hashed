#include "codepoint_class.h"
#include <unicode/uchar.h>

enum group classify_codepoint(uint32_t codepoint) {
  if (!u_isdefined(codepoint)) return CODEPOINT_CLASS_UNDEFINED_CODEPOINT;

  if (codepoint >= '0' && codepoint <= '9') return CODEPOINT_CLASS_DECIMAL_DIGITS;
  if (u_hasBinaryProperty(codepoint, UCHAR_WHITE_SPACE)) return CODEPOINT_CLASS_WHITESPACE;
  if (u_hasBinaryProperty(codepoint, UCHAR_XID_START)) return CODEPOINT_CLASS_IDENTIFIER_FIRST_CODEPOINT;
  if (u_hasBinaryProperty(codepoint, UCHAR_XID_CONTINUE)) return CODEPOINT_CLASS_IDENTIFIER_OTHER_CODEPOINTS;
  if (codepoint == '+') return CODEPOINT_CLASS_PLUS;
  if (codepoint == '-') return CODEPOINT_CLASS_MINUS;
  if (codepoint == '=') return CODEPOINT_CLASS_EQUAL_SIGN;
  if (codepoint == '*') return CODEPOINT_CLASS_ASTERISK;
  if (codepoint == '!') return CODEPOINT_CLASS_EXCLAMATION_MARK;
  if (codepoint == '%') return CODEPOINT_CLASS_PERCENT_SIGN;
  if (codepoint == '&') return CODEPOINT_CLASS_AMPERSAND;
  if (codepoint == '(') return CODEPOINT_CLASS_OPENING_PARETHESIS;
  if (codepoint == ')') return CODEPOINT_CLASS_CLOSING_PARETHESIS;
  if (codepoint == '[') return CODEPOINT_CLASS_OPENING_BRACKET;
  if (codepoint == ']') return CODEPOINT_CLASS_CLOSING_BRACKET;
  if (codepoint == '{') return CODEPOINT_CLASS_OPENING_BRACE;
  if (codepoint == '}') return CODEPOINT_CLASS_CLOSING_BRACE;
  if (codepoint == '|') return CODEPOINT_CLASS_CLOSING_PIPE;
  if (codepoint == '/') return CODEPOINT_CLASS_CLOSING_SLASH;
  if (codepoint == '"') return CODEPOINT_CLASS_DOUBLE_QUOTE;
  if (codepoint == ''') return CODEPOINT_CLASS_SINGLE_QUOTE;
  if (codepoint == '>') return CODEPOINT_CLASS_GREATER_THAN_SIGN;
  if (codepoint == '<') return CODEPOINT_CLASS_LESS_THAN_SIGN;
  if (codepoint == '.') return CODEPOINT_CLASS_DOT;
  if (codepoint == ',') return CODEPOINT_CLASS_COMMA;
  return CODEPOINT_CLASS_OTHER;
}
