import SwiftUI

// MARK: - Overview
//
// TextBuilder constructs SwiftUI.Text from attributed content with inline attachments.
// It caches Text values keyed by attachment sizes to avoid unnecessary rebuilds during
// resize. When the container size changes, attachment sizes are recomputed and the cache
// is consulted. If the new sizes hash to the same key, the cached Text is reused.
//
// The cache key is derived from the hash of [AttachmentKey: CGSize]. Since attachment
// sizes often remain constant or repeat during incremental resize (e.g., window resizing),
// this compact key enables effective caching without storing the full proposal or
// attributed string. The cache has a count limit of 10 to prevent unbounded growth.
//
// Runs with attachments are converted to placeholder images sized by the attachment's
// sizeThatFits(_:in:) result. Placeholders are tagged with AttachmentAttribute so overlays
// can identify and render the actual attachment views at the resolved layout positions.

extension TextFragment {
  @MainActor @Observable final class TextBuilder {
    var text: Text
    /// The text with each attachment's accessibility label in its place, when any attachment has one
    @ObservationIgnored let accessibilityLabel: String?

    @ObservationIgnored private let content: Content
    @ObservationIgnored private let liftsBackgroundColors: Bool
    @ObservationIgnored private let keepsInlineIntents: Bool
    @ObservationIgnored private let initialAttachmentSizes: [AttachmentKey: CGSize]
    // Only text with attachments ever changes size
    @ObservationIgnored private lazy var cache = makeCache()

    /// Creates a builder whose attachments are sized for `containerSize`, when it is known.
    ///
    /// When `liftsBackgroundColors` is set, run background colors are carried as
    /// `TextBackgroundAttribute` for `TextBackgroundView` to paint, instead of being drawn by
    /// the `Text` itself.
    ///
    /// When `keepsInlineIntents` is set, runs with an inline intent carry it as
    /// `InlinePresentationIntentAttribute`, so that copying a selection keeps its formatting. Each of
    /// those runs then needs a `Text` of its own, so it is only worth setting for selectable text.
    init(
      _ content: Content,
      containerSize: CGSize? = nil,
      liftsBackgroundColors: Bool = false,
      keepsInlineIntents: Bool = false,
      environment: TextEnvironmentValues
    ) {
      let attachmentSizes = content.attachmentSizes(
        for: containerSize.map { ProposedViewSize($0) } ?? .unspecified,
        in: environment
      )

      self.text = Text(
        attributedString: content,
        attachmentSizes: attachmentSizes,
        liftsBackgroundColors: liftsBackgroundColors,
        keepsInlineIntents: keepsInlineIntents,
        in: environment
      )
      self.content = content
      self.liftsBackgroundColors = liftsBackgroundColors
      self.keepsInlineIntents = keepsInlineIntents
      self.accessibilityLabel = content.accessibilityLabel()
      self.initialAttachmentSizes = attachmentSizes
    }

    func sizeChanged(_ size: CGSize, environment: TextEnvironmentValues) {
      let attachmentSizes = content.attachmentSizes(for: .init(size), in: environment)
      let cacheKey = KeyBox(attachmentSizes)

      if let text = cache.object(forKey: cacheKey) {
        self.text = text.wrappedValue
      } else {
        let text = Text(
          attributedString: content,
          attachmentSizes: attachmentSizes,
          liftsBackgroundColors: liftsBackgroundColors,
          keepsInlineIntents: keepsInlineIntents,
          in: environment
        )
        cache.setObject(Box(text), forKey: cacheKey)

        self.text = text
      }
    }

    private func makeCache() -> NSCache<KeyBox<[AttachmentKey: CGSize]>, Box<Text>> {
      let cache = NSCache<KeyBox<[AttachmentKey: CGSize]>, Box<Text>>()
      cache.countLimit = 10
      cache.setObject(Box(text), forKey: KeyBox(initialAttachmentSizes))
      return cache
    }
  }
}

// SwiftUI consumes inline intents when it resolves the font. Keep the semantics
// alongside the rendered run so a selection can export them with any inline style.
struct InlinePresentationIntentAttribute: TextAttribute {
  let intent: InlinePresentationIntent
}

extension Text {
  fileprivate init(
    attributedString: some AttributedStringProtocol,
    attachmentSizes: [AttachmentKey: CGSize],
    liftsBackgroundColors: Bool,
    keepsInlineIntents: Bool,
    in environment: TextEnvironmentValues
  ) {
    // Only attachment placeholders, links, effects, lifted backgrounds, and kept inline intents need
    // a `Text` of their own; every other run can be carried by the attributed string itself.
    // Emitting one `Text` per run and concatenating them builds a deep expression tree for richly
    // formatted prose, so consecutive plain runs are coalesced into a single `Text`.
    var textValues: [Text] = []
    var plainRange: Range<AttributedString.Index>?

    func flushPlainRange() {
      guard let range = plainRange else { return }
      textValues.append(Text(AttributedString(attributedString[range])))
      plainRange = nil
    }

    for run in attributedString.runs {
      let link = run.link
      let attachment = run.textual.attachment
      let effect = run.textual.textRunEffect
      let backgroundColor = liftsBackgroundColors ? run.attributes.swiftUI.backgroundColor : nil

      let inlineIntent =
        keepsInlineIntents
        ? run.inlinePresentationIntent.flatMap { $0.isEmpty ? nil : $0 } : nil

      guard
        link != nil || attachment != nil || effect != nil || backgroundColor != nil
          || inlineIntent != nil
      else {
        // Extend the pending plain span instead of emitting a `Text` for this run.
        plainRange = (plainRange?.lowerBound ?? run.range.lowerBound)..<run.range.upperBound
        continue
      }

      flushPlainRange()

      var text: Text

      var runEnvironment = environment
      runEnvironment.font = run.font ?? environment.font

      let key = attachment.map {
        AttachmentKey(attachment: $0, font: runEnvironment.font)
      }

      if let key, let size = attachmentSizes[key] {
        // Create placeholder
        text = Text(placeholderSize: size)
          .baselineOffset(key.attachment.baselineOffset(in: runEnvironment))
          .customAttribute(
            AttachmentAttribute(
              key.attachment,
              presentationIntent: run.presentationIntent
            )
          )
      } else {
        var runString = AttributedString(attributedString[run.range])

        // Painted by TextBackgroundView, below the selection highlight
        if let backgroundColor {
          runString.swiftUI.backgroundColor = nil
          text = Text(runString).customAttribute(TextBackgroundAttribute(backgroundColor))
        } else {
          text = Text(runString)
        }
      }

      // Add inline intent attribute for copying the selection
      if let inlineIntent {
        text = text.customAttribute(InlinePresentationIntentAttribute(intent: inlineIntent))
      }

      // Add link attribute for TextLinkInteraction
      if let link {
        text = text.customAttribute(LinkAttribute(link))
      }

      // Add effect attribute for TextRunEffectRenderer
      if let effect {
        text = text.customAttribute(TextRunEffectAttribute(effect))
      }

      textValues.append(text)
    }

    flushPlainRange()

    self = Text(concatenating: textValues[...])
  }

  // SwiftUI resolves a concatenated Text recursively, a few stack frames per `+`.
  // Folding runs left to right nests them one level per run, so a block with a
  // few hundred runs (e.g., links or attachments that can't be coalesced) exhausts
  // the 1 MB main-thread stack on iOS. Joining them as a balanced tree keeps the
  // depth logarithmic.
  private init(concatenating texts: ArraySlice<Text>) {
    switch texts.count {
    case 0:
      self.init(verbatim: "")
    case 1:
      self = texts[texts.startIndex]
    default:
      let middle = texts.startIndex + texts.count / 2
      self =
        Text(concatenating: texts[..<middle])
        + Text(concatenating: texts[middle...])
    }
  }

  private init(placeholderSize size: CGSize) {
    self.init(SwiftUI.Image(size: size) { _ in })
  }
}

extension AttributedStringProtocol {
  fileprivate func accessibilityLabel() -> String? {
    // Most fragments have no labeled attachment, so check before building the label
    guard runs.contains(where: { $0.textual.attachment?.accessibilityLabel != nil }) else {
      return nil
    }

    return runs.map { run in
      guard let attachment = run.textual.attachment else {
        return String(self[run.range].characters)
      }

      return attachment.accessibilityLabel ?? ""
    }
    .joined()
  }

  fileprivate func attachmentSizes(
    for proposal: ProposedViewSize, in environment: TextEnvironmentValues
  ) -> [AttachmentKey: CGSize] {
    Dictionary(
      self.runs.compactMap { run in
        guard let attachment = run.textual.attachment else {
          return nil
        }
        var environment = environment
        environment.font = run.font ?? environment.font
        return (
          AttachmentKey(
            attachment: attachment,
            font: environment.font
          ),
          attachment.sizeThatFits(proposal, in: environment)
        )
      },
      uniquingKeysWith: { existing, _ in existing }
    )
  }
}

private struct AttachmentKey: Hashable {
  let attachment: AnyAttachment
  let font: Font?
}
