#ifndef TEXT_SCANNER_H
#define TEXT_SCANNER_H

#include <stddef.h>
#include <stdint.h>
#include "text_point.h"

struct text_scanner {
  const char *text;
  size_t text_len;
  uint32_t codepoint;
  size_t flags;
  struct text_point place;
};

void text_scanner_init(struct text_scanner *scanner, const char *text, size_t text_len);
void text_scanner_next(struct text_scanner *scanner);

#endif
