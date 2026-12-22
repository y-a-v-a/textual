#if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  // The text of a lazy document publishes its layouts when they are first used. Whatever uses them
  // first has to find them, so each test starts with a new document.
  @MainActor
  struct RequestedTextLayoutTests {
    private static let markdown = """
      [A link that fills the whole first line of this document](https://example.com/a)

      A paragraph with **strong** text that is long enough to take up more than one line.

      - One
      - Two

      | Name | Value |
      | --- | --- |
      | a | b |

      ```swift
      let code = "with a selection of its own"
      ```

      > The end
      """

    @Test(.enabled(if: TextSelectionModel.supportsLayoutsOnDemand))
    func publishesLayoutsWhenTheyAreUsed() throws {
      let document = try Document(mode: .lazy)
      defer { document.close() }

      #expect(!document.model.publishesLayouts)
      #expect(document.model.hasText)
      #expect(document.model.publishesLayouts)
      #expect(document.model.layoutCollection.layouts.contains { !$0.bounds.isNull })
    }

    @Test func publishesLayoutsFromTheStartByDefault() throws {
      let document = try Document(mode: .eager)
      defer { document.close() }

      #expect(document.model.publishesLayouts)
      #expect(document.codeView.model.publishesLayouts)
    }

    @Test(.enabled(if: TextSelectionModel.supportsLayoutsOnDemand), .timeLimit(.minutes(5)))
    func waitsWithTheLayoutsForThePointer() async throws {
      let document = try Document(mode: .lazy)
      defer { document.close() }

      // Other tests can keep the main thread busy, so this waits for the layouts and not for a time
      var urls: [URL?] = []
      await withCheckedContinuation { continuation in
        document.model.requestLayouts(after: .milliseconds(20)) {
          urls.append(document.model.url(for: CGPoint(x: 60, y: 10)))
          continuation.resume()
        }
        // The pointer keeps moving in the meantime
        for _ in 0..<3 {
          document.model.requestLayouts(after: .zero) { urls.append(nil) }
        }
        #expect(!document.model.publishesLayouts)
      }
      #expect(document.model.publishesLayouts)
      #expect(urls == [URL(string: "https://example.com/a")])
    }

    @Test func opensALinkWithTheFirstClick() throws {
      let document = try Document(mode: .lazy)
      defer { document.close() }

      try document.mouse(.leftMouseDown, in: document.view, at: CGPoint(x: 60, y: 10))
      try document.mouse(.leftMouseUp, in: document.view, at: CGPoint(x: 60, y: 10))
      #expect(document.opened.urls == [URL(string: "https://example.com/a")!])
    }

    @Test func selectsTheSameTextWithTheFirstDrag() throws {
      var selected: [String] = []
      for mode in [BlockLayoutMode.lazy, .eager] {
        let document = try Document(mode: mode)
        defer { document.close() }

        let end = CGPoint(x: 90, y: document.view.bounds.height - 12)
        try document.mouse(.leftMouseDown, in: document.view, at: CGPoint(x: 40, y: 45))
        try document.mouse(.leftMouseDragged, in: document.view, at: end)
        selected.append(try #require(document.selectedText(in: document.view)))
      }
      #expect(selected[0].contains("Two"))
      #expect(selected[0] == selected[1])
    }

    @Test func selectsEverythingFirst() throws {
      var copied: [String] = []
      for mode in [BlockLayoutMode.lazy, .eager] {
        let document = try Document(mode: mode)
        defer { document.close() }

        document.view.selectAll(nil)
        copied.append(try #require(document.selectedText(in: document.view)))
      }
      #expect(copied[0].contains("The end"))
      #expect(copied[0] == copied[1])
    }

    @Test func selectsCodeWithTheFirstDoubleClick() throws {
      var selected: [String] = []
      for mode in [BlockLayoutMode.lazy, .eager] {
        let document = try Document(mode: mode)
        defer { document.close() }

        let code = document.codeView
        try document.mouse(
          .leftMouseDown, in: code, at: CGPoint(x: 60, y: code.bounds.midY), clickCount: 2)
        selected.append(try #require(document.selectedText(in: code)))
        // The document around the code keeps out of it
        #expect(document.model.selectedRange == nil)
      }
      #expect(selected[0] == selected[1])
      #expect(!selected[0].isEmpty)
    }

    @Test func drawsTheHighlightOfTheFirstSelection() throws {
      let document = try Document(mode: .lazy)
      defer { document.close() }

      let before = try document.snapshot()
      document.view.selectAll(nil)
      document.settle()
      #expect(try document.snapshot() != before)

      document.model.selectedRange = nil
      document.settle()
      #expect(try document.snapshot() == before)
    }

    // MARK: - Document

    private final class Opened {
      var urls: [URL] = []
    }

    @MainActor private final class Document {
      let opened = Opened()
      let view: NSTextInteractionView
      let codeView: NSTextInteractionView
      private let window: NSWindow
      private let hostingView: NSView

      var model: TextSelectionModel { view.model }

      init(mode: BlockLayoutMode) throws {
        let opened = opened
        hostingView = NSHostingView(
          rootView: ScrollView {
            StructuredText(markdown: RequestedTextLayoutTests.markdown)
              .textual.blockLayoutMode(mode)
              .textual.textSelection(.enabled)
              .environment(
                \.openURL,
                OpenURLAction {
                  opened.urls.append($0)
                  return .handled
                })
          }
          .frame(width: 420, height: 700)
          .environment(\.colorScheme, .light))
        window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: 420, height: 700), styleMask: .borderless,
          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        Self.settle(hostingView)

        let views = hostingView.all(NSTextInteractionView.self)
          .sorted { $0.bounds.height > $1.bounds.height }
        try #require(views.count == 2)
        view = views[0]
        codeView = views[1]
      }

      func mouse(
        _ type: NSEvent.EventType, in view: NSView, at point: CGPoint, clickCount: Int = 1
      ) throws {
        let event = try #require(
          NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: clickCount, pressure: 1))
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event)
        }
      }

      func selectedText(in view: NSTextInteractionView) -> String? {
        view.model.selectedRange.map { view.model.text(in: $0) }
      }

      func snapshot() throws -> Data {
        let bitmap = try #require(
          hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds))
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
      }

      func settle() { Self.settle(hostingView) }

      private static func settle(_ view: NSView) {
        for _ in 0..<15 {
          view.layoutSubtreeIfNeeded()
          RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
      }

      func close() { window.close() }
    }
  }

  extension NSView {
    fileprivate func all<View: NSView>(_ type: View.Type) -> [View] {
      subviews.flatMap { (($0 as? View).map { [$0] } ?? []) + $0.all(type) }
    }
  }
#endif
