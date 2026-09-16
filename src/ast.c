enum node node_type(node_t node) {
  return *(enum node) (node - sizeof(enum node));
}

size_t node_struct_sz(enum node type) {
  if (
      type == PAR_REF ||
      type == FIELD_NAME
     ) return sizeof(struct node_str);
  if (
      type == IMPLICIT_PARAM ||
      type == INT 
     ) return sizeof(struct node_int64);
  if (
      type == FLOAT
     ) return sizeof(struct node_double);
  if (
      type == MUL ||
      type == DIV ||
      type == MOD ||
      type == ADD ||
      type == SUB ||
      type == EQ ||
      type == NEQ ||
      type == LT ||
      type == GT ||
      type == LT_EQ ||
      type == GT_EQ ||
      type == CONJUNCTION ||
      type == DISJUNCTION ||
      type == THEN ||
      type == ELSE ||
      type == MATCHES ||
      type == TABLE_APPLICATION ||
      type == FUNCTION_APPLICATION ||
      type == PIPE ||
      type == MAP ||
      type == FILTER ||
      type == CONCAT
      ) return sizeof(struct node_2n);
  if (
      type == ARITHMETIC_NEG ||
      type == LOGICAL_NEG ||
      type == FUNC ||
      type == STR_INTERPOLATION
     ) return sizeof(struct node_1n);
  if (
      type == STD_STR ||
      type == FMT_STR ||
      type == TABLE_CONSTRUCTOR ||
      type == PATTERN 
     ) return sizeof(struct node_nn_fl);
  if (
      type == LET 
     ) return sizeof(struct node_2n_str);
  assert("unreachable code");
}

size_t node_sz(enum node type) {
  node_struct_sz(type) + sizeof(enum node);
}
