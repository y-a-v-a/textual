#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  // MARK: - Overview
  //
  // `overlayTextLayoutCollection` adapts SwiftUI’s `Text.Layout` preference values into a
  // `TextLayoutCollection` that the selection system can query.
  //
  // The collection includes each anchored layout plus the geometry needed to convert anchors into
  // concrete origins. Platform interactions and selection rendering use the collection for hit
  // testing, position mapping, and selection rectangle computation.
  //
  // For a lazy document, `lazyBlocks` holds the blocks, including the ones without a layout,
  // and `selectableKinds` says which of those take part in the selection.

  extension View {
    func overlayTextLayoutCollection(
      lazyBlocks: LazyBlocks? = nil,
      selectableKinds: Set<LazyBlockFragment.Kind> = [],
      onDemand: Bool = false,
      @ViewBuilder content: @escaping (any TextLayoutCollection) -> some View
    ) -> some View {
      let overlay = { (value: Text.LayoutKey.Value) in
        GeometryReader { geometry in
          if let lazyBlocks {
            content(
              LazyTextLayoutCollection(
                document: lazyBlocks, base: value, geometry: geometry,
                selectableKinds: selectableKinds))
          } else {
            content(LiveTextLayoutCollection(base: value, geometry: geometry))
          }
        }
      }
      return Group {
        if onDemand {
          overlayPreferenceValue(RequestedTextLayoutKey.self, overlay)
        } else {
          overlayPreferenceValue(Text.LayoutKey.self, overlay)
        }
      }
    }
  }

  /// The layouts of the fragments that were asked for them (see `TextSelectionBackground`).
  ///
  /// SwiftUI resolves and publishes the layout of every text inside a view that reads
  /// `Text.LayoutKey`, so the selection of a lazy document reads this key instead.
  struct RequestedTextLayoutKey: PreferenceKey {
    static var defaultValue: Text.LayoutKey.Value { [] }

    static func reduce(value: inout Text.LayoutKey.Value, nextValue: () -> Text.LayoutKey.Value) {
      value += nextValue()
    }
  }
#endif
