use unicode_ident::{is_xid_continue, is_xid_start};

pub mod tokenizer;

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum Token {
  Whitespace,
  DecimalInteger,
  BinaryInteger,
  OctalInteger,
  HexadecimalInteger,
  DecimalFloat,
  HexadecimalFloat,
  Identifier,
  Other,
  ExclamationMark,
  ExclamationMarkEqualSign,
  PercentSign,
  DoubleAmpersand,
  Asterisk,
  OpeningParenthesis,
  ClosingParenthesis,
  Minus,
  DoubleEqualSign,
  Plus,
  OpeningBracket,
  OpeningBrace,
  ClosingBracket,
  ClosingBrace,
  Pipe,
  DoublePipe,
  Semicolon,
  Colon,
  SingleQuote,
  DoubleQuote,
  Comma,
  LessThanSign,
  LessThanSignEqualSign,
  Dot,
  GreaterThanSign,
  GreaterThanSignEqualSign,
  Slash,
}

impl Token {
  const ALL: [Self; 36] = [
    Self::Whitespace,
    Self::DecimalInteger,
    Self::BinaryInteger,
    Self::OctalInteger,
    Self::HexadecimalInteger,
    Self::DecimalFloat,
    Self::HexadecimalFloat,
    Self::Identifier,
    Self::Other,
    Self::ExclamationMark,
    Self::ExclamationMarkEqualSign,
    Self::PercentSign,
    Self::DoubleAmpersand,
    Self::Asterisk,
    Self::OpeningParenthesis,
    Self::ClosingParenthesis,
    Self::Minus,
    Self::DoubleEqualSign,
    Self::Plus,
    Self::OpeningBracket,
    Self::OpeningBrace,
    Self::ClosingBracket,
    Self::ClosingBrace,
    Self::Pipe,
    Self::DoublePipe,
    Self::Semicolon,
    Self::Colon,
    Self::SingleQuote,
    Self::DoubleQuote,
    Self::Comma,
    Self::LessThanSign,
    Self::LessThanSignEqualSign,
    Self::Dot,
    Self::GreaterThanSign,
    Self::GreaterThanSignEqualSign,
    Self::Slash,
  ];
}

pub fn begins_with_whitespace(iter: Enumerate<impl Iterator<Item = char>>) -> bool {
  for (i, cp) in iter {
    if !cp.is_whitespace() {
      break
    }
  }
  if iter.next_index() == 0 {
    return false;
  }
  return true;
}

pub fn begins_with_decimal_integer(iter: Enumerate<impl Iterator<Item = char>>) -> bool {
  for (i, cp) in iter {
    if !cp.is_ascii_digit() {
      break
    }
  }
  if iter.next_index() == 0 {
    return false;
  }
  return true;
}

fn next_is_keyword(iter: Enumerate<impl Iterator<Item = char>>, keyword: &str) -> bool {
  for cp in keyword.chars() {
    if let Some((_, cp2)) = iter.next() {
      if cp.to_ascii_lowercase() != cp2.to_ascii_lowercase() {
        return false
      }
    }
    else {
      return false
    }
  }
  return true
}

pub fn begins_with_binary_integer(iter: &mut impl Iterator<Item = char>) -> bool {
  if !next_is_keyword(iter, "0x") {
    return false
  }
  for cp in iter {
    if !cp.is_ascii_digit() {
      break
    }
  }
}

  BinaryInteger,
  OctalInteger,
  HexadecimalInteger,
  DecimalFloat,
  HexadecimalFloat,
  Identifier,
  Other,
  ExclamationMark,
  ExclamationMarkEqualSign,
  PercentSign,
  DoubleAmpersand,
  Asterisk,
  OpeningParenthesis,
  ClosingParenthesis,
  Minus,
  DoubleEqualSign,
  Plus,
  OpeningBracket,
  OpeningBrace,
  ClosingBracket,
  ClosingBrace,
  Pipe,
  DoublePipe,
  Semicolon,
  Colon,
  SingleQuote,
  DoubleQuote,
  Comma,
  LessThanSign,
  LessThanSignEqualSign,
  Dot,
  GreaterThanSign,
  GreaterThanSignEqualSign,
  Slash,
