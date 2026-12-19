import Foundation
import Synchronization

// MARK: - Overview
//
// SectionedMarkdown parses a document in sections, with the same result as parsing it whole. It
// parses the sections concurrently, and it keeps them, so that parsing a document again after an
// edit, or while text is appended to it, only parses the sections that changed.
//
// The document is cut right before headings that start a line. Such a heading closes every
// paragraph, list and block quote before it, so the text on one side of it can't affect how the text
// on the other side parses. There are exceptions, such as link reference definitions, HTML comments
// and code blocks that may or may not be nested. A document where one could occur is parsed whole.
// Most HTML blocks end at a blank line, so the document isn't cut before that.
//
// Foundation numbers the blocks of a document, and some of them leave no text behind to count.
// Parsing a section with an extra heading at its end reveals how many numbers the section takes.
// The numbers in each section are then shifted to where they are in the whole document.

enum SectionedMarkdown {
  // The options that aren't a part of the key are the same for every document parsed in sections
  private struct Key: Hashable {
    let source: String
    let baseURL: URL?
    let languageCode: String?
    let failurePolicy: Int

    static func == (lhs: Key, rhs: Key) -> Bool {
      // Equal strings can have different scalars, such as "é" as one scalar or as two
      lhs.source.utf8.elementsEqual(rhs.source.utf8)
        && lhs.baseURL == rhs.baseURL
        && lhs.languageCode == rhs.languageCode
        && lhs.failurePolicy == rhs.failurePolicy
    }
  }

  private struct Section: Sendable {
    /// The text with its blocks numbered from the start of the section.
    let text: AttributedString
    let identityCount: Int
    /// The text with its blocks numbered from `offset`, which is the same for most edits.
    var shifted: AttributedString
    var offset = 0
  }

  // NSCache is thread-safe. The cost is the size of the source.
  private nonisolated(unsafe) static let cache: NSCache<KeyBox<Key>, Box<Section>> = {
    let cache = NSCache<KeyBox<Key>, Box<Section>>()
    cache.totalCostLimit = 2 * 1024 * 1024
    return cache
  }()

  static func clearCache() {
    cache.removeAllObjects()
  }

  static func attributedString(
    for source: String,
    options: AttributedString.MarkdownParsingOptions,
    baseURL: URL?,
    minimumSectionSize: Int = 4 * 1024
  ) throws -> AttributedString {
    func whole() throws -> AttributedString {
      try AttributedString(
        markdown: source,
        including: \.textual,
        options: options,
        baseURL: baseURL
      )
    }

    guard
      options.interpretedSyntax == .full,
      !options.appliesSourcePositionAttributes,
      !options.allowsExtendedAttributes,
      source.utf8.count >= 2 * minimumSectionSize,
      let cuts = cuts(in: source, minimumSectionSize: minimumSectionSize)
    else {
      return try whole()
    }

    let keys = cuts.map {
      Key(
        source: $0,
        baseURL: baseURL,
        languageCode: options.languageCode,
        failurePolicy: options.failurePolicy.rawValue
      )
    }

    // Text that is appended to a document changes its last section every time, so that one isn't
    // worth keeping
    let last = keys.count - 1

    let parsed = concurrentMap(keys) { index, key in
      if index != last, let section = cache.object(forKey: KeyBox(key)) {
        return section.wrappedValue
      }
      return parse(key, options: options, isLast: index == last)
    }

    var offsets: [Int] = []
    var offset = 0
    for section in parsed {
      guard let section else { return try whole() }
      offsets.append(offset)
      offset += section.identityCount
    }

    let sections = concurrentMap(Array(zip(parsed, offsets))) { index, element in
      guard var section = element.0 else { return nil }

      if section.offset != element.1 {
        section.offset = element.1
        section.shifted = shift(section.text, by: section.offset)
      }
      if index != last {
        cache.setObject(
          Box(section), forKey: KeyBox(keys[index]), cost: keys[index].source.utf8.count)
      }
      return section
    }

    var output = AttributedString()
    for section in sections.compactMap(\.self) {
      output.append(section.shifted)
    }
    return output
  }

  private static func parse(
    _ key: Key,
    options: AttributedString.MarkdownParsingOptions,
    isLast: Bool
  ) -> Section? {
    let marker = "x"

    guard
      var text = try? AttributedString(
        markdown: isLast ? key.source : key.source + "\n\n# \(marker)",
        including: \.textual,
        options: options,
        baseURL: key.baseURL
      )
    else {
      return nil
    }

    guard !isLast else {
      return Section(text: text, identityCount: 0, shifted: text)
    }

    guard
      let heading = text.runs.last,
      let component = heading.presentationIntent?.components.first,
      component.kind == .header(level: 1),
      String(text[heading.range].characters) == marker
    else {
      return nil
    }

    text.removeSubrange(heading.range)
    return Section(text: text, identityCount: component.identity - 1, shifted: text)
  }

  private static func concurrentMap<Element: Sendable>(
    _ elements: [Element],
    _ transform: @Sendable (Int, Element) -> Section?
  ) -> [Section?] {
    let results = Mutex([Section?](repeating: nil, count: elements.count))
    // One job per core, each with sections from all over the document
    let jobs = min(ProcessInfo.processInfo.activeProcessorCount, elements.count)

    DispatchQueue.concurrentPerform(iterations: jobs) { job in
      for index in stride(from: job, to: elements.count, by: jobs) {
        let result = transform(index, elements[index])
        results.withLock { $0[index] = result }
      }
    }

    return results.withLock { $0 }
  }

  /// Cuts the source into sections, or returns `nil` when it has to be parsed whole.
  ///
  /// A section ends at the first heading after it has the minimum size. That only depends on the
  /// section itself, so an edit leaves the sections after the next cut alone.
  private static func cuts(in source: String, minimumSectionSize: Int) -> [String]? {
    var sections: [String] = []
    var start = source.utf8.startIndex
    var startOffset = 0

    for offset in splitOffsets(in: source) ?? [] where offset - startOffset >= minimumSectionSize {
      let end = source.utf8.index(start, offsetBy: offset - startOffset)
      sections.append(String(source[start..<end]))
      (start, startOffset) = (end, offset)
    }

    guard !sections.isEmpty else {
      return nil
    }
    return sections + [String(source[start...])]
  }

  static func shift(_ text: AttributedString, by offset: Int) -> AttributedString {
    var shiftedText = text
    var intents: [PresentationIntent: PresentationIntent] = [:]
    for (value, range) in shiftedText.runs[\.presentationIntent] {
      guard let intent = value else { continue }
      let shifted =
        intents[intent]
        ?? PresentationIntent(
          types: intent.components.map {
            var component = $0
            component.identity += offset
            return component
          })
      intents[intent] = shifted
      shiftedText[range].presentationIntent = shifted
    }
    return shiftedText
  }

  /// The UTF-8 offsets of the headings where the source can be cut, or `nil` when it has something
  /// in it that can affect text beyond a heading.
  static func splitOffsets(in source: String) -> [Int]? {
    // The parser skips a byte order mark, after which a block can start
    guard source.unicodeScalars.first != "\u{FEFF}" else {
      return nil
    }
    return source.utf8.withContiguousStorageIfAvailable { scan($0[...]) }
      ?? scan(Array(source.utf8)[...])
  }

  private static func scan<Bytes: RandomAccessCollection>(_ bytes: Bytes) -> [Int]?
  where Bytes.Element == UInt8, Bytes.Index == Int, Bytes.SubSequence == Bytes {
    var offsets: [Int] = []
    var fence: (character: UInt8, length: Int)?
    var mayBeInHTMLBlock = false
    var start = bytes.startIndex

    while start < bytes.endIndex {
      var end = start
      while end < bytes.endIndex, bytes[end] != .newline, bytes[end] != .carriageReturn {
        end += 1
      }

      let line = bytes[start..<end]
      let fenceLength =
        line.first.map { $0.isFence ? line.prefix(while: $0.matches).count : 0 } ?? 0

      if line.contains(0) {
        return nil
      }

      if line.allSatisfy(\.isSpaceOrTab) {
        mayBeInHTMLBlock = false
      }

      if let open = fence {
        let marker = line.drop { $0 == .space }
        let length = marker.prefix(while: open.character.matches).count
        let closes =
          length >= open.length && marker.dropFirst(length).allSatisfy(\.isSpaceOrTab)

        if closes, fenceLength >= open.length {
          fence = nil
        } else if closes, line.count - marker.count <= 3 {
          // An indented fence closes the code block unless it is a part of something nested
          return nil
        }
      } else if fenceLength >= 3 {
        // In an HTML block it doesn't start a code block
        if mayBeInHTMLBlock {
          return nil
        }
        if line.first == .backtick, line.dropFirst(fenceLength).contains(.backtick) {
          return nil
        }
        fence = line.first.map { ($0, fenceLength) }
      } else if line.mayDefineReference || line.containsFence {
        return nil
      } else if let endsAtBlankLine = line.htmlBlockEndsAtBlankLine {
        guard endsAtBlankLine else {
          return nil
        }
        mayBeInHTMLBlock = true
      } else if start > bytes.startIndex, !mayBeInHTMLBlock, line.isHeading {
        offsets.append(start)
      }

      // A carriage return followed by a newline is one line ending
      if end < bytes.endIndex, bytes[end] == .carriageReturn,
        bytes[end...].dropFirst().first == .newline
      {
        end += 1
      }
      start = end + 1
    }

    return offsets
  }
}

extension UInt8 {
  fileprivate static let newline = UInt8(ascii: "\n")
  fileprivate static let carriageReturn = UInt8(ascii: "\r")
  fileprivate static let space = UInt8(ascii: " ")
  fileprivate static let backtick = UInt8(ascii: "`")

  fileprivate var isSpaceOrTab: Bool { self == .space || self == UInt8(ascii: "\t") }
  fileprivate var isDigit: Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self) }
  fileprivate var isFence: Bool { self == .backtick || self == UInt8(ascii: "~") }

  fileprivate var isLetter: Bool {
    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self | 0x20)
  }

  /// Whether the character can be a part of the markers of a block quote or a list item.
  fileprivate var isContainerMarker: Bool {
    isSpaceOrTab || isDigit || ">-+*.)".utf8.contains(self)
  }

  fileprivate func matches(_ other: UInt8) -> Bool { self == other }
}

extension RandomAccessCollection where Element == UInt8, Index == Int, SubSequence == Self {
  fileprivate var isHeading: Bool {
    let level = prefix { $0 == UInt8(ascii: "#") }.count
    return (1...6).contains(level) && (dropFirst(level).first?.isSpaceOrTab ?? true)
  }

  /// A definition such as `[label]: url` applies to the whole document.
  fileprivate var mayDefineReference: Bool {
    var isAfterBracket = false
    return contains { byte in
      defer { isAfterBracket = byte == UInt8(ascii: "]") }
      return isAfterBracket && byte == UInt8(ascii: ":")
    }
  }

  /// Whether the HTML block that may start in this line ends at a blank line, or `nil` when none can
  /// start in it.
  ///
  /// It starts with a tag, a comment or a declaration, not with an autolink such as
  /// `<https://example.com>`. Comments, declarations and a few elements can have blank lines in them.
  fileprivate var htmlBlockEndsAtBlankLine: Bool? {
    let block = drop(while: \.isContainerMarker)

    guard block.first == UInt8(ascii: "<"), let next = block.dropFirst().first else {
      return nil
    }
    guard next.isLetter else {
      return next == UInt8(ascii: "/") ? true : "!?".utf8.contains(next) ? false : nil
    }

    let tag = block.dropFirst()
    let name = tag.prefix { $0.isLetter || $0.isDigit || $0 == UInt8(ascii: "-") }
    if let end = tag.dropFirst(name.count).first,
      !end.isSpaceOrTab, !"/>\u{0B}\u{0C}".utf8.contains(end)
    {
      return nil
    }

    return !["script", "pre", "style", "textarea"].contains { element in
      name.lazy.map { $0 | 0x20 }.elementsEqual(element.utf8)
    }
  }

  /// A fence that doesn't start the line may be nested in a list or a block quote, and only a
  /// complete parser can tell.
  fileprivate var containsFence: Bool {
    var previous: UInt8 = 0
    var length = 0
    return contains { byte in
      length = byte.isFence ? (byte == previous ? length + 1 : 1) : 0
      previous = byte
      return length >= 3
    }
  }
}
