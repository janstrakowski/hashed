use std::fmt::Display;

pub mod text_range;

#[derive(Debug, Copy, Clone)]
pub struct TextPoint {
  pub byte: u64,
  line: u64,
  column: u64,
}

impl TextPoint {
  pub fn column(self) -> u64 {
    if self.is_after_cr() { 0 }
    else { self.column }
  }

  pub fn line(self) -> u64 {
    if self.is_after_cr() { self.column }
    else { self.line }
  }

  pub fn is_after_cr(self) -> bool {
    self.line == 0
  }

  pub fn new_after_cr(byte: u64, line: u64) -> Self {
    Self {
      byte,
      line: 0,
      column: line,
    }
  }

  pub fn new(byte: u64, line: u64, column: u64) -> Self {
    assert!(line >= 1, "line must be <= 1");
    Self {
      byte,
      line,
      column,
    }
  }

  pub fn next_column(self, codepoint_length: u64) -> Self {
    Self {
      byte: self.byte + codepoint_length,
      line: self.line(),
      column: self.column() + 1,
    }
  }

  pub fn next_line(self, codepoint_length: u64) -> Self {
    Self {
      byte: self.byte + codepoint_length,
      line: self.line() + 1,
      column: 0,
    }
  }

  pub fn next_cr(self) -> Self {
    Self {
      byte: self.byte + 1,
      line: 0,
      column: self.line() + 1,
    }
  }

  pub fn next_lf(self) -> Self {
    if self.is_after_cr() {
      Self {
        byte: self.byte + 1,
        line: self.line(),
        column: 0,
      }
    }
    else {
      self.next_line(1)
    }
  }

  pub fn next_codepoint(self, cp: char) -> Self {
    match cp {
      '\r' => self.next_cr(),
      '\n' => self.next_lf(),
      '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}' => self.next_line(cp.len_utf8() as u64),
      _ => self.next_column(cp.len_utf8() as u64),
    }
  }
}

impl Default for TextPoint {
    fn default() -> Self {
        Self { byte: 0, line: 1, column: 0 }
    }
}

impl Display for TextPoint {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
      write!(f, "{}:{}", self.line, self.column)
    }
}
