#ifndef PARSER_H
#define PARSER_H

#include "st.h"
#include "text_scanner.h"

int is_whitespace_codepoint(uint32_t codepoint);

int parse_whitespace(struct text_scanner *scanner, struct whitespace *whitespace);

 parse_comment_start_marker(struct text_scanner *scanner, struct comment_start_marker *marker);

#endif
