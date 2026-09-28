use crate::{codepoint_class::{CodepointClass, class_group::ClassGroup}, text_point::{TextPoint, text_range::TextRange}};

#[derive(Debug, Copy, Clone)]
pub struct ClassScanner<'a> {
  string: &'a str,
  cursor: TextPoint,
  lookahead_class: CodepointClass,
}

impl<'a> ClassScanner<'a> {
  pub fn new(string: &'a str) -> Self {
    Self {
      string,
      cursor: Default::default(),
      lookahead_class: CodepointClass::Other,
    }.init()
  }

  fn init(mut self) -> Self {
    if let Some(first_cp) = self.lookahead_codepoint() {
      self.lookahead_class = CodepointClass::classify(first_cp);
    }
    self
  }

  pub fn lookahead_codepoint(self) -> Option<char> {
    assert!(self.cursor.byte <= self.string.len() as u64);
    if self.cursor.byte == self.string.len() as u64 {
      None
    }
    else {
      Some(self.string[self.cursor.byte as usize..].chars().next().unwrap())
    }
  }

  fn advance(&mut self, lookahead_cp: char) {
    self.cursor = self.cursor.next_codepoint(lookahead_cp);
  }
}

impl<'a> Iterator for ClassScanner<'a> {
    type Item = ClassGroup<'a>;

    fn next(&mut self) -> Option<Self::Item> {
      assert!(self.cursor.byte <= self.string.len() as u64);
      if self.cursor.byte == self.string.len() as u64 {
        None
      } else {
        let pattern_class = self.lookahead_class;
        let start = self.cursor.next_codepoint(self.lookahead_codepoint().unwrap());
        while let Some(cp) = self.lookahead_codepoint() {
          self.lookahead_class = CodepointClass::classify(cp);
          if pattern_class == self.lookahead_class {
            self.advance(cp);
          } else {
            break
          }
        }
        let end = self.cursor;
        Some(ClassGroup::new(TextRange::new(start, end), &self.string[start.byte as usize..end.byte as usize-1], pattern_class))
      }
    }
}
