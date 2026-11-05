use crate::{codepoint_class::CodepointClass, text_point::text_range::TextRange};

pub struct ClassGroup<'a> {
  text_range: TextRange,
  text: &'a str,
  class: CodepointClass,
}

impl<'a> ClassGroup<'a> {
  pub fn new(text_range: TextRange, text: &'a str, class: CodepointClass) -> Self {
    assert!(text.len() as u64 == text_range.byte_len());
    Self {
      text_range,
      text,
      class,
    }
  }
}
