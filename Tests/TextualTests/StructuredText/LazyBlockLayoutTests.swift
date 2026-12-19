#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  // A lazy document has to look the same as an eager one, and a selection in it has to include the
  // blocks that were never built
  @MainActor
  struct LazyBlockLayoutTests {
    // MARK: - Appearance

    @Test(arguments: [false, true])
    func looksLikeAnEagerDocument(gitHub: Bool) async throws {
      let documents = try await [BlockLayoutMode.eager, .lazy].asyncMap { mode in
        // Tall enough to show every block
        let host = Host(
          Self.richDocument, mode: mode, style: gitHub ? .gitHub : .default, height: 3000)
        try await host.settle()
        return (height: host.contentHeight, image: try #require(host.image()))
      }

      // A lazy stack gives every block a whole number of pixels, so blocks can be a pixel lower
      let (eager, lazy) = (documents[0].image.inkedRows(), documents[1].image.inkedRows())
      #expect(abs(documents[0].height - documents[1].height) <= 1)
      #expect(eager.count > 15)
      #expect(eager.count == lazy.count)
      for (eager, lazy) in zip(eager, lazy) {
        #expect(abs(eager.lowerBound - lazy.lowerBound) <= 1)
        #expect(abs(eager.upperBound - lazy.upperBound) <= 1)
      }
    }

    @Test func keepsSpacingSetInsideAContainer() async throws {
      let heights = try await [BlockLayoutMode.eager, .lazy].asyncMap { mode in
        let host = Host(Self.richDocument, mode: mode, style: .spacingInsideContainer, height: 3000)
        try await host.settle()
        return host.contentHeight
      }
      #expect(abs(heights[0] - heights[1]) <= 1)
    }

    @Test func alignsTheMarkersOfALongList() async throws {
      let list = (1...40).map { "\($0). Item" }.joined(separator: "\n")
      let images = try await [BlockLayoutMode.eager, .lazy].asyncMap { mode in
        let host = Host(list, mode: mode, height: 2000)
        try await host.settle()
        return try #require(host.image())
      }
      #expect(images[0] == images[1])
    }

    @Test func copiesACodeBlockThatStartsWithAnEmptyLine() async throws {
      let host = Host("```\n\ncode\n```", mode: .eager, style: .wrapped)
      try await host.settle()
      #expect(host.copyAll().text == "\ncode")
    }

    // MARK: - Laziness

    @Test func buildsOnlyWhatIsVisible() async throws {
      let host = Host(Self.longDocument(sections: 200), mode: .lazy)
      try await host.settle()
      let blocks = LazyBlocks(
        try AttributedStringMarkdownParser(baseURL: nil)
          .attributedString(for: Self.longDocument(sections: 200)))

      #expect(blocks.blocks.count == 1000)
      #expect(host.model.builtLayoutCount > 0)
      #expect(host.model.builtLayoutCount < 60)
    }

    @Test func splitsALongList() async throws {
      let list = (1...500).map { "- Item \($0)" }.joined(separator: "\n")
      let host = Host(list, mode: .lazy)
      try await host.settle()
      #expect(host.model.builtLayoutCount < 60)
    }

    // MARK: - Selection

    @Test func copiesBlocksThatWereNeverBuilt() async throws {
      let document = Self.richDocument + "\n\n" + Self.longDocument(sections: 60)
      let copies = try await [BlockLayoutMode.eager, .lazy].asyncMap { mode in
        let host = Host(document, mode: mode)
        try await host.settle()
        return host.copyAll()
      }
      #expect(copies[0].text.contains("Paragraph 59"))
      #expect(copies[0].text == copies[1].text)
      #expect(copies[0].html == copies[1].html)
    }

    @Test func copiesTheSameAfterScrolling() async throws {
      let host = Host(Self.richDocument + "\n\n" + Self.longDocument(sections: 60), mode: .lazy)
      try await host.settle()
      let before = host.copyAll()

      for y in stride(from: CGFloat(0), to: host.contentHeight, by: 500) {
        host.scroll(to: y)
        try await host.settle(0.02)
      }
      let after = host.copyAll()

      #expect(before.text == after.text)
      #expect(before.html == after.html)
    }

    @Test func keepsTheSelectionWhileScrolling() async throws {
      let host = Host(Self.longDocument(sections: 60), mode: .lazy)
      try await host.settle()

      let start = try #require(host.model.position(from: host.model.startPosition, offset: 4))
      let end = try #require(host.model.position(from: host.model.startPosition, offset: 2000))
      host.model.selectedRange = TextRange(start: start, end: end)
      let text = host.model.text(in: try #require(host.model.selectedRange))
      #expect(text.count > 1900)

      for y in [CGFloat(1200), 4000, 9000, 0] {
        host.scroll(to: y)
        try await host.settle(0.05)
        let range = try #require(host.model.selectedRange)
        #expect(host.model.text(in: range) == text)
      }
    }

    @Test func highlightsBlocksThatScrollIntoASelection() async throws {
      let document = Self.longDocument(sections: 60)
      let host = Host(document, mode: .lazy)
      try await host.settle()
      host.model.selectedRange = TextRange(
        start: host.model.startPosition, end: host.model.endPosition)
      host.scroll(to: 4000)
      try await host.settle()
      let selected = try #require(host.image())
      host.model.selectedRange = nil
      try await host.settle()
      let unselected = try #require(host.image())
      #expect(selected != unselected)
    }

    @Test func extendsADragOverBlocksThatScrollIntoView() async throws {
      let document = Self.longDocument(sections: 60)
      let host = Host(document, mode: .lazy)
      try await host.settle()

      let view = try #require(host.interactionView)
      view.mouseDown(with: host.mouseEvent(.leftMouseDown, at: CGPoint(x: 20, y: 5)))
      let start = host.model.startPosition
      for y in [CGFloat(600), 1500, 3000] {
        host.scroll(to: y)
        // SwiftUI moves the offset along when it learns the height of the blocks above
        try await host.settle { $0.model.hasBuiltLayout(at: $0.scrollOffset + 300) }
        view.mouseDragged(
          with: host.mouseEvent(
            .leftMouseDragged, at: CGPoint(x: 5000, y: host.scrollOffset + 300)))
      }
      view.mouseUp(with: host.mouseEvent(.leftMouseUp, at: CGPoint(x: 5000, y: 3300)))

      let range = try #require(host.model.selectedRange)
      let selected = host.model.text(in: range)
      let all = host.model.text(in: TextRange(start: start, end: host.model.endPosition))
      // The exact end depends on the estimated height of the blocks that the jumps skipped
      #expect((0..<7).allSatisfy { selected.contains("Paragraph \($0) has strong text") })
      #expect(all.contains(selected))
    }

    @Test(arguments: [BlockLayoutMode.eager, .lazy])
    func keepsDraggingWhenABlockIsAdded(mode: BlockLayoutMode) async throws {
      let host = Host("First paragraph\n\nSecond paragraph", mode: mode)
      try await host.settle()
      let view = try #require(host.interactionView)
      view.mouseDown(with: host.mouseEvent(.leftMouseDown, at: CGPoint(x: 1, y: 5)))
      view.mouseDragged(with: host.mouseEvent(.leftMouseDragged, at: CGPoint(x: 5000, y: 5)))

      host.markdown += "\n\nThird paragraph"
      try await host.settle { $0.model.layoutCollection.layouts.count == 3 }
      view.mouseDragged(with: host.mouseEvent(.leftMouseDragged, at: CGPoint(x: 5000, y: 5000)))

      let selected = host.model.text(in: try #require(host.model.selectedRange))
      #expect(selected.hasPrefix("First paragraph") && selected.hasSuffix("Third paragraph"))
    }

    @Test func neverMovesTheSelectionToOtherText() async throws {
      let host = Host("# A\n\nOne\n\nTwo\n\nThree", mode: .lazy)
      try await host.settle()
      let start = try #require(host.model.position(from: host.model.startPosition, offset: 4))
      let end = try #require(host.model.position(from: host.model.startPosition, offset: 7))
      host.model.selectedRange = TextRange(start: start, end: end)
      #expect(host.model.text(in: try #require(host.model.selectedRange)) == "Two")

      host.markdown = "# A\n\nInserted\n\nOne\n\nTwo\n\nThree"
      try await host.settle()
      #expect(host.model.selectedRange.map { host.model.text(in: $0) } ?? "Two" == "Two")
    }

    // Each of these has text that a view changes before it draws it, or that isn't selectable
    @Test(arguments: [
      "- a\n  - b\n\n  [x] text", "- > [x] foo", "- 1. [x] foo", "- - [ ] foo", "1. [x] foo",
      "one\ntwo\\\nthree", "```\n\ncode\n```", "| a | b |\n| - | - |\n| c | d |",
    ])
    func copiesABlockThatWasNeverBuiltLikeABuiltOne(markdown: String) async throws {
      let document = Self.longDocument(sections: 20) + "\n\n" + markdown + "\n\nEnd"
      for style in [Style.default, .lineBreaks, .wrapped, .overflowTable] {
        let lazy = Host(document, mode: .lazy, style: style)
        let eager = Host(document, mode: .eager, style: style)
        try await lazy.settle()
        try await eager.settle()
        #expect(lazy.copyAll() == eager.copyAll(), "\(style)")
      }
    }

    @Test func keepsTheSelectionInUnchangedBlocksWhenTheDocumentChanges() async throws {
      let document = Self.longDocument(sections: 30)
      let host = Host(document, mode: .lazy)
      try await host.settle()
      let end = try #require(host.model.position(from: host.model.startPosition, offset: 30))
      host.model.selectedRange = TextRange(start: host.model.startPosition, end: end)
      let text = host.model.text(in: try #require(host.model.selectedRange))

      host.markdown = document + "\n\nAn extra paragraph"
      try await host.settle()

      #expect(host.model.text(in: try #require(host.model.selectedRange)) == text)
      #expect(host.copyAll().text.hasSuffix("An extra paragraph"))
    }

    // MARK: - Scrolling to a heading

    @Test func scrollsToAHeadingThatWasNeverBuilt() async throws {
      let host = Host(Self.longDocument(sections: 100), mode: .lazy)
      try await host.settle()
      host.scrollTarget = "heading-70"
      // The offset still moves while SwiftUI learns the height of the blocks around the heading
      try await host.settle {
        $0.model.visibleText(near: $0.scrollOffset)?.contains("Heading 70") == true
      }
    }

    @Test func scrollsToTextInADocumentWithUnevenBlocks() async throws {
      // The tall blocks at the start make the estimated height of the document far too large
      let paragraph = String(repeating: "A long paragraph with many words in it. ", count: 30)
      let markdown =
        Array(repeating: paragraph, count: 10).joined(separator: "\n\n") + "\n\n"
        + (0..<300).map { "Short \($0)." }.joined(separator: "\n\n")
      let content = try AttributedStringMarkdownParser(baseURL: nil).attributedString(for: markdown)
      let targets = StructuredText.scrollTargets(in: content)

      let host = Host(markdown, mode: .lazy)
      try await host.settle { $0.model.builtLayoutCount > 0 }
      for text in ["Short 150.", "Short 270.", "Short 20."] {
        let match = try #require(content.range(of: text))
        host.scrollTarget = targets.first { $0.range.contains(match.lowerBound) }?.id
        try await host.settle {
          $0.visibleTexts.contains(text)
        }
      }
    }

    // MARK: - Documents

    static func longDocument(sections: Int) -> String {
      (0..<sections).map { section in
        """
        ## Heading \(section)

        Paragraph \(section) has **strong** text, `code`, and a [link](https://example.com).

        - First item of \(section)
        - [x] Second item of \(section)

        | Name | Value |
        | --- | --- |
        | Row \(section) | 1 |

        > A quote in \(section)
        """
      }
      .joined(separator: "\n\n")
    }

    static let richDocument = """
      Text before any heading.

      # Title

      A paragraph with *emphasis*, **strong**, ~~strikethrough~~, `code`, and a
      [link](https://example.com) over two lines.

      ## Lists

      - One
      - Two
        - Nested

          With a second paragraph
      - [ ] To do
      - [x] Done

      3. Three
      4. Four

      > A quote
      >
      > - with a list

      ### Code

      ```swift
      let value = 1
      ```

      ---

      | Left | Right |
      | :--- | ----: |
      | a    |     b |
      |      | **c** |

      ## Lists

      The last paragraph, with a word in 日本語 and an emoji 👩‍👩‍👧.
      """
  }

  // MARK: - Helpers

  @MainActor
  private final class Host {
    private let window: NSWindow
    private let view: NSHostingView<Reader>
    private var reader: Reader {
      didSet { view.rootView = reader }
    }

    init(
      _ markdown: String, mode: BlockLayoutMode, style: Style = .default,
      alignment: TextAlignment = .leading,
      height: CGFloat = 600
    ) {
      reader = Reader(
        markdown: markdown, mode: mode, style: style,
        alignment: alignment, height: height)
      view = NSHostingView(rootView: reader)
      window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 500, height: height), styleMask: .borderless,
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = view
    }

    var markdown: String {
      get { reader.markdown }
      set { reader.markdown = newValue }
    }

    var scrollTarget: String? {
      get { reader.scrollTarget }
      set { reader.scrollTarget = newValue }
    }

    func settle(_ seconds: Double = 0.3) async throws {
      let deadline = ContinuousClock.now + .seconds(seconds)
      repeat {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      } while .now < deadline
      view.layoutSubtreeIfNeeded()
    }

    /// Waits for `condition`, however busy the machine is.
    func settle(until condition: (Host) -> Bool) async throws {
      let deadline = ContinuousClock.now + .seconds(20)
      repeat {
        try await settle(0.02)
      } while !condition(self) && .now < deadline
      #expect(
        condition(self),
        "Offset \(scrollOffset) of \(contentHeight), on screen: \(visibleTexts.map { $0.prefix(20) })"
      )
    }

    private func first<T: NSView>(_ type: T.Type) -> T? {
      var queue: [NSView] = [view]
      while !queue.isEmpty {
        let next = queue.removeFirst()
        if let match = next as? T { return match }
        queue += next.subviews
      }
      return nil
    }

    // The document's own view, not the one of a code block that scrolls
    var interactionView: NSTextInteractionView? {
      func all(in view: NSView) -> [NSTextInteractionView] {
        [view as? NSTextInteractionView].compactMap(\.self) + view.subviews.flatMap(all)
      }
      return all(in: view).max { $0.frame.height < $1.frame.height }
    }

    var model: TextSelectionModel { interactionView!.model }
    var contentHeight: CGFloat { first(NSScrollView.self)?.documentView?.frame.height ?? 0 }
    var scrollOffset: CGFloat { first(NSScrollView.self)?.contentView.bounds.minY ?? 0 }

    /// The text of every fragment that is completely on screen.
    var visibleTexts: [String] {
      let visible = (scrollOffset - 1)...(scrollOffset + view.frame.height + 1)
      return model.layoutCollection.layouts
        .filter { !$0.bounds.isNull }
        .filter { visible.contains($0.frame.minY) && visible.contains($0.frame.maxY) }
        .map(\.attributedString.string)
    }

    func scroll(to y: CGFloat) {
      guard let scrollView = first(NSScrollView.self) else { return }
      scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
      scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func copyAll() -> (text: String, html: String) {
      let range = TextRange(start: model.startPosition, end: model.endPosition)
      let formatter = Formatter(model.attributedText(in: range))
      return (formatter.plainText(), formatter.html())
    }

    func image() -> Data? {
      guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        return nil
      }
      view.cacheDisplay(in: view.bounds, to: representation)
      return representation.tiffRepresentation
    }

    func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
      NSEvent.mouseEvent(
        with: type, location: interactionView!.convert(point, to: nil), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
        clickCount: 1, pressure: 1)!
    }
  }

  private struct Reader: View {
    var markdown: String
    var mode: BlockLayoutMode
    var style: Style
    var alignment: TextAlignment
    var height: CGFloat
    var scrollTarget: String?

    var body: some View {
      ScrollViewReader { proxy in
        ScrollView {
          text
            .textual.textSelection(.enabled)
            .textual.blockLayoutMode(mode)
            .multilineTextAlignment(alignment)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: scrollTarget) {
          // The way that the documentation of `ScrollTarget` recommends
          guard let scrollTarget else { return }
          proxy.scrollTo(scrollTarget, anchor: .top)
          try? await Task.sleep(for: .milliseconds(250))
          if !Task.isCancelled { proxy.scrollTo(scrollTarget, anchor: .top) }
        }
      }
      .frame(width: 500, height: height)
      .background(.white)
      .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var text: some View {
      let text = StructuredText(markdown: markdown)
      switch style {
      case .default: text
      case .gitHub: text.textual.structuredTextStyle(.gitHub)
      case .spacingInsideContainer: text.textual.headingStyle(ContainedSpacingStyle())
      case .lineBreaks: text.textual.softBreakMode(.lineBreak)
      case .wrapped: text.textual.overflowMode(.wrap)
      case .overflowTable: text.textual.tableStyle(StructuredText.OverflowTableStyle())
      }
    }
  }

  private enum Style {
    case `default`, gitHub, spacingInsideContainer, lineBreaks, wrapped, overflowTable
  }

  private struct ContainedSpacingStyle: StructuredText.HeadingStyle {
    func makeBody(configuration: Configuration) -> some View {
      VStack(alignment: .leading) {
        configuration.label
          .textual.blockSpacing(.init(top: 40, bottom: 30))
      }
    }
  }

  extension Data {
    /// The vertical spans of an image that aren't blank, which are its lines of text.
    fileprivate func inkedRows() -> [Range<Int>] {
      guard let image = NSBitmapImageRep(data: self), let bytes = image.bitmapData else {
        return []
      }
      var spans: [Range<Int>] = []
      var start: Int?
      for y in 0..<image.pixelsHigh {
        let row = UnsafeBufferPointer(
          start: bytes + y * image.bytesPerRow, count: image.pixelsWide * image.bitsPerPixel / 8)
        let isInked = row.contains { $0 < 245 }
        if isInked, start == nil { start = y }
        if !isInked, let first = start {
          spans.append(first..<y)
          start = nil
        }
      }
      return spans
    }
  }

  extension TextSelectionModel {
    fileprivate var builtLayoutCount: Int {
      layoutCollection.layouts.count { !$0.bounds.isNull }
    }

    fileprivate func hasBuiltLayout(at y: CGFloat) -> Bool {
      layoutCollection.layouts.contains { !$0.bounds.isNull && $0.frame.maxY >= y }
    }

    fileprivate func visibleText(near y: CGFloat) -> String? {
      closestPosition(to: CGPoint(x: 0, y: y + 10))
        .flatMap(blockRange(for:)).map(text(in:))
    }
  }

  extension Array {
    @MainActor fileprivate func asyncMap<T>(
      _ transform: @MainActor (Element) async throws -> T
    ) async rethrows -> [T] {
      var result: [T] = []
      for element in self { try await result.append(transform(element)) }
      return result
    }
  }
#endif
