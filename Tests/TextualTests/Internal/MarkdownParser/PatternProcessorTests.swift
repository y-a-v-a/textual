import Foundation
import Testing

@testable import Textual

extension AttributedStringMarkdownParser {
  struct PatternProcessorTests {
    private enum Fixtures {
      static let dogeEmoji = Emoji(
        shortcode: "doge",
        url: URL(string: "https://example.com/doge.png")!
      )
      static let sadDogEmoji = Emoji(
        shortcode: "sad_dog",
        url: URL(string: "https://example.com/sad_dog.png")!
      )
      static let emoji: Set<Emoji> = [dogeEmoji, sadDogEmoji]
    }

    @Test func expandsEmojiInText() throws {
      // given
      let processor = PatternProcessor(syntaxExtensions: [.emoji(Fixtures.emoji)])
      let input = try AttributedString(markdown: "Hello :doge: and :sad_dog:")

      var expected = try AttributedString(markdown: "Hello doge and sad_dog")

      let doge = try #require(expected.range(of: "doge"))
      let sadDog = try #require(expected.range(of: "sad_dog"))

      expected[doge].textual.emojiURL = Fixtures.dogeEmoji.url
      expected[sadDog].textual.emojiURL = Fixtures.sadDogEmoji.url

      // when
      let output = try processor.expand(input)

      // then
      #expect(output == expected)
    }

    @Test func ignoresEmojiInInlineCode() throws {
      // given
      let processor = PatternProcessor(syntaxExtensions: [.emoji(Fixtures.emoji)])
      let input = try AttributedString(markdown: "Hello `:doge:` and :doge:")

      var expected = try AttributedString(markdown: "Hello `:doge:` and doge")

      let doge = try #require(expected.range(of: "doge", options: .backwards))
      expected[doge].textual.emojiURL = Fixtures.dogeEmoji.url

      // when
      let output = try processor.expand(input)

      // then
      #expect(output == expected)
    }

    @Test func ignoresEmojiInCodeBlock() throws {
      // given
      let processor = PatternProcessor(syntaxExtensions: [.emoji(Fixtures.emoji)])
      let input = try AttributedString(
        markdown: """
          ```
          :doge:
          ```
          :doge:
          """
      )

      var expected = try AttributedString(
        markdown: """
          ```
          :doge:
          ```
          doge
          """
      )

      let doge = try #require(expected.range(of: "doge", options: .backwards))
      expected[doge].textual.emojiURL = Fixtures.dogeEmoji.url

      // when
      let output = try processor.expand(input)

      // then
      #expect(output == expected)
    }

    @Test func ignoresEmojiInNestedCodeBlock() throws {
      // given
      let processor = PatternProcessor(syntaxExtensions: [.emoji(Fixtures.emoji)])
      let input = try AttributedString(
        markdown: """
          > ```
          > :doge:
          > ```
          > :doge:
          """
      )

      var expected = try AttributedString(
        markdown: """
          > ```
          > :doge:
          > ```
          > doge
          """
      )

      let doge = try #require(expected.range(of: "doge", options: .backwards))
      expected[doge].textual.emojiURL = Fixtures.dogeEmoji.url

      // when
      let output = try processor.expand(input)

      // then
      #expect(output == expected)
    }

    @Test(arguments: ["$x$", "&#36;x$", "&#x24;x$", "&dollar;x&dollar;"])
    @MainActor func expandsCharactersWrittenAsEntities(markdown: String) throws {
      let parser = AttributedStringMarkdownParser(baseURL: nil, syntaxExtensions: [.math])
      let output = try parser.attributedString(for: "R&D & more " + markdown)

      #expect(output.runs.contains { $0.textual.attachment != nil })
    }

    @Test func keepsRunsWithoutMatches() throws {
      let processor = PatternProcessor(syntaxExtensions: [.emoji(Fixtures.emoji)])
      let input = try AttributedString(
        markdown: "At 10:30 **bold: text** and *more* :unknown: text\n\n- a: b\n\n`:doge:`")

      #expect(try processor.expand(input) == input)
    }
  }
}
