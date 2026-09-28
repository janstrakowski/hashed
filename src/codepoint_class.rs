use unicode_ident::{is_xid_continue, is_xid_start};

pub mod class_group;
pub mod class_scanner;

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum CodepointClass {
  Whitespace,
  DecimalDigit,
  IdentifierFirstCodepoint,
  IdentifierNextCodepoint,
  Other,
  ExclamationMark,
  PercentSign,
  Ampersand,
  Asterisk,
  OpeningParenthesis,
  ClosingParenthesis,
  Minus,
  Underscore,
  EqualSign,
  Plus,
  OpeningBracket,
  OpeningBrace,
  ClosingBracket,
  ClosingBrace,
  Pipe,
  Semicolon,
  Colon,
  SingleQuote,
  DoubleQuote,
  Comma,
  LessThanSign,
  Dot,
  GreaterThanSign,
  Slash,
}

impl CodepointClass {
  const ALL: [Self; 29] = [
    Self::Whitespace,
    Self::DecimalDigit,
    Self::IdentifierFirstCodepoint,
    Self::IdentifierNextCodepoint,
    Self::Other,
    Self::ExclamationMark,
    Self::PercentSign,
    Self::Ampersand,
    Self::Asterisk,
    Self::OpeningParenthesis,
    Self::ClosingParenthesis,
    Self::Minus,
    Self::Underscore,
    Self::EqualSign,
    Self::Plus,
    Self::OpeningBracket,
    Self::OpeningBrace,
    Self::ClosingBracket,
    Self::ClosingBrace,
    Self::Pipe,
    Self::Semicolon,
    Self::Colon,
    Self::SingleQuote,
    Self::DoubleQuote,
    Self::Comma,
    Self::LessThanSign,
    Self::Dot,
    Self::GreaterThanSign,
    Self::Slash,
  ];

  pub fn classifier_function(self) -> fn(char) -> bool {
    match self {
      Self::Whitespace => is_whitespace,
      Self::DecimalDigit => is_decimal_digit,
      Self::IdentifierFirstCodepoint => is_identifier_first_codepoint,
      Self::IdentifierNextCodepoint => is_identifier_next_codepoint,
      Self::Other => is_other,
      Self::ExclamationMark => is_exclamation_mark,
      Self::PercentSign => is_percent_sign,
      Self::Ampersand => is_ampersand,
      Self::Asterisk => is_asterisk,
      Self::OpeningParenthesis => is_opening_parenthesis,
      Self::ClosingParenthesis => is_closing_parenthesis,
      Self::Minus => is_minus,
      Self::Underscore => is_underscore,
      Self::EqualSign => is_equal_sign,
      Self::Plus => is_plus,
      Self::OpeningBracket => is_opening_bracket,
      Self::OpeningBrace => is_opening_brace,
      Self::ClosingBracket => is_closing_bracket,
      Self::ClosingBrace => is_closing_brace,
      Self::Pipe => is_pipe,
      Self::Semicolon => is_semicolon,
      Self::Colon => is_colon,
      Self::SingleQuote => is_single_quote,
      Self::DoubleQuote => is_double_quote,
      Self::Comma => is_comma,
      Self::LessThanSign => is_less_than_sign,
      Self::Dot => is_dot,
      Self::GreaterThanSign => is_greater_than_sign,
      Self::Slash => is_slash,
    }
  }

  pub fn classify(cp: char) -> Self {
    for class in Self::ALL {
      if class.classifier_function()(cp) { return class }
    }
    unreachable!()
  }
}

pub fn is_whitespace(cp: char) -> bool {
  cp.is_whitespace()
}

pub fn is_decimal_digit(cp: char) -> bool {
  cp.is_ascii_digit()
}

pub fn is_identifier_first_codepoint(cp: char) -> bool {
  is_xid_start(cp)
}

pub fn is_identifier_next_codepoint(cp: char) -> bool {
  !is_identifier_first_codepoint(cp) && !is_decimal_digit(cp) && is_xid_continue(cp)
}

pub fn is_other(cp: char) -> bool {
  !(
    is_whitespace(cp) ||
    is_decimal_digit(cp) ||
    is_identifier_first_codepoint(cp) ||
    is_identifier_next_codepoint(cp) ||
    is_exclamation_mark(cp) ||
    is_percent_sign(cp) ||
    is_ampersand(cp) ||
    is_asterisk(cp) ||
    is_opening_parenthesis(cp) ||
    is_closing_parenthesis(cp) ||
    is_minus(cp) ||
    is_underscore(cp) ||
    is_equal_sign(cp) ||
    is_plus(cp) ||
    is_opening_bracket(cp) ||
    is_opening_brace(cp) ||
    is_closing_bracket(cp) ||
    is_closing_brace(cp) ||
    is_pipe(cp) ||
    is_semicolon(cp) ||
    is_colon(cp) ||
    is_single_quote(cp) ||
    is_double_quote(cp) ||
    is_comma(cp) ||
    is_less_than_sign(cp) ||
    is_dot(cp) ||
    is_greater_than_sign(cp) ||
    is_slash(cp)
    )
}

pub fn is_exclamation_mark(cp: char) -> bool {
  cp == '!'
}

pub fn is_percent_sign(cp: char) -> bool {
  cp == '%'
}

pub fn is_ampersand(cp: char) -> bool {
  cp == '&'
}

pub fn is_asterisk(cp: char) -> bool {
  cp == '*'
}

pub fn is_opening_parenthesis(cp: char) -> bool {
  cp == '('
}

pub fn is_closing_parenthesis(cp: char) -> bool {
  cp == ')'
}

pub fn is_minus(cp: char) -> bool {
  cp == '-'
}

pub fn is_underscore(cp: char) -> bool {
  cp == '_'
}

pub fn is_equal_sign(cp: char) -> bool {
  cp == '='
}

pub fn is_plus(cp: char) -> bool {
  cp == '+'
}

pub fn is_opening_bracket(cp: char) -> bool {
  cp == '['
}

pub fn is_opening_brace(cp: char) -> bool {
  cp == '{'
}

pub fn is_closing_bracket(cp: char) -> bool {
  cp == ']'
}

pub fn is_closing_brace(cp: char) -> bool {
  cp == '}'
}

pub fn is_pipe(cp: char) -> bool {
  cp == '|'
}

pub fn is_semicolon(cp: char) -> bool {
  cp == ';'
}

pub fn is_colon(cp: char) -> bool {
  cp == ':'
}

pub fn is_single_quote(cp: char) -> bool {
  cp == '\''
}

pub fn is_double_quote(cp: char) -> bool {
  cp == '"'
}

pub fn is_comma(cp: char) -> bool {
  cp == ','
}

pub fn is_less_than_sign(cp: char) -> bool {
  cp == '<'
}

pub fn is_dot(cp: char) -> bool {
  cp == '.'
}

pub fn is_greater_than_sign(cp: char) -> bool {
  cp == '>'
}

pub fn is_slash(cp: char) -> bool {
  cp == '/'
}
