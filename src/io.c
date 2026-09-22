#include "io.h"
#include <assert.h>
#include <limits.h>
#include <string.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/mman.h>
#include <unistd.h>

struct load_file_result load_file(char *path, size_t path_len, char **pointer, size_t len) {
  assert(path_len < PATH_MAX);
  char null_terminated_path[PATH_MAX];
  memcpy(null_terminated_path, path, path_len);
  null_terminated_path[path_len] = '\0';
  int fd = open(path, O_RDONLY);
  if (fd == -1) return (struct load_file_result) { .is_err = 1, .err = (struct io_error) { .err_no = errno } };
  *pointer = mmap(NULL, len, PROT_READ, MAP_PRIVATE, fd, 0);
  close(fd);
  if (*pointer == MAP_FAILED) return (struct load_file_result) { .is_err = 1, .err = (struct io_error) { .err_no = errno } };
  return (struct load_file_result) { .is_err = 0 };
}

void unload_file(char *pointer, size_t len) {
  munmap(pointer, len);
}
