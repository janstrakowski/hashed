#ifndef GROUPER_H
#define GROUPER_H

struct group {
  enum group type;
  struct text_point start;
  struct text_point end;
};

struct grouper {
  struct text_scanner scanner;
  size_t flags;
  struct group last;
};

void grouper_next(struct grouper *grouper) {

}

void grouper_begin(struct grouper *grouper) {
  text_scanner_init(&grouper->scanner);

}

#endif
