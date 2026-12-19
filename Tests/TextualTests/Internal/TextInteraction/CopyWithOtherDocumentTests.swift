// Mac Catalyst can't create a window in a test bundle without a host app
#if TEXTUAL_ENABLE_TEXT_SELECTION && !targetEnvironment(macCatalyst)
  import SwiftUI
  import Testing

  #if os(macOS)
    import AppKit

    private typealias PlatformWindow = NSWindow
    private typealias PlatformView = NSView
    private typealias InteractionView = NSTextInteractionView
  #else
    import UIKit

    private typealias PlatformWindow = UIWindow
    private typealias PlatformView = UIView
    private typealias InteractionView = UITextInteractionView
  #endif

  @testable import Textual

  // AppKit and UIKit share attribute sets between attributed strings, and take two block intents for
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
      defer { close(otherWindow) }
      let otherModel = try await model(in: otherWindow, containing: String(other.suffix(1)))
      _ = otherModel.attributedText(
        in: TextRange(start: otherModel.startPosition, end: otherModel.endPosition))

      let html = try await copiedHTML(markdown)
      #expect(html == expected)
    }

    private func copiedHTML(_ markdown: String) async throws -> String {
      let window = show(markdown)
      defer { close(window) }
      let last = String(markdown.suffix(5))
      let model = try await model(in: window, containing: last)
      let range = TextRange(start: model.startPosition, end: model.endPosition)
      let text = model.attributedText(in: range)
      return Formatter(text).html()
    }

    private func show(_ markdown: String) -> PlatformWindow {
      let frame = CGRect(x: 0, y: 0, width: 500, height: 500)
      let view = StructuredText(markdown: markdown).textual.textSelection(.enabled)
      #if os(macOS)
        let window = NSWindow(
          contentRect: frame, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
      #else
        let window = UIWindow(frame: frame)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
      #endif
      return window
    }

    private func close(_ window: PlatformWindow) {
      #if os(macOS)
        window.close()
      #else
        window.isHidden = true
      #endif
    }

    private func layOut(_ window: PlatformWindow) -> PlatformView? {
      #if os(macOS)
        window.contentView?.layoutSubtreeIfNeeded()
        return window.contentView
      #else
        window.layoutIfNeeded()
        return window.rootViewController?.view
      #endif
    }

    private func model(in window: PlatformWindow, containing text: String) async throws
      -> TextSelectionModel
    {
      func interactionView(in view: PlatformView) -> InteractionView? {
        (view as? InteractionView)
          ?? view.subviews.lazy.compactMap { interactionView(in: $0) }.first
      }
      let deadline = ContinuousClock.now + .seconds(10)
      repeat {
        if let model = layOut(window).flatMap(interactionView(in:))?.model, model.hasText {
          let range = TextRange(start: model.startPosition, end: model.endPosition)
          if text.isEmpty || model.text(in: range).contains(text) { return model }
        }
        try await Task.sleep(for: .milliseconds(10))
      } while .now < deadline
      throw CancellationError()
    }
  }
#endif
