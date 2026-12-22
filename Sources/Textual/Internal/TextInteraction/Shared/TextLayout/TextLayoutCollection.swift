#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  protocol TextLayoutCollection {
    var layouts: [any TextLayout] { get }

    func isEqual(to other: any TextLayoutCollection) -> Bool
    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool
    /// Takes over the origins of `other` when it carries the same text layouts at new positions,
    /// and returns whether it did.
    func adoptOrigins(from other: any TextLayoutCollection) -> Bool
    /// Takes over what `other` knows about the text that this collection has no layouts for.
    func takeOver(from other: any TextLayoutCollection)
    /// The range in this collection of the text at `range` in `other`.
    func reconcileRange(_ range: TextRange, from other: any TextLayoutCollection) -> TextRange?
    func index(of layout: Text.Layout) -> Int?
  }

  extension TextLayoutCollection {
    // Only live collections track origins separately from their layouts
    func adoptOrigins(from other: any TextLayoutCollection) -> Bool {
      false
    }

    func takeOver(from other: any TextLayoutCollection) {}
  }

  struct AnyTextLayoutCollection: TextLayoutCollection, Equatable {
    private let base: any TextLayoutCollection

    init(_ base: any TextLayoutCollection) {
      self.base = base
    }

    var layouts: [any TextLayout] {
      base.layouts
    }

    func isEqual(to other: any TextLayoutCollection) -> Bool {
      base.isEqual(to: other)
    }

    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool {
      base.needsPositionReconciliation(with: other)
    }

    func adoptOrigins(from other: any TextLayoutCollection) -> Bool {
      base.adoptOrigins(from: other)
    }

    func takeOver(from other: any TextLayoutCollection) {
      base.takeOver(from: other)
    }

    func reconcileRange(_ range: TextRange, from other: any TextLayoutCollection) -> TextRange? {
      base.reconcileRange(range, from: other)
    }

    func index(of layout: Text.Layout) -> Int? {
      base.index(of: layout)
    }

    static func == (lhs: AnyTextLayoutCollection, rhs: AnyTextLayoutCollection) -> Bool {
      lhs.isEqual(to: rhs.base)
    }
  }

  protocol TextLayout {
    var attributedString: NSAttributedString { get }
    var origin: CGPoint { get }
    var bounds: CGRect { get }
    var lines: [any TextLine] { get }
  }

  extension TextLayout {
    var frame: CGRect {
      bounds.offsetBy(dx: origin.x, dy: origin.y)
    }

    var runs: [any TextRun] {
      lines.flatMap(\.runs)
    }
  }

  protocol TextLine {
    var origin: CGPoint { get }
    var typographicBounds: CGRect { get }
    var runs: [any TextRun] { get }
  }

  protocol TextRun {
    var layoutDirection: LayoutDirection { get }
    var typographicBounds: CGRect { get }
    var url: URL? { get }
    var slices: [any TextRunSlice] { get }
  }

  protocol TextRunSlice {
    var typographicBounds: CGRect { get }
    var characterRange: Range<Int> { get }
  }

#endif
