// Mac Catalyst can't create a window in a test bundle without a host app
#if os(iOS) && TEXTUAL_ENABLE_TEXT_SELECTION && !targetEnvironment(macCatalyst)
  import SwiftUI
  import Testing
  import UIKit

  @testable import Textual

  // `LazyBlockLayoutTests` covers the lazy mode on macOS. UIKit has a selection view of its own.
  @MainActor
  struct LazyDocumentSelectionTests {
    @Test func selectsBlocksThatWereNeverBuilt() async throws {
      let lazy = try await Document(mode: .lazy)
      let eager = try await Document(mode: .eager)
      defer {
        lazy.close()
        eager.close()
      }

      #expect(lazy.builtBlockCount < eager.builtBlockCount / 4)
      #expect(lazy.copyAll() == eager.copyAll())
    }

    @Test func keepsTheSelectionWhileScrolling() async throws {
      let document = try await Document(mode: .lazy)
      defer { document.close() }

      let model = document.view.model
      let end = try #require(model.position(from: model.startPosition, offset: 1000))
      model.selectedRange = TextRange(start: model.startPosition, end: end)
      let selected = document.selectedText

      var changes = 0
      let notify = model.selectionDidChange
      model.selectionDidChange = {
        changes += 1
        notify?()
      }

      for y in [1500, 9000, 0] as [CGFloat] {
        changes = 0
        try await document.scroll(to: y)
        #expect(changes > 0)
        #expect(document.selectedText == selected)

        // Only text on screen has a highlight
        let range = try #require(document.view.selectedTextRange)
        let rects = document.view.selectionRects(for: range).map(\.rect)
        let frames = model.layoutCollection.layouts.filter { !$0.bounds.isNull }
          .map { $0.frame.insetBy(dx: -1, dy: -1) }
        #expect(rects.isEmpty == (y == 9000))
        #expect(rects.allSatisfy { rect in frames.contains { $0.contains(rect) } })
      }
    }
  }

  @MainActor
  private final class Document {
    let view: UITextInteractionView
    private let window: UIWindow
    private let scrollView: UIScrollView

    init(mode: BlockLayoutMode) async throws {
      let markdown = (0..<80).map {
        "## Heading \($0)\n\nParagraph \($0) with **strong** text.\n\n- One\n- Two\n\n> Quote \($0)\n\n"
      }.joined()

      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
      window.rootViewController = UIHostingController(
        rootView: ScrollView {
          StructuredText(markdown: markdown)
            .textual.blockLayoutMode(mode)
            .textual.textSelection(.enabled)
        })
      window.isHidden = false

      var view: UITextInteractionView?
      let deadline = ContinuousClock.now + .seconds(20)
      repeat {
        window.layoutIfNeeded()
        view = window.first(UITextInteractionView.self)
        try await Task.sleep(for: .milliseconds(20))
      } while !(view?.model.hasText ?? false) && .now < deadline

      self.window = window
      self.view = try #require(view)
      self.scrollView = try #require(window.first(UIScrollView.self))
    }

    var builtBlockCount: Int {
      view.model.layoutCollection.layouts.filter { !$0.bounds.isNull }.count
    }

    var selectedText: String? {
      view.model.selectedRange.map { view.model.text(in: $0) }
    }

    func copyAll() -> String {
      let range = TextRange(start: view.model.startPosition, end: view.model.endPosition)
      return Formatter(view.model.attributedText(in: range)).html()
    }

    func scroll(to y: CGFloat) async throws {
      scrollView.contentOffset.y = y
      for _ in 0..<10 {
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
    }

    func close() {
      window.isHidden = true
    }
  }

  extension UIView {
    fileprivate func first<View: UIView>(_ type: View.Type) -> View? {
      (self as? View) ?? subviews.lazy.compactMap { $0.first(type) }.first
    }
  }
#endif
