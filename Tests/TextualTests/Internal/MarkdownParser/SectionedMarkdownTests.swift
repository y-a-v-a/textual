import Foundation
import Testing

@testable import Textual

struct SectionedMarkdownTests {
  private func check(
    _ source: String,
    options: AttributedString.MarkdownParsingOptions = .init()
  ) throws {
    let baseURL = URL(string: "https://example.com/docs/")
    let expected = Result {
      try AttributedString(
        markdown: source,
        including: \.textual,
        options: options,
        baseURL: baseURL
      )
    }
    let actual = Result {
      try SectionedMarkdown.attributedString(
        for: source,
        options: options,
        baseURL: baseURL,
        minimumSectionSize: 1
      )
    }
    switch (expected, actual) {
    case (.success(let expected), .success(let actual)):
      #expect(actual == expected, "Source: \(source.debugDescription)")
    case (.failure(let expected), .failure(let actual)):
      #expect((expected as NSError).domain == (actual as NSError).domain)
      #expect((expected as NSError).code == (actual as NSError).code)
    default:
      Issue.record("Different parse outcomes: \(source.debugDescription)")
    }
  }

  @Test func boundariesAndHiddenIdentities() throws {
    for fragment in Self.fragments {
      for newline in ["\n", "\r", "\r\n"] {
        try check(
          ("# start\n\n" + fragment + "\n# end\n#\n")
            .replacingOccurrences(of: "\n", with: newline))
      }
    }
    try check("")
    try check(
      "# a\n^[text](key: 'value')\n# b",
      options: .init(allowsExtendedAttributes: true))
    try check("# a\nwords\n# b", options: .init(languageCode: "fr"))
    try check("---\n# heading\nbody\n# last")
    try check("# a\ntext\n# b", options: .init(interpretedSyntax: .inlineOnly))
    var options = AttributedString.MarkdownParsingOptions()
    options.appliesSourcePositionAttributes = true
    try check("# a\ntext\n# b", options: options)
  }

  @Test func certifiesOnlySafeBoundaries() {
    #expect(SectionedMarkdown.splitOffsets(in: "# a\n# b") == [4])
    #expect(SectionedMarkdown.splitOffsets(in: "~~~\n# hidden\n~~~\n# b") == [17])
    #expect(SectionedMarkdown.splitOffsets(in: "<div>\n# hidden\n\n# b") == [16])
    #expect(SectionedMarkdown.splitOffsets(in: "- </p>\n# hidden\n \t\n# b") == [19])
    for source in [
      "# a\n[ref]: /url\n# b", "> [ref]: /url\n# b", "- [ref]: /url\n# b",
      "<script>\n# b", "<!--\n# b", " ```\n# b", "> ```\n# b", "- ~~~\n# b",
      "a\0b\n# heading", "\u{FEFF}<!--\n# b", "<pre\u{0C}>\n# b", "<pre\u{0B}>\n# b",
      "<PRE>\n\n# b", "<style a=b>\n\n# b", "> <textarea>\n\n# b", "<?pi\n\n# b",
      "<div>\n```\n\n# b",
    ] {
      #expect(SectionedMarkdown.splitOffsets(in: source) == nil)
    }
  }

  @Test func differentialFuzz() throws {
    var state: UInt64 = 0xD1FF_EE12_3456_7890
    func random(_ limit: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int(state >> 32) % limit
    }
    let count =
      Int(
        ProcessInfo.processInfo.environment["TEXTUAL_FUZZ_COUNT"] ?? "400"
      ) ?? 400
    for iteration in 0..<count {
      let pool = iteration.isMultiple(of: 2) ? Self.fragments : Self.splittableFragments
      var source = ""
      for _ in 0..<(random(12) + 1) {
        source += pool[random(pool.count)]
        source += ["", "\n", "\n\n", "\r\n", "\r"][random(5)]
        if random(3) == 0 { source += "# boundary\n" }
      }
      try check(source)
    }
  }

  @Test func cacheIsolation() throws {
    let source = "# first\n[link](relative)\n# second\ntext\n# last"
    for language in [nil, "fr", "en"] as [String?] {
      let baseURLs = [
        nil,
        URL(string: "https://example.com/"),
        URL(string: "https://other.test/"),
      ]
      for baseURL in baseURLs {
        let options = AttributedString.MarkdownParsingOptions(languageCode: language)
        let expected = try AttributedString(
          markdown: source,
          including: \.textual,
          options: options,
          baseURL: baseURL
        )
        for _ in 0..<2 {
          #expect(
            try SectionedMarkdown.attributedString(
              for: source,
              options: options,
              baseURL: baseURL,
              minimumSectionSize: 1
            ) == expected)
        }
      }
    }
  }

  @Test func keepsTheScalarsOfEqualStrings() throws {
    for name in ["caf\u{E9}", "cafe\u{301}"] {
      try check("# first\n[\(name)](\(name).md)\n# second\ntext\n# last")
    }
  }

  @Test func editSequences() {
    let count = Int(ProcessInfo.processInfo.environment["TEXTUAL_FUZZ_COUNT"] ?? "400") ?? 400
    DispatchQueue.concurrentPerform(iterations: 4) { worker in
      var state = UInt64(worker + 1)
      func random(_ limit: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 32) % limit
      }
      var source = "# start\nparagraph\n# end\n"
      for _ in 0..<(count / 4) {
        var characters = Array(source)
        let position = random(characters.count + 1)
        let pool = worker.isMultiple(of: 2) ? Self.fragments : Self.splittableFragments
        let fragment = pool[random(pool.count)]
        switch random(4) {
        case 0: characters.insert(contentsOf: fragment, at: position)
        case 1:
          let end = min(characters.count, position + random(30))
          characters.removeSubrange(position..<end)
        case 2:
          let end = min(characters.count, position + random(30))
          characters.replaceSubrange(position..<end, with: fragment)
        default: characters.append(contentsOf: fragment)
        }
        source = String(characters)
        do { try check(source) } catch { Issue.record(error) }
        if source.utf8.count > 3000 { source = "# reset\ntext\n# end\n" }
      }
    }
  }

  private static let splittableFragments = [
    "# heading\n", "#", "######\tlast", "paragraph **bold** *em* ~~strike~~",
    "- a\n  - b\n\n    continued", "1. a\n2. b", "9. nine\n10. ten", "> quote\n>\n> - item",
    "-\n-", ">", "```swift\nlet x = 1\n```\n", "```\n```\n", "~~~\n# hidden\n~~~\n",
    "| a | b |\n| :- | -: |\n| c | d |", "| a | b |\n| - | - |\n| | |",
    "---", "title\n===", "    code\n\n    more", "[a](relative \"title\")",
    "![alt](image.png)", "é e\u{301} 🦊\u{2028}text", "a\\\n# heading", "`inline`",
    "\\# escaped", "text  \nnext", "^[extended](custom: 'value')",
    "<div>\n# hidden\n\n", "<picture>\n  <img src=\"a.png\">\n</picture>\n\n", "</p>",
    "- <div>\n\n  text", "> <p align=center>\n> # hidden\n>\n> # quoted", "<br/>", "<x-y a='b'>",
    "text\n<b>\n# heading", "<custom", "<div>\n\n    code\n\n</div>\n\n", "<h1>a</h1>",
  ]

  private static let fragments = [
    "text <script>\n# heading\n</script>", "text <span\nclass=x>\n# heading",
    "a < b", "Array<Int>", "<https://x.y>", "text <span>inline</span>",
    "text <!-- comment\n# hidden\n-->", "<span\nclass=x>\n# heading",
    "```\n<xml> ]: ```` arbitrary\n# hidden\n```\n",

    "# heading\n", "######\tlast", "####### ordinary", "#", "text *em* **bold** ~~strike~~",
    "- a\n  - b\n\n    continued", "1. a\n2. b", "9. nine\n10. ten", "> quote\n>\n> - item",
    "-\n-", ">", "```swift\nlet x = 1\n```", "```\n```", "~~~\n# hidden\n~~~",
    "````\n```\n# hidden\n````", "```bad`info\n# heading", " ```\n# hidden\n ```",
    "> ```\n> # hidden\n> ```", "- ~~~\n  # hidden", "\t```\n# next",
    "| a | b |\n| :- | -: |\n| c | d |", "| a | b |\n| - | - |\n| | |",
    "---", "title\n===", "    code\n\n    more", "[ref]: /url\n\n[ref]",
    "> [ref]: /url", "- [ref]: /url", "[a](relative \"title\")", "![alt](image.png)",
    "<script>\n\n# hidden\n</script>", "<!--\n# hidden\n-->", "<?pi\n# hidden\n?>",
    "<!DOCTYPE\n# hidden\n>", "<![CDATA[\n# hidden\n]]>", "<div>\n# hidden\n\n",
    "a\0b", "é e\u{301} 🦊\u{2028}text", "a\\\n# heading", "`inline`", "\\# escaped",
    "[multiline\nlabel]: /url", "<textarea>\n# hidden", "```", "~~~", "text  \nnext",
  ]
}
