#ifndef ast_h
#define ast_h

enum node {
  PARAM_REF,
  IMPLICIT_PARAM,
  INT,
  FLOAT,
  STD_STR,
  FMT_STR,
  MUL,
  DIV,
  MOD,
  ADD,
  SUB,
  ARITHMETIC_NEG,
  LOGICAL_NEG,
  EQ,
  NEQ,
  LT,
  GT,
  LT_EQ,
  GT_EQ,
  CONJUNCTION,
  DISJUNCTION,
  FUNC,
  LET,
  THEN,
  ELSE,
  MATCHES,
  TABLE_CONSTRUCTOR,
  TABLE_APPLICATION,
  FUNCTION_APPLICATION,
  PIPE,
  MAP,
  FILTER,
  CONCAT,

  STR_INTERPOLATION,
  PATTERN,
  TABLE_ENT,
  FIELD_NAME,
  SOURCE,
};

typedef void * node_t;

struct node_str {
  sz_cptr_t data;
  sz_size_t len;
};

struct node_int64 {
  int64_t i;
};

struct node_double {
  double d;
};

struct node_2n {
  node_t lhs;
  node_t rhs;
};

struct node_1n {
  node_t op;
};

struct node_nn {
  node_t *entries;
  size_t nent;
};

struct node_nn_fl {
  node_t *seg;
  size_t nseg;
  uint64_t flags;
};

struct node_2n_str {
  sz_cptr_t name;
  sz_size_t namelen;
  node_t ass;
  node_t wrpd;
};

enum node node_type(node_t node);

size_t node_struct_sz(enum node type);

size_t node_sz(enum node type);
