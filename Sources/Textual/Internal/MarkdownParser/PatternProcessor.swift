import Foundation

// MARK: - Overview
//
// `PatternProcessor` applies pattern-based substitutions to an `AttributedString` after parsing.
// It walks each run, skips preformatted content, tokenizes the run’s text, and replaces tokens
// using the first matching syntax extension.
//
// The processor keeps run attributes intact for unchanged text and allows replacement logic to
// inject new attributes (for example, emoji URLs) while preserving the rest of the run’s metadata.
//
// Syntax extensions are opt-in; when no extensions are provided, the input is returned unchanged.
// The same goes for text that no extension has anything to replace in, and runs without a
// replacement are copied together rather than one by one.

extension AttributedStringMarkdownParser {
  struct PatternProcessor {
    private let syntaxExtensions: [SyntaxExtension]
    private let tokenizer: PatternTokenizer

    init(syntaxExtensions: [SyntaxExtension]) {
      self.syntaxExtensions = syntaxExtensions
      self.tokenizer = PatternTokenizer(patterns: syntaxExtensions.flatMap(\.patterns))
    }

    /// Whether text parsed from `source` can contain anything to replace.
    ///
    /// Markdown can spell any character as an entity, such as `&#36;` for `$`.
    func mayExpand(_ source: String) -> Bool {
      guard !syntaxExtensions.isEmpty else {
        return false
      }

      var isAfterAmpersand = false
      let mayContainEntity = source.utf8.contains { byte in
        defer { isAfterAmpersand = byte == UInt8(ascii: "&") }
        return isAfterAmpersand && byte != UInt8(ascii: " ")
      }
      return mayContainEntity || tokenizer.mayMatch(source)
    }

    func expand(_ attributedString: AttributedString) throws -> AttributedString {
      guard !syntaxExtensions.isEmpty,
        tokenizer.mayMatch(String(attributedString.characters[...]))
      else {
        return attributedString
      }

      var output = AttributedString()
      var copiedUpTo = attributedString.startIndex

      for run in attributedString.runs where !run.isPreformatted {
        let text = String(attributedString[run.range].characters[...])

        guard tokenizer.mayMatch(text) else {
          continue
        }

        let tokens = try tokenizer.tokenize(text)

        guard tokens.contains(where: { $0.type != .text }) else {
          continue
        }

        output.append(attributedString[copiedUpTo..<run.range.lowerBound])
        copiedUpTo = run.range.upperBound

        for token in tokens {
          if let syntaxExtension = syntaxExtensions.firstMatching(token.type),
            let replacement = syntaxExtension.replace(token, run.attributes)
          {
            output.append(replacement)
          } else {
            // Append the token content without replacing
            output.append(AttributedString(token.content, attributes: run.attributes))
          }
        }
      }

      guard copiedUpTo > attributedString.startIndex else {
        return attributedString
      }

      output.append(attributedString[copiedUpTo...])
      return output
    }
  }
}

extension Array where Element == AttributedStringMarkdownParser.SyntaxExtension {
  func firstMatching(_ tokenType: PatternTokenizer.TokenType) -> Element? {
    guard tokenType != .text else {
      return nil
    }
    return first {
      $0.patterns.map(\.tokenType).contains(tokenType)
    }
  }
}

extension AttributedString.Runs.Run {
  fileprivate var isPreformatted: Bool {
    if self.inlinePresentationIntent?.isPreformatted ?? false {
      return true
    }

    if self.presentationIntent?.isPreformatted ?? false {
      return true
    }

    return false
  }
}

extension InlinePresentationIntent {
  fileprivate var isPreformatted: Bool {
    contains(.code) || contains(.inlineHTML) || contains(.blockHTML)
  }
}

extension PresentationIntent {
  fileprivate var isPreformatted: Bool {
    components.first?.kind.isPreformatted ?? false
  }
}

extension PresentationIntent.Kind {
  fileprivate var isPreformatted: Bool {
    switch self {
    case .codeBlock:
      return true
    default:
      return false
    }
  }
}
