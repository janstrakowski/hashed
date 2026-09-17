#include <tree_sitter.h/api.h>
#include "src/utf8_decoder.c"

int debug = 0;
void debug(const char *fmt, ...) {
  if (debug) {
    va_list vargs;
    va_start(vargs, fmt);
    vfprintf(stderr, fmt, vargs);
    va_end(vargs);
    fprintf(stderr, "\n");
  }
}

int32_t decode_utf8(const char *text, usize_t textlen, const usize_t *length) {
  if (length == textlen) return -2;
  usize_t backup_length = 0;
  if (length == NULL) length = &backup_length;
  uint32_t codep;
  uint32_t state = 0;
  while (state > 1) { 
    if (length == textlen) return -2;
    utf8_decode(&state, &codep, *text);
    text++;
    length++;
  }
  if (state == 1) return -1;
  return codep;
}

char *subpath(const char *path, const char *child_name) {
  if (strlen(path) + strlen(child_name) + 1 >= PATH_MAX) {
    return NULL;
  }
  path_t subpath = malloc(PATH_MAX);
  strcpy(subpath, path);
  strcat(subpath, "/");
  strcat(subpath, child_name);
  return subpath;
}

int mkdir_unless_exists(const char *path) {
  struct stat statbuf;
  if (stat(path, &statbuf) == -1) {
    if (errno == ENOENT) {
      if (mkdir(dir.path, 0755) == -1) {
        return -1;
      }
      return 0;
    }
    return -1;
  }
  if (S_IFDIR(statbuf.st_mode)) return 0;
  errno = ENOTDIR;
  return -1;
}

char *mmap_file(path_t path, usize_t *len) {
  struct stat statbuf;
  if (stat(path, &statbuf) == -1) {
    return NULL;
  }
  int fd = open(path, O_RDONLY);
  if (fd == -1) return NULL;
  void *memblock = mmap(NULL, statbuf.st_size, PROT_READ, MAP_PRIVATE, open_file, 0);
  close(fd);
  if (memblock == NULL) {
    return NULL;
  }
  *len = statbuf.st_size;
  return memblock;
}

int if_include_content_char(char ch) {
  return ch >= 'a' && ch <= 'z' ||
    ch >= 'A' && ch <= 'Z' ||
    ch == '_' || ch == '-' || ch == '/' ||
    ch == ':';
}

struct text_point {
  usize_t byte;
  usize_t column;
  usize_t line;
};

struct text_point text_point_zero() {
  return {
    .byte = 0,
    .column = 0,
    .line = 0,
  };
}

struct utf8_iterator {
  const char *cursor;
  int32_t lookahead;
  usize_t bytes_left;
  struct text_point point;
}

int advance(struct utf8_iterator *iter) {
  usize_t len;
  int32_t cp = decode_utf8(iter.cursor, iter.bytes_left, &len);
  if (cp == -1) {
    return -1;
  }
  if (cp == -2) {
    iter.lookahead = -1;
    return 0;
  }
  iter.lookahead = cp;
  iter.cursor += len;
  iter.bytes_left -= len;
  iter.point.byte += len;
  iter.point.column++;
  if (iter.lookahead == '\n' || iter.lookahead == '\r' || iter.lookahead == 0x85 ||
      iter.lookahead == '\v' || iter.lookahead == '\f' || iter.lookahead == 0x2028 ||
      iter.lookahead == 0x2029) {
    iter.lookahead = '\n';
    iter.point.column = 0;
    iter.point.line++;
  }
  if (iter.lookahead == '\r') {
    cp = decode_utf8(iter.cursor, iter.bytes_left, &len);
    if (cp < 0) return 0;
    if (cp == '\n') {
      iter.cursor++;
      iter.bytes_left--;
      iter.point.byte++;
    }
  }
  return 0;
}

int utf8_iterator(const char *text, const usize_t len, struct utf8_iterator *iter) {
  struct utf8_iterator = { .cursor = text, .bytes_left = len };
  return advance(&utf8_iterator);
}

struct include {
  struct text_point start;
  struct text_point end;
};

int is_include_content(char to_check) {
  return
    to_check >= 'a' && to_check <= 'z' ||
    to_check >= 'A' && to_check <= 'Z' ||
    to_check == '_' ||
    to_check == '-' ||
    to_check == ':' ||
    to_check == '/';
}

int parse_include(struct utf8_iter *iter, struct include *include) {
  include->start = utf8_iter.point;
  char mode;
  switch (iter->lookahead) {
    case '"':
      mode = '"';
      break;
    case '<':
      mode = '<';
      break;
    default:
      return -2;
  }
  if (advance(iter) == -1) return -1;
  if (!is_include_content(include->lookahead)) {
    return -3;
  }
  if (advance(iter) == -1) return -1;
  while (is_include_content(include->lookahead)) {
    if (advance(iter) == -1) return -1;
  }
  if (mode == '"' && include->lookahead != '"') return -4;
  if (mode == '<' && include->lookahead != '>') return -5;
  if (advance(iter) == -1) return -1;
  return 0;
}

int skip_whitespace(struct utf8_iter *iter) {
  while (
      iter.lookahead == '\t' ||
      iter.lookahead == '\n' ||
      iter.lookahead == '\v' ||
      iter.lookahead == '\f' ||
      iter.lookahead == '\r' ||
      iter.lookahead == ' ' ||
      iter.lookahead == 0x85 ||
      iter.lookahead == 0xa0 ||
      iter.lookahead == 0x1680 ||
      iter.lookahead >= 0x2000 && iter.lookahead <= 0x200a ||
      iter.lookahead == 0x2028 ||
      iter.lookahead == 0x2029 ||
      iter.lookahead == 0x202f ||
      iter.lookahead == 0x205f ||
      iter.lookahead == 0x3000 
    ) if (advance(iter) == -1) return -1;
  return 0;
}

struct include *parse_includes(const char *path, usize_t *n,
    char **mfile, usize_t *flen, struct text_point *err_point) {
  *mfile = mmap_file(path, flen);
  if (*mfile == NULL) {
    errno = -1;
    return NULL;
  }
  struct utf8_iterator iter;
  if (utf8_iterator(*mfile, *flen, &iter) == -1) {
    errno = -2;
    return NULL;
  }
  usize_t includes_cap = 1024;
  struct include *includes = malloc(sizeof(struct include) * includes_cap);
  usize_t nincludes = 0;
  struct include include;
  if (skip_whitespace(&iter) == -1) {
    free(includes);
    munmap(*mfile, *flen);
    errno = -2;
    *err_point = iter.point;
    return NULL;
  }
  include.start = iter.point;
  while (1) {
    int x = parse_include(&iter);
    switch (x) {
      case -2:
        if (iter.lookahead == -1) break;
        free(includes);
        munmap(*mfile, *flen);
        errno = -3;
        *err_point = iter.point;
        return NULL;
      default:
        free(includes);
        munmap(*mfile, *flen);
        errno = x - 1;
        *err_point = iter.point;
        return NULL;
    }
    include.end = iter.point;
    if (skip_whitespace(&iter) == -1) {
      free(includes);
      munmap(*mfile, *flen);
      errno = -2;
      *err_point = iter.point;
      return NULL;
    }
    if (nincludes + 1 >= includes_cap) {
      includes_cap = nincludes * 2;
      includes = realloc(includes, sizeof(struct include) * includes_cap);
    }
    includes[nincludes] = include;
    nincludes++;
  }
  return includes;
}

int handle_includes() {
  char *memfile;
  usize_t flen;
  struct text_point err_point;
  struct includes *includes = parse_includes("src/includes.txt", &memfile, &flen, &err_point);
  if (includes == NULL) {
  }
}

int main(int argc, char *argv[]) {
  handle_includes();
