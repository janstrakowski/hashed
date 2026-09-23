struct const_char_slice {
  const char *ptr;
  uint32_t len;
};

static inline struct const_char_slice const_char_slice(const char *first_char_pointer, size_t len) {
  struct const_char_slice result;
  result.ptr = first_char_pointer;
  result.len = len;
  return const_char_slice;
}

static inline struct const_char_slice const_char_slice_subslice(struct const_char_slice original, size_t from, size_t to) {
  return const_char_slice(original + from, until - len + 1);
}

#define HASHED_READ_CODEPOINT_END -1
#define HASHED_READ_CODEPOINT_INVALID_ENCODING -2

int32_t read_codepoint(char *utf8_ptr);
