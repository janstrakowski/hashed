#include "text_point.h"

struct text_point text_point_start() {
  return (struct text_point) { .byte = 0, .line = 1, .column = 0 };
}
