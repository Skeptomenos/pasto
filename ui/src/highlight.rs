//! The Swift app's light syntax colouring for code cards, from `CodeDetector.swift`.

use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Token {
    Keyword,
    Type,
    Text,
    Comment,
}

#[rustfmt::skip]
const KEYWORDS: &[&str] = &[
    "import", "from", "export", "default", "return", "if", "else", "guard", "switch", "case",
    "for", "in", "while", "break", "continue", "func", "function", "def", "fn", "struct",
    "class", "enum", "protocol", "extension", "interface", "type", "let", "var", "const",
    "static", "public", "private", "internal", "async", "await", "try", "catch", "throw",
    "throws", "true", "false", "nil", "null", "None", "True", "False", "self", "Self",
    "some", "any", "init", "deinit", "where", "as", "is", "new", "SELECT", "FROM", "WHERE",
    "pub", "impl", "use", "mod", "mut", "match",
];

/// Byte ranges to colour, in order and without overlap.
pub fn tokens(code: &str) -> Vec<(Range<usize>, Token)> {
    let bytes = code.as_bytes();
    let line_end = |from: usize| code[from..].find('\n').map_or(code.len(), |n| from + n);
    let is_word = |b: u8| b.is_ascii_alphanumeric() || b == b'_';
    let mut found = Vec::new();
    let mut at = 0;
    while at < bytes.len() {
        let start = at;
        match bytes[at] {
            b'/' if bytes.get(at + 1) == Some(&b'/')
                && at.checked_sub(1).map(|i| bytes[i]) != Some(b':') =>
            {
                at = line_end(at);
                found.push((start..at, Token::Comment));
            }
            b'#' if bytes.get(at + 1) == Some(&b' ') => {
                at = line_end(at);
                found.push((start..at, Token::Comment));
            }
            quote @ (b'"' | b'\'') => {
                // An unclosed quote, such as an apostrophe, colours nothing.
                let end = line_end(at);
                let mut close = at + 1;
                while close < end && bytes[close] != quote {
                    close += if bytes[close] == b'\\' { 2 } else { 1 };
                }
                if close < end {
                    at = close + 1;
                    found.push((start..at, Token::Text));
                } else {
                    at += 1;
                }
            }
            b if is_word(b) => {
                while at < bytes.len() && is_word(bytes[at]) {
                    at += 1;
                }
                let word = &code[start..at];
                if KEYWORDS.contains(&word) {
                    found.push((start..at, Token::Keyword));
                } else if b.is_ascii_uppercase() && word.len() > 1 {
                    found.push((start..at, Token::Type));
                }
            }
            _ => at += 1,
        }
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    fn named(code: &str) -> Vec<(&str, Token)> {
        tokens(code).into_iter().map(|(range, token)| (&code[range], token)).collect()
    }

    #[test]
    fn colours_keywords_types_strings_and_comments() {
        assert_eq!(
            named("struct Card { let a = \"x \\\" y\" } // é let\nreturn"),
            [
                ("struct", Token::Keyword),
                ("Card", Token::Type),
                ("let", Token::Keyword),
                ("\"x \\\" y\"", Token::Text),
                ("// é let", Token::Comment),
                ("return", Token::Keyword),
            ]
        );
    }

    #[test]
    fn leaves_urls_apostrophes_and_hex_colours_alone() {
        assert_eq!(named("curl https://x.dev"), []);
        assert_eq!(named("don't"), []);
        assert_eq!(named("color: #fff"), []);
        assert_eq!(named("\"é\\"), []);
    }
}
