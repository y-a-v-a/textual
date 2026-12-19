import Foundation

extension AttributedStringProtocol {
  var isMathBlock: Bool {
    let attachments = self.attachments()

    guard
      attachments.count == 1,
      let attachment = attachments.first?.base as? MathAttachment,
      case .block = attachment.displayStyle
    else {
      return false
    }

    return String(self.characters[...])
      .trimmingCharacters(in: .whitespacesAndNewlines) == "\u{FFFC}"
  }

  func attachments() -> Set<AnyAttachment> {
    uniqueValues(for: \.textual.attachment)
  }

  /// Collects the attachments, and whether any run carries a link or a text run effect, in a
  /// single pass over the runs.
  ///
  /// Fragment-level overlays and the effect renderer need these values on every body pass, and
  /// walking the runs once rather than once per lookup keeps that cost proportional to the
  /// fragment, not to the number of things asking about it.
  func inlineFeatures() -> (
    attachments: Set<AnyAttachment>, hasLinks: Bool, hasTextRunEffects: Bool,
    hasBackgroundColors: Bool
  ) {
    var attachments: Set<AnyAttachment> = []
    var hasLinks = false
    var hasTextRunEffects = false
    var hasBackgroundColors = false

    for run in runs {
      if let attachment = run.attributes[keyPath: \.textual.attachment] {
        attachments.insert(attachment)
      }
      if run.attributes[keyPath: \.link] != nil {
        hasLinks = true
      }
      if run.attributes[keyPath: \.textual.textRunEffect] != nil {
        hasTextRunEffects = true
      }
      if run.attributes[keyPath: \.swiftUI.backgroundColor] != nil {
        hasBackgroundColors = true
      }
    }

    return (attachments, hasLinks, hasTextRunEffects, hasBackgroundColors)
  }

  /// The presentation intent that all of the text has in common, if there is one.
  func blockIntent() -> PresentationIntent? {
    guard let intent = runs.first?.presentationIntent else {
      return nil
    }
    return runs.allSatisfy { $0.presentationIntent == intent } ? intent : nil
  }

  func containsValues<T>(for keyPaths: Set<KeyPath<AttributeContainer, T?>>) -> Bool {
    runs.contains { run in
      keyPaths.first { keyPath in
        run.attributes[keyPath: keyPath] != nil
      } != nil
    }
  }

  func uniqueValues<T: Hashable>(for keyPath: KeyPath<AttributeContainer, T?>) -> Set<T> {
    var values: Set<T> = []
    for run in runs {
      if let value = run.attributes[keyPath: keyPath] {
        values.insert(value)
      }
    }
    return values
  }

  func slugified() -> String {
    String(
      String(characters[...])
        .lowercased()
        .map { $0.isWhitespace ? "-" : $0 }
        .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        .split(separator: "-", omittingEmptySubsequences: true)
        .joined(separator: "-")
    )
  }
}

extension AttributedString {
  /// Returns a copy that renders soft breaks in the given mode.
  ///
  /// With ``SoftBreakMode/lineBreak``, each soft break becomes a newline with a `.lineBreak`
  /// intent, the same as a hard break.
  func replacingSoftBreaks(with softBreakMode: SoftBreakMode) -> AttributedString {
    guard softBreakMode == .lineBreak else {
      return self
    }

    var output = AttributedString()

    for run in runs {
      guard var intent = run.inlinePresentationIntent, intent.contains(.softBreak) else {
        output.append(self[run.range])
        continue
      }

      intent.remove(.softBreak)
      intent.insert(.lineBreak)

      var lineBreak = AttributedString("\n", attributes: run.attributes)
      lineBreak.inlinePresentationIntent = intent
      output.append(lineBreak)
    }

    return output
  }
}

// MARK: - Iterable view into blocks
//
// BlockRuns segments an AttributedString into block-level runs based on PresentationIntent
// boundaries. Each BlockRun represents a contiguous range where the block-level intent
// (the intent component immediately before the parent intent in the hierarchy) remains constant.
//
// When the intent changes or becomes nil, a new boundary is recorded. This allows iterating
// over structural blocks (paragraphs, list items, table cells) without reconstructing the
// entire block tree.

extension AttributedStringProtocol {
  func blockRuns(parent: PresentationIntent.IntentType? = nil) -> AttributedString.BlockRuns {
    AttributedString.BlockRuns(attributedString: self, parent: parent)
  }

  /// Decomposes the string into its block-level slices.
  ///
  /// Unlike `blockRuns(parent:)`, the result carries the substrings themselves instead of index
  /// ranges, so it stays renderable when memoized: a memo keyed on string equality can hit for
  /// an equal-content string with different backing storage, whose indices the cached ranges
  /// would not be valid in.
  func blockSlices(parent: PresentationIntent.IntentType? = nil) -> [AttributedString.BlockSlice] {
    blockRuns(parent: parent).map { run in
      AttributedString.BlockSlice(intent: run.intent, content: self[run.range])
    }
  }
}

extension AttributedString {
  struct BlockSlice {
    let intent: PresentationIntent.IntentType?
    let content: AttributedSubstring
  }
}

extension AttributedString {
  struct BlockRuns: RandomAccessCollection {
    struct BlockRun: Sendable {
      let intent: PresentationIntent.IntentType?
      let range: Range<AttributedString.Index>
    }

    private struct Boundary: Equatable {
      let index: AttributedString.Runs.Index
      let intent: PresentationIntent.IntentType?
    }

    typealias Element = BlockRun
    typealias Index = Int

    private let runs: AttributedString.Runs
    private let boundaries: [Boundary]

    init(
      attributedString: some AttributedStringProtocol,
      parent: PresentationIntent.IntentType?
    ) {
      self.runs = attributedString.runs

      var boundaries: [Boundary] = []
      var lastIntent: PresentationIntent.IntentType?

      for index in runs.indices {
        let intent = runs[index].presentationIntent?.intent(before: parent)

        // Record first run or whenever the intent changes (including nil values)
        if boundaries.isEmpty || intent != lastIntent {
          boundaries.append(.init(index: index, intent: intent))
          lastIntent = intent
        }
      }

      self.boundaries = boundaries
    }

    var startIndex: Index { boundaries.startIndex }
    var endIndex: Index { boundaries.endIndex }

    func index(after i: Index) -> Index {
      boundaries.index(after: i)
    }

    func index(before i: Index) -> Index {
      boundaries.index(before: i)
    }

    subscript(position: Index) -> BlockRun {
      let boundary = boundaries[position]
      let nextRunIndex =
        (position + 1 < boundaries.count)
        ? boundaries[position + 1].index
        : runs.endIndex
      let lastRunIndex = runs.index(before: nextRunIndex)
      let lowerBound = runs[boundary.index].range.lowerBound
      let upperBound = runs[lastRunIndex].range.upperBound

      return BlockRun(intent: boundary.intent, range: lowerBound..<upperBound)
    }
  }
}

extension PresentationIntent {
  fileprivate func intent(
    before intent: PresentationIntent.IntentType?
  ) -> PresentationIntent.IntentType? {
    guard let intent else {
      return components.last
    }

    guard
      let index = components.firstIndex(of: intent),
      index != components.startIndex
    else {
      return nil
    }

    return components[components.index(before: index)]
  }
}

// MARK: - NSAttributedString

extension NSAttributedString.Key: TextualCompatible {}

extension TextualNamespace where Base == NSAttributedString.Key {
  static var attachment: Base {
    .init(AttributeScopes.TextualAttributes.AttachmentAttribute.name)
  }

  static var presentationIntent: Base {
    .init(AttributeScopes.FoundationAttributes.PresentationIntentAttribute.name)
  }

  static var blockIntent: Base {
    .init("Textual.BlockIntent")
  }
}

/// A presentation intent that keeps its identity in an `NSAttributedString`.
///
/// AppKit and UIKit share equal attribute sets between all attributed strings, and take two
/// `NSPresentationIntent` values for equal when only the identities of their enclosing blocks
/// differ, such as "paragraph 3 in quote 1" and "paragraph 3 in quote 2". The text of one document
/// can then come back with the quote or list of another one on screen. Wrapping the intent makes it
/// compare by all of its components, and keeps it from being bridged to `NSPresentationIntent`.
struct BlockIntent: Hashable {
  let presentationIntent: PresentationIntent
}

extension AttributedString {
  /// Replaces presentation intents by the ones `attributedString` keeps as `BlockIntent` values.
  mutating func restoreBlockIntents(from attributedString: NSAttributedString) {
    attributedString.enumerateAttribute(
      .textual.blockIntent, in: NSRange(location: 0, length: attributedString.length)
    ) { value, range, _ in
      guard let value = value as? BlockIntent, let range = Range(range, in: self) else {
        return
      }
      self[range].presentationIntent = value.presentationIntent
    }
  }
}
