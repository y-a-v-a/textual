import SwiftUI

// MARK: - Overview
//
// TextFragment renders attributed content as SwiftUI.Text with support for inline
// attachments, links, and selection. It uses a TextBuilder to construct and cache
// Text values, minimizing rebuilds during resize by keying on attachment sizes.
//
// Attachments are represented as placeholder images tagged with AttachmentAttribute. The
// actual attachment views are rendered in an overlay using the resolved Text.Layout
// geometry. Three modifiers are applied at the fragment level:
//
// - TextSelectionBackground renders selection highlights on macOS, above any run background
//   colors it takes over from the text (see TextBackground)
// - AttachmentOverlay draws attachments at their run locations with selection-aware dimming
// - TextLinkInteraction handles tap gestures on links
//
// These overlays use backgroundPreferenceValue and overlayPreferenceValue to access
// Text.Layout and render in fragment-local coordinates. Fragment-level overlays enable
// coordinate space isolation and keep scrollable regions interactive.
//
// An ancestor view must define a named coordinate space (.textContainer) for the text
// container. TextFragment uses onGeometryChange to observe the container size and rebuild
// Text when attachment sizes need to change.
//
// The TextBuilder is derived in body rather than seeded from onChange(initial:), so the text is
// there on the fragment's first layout pass. Seeded from that event, the fragment first lays out
// empty, which a List measures as the row's height, and a fragment that a lazy container
// materializes can miss the event altogether.
//
// TextFragment is used by InlineText and StructuredText (via BlockContent) to render
// attributed content with inline attachments, links, and selection.

struct TextFragment<Content: AttributedStringProtocol>: View {
  @Environment(\.textEnvironment) private var textEnvironment

  #if TEXTUAL_ENABLE_TEXT_SELECTION
    @Environment(\.textSelection) private var textSelection
  #endif

  @Environment(\.lazyBlockID) private var lazyBlockID

  @State private var cache = Cache()

  private let content: Content

  init(_ content: Content) {
    self.content = content
  }

  var body: some View {
    let (attachments, hasLinks, hasTextRunEffects, hasBackgroundColors) = cache.inlineFeatures(
      content
    ) {
      content.inlineFeatures()
    }
    let liftsBackgroundColors = hasBackgroundColors && paintsSelectionBehindText
    let builder = cache.textBuilder(
      Tuple(content, textEnvironment, liftsBackgroundColors, isSelectable)
    ) {
      TextBuilder(
        content,
        containerSize: cache.containerSize,
        liftsBackgroundColors: liftsBackgroundColors,
        keepsInlineIntents: isSelectable,
        environment: textEnvironment
      )
    }

    // Most fragments are just text. They get as few views as possible, because building views is
    // most of the cost of showing a document.
    if attachments.isEmpty, !hasTextRunEffects, isSelectable || !hasLinks {
      if isSelectable {
        text(builder)
          .modifier(TextSelectionBackground(drawsTextBackgrounds: liftsBackgroundColors))
      } else {
        text(builder)
      }
    } else {
      Group {
        // Observing the container size only matters for attachments, whose placeholder sizes are
        // recomputed as the container resizes
        if attachments.isEmpty {
          textView(builder, hasTextRunEffects: hasTextRunEffects)
        } else {
          textView(builder, hasTextRunEffects: hasTextRunEffects)
            .onGeometryChange(for: CGSize?.self, of: \.textContainerSize) { size in
              guard let size else { return }
              cache.containerSize = size
              builder.sizeChanged(size, environment: textEnvironment)
            }
        }
      }
      .modifier(TextSelectionBackground(drawsTextBackgrounds: liftsBackgroundColors))
      .modifier(AttachmentOverlay(attachments: attachments))
      // Selectable text opens its links itself
      .modifier(TextLinkInteraction(hasLinks: hasLinks && !isSelectable))
    }
  }

  private var isSelectable: Bool {
    #if TEXTUAL_ENABLE_TEXT_SELECTION
      textSelection.allowsSelection
    #else
      false
    #endif
  }

  // On macOS the selection highlight is painted behind the text, where a background color drawn
  // by the `Text` itself would cover it. Those backgrounds are then painted by
  // TextSelectionBackground instead, below the highlight.
  private var paintsSelectionBehindText: Bool {
    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
      isSelectable
    #else
      false
    #endif
  }

  // The custom renderer is installed only where it earns its place. Fragments without effects
  // keep SwiftUI's own text rendering path, so nothing about how the rest of a document draws
  // depends on a feature it does not use.
  @ViewBuilder private func textView(
    _ builder: TextBuilder, hasTextRunEffects: Bool
  ) -> some View {
    if hasTextRunEffects {
      text(builder).textRenderer(TextRunEffectRenderer())
    } else {
      text(builder)
    }
  }

  private func text(_ builder: TextBuilder) -> Text {
    var text = builder.text

    if let accessibilityLabel = builder.accessibilityLabel {
      text = text.accessibilityLabel(Text(verbatim: accessibilityLabel))
    }

    // The marker identifies this fragment to any `Text.Layout` consumer, so it is always applied.
    return text.customAttribute(
      TextFragmentAttribute(
        blockIntent: isSelectable ? cache.blockIntent(content) { content.blockIntent() } : nil,
        lazyBlockID: lazyBlockID
      )
    )
  }
}

extension TextFragment {
  // What a fragment derives from its content. One object rather than a state for each, because
  // every state adds to the cost of a fragment.
  fileprivate final class Cache {
    // Rebuilt when the content, the text environment (fonts, dynamic type, color scheme), whether
    // run backgrounds are lifted out of the text, or whether the text is selectable changes
    let textBuilder = Memo<Tuple<Content, TextEnvironmentValues, Bool, Bool>, TextBuilder>()

    // The container size last reported to a builder. A new builder starts from it, because the
    // container may not change size again to report it, such as when only the color scheme changes.
    var containerSize: CGSize?

    // All of these are needed on every body pass to decide which fragment-level overlays and
    // renderers to install. They are resolved in a single scan over the runs, memoized so the scan
    // happens per content change rather than per body evaluation.
    let inlineFeatures = Memo<Content, InlineFeatures>()

    // Only resolved for selectable text, where copying needs it
    let blockIntent = Memo<Content, PresentationIntent?>()
  }
}

private typealias InlineFeatures = (
  attachments: Set<AnyAttachment>, hasLinks: Bool, hasTextRunEffects: Bool,
  hasBackgroundColors: Bool
)

struct TextFragmentAttribute: TextAttribute {
  /// The presentation intent of the fragment's block, for copying. See `BlockIntent`.
  var blockIntent: PresentationIntent?
  /// The block of a lazy document that the fragment belongs to. See `LazyBlocks`.
  var lazyBlockID: String?
}

extension Text.Layout {
  var isTextFragment: Bool {
    textFragmentAttribute != nil
  }
}

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
  static var textContainer: NamedCoordinateSpace {
    .named("textContainer")
  }
}

extension GeometryProxy {
  fileprivate var textContainerSize: CGSize? {
    bounds(of: .textContainer)?.size
  }
}

extension Text.Layout {
  /// The attribute of the fragment this layout belongs to, if any.
  var textFragmentAttribute: TextFragmentAttribute? {
    // An empty line, such as the first one of a code block can be, has no runs
    lazy.compactMap(\.first).first?[TextFragmentAttribute.self]
  }
}
