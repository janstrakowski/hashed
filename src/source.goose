struct Source {
  arena: Module[>..<],
  enc: Utf,
  fd: int,
}

enum Module {
  Directory {
    name: u8[],
    parent: int,
    first_child: int,
    prev_sibling: int,
    next_sibling: int,
  },
  File {
    name: u8[],
    parent: int,
  },
  Stdin,
  Hole,
}

fn mod_name(mod: int, src: Source) -> u8[] {
  match src.arena[mod] {
    Module.Directory d => return d.name,
    Module.File f => return f.name,
    Module.Stdin => assert(false),
    Module.Hole => assert(false),
  }
}

fn mod_parent(mod: int, src: Source) -> int {
  assert(src.arena[mod] != Module.Hole);
  match src.arena[mod] {
    Module.Directory d => return d.parent,
    Module.File f => return f.parent,
    Module.Stdin => return -1,
    Module.Hole => assert(false),
  }
}

fn mod_path(mod: int, src: Source) -> int[] {
  assert(src.arena[mod] != Module.Hole);
  var buf: int[>..] = [];
  while mod != -1 {
    assert(mod > 0 && mod < src.arena.len);
    buf.push(mod);
    mod = mod_parent(mod, src);
  }
  reverse(buf);
  return buf;
}

fn mod_dispath(mod: int, src: Source) -> u8[] {
  assert(src.arena[mod] != Module.Hole);
  let path = mod_path(mod, src);
  var dispath: u8[>..] = [];
  var i = 0;
  if path.len >= 1 {
    dispath.append(mod_name(path[i], src));
    i = i + 1;
  }
  while path.len > i {
    dispath.append("::");
    dispath.append(mod_name(path[i], src));
    i = i + 1;
  }
  return dispath;
}

fn mod_trim_holes(src: Source) {
  while src.arena.len > 0 && src.arena[src.arena.len - 1] == Module.Hole {
    pop(src.arena);
  }
}

fn mod_first_free(src: Source) -> uint {
  var i = 0;
  while i < src.length && src.arena[i] != Module.Hole {
    i = i + 1;
  }
  return i;
}

fn mod_rm(mod: int, src: Source) {
  assert(src.arena[mod] != Module.Hole);
  guard src.arena[mod].prev_sibling != -1 else {
    let parent = mod_parent(mod, src);
    guard parent != -1 else {
      clear(src.arena);
      return;
    }
    src.arena[parent].first_child = -1;
    mod_trim_holes(src);
    return;
  }
  guard src.arena[mod].next_sibling != -1 else {
    src.arena[src.arena[mod].prev_sibling].next_sibling = -1;
    mod_trim_holes(src);
    return;
  }
  src.arena[src.arena[mod].prev_sibling].next_sibling = src.arena[mod].next_sibling;
  src.arena[src.arena[mod].next_sibling].prev_sibling = src.arena[mod].prev_sibling;
  mod_trim_holes(src);
  return;
}

fn mod_add_stdin(src: Source) {
  assert(src.arena.len == 0);
  src.arena.push(Module.Stdin);
}

fn mod_add_directory(src: Source, name: u8[], parent: int) {
  assert(name.len != 0);
  guard parent != -1 {
    assert(src.arena.len == 0);
    src.arena.push(Module.Directory {
      name,
      -1,
      -1,
      -1,
    });
    return;
  }
  let value = Module.Directory {

  };
}
