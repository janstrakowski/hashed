#include <tree_sitter.h/api.h>

enum err_phase {
  MKDIR,
  MMAP,
  NO_ERROR,
  NOTDIR,
  OPEN,
  PATHTOOLONG,
  STAT,
  FILEINTOMEM,
  FILENOTASCII,
  INCLUDE_RECORD_SYNTAX_NO_OPENING,
  MEMFILE_LINE_NORMALIZE,
};

union err_record {
  enum errphase phase;
  int errno;
  const char *path;
  usize_t line_number;
};

#define ERR_STACK_CAP 1024
thread_local struct err_record err_stack[ERRSTACK_CAP];
thread_local int err_stack_len = 0;
thread_local jmp_buf err_jmp_buf;
void err_push_record(union err_record record) {
  if (errstack_len == ERRSTACK_CAP) {
    fprintf(stderr, "CRASH! The error stack has overflowed.");
    exit(2);
  }
  errstack[errstack_len] = record;
  errstack_len++;
}
void err_push_errno() {
  err_push_record({ .errno = errno });
}
void err_push_path(const char *path) {
  err_push_record({ .path = path });
}
void err_push_line_number(usize_t line_number) {
  err_push_record({ .line_number = line_number });
}
int err_catch() {
  if (setjmp(err_jmp_buf)) {

  }
  return 0;
}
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

typedef struct char *path_t;
typedef int file_t;

path_t subpath(path_t path, const char *child_name) {
  if (strlen(path) + strlen(child_name) + 1 >= PATH_MAX) {
    throw({ .type = PATHTOOLONG });
    return NULL;
  }
  path_t subpath = malloc(PATH_MAX);
  strcpy(subpath, path);
  strcat(subpath, "/");
  strcat(subpath, child_name);
  return subpath;
}

void dealloc_path(path_t path) {
  free(path);
}

void mkdir_if_not_exists(path_t path) {
  struct stat statbuf;
  if (stat(path, &statbuf) == -1) {
    if (errno == ENOENT) {
      if (mkdir(dir.path, 0755) == -1) {
        err_push_errno();
        err_push_path(path);
        err_push_type(MKDIR);
        return;
      }
      return;
    }
    err_push_errno();
    err_push_path(path);
    err_push_type(STAT);
    return;
  }
  if (S_IFDIR(statbuf.st_mode)) return;
  err_push_path(path);
  err_push_type(NOTDIR);
  return;
}

enum open_file_mode {
  WRITE_ONLY_CREATE_TRUNCATE,
  READ_ONLY,
};

file_t open_file(path_t path, enum open_file_mode mode) {
  int flags;
  switch mode {
    case WRITE_ONLY_CREATE_TRUNCATE:
      flags = O_WRONLY | O_CREAT | O_TRUNC;
      break;
    case READ_ONLY:
      flags = O_RDONLY;
      break;
    default: assert(0);
  }
  int fd = open(file.path, flags);
  if (fd == -1) {
    err_push_errno();
    err_push_type(OPEN);
    return;
  }
  return fd;
}

typedef struct memfile {
  char *data;
  usize_t len;
} memfile_t;

int if_memfile_ascii(memfile_t file) {
  return true;
}

memfile_t file_into_mem(path_t path) {
  struct stat statbuf;
  if (stat(path, &statbuf) == -1) {
    err_push_errno();
    err_push_path(path);
    err_push_type(STAT);
    return;
  }

  file_t open_file = open_file(path, READ_ONLY);
  if (nerrors()) return;

  void *memblock = mmap(NULL, statbuf.st_size, PROT_READ, MAP_PRIVATE, open_file, 0);
  if (memblock == NULL) {
    err_push_errno();
    err_push_path(path);
    err_push_type(MMAP);
    return;
  }

  for (usize_t i = 0; i < statbuf.st_size; i++) {
    if (memblock[i] & 0x80) {
      err_push_path(path);
      err_push_type(FILENOTASCII);
      return;
    }
  }

  return { .data = (char *) memblock, .len = statbuf.st_size };
}

void memfile_free(memfile_t file) {
  munmap(file.data, file.len);
}

memfile_t memfile_line_normalize(memfile_t file) {
  memfile_t new_file = { .data = mmap(NULL, file.len, PROT_READ | PROT_WRITE,
      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), .len = file.len };
  memcpy(file.data, new_file.data, file.len);
  char *new_data_end_exclusive = new_file.data;
  char *old_data_beggining = new_file.data;
  while (1) {
    if (old_data_beggining == new_file.data + new_file.len) break;
    if (*old_data_beggining == '\r') {
      *new_data_end_exclusive = '\n';
      new_data_end_exclusive++;
      old_data_beggining++;
      if (old_data_beggining == new_file.data + new_file.len) break;
      if (*old_data_beggining == '\n') {
        old_data_beggining++;
      }
      continue;
    }
    if (*old_data_beggining == '\n' || *old_data_beggining == 'v' || *old_data_beggining == '\f'
        || *old_data_beggining == '\x85') {
      *new_data_end_exclusive = '\n';
      new_data_end_exclusive++;
      old_data_beggining++;
      continue;
    }
    *new_data_end_exclusive = *old_data_begging;
    new_data_end_exclusive++;
    old_data_beggining++;
  }
  new_file.len = (usize_t) (new_data_end_exclusive - new_file.data - 1);
  return new_file;
}

struct include_record {
  char type; // " or <
  usize_t line;
  char *content;
};

struct includes {
  struct include_record *records;
  usize_t n;
  memfile_t source;
};

#define MAX_INCLUDE_RECORDS 1024

int if_include_content_char(char ch) {
  return ch >= 'a' && ch <= 'z' ||
    ch >= 'A' && ch <= 'Z' ||
    ch == '_' || ch == '-' || ch == '/' ||
    ch == ':';
}

struct includes parse_includes_file(path_t path) {
  memfile_t memfile = file_into_mem(path);
  if (nerrors()) {
    err_push_type(FILEINTOMEM);
    return;
  }
  memfile_t nor_memfile = memfile_line_normalize(memfile);
  memfile_free(memfile);
  if (err_nrecords()) {
    err_push_type(MEMFILE_LINE_NORMALIZE);
    return;
  }
  struct includes includes = { .records = malloc(sizeof(struct include_record) * MAX_INCLUDE_RECORDS),
    .n = 0, .source = nor_memfile };
  usize_t line = 1;
  char *cursor = nor_memfile.data;
  int if_too_many_records = 0;
  while (1) {
    struct include_record record;
    if (cursor == nor_memfile.data + nor_memfile.len) break;
    if (*cursor == '\n') {
      cursor++;
      line++;
      continue;
    }
    record.line = line;
    if (*cursor != '"' && *cursor != '<') {
      err_push_line_number(line);
      err_push_type(INCLUDE_RECORD_SYNTAX_NO_OPENING);
      return {};
    }
    record.type = *cursor;
    cursor++;
    if (cursor == nor_memfile.data + nor_memfile.len) {
      err_push_line_number(line);
      err_push_type(INCLUDE_RECORD_SYNTAX_NO_CONTENT);
      return {};
    }
    record.content = cursor;
    if (if_include_content_char(*cursor)) cursor++;
    else {
      err_push_line_number(line);
      err_push_type(INCLUDE_RECORD_SYNTAX_WRONG_CHAR_IN_CONTENT_PLACE);
      return {};
    }
    while (cursor != nor_memfile.data + nor_memfile.len 
        && if_include_content_char(*cursor)) cursor++;
    if (cursor == nor_memfile.data + nor_memfile.len) {
      err_push_line_number(line);
      err_push_type(INCLUDES_SYNTAX_UNCLOSED_CONTENT);
      return {};
    }
    if (record.type == '"' && *cursor != '"' ||
        record.type == '<' && *cursor != '>' {
      err_push_line_number(line);
      if (record.type == '"') err_push_type(INCLUDE_SYNTAX_EXPECTED_DOUBLE_QUOTE);
      else err_push_type(INCLUDE_SYNTAX_EXPECTED_CLOSING_ANGLE);
      return {};
    }
    *cursor = '\0';
    cursor++;
    if (cursor == nor_memfile.data + nor_memfile.len) break;
    if (*cursor != '\n') {
      err_push_line_number(line);
      err_push_type(INCLUDE_SYNTAX_EXPECTED_NEW_LINE);
      return {};
    }
    if (includes.n == MAX_INCLUDE_RECORDS) {
      if_too_many_records = 1;
      continue;
    }
    includes.records[includes.n] = record;
    includes.n++;
  }
  return includes;
}

void handle_includes_file(file_t srcdir, file_t realsrcdir) {
  file_t open_file = subpath(
}

typedef struct generate_real_source {
  enum generate_real_source_error_type type;
  union {
    mkdir_if_not_exists_t mine;
  } extra;
} generate_real_source_t;

generate_real_source_t generate_real_source(file_t srcdir, file_t realsrcpath) {
  mkdir_if_not_exists_t mkdir_if_not_exists = mkdir_if_not_exists(realsrcpath);
  if (mkdir_if_not_exists.errno != 0) return { .type = MKDIR, .extra = {
    .mine = mkdir_if_not_exists, } };


}

int handle_one_dot_c_file(
    int dot_c_file,
    char dot_c_file_path,
    int new_dot_c_file,
    char new_dot_c_file_path,
    int dot_h_file,
    char dot_h_file_path,
    ) {
  size_t source_length;
  char *source = fd_into_mem(dot_c_file, &src_len, dot_c_file_path);

  TSParser *parser = ts_parser_new();
  ts_parser_set_language(parser, tree_sitter_c());
  TSTree *syntax_tree = ts_parser_parse_string(parser, NULL, source, (uint32_t)source_length);
  TSNode root_node = ts_tree_root_node(syntax_tree);

  uint32_t n_root_children = ts_node_child_count(root_node);
  for (uint32_t i = 0; i < n_root_children; i++) {
    TSNode root_child = ts_node_child(root_node, i);
    const char *node_type = ts_node_type(root_child);
    if (strcmp(node_type, "preproc_def") == 0) {
      uint32_t node_start_byte = ts_node_start_byte(root_child);
      uint32_t node_end_byte = ts_node_end_byte(root_child);
      usize_t bytes_left = node_end_byte - node_start_byte + 1;
      while (bytes_left != 0) {
        usize_t bytes_written = write(dot_h_file, source + node_start_byte, bytes_left);
        if (bytes_written == -1) {
          fprintf(stderr, "Could not write to the file '%s': %s.", dot_h_file_path, sterror(errno));
          exit(1);
        }
        bytes_left -= bytes_written;
      }
      while (1) {
        usize_t bytes_written = write(dot_h_file, &'\n', 1);
        if (bytes_written == -1) {
          fprintf(stderr, "Could not write to the file '%s': %s.", dot_h_file_path, sterror(errno));
          exit(1);
        }
        if (bytes_written == 1) break;
      }
    } else if (strcmp(type, "function_definition") == 0) {
      TSNode type_node = ts_node_named_child(root_child, 0);
      TSNode function_declarator_node = ts_node_named_child(root_child, 1);
      uint32_t desired_text_start_byte = ts_node_start_byte(type_node);
      uint32_t desired_text_end_byte = ts_node_end_byte(function_declarator_node);
      usize_t bytes_left = desired_text_end_byte - desired_text_start_byte + 1;
      while (bytes_left != 0) {
        usize_t bytes_written = write(dot_h_file, source + desired_text_start_byte, bytes_left);
        if (bytes_written == -1) {
          fprintf(stderr, "Could not write to the file '%s': %s.", dot_h_file_path, sterror(errno));
          exit(1);
        }
        bytes_left -= bytes_written;
      }
      bytes_left = 2;
      while (bytes_left != 0) {
        usize_t bytes_written = write(dot_h_file, ";\n", 1);
        if (bytes_written == -1) {
          fprintf(stderr, "Could not write to the file '%s': %s.", dot_h_file_path, sterror(errno));
          exit(1);
        }
        if (bytes_written == -1) {
          fprintf(stderr, "Could not write to the file '%s': %s.", dot_h_file_path, sterror(errno));
          exit(1);
        }
        bytes_left -= bytes_written;
      }
    } else if (strcmp(type, "declaration") == 0) {

    } else {
      //TODO
    }
  }

  ts_tree_delete(syntax_tree);
  ts_parser_delete(parser);
  munmap(source, src_len);
}

int main(int argc, char *argv[]) {
  if (argc != 3) {
    fprintf("Wrong number of arguments: expected two: the source directory path, and the output file path.");
    exit(1);
  }

  int srcdir = open(argv[1], O_RDONLY | O_DIRECTORY);
  if (srcdir == -1) {
    perror("Could not open '%s'.", argv[1]);
    exit(1);
  }
  int sinkdir = open(argv[2], O_PATH);
  if (codesink == -1) {
    perror("Could not open '%s'.", argv[2]);
    exit(1);
  }

  DIR *srcdir_stream = fdopendir(srcdir);
  if (!srcdir_stream) {
    exit(1);
  }
  errno = 0;
  while ((entry = readdir(srcdir_stream)) != NULL) {
    size_t name_length = strlen(entry->d_name);
    if (name_length < 2) continue;
    if (strcmp(entry->d_name + name_length - 2, ".c") != 0) continue;
    int dot_c_file = openat(srcdir, entry->d_name, O_RDONLY);
    if (dot_c_file == -1) {
      fprintf(stderr, "Could not read the file '%s/%s': %s.", argv[1], entry->d_name, strerror(errno));
      exit(1);
    }
    char dot_h_file_name[PATH_MAX];
    strcpy(dot_c_file_name, entry->d_name);
    strcpy(dot_c_file_name + name_length - 2, ".h");
    int dot_h_file = openat(sinkdir, dot_h_file_name, O_WRONLY | O_CREAT | O_TRUNC);
    char new_dot_c_file_name[PATH_MAX];
    strcpy(new_dot_c_file_name, entry->d_name);
    strcpy(new_dot_c_file_name + name_length - 2, ".c");
    int new_dot_c_file = openat(sinkdir, new_dot_c_file_name, O_WRONLY | O_CREAT | O_TRUNC);
    handle_one_dot_c_file(dot_c_file, new_dot_c_file, dot_h_file);
    close(dot_h_file);
    close(dot_c_file);
  }
  if (errno != 0) {
    fprintf(stderr, "Could not list some of the members of the '%s' directory: %s.", argv[1], strerror(errno));
    exit(1);
  }
}
