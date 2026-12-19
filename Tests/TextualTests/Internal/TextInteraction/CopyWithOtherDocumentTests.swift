#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  // AppKit shares attribute sets between attributed strings, and takes two block intents for
  // equal when only the identities of their enclosing blocks differ. Text copied from one document
  // must not pick up the lists and quotes of another that is on screen.
  @MainActor
  struct CopyWithOtherDocumentTests {
    @Test(arguments: [
      (
        "Intro\n\n> Another quote.",
        "> This is a quote.\n>\n> It has two paragraphs.",
        "<blockquote>\n<p>This is a quote.</p>\n<p>It has two paragraphs.</p>\n</blockquote>"
      ),
      (
        "- a\n  - b\n- c",
        "One\n\nTwo\n\nThree\n\n- First\n- Second",
        "<p>One</p>\n<p>Two</p>\n<p>Three</p>\n<ul>\n<li>First</li>\n<li>Second</li>\n</ul>"
      ),
    ])
    func copyKeepsBlocksTogether(other: String, markdown: String, expected: String) async throws {
      let otherWindow = show(other)
      defer { otherWindow.close() }
      let otherModel = try await model(in: otherWindow, containing: String(other.suffix(1)))
      _ = otherModel.attributedText(
        in: TextRange(start: otherModel.startPosition, end: otherModel.endPosition))

      let html = try await copiedHTML(markdown)
      #expect(html == expected)
    }

    private func copiedHTML(_ markdown: String) async throws -> String {
      let window = show(markdown)
      defer { window.close() }
      let last = String(markdown.suffix(5))
      let model = try await model(in: window, containing: last)
      let range = TextRange(start: model.startPosition, end: model.endPosition)
      let text = model.attributedText(in: range)
      return Formatter(text).html()
    }

    private func show(_ markdown: String) -> NSWindow {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 500, height: 500),
        styleMask: [], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(
        rootView: StructuredText(markdown: markdown).textual.textSelection(.enabled))
      return window
    }

    private func model(in window: NSWindow, containing text: String) async throws
      -> TextSelectionModel
    {
      func interactionView(in view: NSView) -> NSTextInteractionView? {
        (view as? NSTextInteractionView)
          ?? view.subviews.lazy.compactMap { interactionView(in: $0) }.first
      }
      let deadline = ContinuousClock.now + .seconds(10)
      repeat {
        window.contentView?.layoutSubtreeIfNeeded()
        if let model = window.contentView.flatMap(interactionView(in:))?.model, model.hasText {
          let range = TextRange(start: model.startPosition, end: model.endPosition)
          if text.isEmpty || model.text(in: range).contains(text) { return model }
        }
        try await Task.sleep(for: .milliseconds(10))
      } while .now < deadline
      throw CancellationError()
    }
  }
#endif
