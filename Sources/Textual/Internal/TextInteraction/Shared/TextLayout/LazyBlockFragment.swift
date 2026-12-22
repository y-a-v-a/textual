#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  // MARK: - Overview
  //
  // LazyBlockFragment stands in for a text fragment of a block that a lazy document hasn't built.
  // It has the same text and the same attributes for copying as the layout that SwiftUI makes for
  // the fragment, so that a selection can include it, but it has no geometry.
  //
  // `fragments(of:)` finds the fragments of a block in its content, one for each `TextFragment` that
  // the block's views create.

  final class LazyBlockFragment: TextLayout {
    /// The content that decides whether a fragment is a part of the document's selection. Code
    /// blocks and tables can scroll horizontally, in which case they have a selection of their own.
    enum Kind: Hashable {
      case text
      case code
      case table
    }

    let kind: Kind
    let origin = CGPoint.zero
    let bounds = CGRect.null
    private(set) lazy var attributedString = makeAttributedString()
    private(set) lazy var lines: [any TextLine] = [Line(attributedString.string as NSString)]

    private let content: AttributedSubstring
    private let presentationIntent: PresentationIntent?

    private init(
      kind: Kind, content: AttributedSubstring, presentationIntent: PresentationIntent?
    ) {
      self.kind = kind
      self.content = content
      self.presentationIntent = presentationIntent
    }

    static func fragments(of block: LazyBlock) -> [LazyBlockFragment] {
      var fragments: [LazyBlockFragment] = []
      var listItems: Set<Int> = []

      for var leaf in block.content.leaves() {
        let components = leaf.intent?.components ?? []

        // An item of an unordered list leaves out the task list marker that it starts with. The
        // components go from the innermost to the outermost.
        for (item, list) in zip(components, components.dropFirst()).reversed() {
          guard case .listItem = item.kind, listItems.insert(item.identity).inserted else {
            continue
          }
          if case .unorderedList = list.kind {
            leaf.content = leaf.content.taskListItem?.content ?? leaf.content
          }
        }

        switch components.first?.kind {
        case .thematicBreak:
          continue
        case .codeBlock(let languageHint) where languageHint?.lowercased() == "math":
          fragments.append(.init(mathCodeBlock: leaf.content))
        case .codeBlock:
          var content = leaf.content
          if let last = content.characters.indices.last, content.characters[last] == "\n" {
            content = content[..<last]
          }
          fragments.append(.init(kind: .code, content: content, presentationIntent: leaf.intent))
        case .tableCell:
          fragments.append(
            .init(kind: .table, content: leaf.content, presentationIntent: leaf.intent))
        default:
          fragments.append(
            .init(kind: .text, content: leaf.content, presentationIntent: leaf.intent))
        }
      }

      return fragments.filter { !$0.content.characters.isEmpty }
    }

    private convenience init(mathCodeBlock content: AttributedSubstring) {
      let latex = String(content.characters[...]).trimmingCharacters(in: .whitespacesAndNewlines)
      let attachment = MathAttachment(latex: latex, style: .block)
      let content = AttributedString(
        "\u{FFFC}", attributes: AttributeContainer().attachment(.init(attachment)))
      self.init(
        kind: .text, content: content[content.startIndex..<content.endIndex],
        presentationIntent: nil)
    }

    // Has the attributes that `Formatter` reads
    private func makeAttributedString() -> NSAttributedString {
      let result = NSMutableAttributedString()

      for run in content.runs {
        var attributes: [NSAttributedString.Key: Any] = [:]
        var text = String(content[run.range].characters)

        if let presentationIntent {
          attributes[.textual.blockIntent] = BlockIntent(presentationIntent: presentationIntent)
        }
        // A text layout has no attributes on a line break
        if let intent = run.inlinePresentationIntent, !intent.isEmpty, intent != .lineBreak {
          attributes[.inlinePresentationIntent] = NSNumber(value: intent.rawValue)
        }
        if let link = run.link {
          attributes[.link] = link
        }
        if let attachment = run.textual.attachment {
          // A text layout has one placeholder for an attachment, whatever text it replaces
          text = "\u{FFFC}"
          attributes[.textual.attachment] = attachment
          if let presentationIntent = run.presentationIntent {
            attributes[.textual.presentationIntent] = presentationIntent
          }
        }

        result.append(NSAttributedString(string: text, attributes: attributes))
      }

      return result
    }
  }

  extension AttributedSubstring {
    // The spans of text that have a block intent in common
    fileprivate func leaves() -> [(intent: PresentationIntent?, content: AttributedSubstring)] {
      var leaves: [(intent: PresentationIntent?, range: Range<AttributedString.Index>)] = []

      for run in runs {
        let intent = run.presentationIntent
        if let last = leaves.last, last.intent == intent {
          leaves[leaves.count - 1].range = last.range.lowerBound..<run.range.upperBound
        } else {
          leaves.append((intent, run.range))
        }
      }

      return leaves.map { ($0.intent, self[$0.range]) }
    }
  }

  // MARK: - Lines without geometry

  // The whole text in a single run on a single line. Keyboard commands can move a selection into it,
  // and the view then scrolls to the caret, so its characters have plausible bounds.
  extension LazyBlockFragment {
    fileprivate static let characterSize = CGSize(width: 8, height: 20)

    private struct Line: TextLine {
      let runs: [any TextRun]
      let origin = CGPoint.zero
      let typographicBounds: CGRect

      init(_ string: NSString) {
        let run = Run(string)
        self.runs = [run]
        self.typographicBounds = run.typographicBounds
      }
    }

    private final class Run: TextRun {
      let layoutDirection = LayoutDirection.leftToRight
      let url: URL? = nil
      let typographicBounds: CGRect
      private(set) lazy var slices: [any TextRunSlice] = makeSlices()

      private let string: NSString

      init(_ string: NSString) {
        self.string = string
        self.typographicBounds = characterBounds(0..<string.length)
      }

      private func makeSlices() -> [any TextRunSlice] {
        var slices: [any TextRunSlice] = []
        var location = 0
        while location < string.length {
          let end = NSMaxRange(string.rangeOfComposedCharacterSequence(at: location))
          slices.append(Slice(characterRange: location..<end))
          location = end
        }
        return slices
      }
    }

    private struct Slice: TextRunSlice {
      let characterRange: Range<Int>
      var typographicBounds: CGRect { characterBounds(characterRange) }
    }
  }

  private func characterBounds(_ characterRange: Range<Int>) -> CGRect {
    let size = LazyBlockFragment.characterSize
    return CGRect(
      x: CGFloat(characterRange.lowerBound) * size.width, y: 0,
      width: CGFloat(characterRange.count) * size.width, height: size.height
    )
  }
#endif
