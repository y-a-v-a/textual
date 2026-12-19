import SwiftUI

// MARK: - Overview
//
// OrderedList aligns all list item markers to a consistent width for uniform layout. Each marker
// measures itself and reports its width via preferences. The maximum width is taken and applied
// to all markers, ensuring alignment even when marker widths vary (e.g., "1." vs "10.").
//
// A lazy document cuts a long list into segments. Each segment then also measures the marker of the
// list's last item, which is not on screen, so that the segments align with each other.

extension StructuredText {
  struct OrderedList: View {
    @Environment(\.listItemSpacing) private var listItemSpacing
    @Environment(\.orderedListMarker) private var orderedListMarker
    @Environment(\.textEnvironment) private var textEnvironment

    @State private var markerWidth: CGFloat?

    // Cached as self-contained slices, not indices into `content`: the memo hits on content
    // equality even when the backing string changed (a streamed re-parse)
    @State private var blockSlices =
      Memo<
        Tuple<AttributedSubstring, PresentationIntent.IntentType?>, [AttributedString.BlockSlice]
      >()

    private let intent: PresentationIntent.IntentType?
    private let content: AttributedSubstring
    private let lastOrdinal: Int?

    init(
      intent: PresentationIntent.IntentType?,
      content: AttributedSubstring,
      lastOrdinal: Int? = nil
    ) {
      self.intent = intent
      self.content = content
      self.lastOrdinal = lastOrdinal
    }

    var body: some View {
      let slices = blockSlices(Tuple(content, intent)) {
        content.blockSlices(parent: intent)
      }

      BlockVStack {
        ForEach(slices.indices, id: \.self) { index in
          let slice = slices[index]

          OrderedListItem(
            intent: slice.intent,
            content: slice.content,
            markerWidth: markerWidth
          )
        }
      }
      .background {
        if let lastOrdinal {
          OrderedListMarkerView(
            marker: orderedListMarker,
            indentationLevel: content.runs.first?.presentationIntent?.indentationLevel ?? 0,
            ordinal: lastOrdinal
          )
          .fixedSize()
          .hidden()
        }
      }
      .onPreferenceChange(MarkerWidthKey.self) { @MainActor in
        markerWidth = $0
      }
      .environment(\.resolvedListItemSpacing, listItemSpacing.resolve(in: textEnvironment))
      .environment(\.listItemSpacingEnabled, true)
    }
  }
}

extension StructuredText {
  fileprivate struct OrderedListItem: View {
    @Environment(\.listItemStyle) private var listItemStyle
    @Environment(\.orderedListMarker) private var orderedListMarker

    private let intent: PresentationIntent.IntentType?
    private let content: AttributedSubstring
    private let markerWidth: CGFloat?

    init(
      intent: PresentationIntent.IntentType?,
      content: AttributedSubstring,
      markerWidth: CGFloat?
    ) {
      self.intent = intent
      self.content = content
      self.markerWidth = markerWidth
    }

    var body: some View {
      Group(subviews: BlockContent(parent: intent, content: content)) { block in
        let configuration = ListItemStyleConfiguration(
          marker: .init(marker),
          block: .init(block),
          indentationLevel: indentationLevel
        )
        let resolvedStyle = listItemStyle.resolve(configuration: configuration)

        AnyView(resolvedStyle)
          // The style can place the block inside a container, which hides its spacing
          .containerValue(\.nestedBlockSpacing, block.blockSpacing)
      }
    }

    private var marker: some View {
      OrderedListMarkerView(
        marker: orderedListMarker,
        indentationLevel: indentationLevel,
        ordinal: ordinal
      )
      .frame(width: markerWidth, alignment: .trailing)
    }

    private var indentationLevel: Int {
      content.runs.first?.presentationIntent?.indentationLevel ?? 0
    }

    private var ordinal: Int {
      guard case .listItem(let ordinal) = intent?.kind else {
        return 0
      }
      return ordinal
    }
  }

  fileprivate struct OrderedListMarkerView: View {
    let marker: any OrderedListMarker
    let indentationLevel: Int
    let ordinal: Int

    var body: some View {
      AnyView(
        marker.resolve(
          configuration: .init(
            indentationLevel: indentationLevel,
            ordinal: ordinal
          )
        )
      )
      .background {
        // Propagate the marker width
        GeometryReader { proxy in
          Color.clear
            .preference(
              key: MarkerWidthKey.self,
              value: proxy.size.width
            )
        }
      }
    }
  }

  fileprivate struct MarkerWidthKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
      value = [value, nextValue()].compactMap(\.self).max()
    }
  }
}
