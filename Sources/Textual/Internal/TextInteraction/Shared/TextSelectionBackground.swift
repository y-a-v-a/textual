import SwiftUI

// MARK: - Overview
//
// `TextSelectionBackground` draws selection highlights behind a `Text` fragment.
//
// The platform selection interaction stores a `TextSelectionModel` in the environment at fragment
// scope. This modifier reads the fragment’s anchored `Text.Layout` and forwards it to the AppKit
// selection view so it can convert the current selected range into highlight rectangles.
//
// Reading `Text.LayoutKey` forces SwiftUI to resolve the fragment’s text layout and publish it as
// an anchored preference. That cost is paid per fragment, so the reader is only installed when
// text selection is actually enabled.
//
// In a lazy document, the fragments on screen only publish their layouts once the selection model asks
// for them (see `TextSelectionModel.publishesLayoutsOnDemand`). Until then, a fragment is just its text.
//
// When `drawsTextBackgrounds` is set, the fragment's run background colors were lifted out of the
// text (see TextBackground) and are painted here first, so the highlight lands on top of them.

struct TextSelectionBackground: ViewModifier {
  var drawsTextBackgrounds = false

  #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
    @Environment(\.textSelection) private var textSelection
    @Environment(TextSelectionModel.self) private var textSelectionModel: TextSelectionModel?
  #endif

  func body(content: Content) -> some View {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
      if textSelection.allowsSelection {
        let hasSelection = textSelectionModel?.hasSelection == true
        let isOnDemand = textSelectionModel?.publishesLayoutsOnDemand == true
        if isOnDemand, !drawsTextBackgrounds, textSelectionModel?.publishesLayouts == false {
          content
        } else {
          content
            .backgroundPreferenceValue(Text.LayoutKey.self) { value in
              // Every fragment has this background, and most of the time there is nothing to draw
              if isOnDemand {
                Color.clear.preference(key: RequestedTextLayoutKey.self, value: value)
              }
              if drawsTextBackgrounds || hasSelection, let anchoredLayout = value.first {
                GeometryReader { geometry in
                  let origin = geometry[anchoredLayout.origin]
                  ZStack {
                    if drawsTextBackgrounds {
                      TextBackgroundView(layout: anchoredLayout.layout, origin: origin)
                    }
                    AppKitTextSelectionView(layout: anchoredLayout.layout, origin: origin)
                  }
                }
              }
            }
        }
      } else {
        content
      }
    #else
      content
    #endif
  }
}
