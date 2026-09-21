struct text_point {
  usize_t byte;
  usize_t line;
  usize_t column;
};

struct io_error {
  int errno;
};
