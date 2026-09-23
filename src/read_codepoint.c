#include "hashed.h"
#include "stdint.h"
#include "utf8_decoder.h"

int32_t read_codepoint(char *utf8_ptr) {
  uint32_t utf8_decoder_state;
  uint32_t utf8_decoder_codepoint;

  utf8_decode
}
