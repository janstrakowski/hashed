#ifndef TEXT_SCANNER_H
#define TEXT_SCANNER_H

#include <stddef.h>
#include <stdint.h>

#define TEXT_SCANNER_BROKEN_ENCODING 0x1
#define TEXT_SCANNER_EOF 0x2
#define TEXT_SCANNER_AFTER_CR 0x4

struct text_scanner {
  const char *text;
  size_t text_len;
  uint32_t codepoint;
  size_t flags;
  struct text_point place;
  struct text_point last_place;
};

void text_scanner_next(struct text_scanner *scanner);
void text_scanner_begin(struct text_scanner *scanner, const char *text, size_t text_len);

enum codepoint_class text_scanner_codepoint_class(struct text_scanner *scanner);

#endif
