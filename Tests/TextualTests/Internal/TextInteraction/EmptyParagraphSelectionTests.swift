#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI
  import Testing

  @testable import Textual

  struct EmptyParagraphSelectionTests {
    private let rect = CGRect(x: 0, y: 0, width: 30, height: 20)

    private var text: CodableTextLayout {
      let slices = (0..<3).map {
        CodableTextRunSlice(
          typographicBounds: CGRect(x: CGFloat($0) * 10, y: 0, width: 10, height: 20),
          characterRange: $0..<($0 + 1))
      }
      let run = CodableTextRun(
        isRightToLeft: false, typographicBounds: rect, url: nil, _slices: slices)
      return CodableTextLayout(
        attributedString: NSAttributedString(string: "abc"), origin: .zero, bounds: rect,
        _lines: [CodableTextLine(origin: .zero, typographicBounds: rect, _runs: [run])])
    }

    private var empty: CodableTextLayout {
      CodableTextLayout(
        attributedString: NSAttributedString(), origin: .zero, bounds: .zero, _lines: [])
    }

    private func selectAll(_ layouts: [CodableTextLayout]) -> String {
      let model = TextSelectionModel(layoutCollection: CodableTextLayoutCollection(_layouts: layouts))
      return model.text(in: TextRange(start: model.startPosition, end: model.endPosition))
    }

    @Test func selectAllWithTrailingEmptyParagraph() { #expect(selectAll([text, empty]) == "abc") }
    @Test func selectAllWithLeadingEmptyParagraph() { #expect(selectAll([empty, text]).contains("abc")) }
  }
#endif
