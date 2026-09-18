#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <sys/stat.h>
#include <libgen.h>
#include <unistd.h>
#include <string.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <stdarg.h>
#include <limits.h>
#include <stdint.h>

#include "src/utf8_decoder.h"

enum err {
  CHARSET_ERROR = -1,
  INCLUDE_SYNTAX_EXPECTED_START = -2,
  INCLUDE_SYNTAX_EXPECTED_FIRST_CONTENT_CHAR = -3,
  INCLUDE_SYNTAX_EXPECTED_END_QUOTE = -4,
  INCLUDE_SYNTAX_EXPECTED_END_ANGLE = -5,
  NO_BUFFER_SPACE = -6,
};

int32_t decode_utf8(const char *text, size_t textlen, size_t *length) {
  size_t backup_length = 0;
  if (length == NULL) length = &backup_length;
  *length = 0;
  uint32_t codep;
  uint32_t state = 0;
  do { 
    if (*length == textlen) {
      errno = NO_BUFFER_SPACE;
      return -1;
    }
    utf8_decode(&state, &codep, (unsigned char)*text);
    text++;
    (*length)++;
  } while (state > 1);
  if (state == 1) {
    errno = CHARSET_ERROR;
    return -1;
  }
  return codep;
}

int buf_into_fd(int fd, const char *buf, size_t len) {
  while (len != 0) {
    ssize_t bytes_written = write(fd, buf, len);
    if (bytes_written == -1) return -1;
    len -= bytes_written;
  }
  return 0;
}

char *subpath(const char *path, const char *child_name) {
  if (strlen(path) + strlen(child_name) + 1 >= PATH_MAX) {
    return NULL;
  }
  char *subpath = malloc(PATH_MAX);
  strcpy(subpath, path);
  strcat(subpath, "/");
  strcat(subpath, child_name);
  return subpath;
}

int mkdir_unless_exists(const char *path) {
  struct stat statbuf;
  if (stat(path, &statbuf) == -1) {
    if (errno == ENOENT) {
      if (mkdir(path, 0755) == -1) {
        return -1;
      }
      return 0;
    }
    return -1;
  }
  if (S_ISDIR(statbuf.st_mode)) return 0;
  errno = ENOTDIR;
  return -1;
}

char *mmap_file(const char *path, size_t *len) {
  struct stat statbuf;
  if (stat(path, &statbuf) == -1) {
    return NULL;
  }
  int fd = open(path, O_RDONLY);
  if (fd == -1) return NULL;
  void *memblock = mmap(NULL, statbuf.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
  close(fd);
  if (memblock == MAP_FAILED) {
    return NULL;
  }
  *len = statbuf.st_size;
  return memblock;
}

struct text_point {
  size_t byte;
  size_t column;
  size_t line;
};

struct text_point text_point_zero() {
  return (struct text_point) {
    .byte = 0,
    .column = 0,
    .line = 0,
  };
}

struct utf8_iterator {
  const char *cursor;
  int32_t lookahead;
  size_t lookahead_len;
  size_t bytes_left;
  struct text_point point;
};

int advance(struct utf8_iterator *iter) {
  if (iter->lookahead != -1) {
    iter->point.byte += iter->lookahead_len;
    if (iter->lookahead == '\n') {
      iter->point.line++;
      iter->point.column = 0;
    } else {
      iter->point.column++;
    }
  }
  size_t len;
  int32_t cp = decode_utf8(iter->cursor, iter->bytes_left, &len);
  if (cp == -1) {
    if (errno == NO_BUFFER_SPACE) {
      iter->lookahead = -1;
      return 0;
    }
    return -1;
  }
  iter->lookahead = cp;
  iter->lookahead_len = len;
  iter->cursor += len;
  iter->bytes_left -= len;
  if (iter->lookahead == '\n' || iter->lookahead == '\r' || iter->lookahead == 0x85 ||
      iter->lookahead == '\v' || iter->lookahead == '\f' || iter->lookahead == 0x2028 ||
      iter->lookahead == 0x2029) {
    if (iter->lookahead != '\r') iter->lookahead = '\n';
  }
  if (iter->lookahead == '\r') {
    iter->lookahead = '\n';
    cp = decode_utf8(iter->cursor, iter->bytes_left, &len);
    if (cp < 0) return 0;
    if (cp == '\n') {
      iter->cursor++;
      iter->bytes_left--;
      iter->lookahead_len++;
    }
  }
  return 0;
}

int utf8_iterator(const char *text, const size_t len, struct utf8_iterator *iter) {
  *iter = (struct utf8_iterator) { .cursor = text, .bytes_left = len, .point = text_point_zero(), .lookahead = -1,
  .lookahead_len = 0};
  return advance(iter);
}

struct include {
  struct text_point start;
  struct text_point end;
};

int is_include_content(char to_check) {
  return
    to_check >= 'a' && to_check <= 'z' ||
    to_check >= 'A' && to_check <= 'Z' ||
    to_check >= '0' && to_check <= '9' ||
    to_check == '_' ||
    to_check == '-' ||
    to_check == ':' ||
    to_check == '/' ||
    to_check == '.';
}

int parse_include(struct utf8_iterator *iter) {
  char mode;
  switch (iter->lookahead) {
    case '"':
      mode = '"';
      break;
    case '<':
      mode = '<';
      break;
    default:
      errno = INCLUDE_SYNTAX_EXPECTED_START;
      return -1;
  }
  if (advance(iter) == -1) return -1;
  if (!is_include_content(iter->lookahead)) {
    errno = INCLUDE_SYNTAX_EXPECTED_FIRST_CONTENT_CHAR;
    return -1;
  }
  if (advance(iter) == -1) return -1;
  while (is_include_content(iter->lookahead)) {
    if (advance(iter) == -1) return -1;
  }
  if (mode == '"' && iter->lookahead != '"') {
    errno = INCLUDE_SYNTAX_EXPECTED_END_QUOTE;
    return -1;
  }
  if (mode == '<' && iter->lookahead != '>') {
    errno = INCLUDE_SYNTAX_EXPECTED_END_ANGLE;
    return -1;
  }
  if (advance(iter) == -1) return -1;
  return 0;
}

int skip_whitespace(struct utf8_iterator *iter) {
  while (
      iter->lookahead == '\t' ||
      iter->lookahead == '\n' ||
      iter->lookahead == '\v' ||
      iter->lookahead == '\f' ||
      iter->lookahead == '\r' ||
      iter->lookahead == ' ' ||
      iter->lookahead == 0x85 ||
      iter->lookahead == 0xa0 ||
      iter->lookahead == 0x1680 ||
      iter->lookahead >= 0x2000 && iter->lookahead <= 0x200a ||
      iter->lookahead == 0x2028 ||
      iter->lookahead == 0x2029 ||
      iter->lookahead == 0x202f ||
      iter->lookahead == 0x205f ||
      iter->lookahead == 0x3000 
    ) if (advance(iter) == -1) return -1;
  return 0;
}

struct include *parse_includes(const char *path, size_t *n,
    char **mfile, size_t *flen, struct text_point *err_point) {
  *mfile = mmap_file(path, flen);
  if (*mfile == NULL) {
    return NULL;
  }
  struct utf8_iterator iter;
  if (utf8_iterator(*mfile, *flen, &iter) == -1) {
    munmap(*mfile, *flen);
    return NULL;
  }
  size_t includes_cap = 1024;
  struct include *includes = malloc(sizeof(struct include) * includes_cap);
  *n = 0;
  struct include include;
  if (skip_whitespace(&iter) == -1) {
    free(includes);
    munmap(*mfile, *flen);
    *err_point = iter.point;
    return NULL;
  }
  while (1) {
    include.start = iter.point;
    if (parse_include(&iter) == -1) switch (errno) {
      case INCLUDE_SYNTAX_EXPECTED_START:
        return includes;
      default:
        free(includes);
        munmap(*mfile, *flen);
        *err_point = iter.point;
        return NULL;
    }
    include.end = iter.point;
    if (skip_whitespace(&iter) == -1) {
      free(includes);
      munmap(*mfile, *flen);
      *err_point = iter.point;
      return NULL;
    }
    if (*n >= includes_cap) {
      includes_cap *= 2;
      includes = realloc(includes, sizeof(struct include) * includes_cap);
    }
    includes[*n] = include;
    (*n)++;
  }
}

#define INCLUDES_FILE "src/includes.txt"
#define INCLUDES_TARGET_FILE "build/src/includes.h"

int handle_includes() {
  char *memfile;
  size_t nincludes;
  size_t flen;
  struct text_point err_point;
  struct include *includes = parse_includes(INCLUDES_FILE, &nincludes, &memfile, &flen, &err_point);
  if (includes == NULL) switch (errno) {
    case CHARSET_ERROR:
      fprintf(stderr, "The file %s contains invalid UTF-8 codepoints.\n", INCLUDES_FILE);
      exit(1);
    case INCLUDE_SYNTAX_EXPECTED_START:
      fprintf(stderr, "In the includes file (%s) in line %zu after column %zu, there is an invalid"
          " character. In that place only \" or < for starting the next include or the end"
          "of the (non-whitespace) text is expected.",
          INCLUDES_FILE, err_point.line, err_point.column);
      exit(1);
    case INCLUDE_SYNTAX_EXPECTED_FIRST_CONTENT_CHAR:
      fprintf(stderr, "In the includes file (%s) in line %zu in column %zu, an include is started"
          " with \" or < but it should be followed by at least one alphanumeric character _, :, -, / or ..",
          INCLUDES_FILE, err_point.line, err_point.column);
      exit(1);
    case INCLUDE_SYNTAX_EXPECTED_END_QUOTE:
      fprintf(stderr, "In the includes file (%s) in line %zu after column %zu, there is an invaild"
          " character. In that place only aphanumeric characters _s, :s, -s, /s, .s or \" for closing"
          " this \"-started include are expected.",
          INCLUDES_FILE, err_point.line, err_point.column);
      exit(1);
    case INCLUDE_SYNTAX_EXPECTED_END_ANGLE:
      fprintf(stderr, "In the includes file (%s) in line %zu after column %zu, there is an invaild"
          " character. In that place only aphanumeric characters _s, :s, -s, /s, .s or \" for closing"
          " this <-started include are expected.\n",
          INCLUDES_FILE, err_point.line, err_point.column);
      exit(1);
    default: 
      fprintf(stderr, "Could not load the includes file (%s): %s.\n", INCLUDES_FILE, strerror(errno));
      exit(1);
  }
  int sink_fd = open(INCLUDES_TARGET_FILE, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (sink_fd == -1) {
    fprintf(stderr, "Could not open %s: %s.\n", INCLUDES_TARGET_FILE, strerror(errno));
    exit(1);
  }
  for (size_t i = 0; i < nincludes; i++) {
    struct include include = includes[i];
    char strbuf[512];
    sprintf(strbuf, "// Line %zu, column %zu - line %zu, column %zu\n"
        "#include ", include.start.line, include.start.column,
        include.end.line, include.end.column);
    int write_fail = 0;
    if (buf_into_fd(sink_fd, strbuf, strlen(strbuf)) == -1) write_fail = -1;
    if (buf_into_fd(sink_fd, memfile + include.start.byte, include.end.byte - include.start.byte) == -1) write_fail = -1;
    if (i != nincludes - 1) sprintf(strbuf, "\n\n");
    else sprintf(strbuf, "\n");
    if (buf_into_fd(sink_fd, strbuf, strlen(strbuf)) == -1) write_fail = -1;
    if (write_fail) {
      fprintf(stderr, "Could not write to the file %s: %s.\n", INCLUDES_TARGET_FILE, strerror(errno));
      exit(1);
    }
  }
  close(sink_fd);
  free(includes);
  munmap(memfile, flen);
}

int ensure_build_dir() {
  struct stat statbuf;
  if (stat("build", &statbuf) == -1) {
    if (errno == ENOENT) {
      if (mkdir("build", 0755) == -1) {
        fprintf(stderr, "Could not create the build/ directory: %s.\n", strerror(errno));
        exit(1);
      }
      return 0;
    }
    fprintf(stderr, "Could not check whether the build/ directory exists: %s.\n", strerror(errno));
    exit(1);
  }
  return 0;
}

int ensure_build_src_dir() {
  struct stat statbuf;
  if (stat("build/src", &statbuf) == -1) {
    if (errno == ENOENT) {
      if (mkdir("build/src", 0755) == -1) {
        fprintf(stderr, "Could not create the build/src/ directory: %s.\n", strerror(errno));
        exit(1);
      }
      return 0;
    }
    fprintf(stderr, "Could not check whether the build/src/ directory exists: %s.\n", strerror(errno));
    exit(1);
  }
  return 0;
}

int main(int argc, char *argv[]) {
  chdir(dirname(argv[0]));
  ensure_build_dir();
  ensure_build_src_dir();
  handle_includes();
}
