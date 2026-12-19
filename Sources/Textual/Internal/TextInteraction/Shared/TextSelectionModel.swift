#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  // MARK: - Overview
  //
  // `TextSelectionModel` is the shared state object that backs selection and interaction.
  //
  // Platform views (AppKit/UIKit) mutate `selectedRange` in response to gestures and editing
  // commands. The model delegates layout-specific work to a `TextLayoutCollection`, which can be
  // rebuilt at any time as SwiftUI resolves new `Text.Layout` values. When the layout collection
  // changes, the model attempts to reconcile the current selection into the new layout so the
  // selection stays stable across updates.

  @Observable
  final class TextSelectionModel {
    var selectedRange: TextRange? {
      willSet {
        selectionWillChange?()
      }
      didSet {
        if hasSelection != (selectedRange != nil) {
          hasSelection.toggle()
        }
        if selectedRange != nil {
          coordinator?.modelDidSelectText(self)
        }
        selectionDidChange?()
      }
    }

    /// Whether `selectedRange` is set, for views that don't need to know about every change of it.
    private(set) var hasSelection = false

    @ObservationIgnored
    var selectionWillChange: (() -> Void)?

    @ObservationIgnored
    var selectionDidChange: (() -> Void)?

    /// Called when positions move to other layouts in a lazy document, with a function that maps a
    /// range from before the change, for whoever keeps positions besides the selected range.
    @ObservationIgnored
    var positionsDidMove: ((_ reconcile: (TextRange) -> TextRange?) -> Void)?

    // Counts the changes of the layouts under a selection. A lazy document builds blocks inside the
    // selected range, which draw their highlight before the model knows their layouts.
    private var layoutGeneration = 0

    /// The layouts of the text. With `publishesLayoutsOnDemand`, the first use asks for them.
    var layoutCollection: any TextLayoutCollection {
      if !publishesLayouts {
        areLayoutsRequested = true
        updateLayouts?()
      }
      return currentLayoutCollection
    }

    @ObservationIgnored
    private var currentLayoutCollection: any TextLayoutCollection

    /// Whether the text only publishes its layouts once they are needed, which is when someone points
    /// at the text or selects some of it. Publishing them costs more than drawing the text.
    @ObservationIgnored
    var publishesLayoutsOnDemand = false

    /// Whether layouts that are asked for later reach the model.
    ///
    /// In macOS 15 they don't, until something else updates the document.
    static var supportsLayoutsOnDemand: Bool {
      if #available(macOS 26, *) { true } else { false }
    }

    private var areLayoutsRequested = false

    var publishesLayouts: Bool {
      !publishesLayoutsOnDemand || areLayoutsRequested
    }

    @ObservationIgnored
    private var layoutRequest: Task<Void, Never>?

    /// Asks for the layouts in a moment, for uses that can wait, and calls `completion` after that.
    ///
    /// All text on screen publishes its layouts at once, which takes longer than a frame. That would
    /// show when it happens in the middle of a movement.
    @MainActor
    func requestLayouts(after delay: Duration, completion: @escaping @MainActor () -> Void) {
      guard !publishesLayouts, layoutRequest == nil else { return }
      layoutRequest = Task { @MainActor [weak self] in
        try? await Task.sleep(for: delay)
        guard let self else { return }
        layoutRequest = nil
        _ = layoutCollection
        completion()
      }
    }

    /// Updates the views right away, so that requested layouts are there when this returns.
    @ObservationIgnored
    var updateLayouts: (() -> Void)?

    @ObservationIgnored
    private weak var coordinator: TextSelectionCoordinator?

    init(
      layoutCollection: any TextLayoutCollection = EmptyTextLayoutCollection(),
      coordinator: TextSelectionCoordinator? = nil
    ) {
      self.currentLayoutCollection = layoutCollection
      setCoordinator(coordinator)
    }

    func setLayoutCollection(_ layoutCollection: any TextLayoutCollection) {
      guard !layoutCollection.isEqual(to: currentLayoutCollection) else {
        return
      }

      // Same text layouts at new positions: keep the current collection — and everything it
      // has lazily materialized — and only take over the new origins
      if currentLayoutCollection.adoptOrigins(from: layoutCollection) {
        selectionGeometryDidChange()
        return
      }

      let oldLayoutCollection = currentLayoutCollection
      layoutCollection.takeOver(from: oldLayoutCollection)
      currentLayoutCollection = layoutCollection

      if layoutCollection is LazyTextLayoutCollection {
        positionsDidMove? { layoutCollection.reconcileRange($0, from: oldLayoutCollection) }
      }

      guard
        let selectedRange,
        layoutCollection.needsPositionReconciliation(with: oldLayoutCollection)
      else {
        return
      }

      if layoutCollection is LazyTextLayoutCollection {
        layoutGeneration += 1
      }

      // Try to reconcile the selected text range. Only write when it actually
      // changes: as the overlay's GeometryReader/preferences converge, this runs
      // several times per frame with the same result, and a redundant write to the
      // observed `selectedRange` is what SwiftUI flags as "onChange(of:
      // AnyTextLayoutCollection) action tried to update multiple times per frame".
      let reconciled = layoutCollection.reconcileRange(
        selectedRange,
        from: oldLayoutCollection
      )
      if reconciled != self.selectedRange {
        self.selectedRange = reconciled
      } else {
        selectionGeometryDidChange()
      }
    }

    // Scrolling a lazy document changes which part of a selection has rectangles. UIKit only asks
    // for them again when it hears that the selection changed.
    private func selectionGeometryDidChange() {
      guard selectedRange != nil, currentLayoutCollection is LazyTextLayoutCollection else {
        return
      }
      selectionWillChange?()
      selectionDidChange?()
    }

    func setCoordinator(_ coordinator: TextSelectionCoordinator?) {
      if self.coordinator === coordinator {
        return
      }

      self.coordinator = coordinator
      coordinator?.register(self)
    }

    func url(for point: CGPoint) -> URL? {
      layoutCollection.url(for: point)
    }

    func layoutIndex(of layout: Text.Layout) -> Int? {
      layoutCollection.index(of: layout)
    }
  }

  extension TextSelectionModel {
    var hasText: Bool {
      layoutCollection.layouts.contains { $0.attributedString.length > 0 }
    }

    var startPosition: TextPosition {
      layoutCollection.startPosition
    }

    var endPosition: TextPosition {
      layoutCollection.endPosition
    }

    func attributedText(in range: TextRange) -> NSAttributedString {
      layoutCollection.attributedText(in: range)
    }

    /// Whether the text in `range` starts partway through a block, past text it leaves out.
    func startsInsideBlock(_ range: TextRange) -> Bool {
      layoutCollection.startsInsideLayout(range)
    }

    func text(in range: TextRange) -> String {
      attributedText(in: range).string
    }

    func position(from position: TextPosition, offset: Int) -> TextPosition? {
      layoutCollection.position(from: position, offset: offset)
    }

    func offset(from: TextPosition, to: TextPosition) -> Int {
      guard
        let fromIndex = layoutCollection.characterIndex(at: from),
        let toIndex = layoutCollection.characterIndex(at: to)
      else {
        return 0
      }
      return toIndex - fromIndex
    }

    func firstRect(for range: TextRange) -> CGRect {
      layoutCollection.firstRect(for: range)
    }

    func caretRect(for position: TextPosition) -> CGRect {
      layoutCollection.caretRect(for: position)
    }

    func selectionRects(for range: TextRange) -> [TextSelectionRect] {
      layoutCollection.selectionRects(for: range)
    }

    func selectionRects(for range: TextRange, layout: Text.Layout) -> [TextSelectionRect] {
      _ = layoutGeneration
      return layoutCollection.selectionRects(for: range, layout: layout)
    }

    func closestPosition(to point: CGPoint) -> TextPosition? {
      layoutCollection.closestPosition(to: point)
    }

    func closestPosition(to point: CGPoint, within range: TextRange) -> TextPosition? {
      guard layoutCollection.contains(range),
        let position = closestPosition(to: point)
      else { return nil }
      if position <= range.start { return range.start }
      if position >= range.end { return range.end }
      return position
    }

    func isPositionAtBlockBoundary(_ position: TextPosition) -> Bool {
      layoutCollection.isPositionAtBlockBoundary(position)
    }

    func positionAbove(_ position: TextPosition, anchor: TextPosition) -> TextPosition? {
      layoutCollection.positionAbove(position, anchor: anchor)
    }

    func positionBelow(_ position: TextPosition, anchor: TextPosition) -> TextPosition? {
      layoutCollection.positionBelow(position, anchor: anchor)
    }

    func characterRange(at point: CGPoint) -> TextRange? {
      layoutCollection.characterRange(at: point)
    }

    func blockStart(for position: TextPosition) -> TextPosition? {
      layoutCollection.blockStart(for: position)
    }

    func blockEnd(for position: TextPosition) -> TextPosition? {
      layoutCollection.blockEnd(for: position)
    }

    func blockRange(for position: TextPosition) -> TextRange? {
      layoutCollection.blockRange(for: position)
    }

    @available(macOS 10.0, *)
    @available(iOS, unavailable)
    @available(visionOS, unavailable)
    func wordRange(for position: TextPosition) -> TextRange? {
      layoutCollection.wordRange(for: position)
    }

    @available(macOS 10.0, *)
    @available(iOS, unavailable)
    @available(visionOS, unavailable)
    func nextWord(from position: TextPosition) -> TextPosition? {
      layoutCollection.nextWord(from: position)
    }

    @available(macOS 10.0, *)
    @available(iOS, unavailable)
    @available(visionOS, unavailable)
    func previousWord(from position: TextPosition) -> TextPosition? {
      layoutCollection.previousWord(from: position)
    }
  }
#endif
