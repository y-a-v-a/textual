import Foundation

// MARK: - Overview
//
// `PatternTokenizer` scans source text and splits it into tokens based on a small set of
// regex patterns.
//
// It’s designed for postprocessing steps that need to rewrite specific constructs (like emoji
// shortcodes) while leaving everything else untouched. Each pattern is applied as a prefix match
// at the current cursor position, which keeps the tokenizer simple and predictable.
//
// This tokenizer is intentionally conservative: patterns are opt-in and processing is linear. If
// no patterns are provided, the input is returned as a single `.text` token.
//
// Matching a regex is expensive compared to looking for a character, and most text has no match.
// Every pattern names the character its matches start with, and only those positions are tried.

struct PatternTokenizer {
  private let patterns: [Pattern]

  init(patterns: [Pattern]) {
    self.patterns = patterns
  }

  /// Whether the text contains a character that a match can start with.
  func mayMatch(_ input: String) -> Bool {
    input.utf8.contains { byte in
      patterns.contains { $0.firstCharacter.asciiValue == byte }
    }
  }

  func tokenize(_ input: String) throws -> [Token] {
    guard !patterns.isEmpty else {
      return [.init(type: .text, content: input)]
    }

    var tokens: [Token] = []
    var textStart = input.startIndex
    var searchStart = input.startIndex

    while let candidate = input[searchStart...].firstIndex(where: startsMatch) {
      guard let (pattern, match) = try firstMatch(at: input[candidate...]) else {
        searchStart = input.index(after: candidate)
        continue
      }

      // Add any text before the match
      if textStart < candidate {
        tokens.append(.init(type: .text, content: String(input[textStart..<candidate])))
      }

      tokens.append(
        .init(
          type: pattern.tokenType,
          content: String(match.0),
          capturedContent: String(match.1)
        )
      )

      textStart = match.range.upperBound
      searchStart = textStart
    }

    if textStart < input.endIndex {
      tokens.append(.init(type: .text, content: String(input[textStart...])))
    }

    return tokens
  }

  private func startsMatch(_ character: Character) -> Bool {
    patterns.contains { $0.firstCharacter == character }
  }

  private func firstMatch(
    at input: Substring
  ) throws -> (pattern: Pattern, match: Regex<(Substring, Substring)>.Match)? {
    for pattern in patterns where pattern.firstCharacter == input.first {
      if let match = try pattern.regex.prefixMatch(in: input) {
        return (pattern, match)
      }
    }
    return nil
  }
}

extension PatternTokenizer {
  struct Pattern {
    let regex: Regex<(Substring, Substring)>
    /// The ASCII character that every match starts with.
    let firstCharacter: Character
    let tokenType: TokenType
  }
}

extension PatternTokenizer.Pattern {
  static var emoji: Self {
    .init(regex: /:([a-zA-Z0-9_+-]+):/, firstCharacter: ":", tokenType: .emoji)
  }

  static var mathBlock: Self {
    .init(regex: /(?s)\$\$(.+?)\$\$/, firstCharacter: "$", tokenType: .mathBlock)
  }

  // Pandoc's `tex_math_dollars` rules, so prose like "costs $5 and $10" stays text: the
  // opening `$` must not be followed by whitespace, the closing `$` must not be preceded by
  // whitespace (or a backslash, which escapes it) and must not be followed by a digit.
  static var mathInline: Self {
    .init(
      regex: /\$(?![\s$])((?:\\\$|[^$\n])*?(?:\\\$|[^\s$\\]))\$(?!\d)/,
      firstCharacter: "$",
      tokenType: .mathInline
    )
  }
}

extension PatternTokenizer {
  struct Token: Hashable, Sendable {
    let type: TokenType
    var content: String
    var capturedContent: String?
  }
}

extension PatternTokenizer {
  struct TokenType: Hashable, RawRepresentable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    public init(stringLiteral value: StringLiteralType) {
      self.rawValue = value
    }
  }
}

extension PatternTokenizer.TokenType {
  static let text: Self = "text"
  static let emoji: Self = "emoji"
  static let mathBlock: Self = "mathBlock"
  static let mathInline: Self = "mathInline"
}
