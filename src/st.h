#ifndef ST_H
#define ST_H

#include "text_point.h"

#define ST_BROKEN 0x1

enum st_expression_type {
  ST_EXPR_PRIMITIVE,
  ST_EXPR_NOMINAL_TABLE_APPLICATION,
  // Binary Operators
  ST_EXPR_TABLE_APPLICATION,
  ST_EXPR_FUNCTION_APPLICATION,
  ST_EXPR_PIPE,
  ST_EXPR_MULTIPLICATION,
  ST_EXPR_DIVISION,
  ST_EXPR_MODULO,
  ST_EXPR_ADDITION,
  ST_EXPR_SUBTRACTION,
  ST_EXPR_EQUALITY,
  ST_EXPR_INEQUALITY,
  ST_EXPR_GREATER_THAN,
  ST_EXPR_LESS_THAN,
  ST_EXPR_NONSTRICT_GREATER_THAN,
  ST_EXPR_NONSTRICT_LESS_THAN,
  ST_EXPR_CONJUNCTION,
  ST_EXPR_DISJUNCTION,
  // Unary Operators
  ST_ARITHMETIC_NEGATION,
  ST_LOGICAL_NEGATION,

  ST_TABLE_CONSTRUCTOR,
  ST_LET,
  ST_IF,
  ST_MATCHES,
};

struct st_expression {
  enum st_expression_type type;
  void *p;
};

enum st_primitive_type {
  ST_PRIMITIVE_INT,
  ST_PRIMITIVE_FLOAT,
  ST_PRIMITIVE_STRING,
};

struct st_int {
  struct text_point start;
  struct text_point end;
};

struct st_float {
  struct text_point start;
  struct text_point end;
};

enum st_string_type {
  ST_STRING_STANDARD,
  ST_STRING_MULTILINE,
};

enum st_string_content_type {
  ST_STRING_CONTENT_LITERAL,
  ST_STRING_CONTENT_INTERPOLATION,
};

struct st_string_literal_content {
  struct text_point start;
  struct text_point end;
};

struct st_string_interpolation {
  struct st_expression expression;
};

struct st_string_content {
  enum st_string_content_type type;
  void *p;
};

struct st_string {
  enum st_string_type type;
  struct st_string_content *contents;
  size_t content_n;
};

struct st_primitive {
  enum st_primitive_type type;
  void *p;
};

struct st_program_attribute_directive {
  char *name;
  size_t name_len;
  struct st_primitive *values;
  size_t value_n;
};

struct st_parameter_reference {
  struct text_point start;
  struct text_point end;
};

struct st_nominal_table_application {
  struct st_expression table;
  char *name;
  size_t name_len;
};

struct st_binary_operator {
  struct st_expression lhs;
  struct st_expression rhs;
};

struct st_unary_operator {
  struct st_expression operand;
};

enum st_table_entry_type {
  ST_TABLE_ENTRY_EXPANSION,
  ST_TABLE_ENTRY_POSITIONAL,
  ST_TABLE_ENTRY_NOMINAL,
  ST_TABLE_ENTRY_KEYVALUE,
};

struct st_expansion_table_entry {
  struct st_expression expression;
};

struct st_positional_table_entry {
  struct st_expression expression;
};

struct st_nominal_table_entry {
  char *name;
  size_t name_len;
  struct st_expression value;
};

struct st_keyvalue_table_entry {
  struct st_expression key;
  struct st_expression value;
};

struct st_table_entry {
  enum st_table_entry_type type;
  void *p;
};

struct st_table {
  struct st_table_entry *entries;
  size_t entry_n;
};

struct st_let {
  char *name;
  size_t name_len;
  struct st_expression binding;
  struct st_expression body;
};

struct st_if {
  struct st_expression condition;
  struct st_expression consequent;
  struct st_expression alternative;
};

enum st_pattern_type {
  ST_PATTERN_NAME,
  ST_PATTERN_PARALLEL,
  ST_PATTERN_CONSECUTIVE,
  ST_PATTERN_TABLE,
};

struct st_pattern {
  enum st_pattern_type type;
  void *p;
};

struct st_pattern_name {
  const char *name;
  size_t name_len;
};

struct st_pattern_parallel {
  struct st_pattern lhs;
  struct st_pattern rhs;
};

struct st_pattern_consecutive {
  struct st_pattern former;
  struct st_pattern latter;
};

enum st_pattern_table_entry_type {
  ST_PATTERN_TABLE_ENTRY_NOMINAL_KEYONLY,
  ST_PATTERN_TABLE_ENTRY_NOMINAL,
  ST_PATTERN_TABLE_ENTRY_KEYONLY,
  ST_PATTERN_TABLE_ENTRY_KEYVALUE,
  ST_PATTERN_TABLE_ENTRY_POSITIONAL,
};

struct st_pattern_table_entry_nominal_keyonly {
  char *name;
  size_t name_len;
};

struct st_pattern_table_entry_nominal {
  char *name;
  size_t name_len;
  struct st_pattern value;
};

struct st_pattern_table_entry_keyonly {
  struct st_pattern key;
};

struct st_pattern_table_keyvalue {
  struct st_pattern key;
  struct st_pattern value;
};

struct st_pattern_table_positional {
  struct st_pattern value;
};

struct st_pattern_table_entry {
  enum st_pattern_table_entry_type type;
  void *p;
};

struct st_pattern_table {
  struct st_pattern_table_entry *entries;
  size_t entry_n;
};

struct st_match_arm {
  struct st_pattern pattern;
  struct st_expression expression;
};

struct st_match {
  struct st_expression scrutinee;
  struct st_match_arm *arms;
  size_t arm_n;
};

struct st_source_unit {
  size_t flags;
  struct st_program_attribute_directive *program_attribute_directives;
  size_t program_attribute_directive_n;
  struct st_expression expression;
};

#endif
