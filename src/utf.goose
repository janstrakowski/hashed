enum Encoding {
  UTF8,
  UTF16_LE,
  UTF16_BE,
  UTF32_LE,
  UTF32_BE,
}

fn encoding_bits(enc: Encoding) -> int {
  match enc {
    Encoding.UTF8 => 8,
    Encoding.UTF16_LE => 16,
    Encoding.UTF16_BE => 16,
    Encoding.UTF32_LE => 32,
    Encoding.UTF32_BE => 32,
  }
}

fn change_endian(enc: Encoding, endian: int) -> Encoding {
  assert(endian == 0 || endian == 1 || endian == -1);
  guard enc != Encoding.UTF8 else {
    return Encoding.UTF8;
  }
  guard enc != Encoding.UTF16_LE && enc != Encoding.UTF16_BE else {
    return match endian {
      -1 => Encoding.UTF16_LE,
      0 => enc,
      1 => Encoding.UTF16_BE,
    }
  }
  return match endian {
    -1 => Encoding.UTF32_LE,
    0 => enc,
    1 => Encoding.UTF32_BE,
  }
}

fn decode_cp(source: string, start: int, enc: Encoding, end: Endianness) -> i32 {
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
  guard enc != 16 && enc != -16 else {
    return utf16_decode(source, start, enc > 0);
  }
  guard enc != 32 && enc != -32 else {
    let raw = utf32_decode(source, start, enc > 0);
    guard raw >= 0 else {
      return raw;
    }
    guard raw <= 0x10FFFF else {
      return -2;
    }
    guard raw < 0xD800 || raw > 0xDFFF else {
      return -4;
    }
    return raw;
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

fn utf16_unit(source: string, start: int, endian: bool) -> u16 {
  assert source.len - start >= 2;
  if endian {
    return (source[start] << 8) | source[start + 1];
  } else {
    return (source[start + 1] << 8) | source[start];
  }
}

fn utf16_decode(source: string, start: int, endian: bool) -> i32 {
  guard source.len - start >= 2 else {
    return -1;
  }
  let u1 = utf16_unit(source, start, endian);
  guard u1 >= 0xD800 && u1 <= 0xDFFF else {
    return u1;
  }
  guard u1 >= 0xD800 && u1 <= 0xDBFF else {
    return -2;
  }
  guard source.len - start >= 4 else {
    return -3;
  }
  guard u1 >= 0xDC00 && u1 <= 0xDFFF else {
    return -2;
  }
  let u2 = utf16_unit(source, start + 2, endian);
  return 0x10000 + (((u1 - 0xD800) << 10) | (u2 - 0xDC00));
}

fn utf32_decode(source: string, start: int, endian: bool) -> i32 {
  guard source.len - start >= 4 else {
    return -1;
  }
  if endian {
    return (source[start] << 24) | (source[start + 1] << 16) | (source[start + 2] << 8) | source[start + 3];
  } else {
    return (source[start + 3] << 24) | (source[start + 2] << 16) | (source[start + 1] << 8) | source[start];
  }
}

fn read_bom(block: u8[:], utf: int) -> int, int /* endian, BOM size or 0 */ {
  assert(utf == 8 || utf == 16 || utf == 32);
  guard utf != 32 else {
    guard block.len >= 4 else {
      return 0, 0;
    }
    guard block[0] != 0x00 || block[1] != 0x00 || block[2] != 0xFE || block[3] != 0xFF else {
      return 1, 4;
    }
    guard block[0] != 0xFF || block[1] != 0xFE || block[2] != 0x00 || block[3] != 0x00 else {
      return -1, 4;
    }
    return 0, 0;
  }
  guard utf != 16 else {
    guard block.len >= 2 else {
      return 0, 0;
    }
    guard block[0] != 0xFE || block[1] != 0xFF else {
      return 1, 2;
    }
    guard block[0] != 0xFF || block[1] != 0xFE else {
      return -1, 2;
    }
    return 0, 0;
  }
  guard utf != 8 else {
    guard block.len >= 3 else {
      return 0, 0;
    }
    guard block[0] != 0xEF || block[1] != 0xBB || block[2] != 0xBF else {
      return 0, 3;
    }
    return 0,0;
  }
  assert(false);
}
