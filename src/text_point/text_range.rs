use std::fmt::Display;

use crate::text_point::TextPoint;

#[derive(Copy, Clone)]
pub struct TextRange {
  start: TextPoint,
  end: TextPoint,
}

impl TextRange {
  pub fn start(self) -> TextPoint {
    self.start
  }

  pub fn end(self) -> TextPoint {
    self.end
  }

  pub fn new(start: TextPoint, end: TextPoint) -> Self {
    assert!(start.byte <= end.byte);
    assert!(start.line <= end.line);
    assert!(start.line != end.line || start.column <= end.column);
    Self {
      start,
      end,
    }
  }

  pub fn byte_len(self) -> u64 {
    self.end.byte - self.start.byte + 1
  }
}

impl Display for TextRange {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
      write!(f, "{}-{}", self.start, self.end)
    }
}
