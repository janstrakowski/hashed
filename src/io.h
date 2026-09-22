#ifndef IO_H
#define IO_H

#include <stddef.h>

struct io_error {
  int err_no;
};

struct load_file_result {
  size_t is_err;
  struct io_error err;
};

struct load_file_result load_file(char *path, size_t path_len, char **pointer, size_t len);

void unload_file(char *pointer, size_t len);
#endif
