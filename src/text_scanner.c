#include "text_scanner.h"
#include "utf8_decoder.h"

void text_scanner_init(struct text_scanner *scanner, const char *text, size_t text_len) {
  scanner->text = text;
  scanner->text_len = text_len;
  scanner->flags = 0;
  scanner->place = text_point_start();
  text_scanner_next(scanner);
}

void text_scanner_next(struct text_scanner *scanner) {
  if (scanner->flags & TEXT_SCANNER_BROKEN_ENCODING) return;
  const char *utf8_decoder_byte = scanner->text + scanner->place.byte;
  uint32_t utf8_decoder_state = UTF8_ACCEPT;
  uint32_t utf8_decoder_codepoint;
  if (utf8_decoder_byte >= scanner->text + scanner->text_len) {
    scanner->flags |= TEXT_SCANNER_EOF;
    return;
  }
  scanner->last_place = scanner->place;
  do {
    scanner->place.byte++;
    utf8_decode(&utf8_decoder_state, &utf8_decoder_codepoint, *utf8_decoder_byte);
  } while (
    utf8_decoder_state > UTF8_ACCEPT &&
    utf8_decoder_byte < scanner->text + scanner->text_len
    );
  if (
    utf8_decoder_state == UTF8_REJECT ||
    utf8_decoder_byte >= scanner->text + scanner->text_len
    ) {
    scanner->flags |= TEXT_SCANNER_BROKEN_ENCODING;
    return;
  }
  if (scanner->flags & TEXT_SCANNER_BEGINNING) scanner->flags &= ~TEXT_SCANNER_BEGINNING;
  if (scanner->flags & TEXT_SCANNER_AFTER_CR) {
    scanner->flags &= ~TEXT_SCANNER_AFTER_CR;
    if (utf8_decoder_codepoint == '\n') return;
  }
  if (
      utf8_decoder_codepoint == '\n' ||
      utf8_decoder_codepoint == '\v' ||
      utf8_decoder_codepoint == '\f' ||
      utf8_decoder_codepoint == '\r' ||
      utf8_decoder_codepoint == 0x85 ||
      utf8_decoder_codepoint == 0x2028 ||
      utf8_decoder_codepoint == 0x2029
     ) {
    if (utf8_decoder_codepoint == '\r') scanner->flags |= TEXT_SCANNER_AFTER_CR;
    scanner->place.line++;
    scanner->place.column = 0;
  }
  scanner->place.column++;
}

enum codepoint_class text_scanner_codepoint_class(struct text_scanner *scanner) {
  if (scanner->flags & TEXT_SCANNER_EOF) return CODEPOINT_CLASS_
}
