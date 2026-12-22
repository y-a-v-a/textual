import Foundation

// MARK: - Overview
//
// LazyBlocks splits a document into the units that a lazy stack builds one by one: its top-level
// blocks, with long lists cut into segments of a few items, so that a document that is one long
// list is lazy as well.
//
// A block needs an identity that a lazy stack can track while the document changes, and that
// `ScrollViewReader` can scroll to before the block exists. Headings are identified by their slug,
// the same as the identifier that `Heading` sets on its view. Every other block is identified by
// its position below the heading it belongs to, so an edit in one section leaves the identity of
// the blocks in the next ones alone.

struct LazyBlock: Identifiable {
  let id: String
  let index: Int
  let intent: PresentationIntent.IntentType?
  let content: AttributedSubstring
  /// Where the block is in a list that is cut into segments.
  var listSegment: ListSegment?

  struct ListSegment: Equatable {
    let listID: String
    let isFirst: Bool
    /// The ordinal of the last item in the whole list, whose marker is usually the widest.
    let lastOrdinal: Int?
  }

  /// Identifies blocks that a style gives the same spacing.
  ///
  /// Spacing follows from a block's kind, and for a list or a block quote from the blocks in it.
  var spacingKey: Set<PresentationIntent.Kind> {
    switch intent?.kind {
    case .orderedList, .unorderedList, .blockQuote:
      var kinds: Set<PresentationIntent.Kind> = []
      for run in content.runs {
        for component in run.presentationIntent?.components ?? [] {
          switch component.kind {
          case .listItem, .tableRow, .tableCell, .tableHeaderRow:
            break
          default:
            kinds.insert(component.kind)
          }
        }
      }
      return kinds
    case .table:
      return [.table(columns: [])]
    case .some(let kind):
      return [kind]
    case .none:
      return []
    }
  }
}

final class LazyBlocks {
  let blocks: [LazyBlock]

  #if TEXTUAL_ENABLE_TEXT_SELECTION
    // The text of each block for a selection that reaches blocks without a layout, by block index
    private var fragments: [[LazyBlockFragment]?]
  #endif

  private(set) lazy var indexByID = Dictionary(
    uniqueKeysWithValues: blocks.map { ($0.id, $0.index) })

  init(_ content: AttributedString) {
    var builder = Builder()
    for slice in content.blockSlices() {
      builder.append(slice)
    }
    self.blocks = builder.blocks
    #if TEXTUAL_ENABLE_TEXT_SELECTION
      self.fragments = Array(repeating: nil, count: builder.blocks.count)
    #endif
  }

  #if TEXTUAL_ENABLE_TEXT_SELECTION
    func fragments(at index: Int) -> [LazyBlockFragment] {
      if let fragments = fragments[index] {
        return fragments
      }
      let fragments = LazyBlockFragment.fragments(of: blocks[index])
      self.fragments[index] = fragments
      return fragments
    }
  #endif
}

extension LazyBlocks {
  private struct Builder {
    // A list is cut into segments when it has more items than this
    static let maximumListItems = 12
    static let listSegmentLength = 6

    // Can't occur in a slug, so derived identifiers never match one
    static let separator = "\u{1F}"

    var blocks: [LazyBlock] = []

    private var section = ""
    private var blocksInSection = 0
    private var headings: [String: Int] = [:]

    mutating func append(_ slice: AttributedString.BlockSlice) {
      switch slice.intent?.kind {
      case .header:
        let slug = slice.content.slugified()
        let count = headings[slug, default: 0]
        headings[slug] = count + 1
        // A heading with the slug of an earlier one can't be scrolled to, the first one wins
        let id = count == 0 && !slug.isEmpty ? slug : "\(slug)\(Self.separator)#\(count)"
        section = id
        blocksInSection = 0
        add(slice, id: id)
      case .orderedList, .unorderedList:
        appendList(slice, id: nextID())
      default:
        add(slice, id: nextID())
      }
    }

    private mutating func appendList(_ slice: AttributedString.BlockSlice, id: String) {
      let items = slice.content.blockRuns(parent: slice.intent)

      guard items.count > Self.maximumListItems else {
        add(slice, id: id)
        return
      }

      var lastOrdinal: Int?
      if case .listItem(let ordinal) = items.last?.intent?.kind {
        lastOrdinal = ordinal
      }

      for start in stride(from: 0, to: items.count, by: Self.listSegmentLength) {
        let end = min(start + Self.listSegmentLength, items.count) - 1
        let range = items[start].range.lowerBound..<items[end].range.upperBound
        add(
          .init(intent: slice.intent, content: slice.content[range]),
          id: "\(id)\(Self.separator)\(start)",
          listSegment: .init(listID: id, isFirst: start == 0, lastOrdinal: lastOrdinal)
        )
      }
    }

    private mutating func nextID() -> String {
      defer { blocksInSection += 1 }
      return "\(section)\(Self.separator)\(blocksInSection)"
    }

    private mutating func add(
      _ slice: AttributedString.BlockSlice,
      id: String,
      listSegment: LazyBlock.ListSegment? = nil
    ) {
      blocks.append(
        .init(
          id: id,
          index: blocks.count,
          intent: slice.intent,
          content: slice.content,
          listSegment: listSegment
        )
      )
    }
  }
}
