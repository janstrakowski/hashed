#ifndef TEXT_POINT_H
#define TEXT_POINT_H

#include <stddef.h>

struct text_point {
  size_t byte;
  size_t line;
  size_t column;
};

struct text_point text_point_start();

struct text_point text_point_

#endif
