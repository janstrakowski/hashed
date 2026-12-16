fn decode_cp(source: string, start: int, enc: int) -> i32 {
  guard enc != 8 else {
    let raw = utf8_decode_raw(source, start);
    guard raw >= 0 else {
      return raw;
    }
    guard raw <= 0x10FFFF else {
      return -4;
    }
    guard raw < 0xD800 || raw > 0xDFFF else {
      return -5;
    }
    return raw;
  }
  guard enc != 16 else {
    // TODO
  }
  guard enc != 32 else {
    // TODO
  }
  assert false;
}

fn utf8_decode_raw(source: string, start: int) -> i32 {
  assert start >= 0;
  guard source.len > start else {
    return -1;
  }
  guard source[start] & 0x80 != 0 else {
    return source[start];
  }
  guard source[start] & 0x40 != 0 else {
    return -2;
  }
  guard source[start] & 0x20 != 0 else {
    guard source.len - start > 1 else {
      return -3;
    }
    guard source[start + 1] & 0xC0 == 0x80 else {
      return -2;
    }
    guard source[start] & 0x1E != 0 else {
      return -2;
    }
    return ((source[start] & 0x1F) << 6) | (source[start + 1] & 0x3F);
  }
  guard source[start] & 0x10 != 0 else {
    guard source.len - start > 2 else {
      return -3;
    }
    guard source[start + 1] & 0xC0 == 0x80 else {
      return -2;
    }
    guard source[start + 2] & 0xC0 == 0x80 else {
      return -2;
    }
    guard source[start] != 0xE0 || source[start + 1] & 0x20 != 0 else {
      return -2;
    }
    return ((source[start] & 0x0F) << 12) | ((source[start + 1] & 0x3F) << 6) | (source[start + 2] & 0x3F);
  }
  guard source[start] & 0x08 != 0 else {
    guard source.len - start > 3 else {
      return -3;
    }
    guard source[start + 1] & 0xC0 == 0x80 else {
      return -2;
    }
    guard source[start + 2] & 0xC0 == 0x80 else {
      return -2;
    }
    guard source[start + 3] & 0xC0 == 0x80 else {
      return -2;
    }
    guard source[start] != 0xF0 || source[start + 1] & 0x30 != 0 else {
      return -2;
    }
    return ((source[start] & 0x07) << 18) | ((source[start + 1] & 0x3F) << 12) | ((source[start + 2] & 0x3F) << 6) | (source[start + 3] & 0x3F);
  }
  return -2;
}

fn utf16_decode
