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
      @ViewBuilder content: @escaping (any TextLayoutCollection) -> some View
    ) -> some View {
      overlayPreferenceValue(Text.LayoutKey.self) { value in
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
    }
  }
#endif
