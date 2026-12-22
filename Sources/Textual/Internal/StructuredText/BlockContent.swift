import SwiftUI

extension StructuredText {
  struct BlockContent<Content: AttributedStringProtocol>: View {
    // Deriving the block decomposition walks every run; memoizing it keeps that cost tied to
    // content changes instead of body evaluations. The memo hits on content equality even when
    // the backing string changed (a streamed re-parse), so it must cache self-contained slices,
    // never indices into `content`
    @State private var blockSlices =
      Memo<Tuple<Content, PresentationIntent.IntentType?>, [AttributedString.BlockSlice]>()

    private let parent: PresentationIntent.IntentType?
    private let content: Content

    init(parent: PresentationIntent.IntentType? = nil, content: Content) {
      self.parent = parent
      self.content = content
    }

    var body: some View {
      let slices = blockSlices(Tuple(content, parent)) {
        content.blockSlices(parent: parent)
      }

      BlockVStack(slices: slices)
    }
  }

  /// The blocks in a container such as a list item, as a label for the container's style.
  ///
  /// Most containers have one block, which needs no stack to arrange it.
  struct ContainedBlocks<Container: View>: View {
    @State private var blockSlices =
      Memo<
        Tuple<AttributedSubstring, PresentationIntent.IntentType?>, [AttributedString.BlockSlice]
      >()

    private let parent: PresentationIntent.IntentType?
    private let content: AttributedSubstring
    private let container: (AnyView, BlockSpacing) -> Container

    init(
      parent: PresentationIntent.IntentType?,
      content: AttributedSubstring,
      @ViewBuilder container: @escaping (_ label: AnyView, _ spacing: BlockSpacing) -> Container
    ) {
      self.parent = parent
      self.content = content
      self.container = container
    }

    var body: some View {
      let slices = blockSlices(Tuple(content, parent)) {
        content.blockSlices(parent: parent)
      }

      if slices.count == 1 {
        Group(subviews: Block(intent: slices[0].intent, content: slices[0].content)) { views in
          if views.count == 1 {
            // Takes the height it needs, as it does in a stack of blocks
            container(
              AnyView(views.fixedSize(horizontal: false, vertical: true)), views.blockSpacing)
          } else {
            // A style can make several views of a block
            container(AnyView(BlockVStack { views }), views.blockSpacing)
          }
        }
      } else {
        Group(subviews: BlockVStack(slices: slices)) { stack in
          container(AnyView(stack), stack.blockSpacing)
        }
      }
    }
  }

  /// The top-level blocks of a document.
  struct DocumentContent: View {
    @State private var blockSlices = Memo<ParsedMarkup, [AttributedString.BlockSlice]>()

    let markup: ParsedMarkup

    var body: some View {
      BlockVStack(slices: blockSlices(markup) { markup.attributedString.blockSlices() })
    }
  }
}

extension StructuredText.BlockVStack
where Content == ForEach<Range<Int>, Int, StructuredText.Block> {
  fileprivate init(slices: [AttributedString.BlockSlice]) {
    self.init {
      ForEach(slices.indices, id: \.self) { index in
        StructuredText.Block(intent: slices[index].intent, content: slices[index].content)
      }
    }
  }
}

extension StructuredText {
  struct Block: View {
    private let intent: PresentationIntent.IntentType?
    private let content: AttributedSubstring
    private let lastListOrdinal: Int?

    /// - Parameter lastListOrdinal: When `content` is only a part of an ordered list, the ordinal
    ///   of the list's last item.
    init(
      intent: PresentationIntent.IntentType?,
      content: AttributedSubstring,
      lastListOrdinal: Int? = nil
    ) {
      self.intent = intent
      self.content = content
      self.lastListOrdinal = lastListOrdinal
    }

    var body: some View {
      switch intent?.kind {
      case .paragraph where content.isMathBlock:
        MathBlock(content)
      case .paragraph:
        Paragraph(content)
      case .header(let level):
        Heading(content, level: level)
      case .orderedList:
        OrderedList(intent: intent, content: content, lastOrdinal: lastListOrdinal)
      case .unorderedList:
        UnorderedList(intent: intent, content: content)
      case .codeBlock(let languageHint) where languageHint?.lowercased() == "math":
        MathCodeBlock(content)
      case .codeBlock(let languageHint):
        CodeBlock(content, languageHint: languageHint)
      case .blockQuote:
        BlockQuote(intent: intent, content: content)
      case .thematicBreak:
        ThematicBreak(content)
      case .table(let columns):
        Table(intent: intent, content: content, columns: columns)
      default:
        Paragraph(content)
      }
    }
  }
}
