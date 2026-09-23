#include "parser.h"
#include "assert.h"
#include <unicode/uchar.h>

int is_whitespace_codepoint(uint32_t codepoint) {
  return u_hasBinaryProperty(c, UCHAR_WHITE_SPACE);
}

int parse_whitespace(struct text_scanner *scanner, struct whitespace *whitespace) {
  assert(!(scanner->flags & TEXT_SCANNER_BROKEN_ENCODING));
  assert(!(scanner->flags & TEXT_SCANNER_BEGINNING));
  whitespace->start = scanner->place;
  int at_least_one = 0;
  while (!(scanner->flags & TEXT_SCANNER_EOF) && is_whitespace_codepoint(scanner->codepoint)) {
    if (!at_least_one) at_least_one = 1;
    text_scanner_next(scanner);
    assert(!(scanner->flags & TEXT_SCANNER_BROKEN_ENCODING));
    assert(!(scanner->flags & TEXT_SCANNER_BEGINNING));
  }
  whitespace->end = scanner->last_place;
  return !at_least_one;
}

enum parse_comment_start_marker_error parse_comment_start_marker(struct text_scanner *scanner, struct comment_start_marker *marker) {
  assert(!(scanner->flags & TEXT_SCANNER_BROKEN_ENCODING));
  assert(!(scanner->flags & TEXT_SCANNER_BEGINNING));
  comment_start_marker->start = scanner->place;
  if (scanner->codepoint != '/') {
    comment_start_marker->end = scanner->place;
    return COMMENT_START_MARKER_MISSING_SLASH;
  }
  text_scanner_next(scanner);
  if (scanner->codepoint != '*') {
    comment_start_marker->end = scanner->place;
    return COMMENT_START_MARKER_MISSING_ASTERISK;
  }
  text_scanner_next(scanner);
}
