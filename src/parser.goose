import utf;

struct ParseCtx {
  source: u8[:],
  utf: Encoding,
  pos: int,
  arena: Node[>..]&,
}

struct Span {
  start: int,
  end: int,
}

fn check_span(span: Span&) {
  assert span.start >= 0;
  assert span.end >= 0;
  assert span.start <= span.end;
}

enum Rule {
  Source,
  Comma,

  NoComma,
}

fn rule_name(rule: Rule) -> const u8[:] {
  match rule {
    Rule.Source => "Source",
  }
}

struct Node {
  span: Span,
  type: Rule,
  parent: int,
  first_child: int,
  next_sibling: int,
}

fn check_node(idx: int, arena: Node[>..]&) {
  check_node_idx(idx);
  assert arena.len > idx;
  check_span(&arena[idx].span);
  check_optional_idx(arena[idx].parent);
  check_optional_idx(arena[idx].first_child);
  check_optional_idx(arena[idx].next_sibling);
  match arena[idx].type {
    Rule.Source => {
      assert arena[idx].span.start == 0;
      assert arena[idx].parent == -1;
      assert arena[idx].next_sibling == -1;
    },
  }
}

fn check_node_idx(idx: int) {
  assert idx >= 0;
}

fn check_optional_idx(idx: int) {
  guard idx != -1 else {
    return;
  }
  check_node_idx(idx);
}

fn follow_siblings(start: int, arena: Node[>..]&) -> int, int /* last idx, count */ {
  check_node(start, arena);
  var idx: int = start;
  var c: int = 0;
  loop {
    guard arena[idx].next_sibling != -1 else {
      return idx, c;
    }
    idx = arena[idx].next_sibling;
    c = c + 1;
  }
}

fn follow_children(parent: int, arena: Node[>..]&) -> int, int /* last idx, count */ {
  check_node_idx(parent);
  check_node(parent, arena);
  guard arena[parent].first_child != -1 else {
    return -1, 0;
  }
  let idx, c = follow_siblings(arena[parent].first_child, arena);
  return idx, c + 1;
}

fn push_node(parent: int, type: Rule, span: Span, arena: Node[>..]&) -> int {
  guard parent != -1 else {
    assert span == Span { 0, 0 };
    assert type == Rule.Source;
    assert arena.len == 0;
    arena.push(Node {
      span,
      Rule.Source,
      -1,
      -1,
      -1,
    });
    return 0;
  }
  check_node_idx(parent);
  check_node(parent, arena);
  assert arena[parent].span.end == span.start;
  let last_sibling, _ = follow_children(parent, arena);
  let idx = arena.len;
  arena.push(Node {
    span,
    type,
    parent,
    -1,
    -1,
  });
  if last_sibling == -1 {
    arena[parent].first_child = idx;
  } else {
    arena[last_sibling].next_sibling = idx;
  }
  var ancestor = parent;
  loop {
    guard ancestor != -1 else {
      break;
    }
    check_node(ancestor, arena);
    arena[ancestor].span.end = span.end;
    ancestor = arena[ancestor].parent;
  }
  return idx;
}

fn take_whitespace_codepoint(source: string, start: int) ->

fn parse_whitespace(parent: int, source: string, arena: Node[>..]&) -> int {

}

fn parse_trivia(parent: int, source: string, arena: Node[>..]&) -> int {
  let idx = parse_whitespace(parent, source, arena);
  guard idx == -1 else {
    return idx;
  }
  let idx = parse_line_comment(parent, source, arena);
  guard idx == -1 else {
    return idx;
  }
  return idx;
}

fn parse_comma(parent: int, source: string, arena: Node[>..]&) -> int {

}

fn parse_expression(parent: int, source: string, arena: Node[>..]&) -> int {
  let idx = parse_int(parent, source)
}

fn parse_source(ctx: ParseCtx&) {
  let root = push_node(-1, Rule.Source, Span { 0, 0 }, arena);
  loop {
    let idx = parse_expression(root, source, arena);
    let idx = parse_comma(root, source, arena);
    guard idx != -1 else {
      break;
    }
  }
}

fn parse(source: u8[:], utf: Encoding, arena: Node[>..]&) {
  let endian, len = read_bom(source, encoding_bits(utf));
  utf = change_endian(utf, endian);
  let ctx = ParseCtx {
    source,
      utf,
      len,
    arena,
  };
  parse_source(&ctx);
}
