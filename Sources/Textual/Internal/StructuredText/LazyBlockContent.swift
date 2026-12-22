import SwiftUI

// MARK: - Overview
//
// LazyBlockContent is the lazy counterpart of BlockContent for the top level of a document. It
// puts the blocks in a `LazyVStack`, which builds them as they scroll into view.
//
// Margins collapse between adjacent blocks, as in BlockVStack: the space between two blocks is the
// larger of the bottom spacing of the first and the top spacing of the second. In a lazy stack the
// first one may not exist, for example after jumping to the middle of a document. Since spacing is
// a matter of style, LazyBlockSpacings remembers it per kind of block, and a block without a view
// is taken to have the spacing of one of the same kind.

extension StructuredText {
  struct LazyBlockContent: View {
    @State private var spacings = LazyBlockSpacings()

    let document: LazyBlocks

    var body: some View {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(document.blocks) { block in
          LazyBlockView(
            block: block,
            previous: block.index > 0 ? document.blocks[block.index - 1] : nil,
            spacings: spacings
          )
        }
      }
    }
  }
}

@MainActor @Observable final class LazyBlockSpacings {
  typealias Key = Set<PresentationIntent.Kind>

  private var spacings: [Key: StructuredText.BlockSpacing] = [:]

  // Known while a block is evaluated for the first time, before its preference arrives. Writing
  // it can't invalidate a view, because it happens during a view update.
  @ObservationIgnored private var initialSpacings: [Key: StructuredText.BlockSpacing] = [:]

  subscript(key: Key) -> StructuredText.BlockSpacing? {
    spacings[key] ?? initialSpacings[key]
  }

  func setInitial(_ spacing: StructuredText.BlockSpacing, for key: Key) {
    initialSpacings[key] = spacing
  }

  func set(_ spacing: StructuredText.BlockSpacing, for key: Key) {
    if spacings[key] != spacing {
      spacings[key] = spacing
    }
  }
}

extension StructuredText {
  fileprivate struct LazyBlockView: View {
    @Environment(\.multilineTextAlignment) private var textAlignment

    let block: LazyBlock
    let previous: LazyBlock?
    let spacings: LazyBlockSpacings

    var body: some View {
      // The layout makes this a single view whatever the block consists of, so that the lazy stack
      // can count its children without building them
      LazyBlockLayout(textAlignment: textAlignment) {
        Group(subviews: Block(block)) { children in
          ForEach(children) { child in
            LazyBlockLayoutView(
              content: child, block: block, previous: previous, spacings: spacings)
          }
        }
      }
      .environment(\.lazyBlockID, block.id)
    }
  }

  fileprivate struct LazyBlockLayoutView: View {
    @Environment(\.listItemSpacing) private var listItemSpacing
    @Environment(\.textEnvironment) private var textEnvironment

    @State private var preferredBlockSpacing: BlockSpacing?

    let content: Subview
    let block: LazyBlock
    let previous: LazyBlock?
    let spacings: LazyBlockSpacings

    var body: some View {
      let key = block.spacingKey
      let _ = spacings.setInitial(content.blockSpacing, for: key)

      content
        .onPreferenceChange(BlockSpacingKey.self) { @MainActor value in
          preferredBlockSpacing = value
          spacings.set(value, for: key)
        }
        .layoutValue(
          key: SpacingAboveKey.self,
          value: spacingAbove(preferredBlockSpacing ?? content.blockSpacing)
        )
    }

    private func spacingAbove(_ spacing: BlockSpacing) -> CGFloat {
      guard let previous else {
        return 0
      }

      let top: CGFloat?
      let bottom: CGFloat?

      if let listSegment = block.listSegment, !listSegment.isFirst {
        // Between two items of the same list
        let spacing = listItemSpacing.resolve(in: textEnvironment)
        (top, bottom) = (spacing.top, spacing.bottom)
      } else {
        (top, bottom) = (spacing.top, spacings[previous.spacingKey]?.bottom)
      }

      // Take the maximum block spacing, otherwise the default view spacing
      return [bottom, top].compactMap(\.self).max()
        ?? ViewSpacing().distance(to: ViewSpacing(), along: .vertical)
    }
  }

  private struct SpacingAboveKey: LayoutValueKey {
    static let defaultValue: CGFloat = 0
  }

  // Fills the available width, like the lazy stack does, and aligns the block in it
  private struct LazyBlockLayout: Layout {
    let textAlignment: TextAlignment

    func sizeThatFits(
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout ()
    ) -> CGSize {
      if let width = proposal.width, width <= 0 {
        // Without a height, every block would fit in the visible area
        return CGSize(width: 0, height: 20)
      }

      var size = CGSize.zero
      for view in subviews {
        let viewSize = view.sizeThatFits(.init(width: proposal.width, height: nil))
        size.height += view[SpacingAboveKey.self] + viewSize.height
        size.width = max(size.width, viewSize.width)
      }
      return CGSize(width: max(proposal.width ?? 0, size.width), height: size.height)
    }

    func placeSubviews(
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout ()
    ) {
      var y = bounds.minY

      for view in subviews {
        let viewProposal = ProposedViewSize(width: proposal.width, height: nil)
        let viewSize = view.sizeThatFits(viewProposal)
        var x = bounds.minX

        switch view[BlockAlignmentKey.self] ?? textAlignment {
        case .leading:
          break  // do nothing
        case .center:
          x += (bounds.width - viewSize.width) / 2
        case .trailing:
          x += bounds.width - viewSize.width
        }

        y += view[SpacingAboveKey.self]
        view.place(at: CGPoint(x: x, y: y), proposal: viewProposal)
        y += viewSize.height
      }
    }
  }
}

extension StructuredText.Block {
  fileprivate init(_ block: LazyBlock) {
    self.init(
      intent: block.intent,
      content: block.content,
      lastListOrdinal: block.listSegment?.lastOrdinal
    )
  }
}

extension EnvironmentValues {
  /// The identity of the enclosing block in a lazy document.
  @Entry var lazyBlockID: String? = nil
}
