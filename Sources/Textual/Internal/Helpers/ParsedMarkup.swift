import Foundation

// MARK: - Overview
//
// ParsedMarkup holds the attributed string that markup was parsed to. Two of them are equal when
// they are the same object.
//
// SwiftUI compares the values it passes around, and so do the memos that derive something from a
// document. Comparing attributed strings takes time in proportion to their length, every time, which
// was half of the cost of updating a long document. For those purposes it is enough to know that the
// markup was parsed again. The views of the blocks still compare their own content, so the ones that
// didn't change are not updated.

final class ParsedMarkup: Equatable, Sendable {
  let attributedString: AttributedString

  init(_ attributedString: AttributedString) {
    self.attributedString = attributedString
  }

  static func == (lhs: ParsedMarkup, rhs: ParsedMarkup) -> Bool {
    lhs === rhs
  }
}
