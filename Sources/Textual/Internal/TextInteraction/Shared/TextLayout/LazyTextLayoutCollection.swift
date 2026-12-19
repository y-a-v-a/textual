#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  // MARK: - Overview
  //
  // `LazyTextLayoutCollection` is the layout collection of a document whose blocks are built as
  // they scroll into view (see `LazyBlocks`). SwiftUI only publishes the layouts of the blocks that
  // exist, but a selection has to keep its ends when they scroll out of view, and to include every
  // block in between.
  //
  // So the collection has layouts for every block in the document:
  //
  // - Blocks on screen have the layouts SwiftUI published.
  // - Blocks that were on screen before keep their last layouts, which the collection takes over
  //   from the one it replaces.
  // - Other blocks have the text-only layouts of `LazyBlockFragment`.
  //
  // Only the blocks on screen have a position. The others have null bounds, so that hit testing
  // never finds them, and an origin just outside the blocks on screen, where the view scrolls to when
  // a keyboard command moves the selection there.

  final class LazyTextLayoutCollection: TextLayoutCollection {
    var layouts: [any TextLayout] {
      content.layouts
    }

    private let document: LazyBlocks
    private var base: Text.LayoutKey.Value
    private var geometry: GeometryProxy

    /// The kinds of text that are part of the document's selection. Whether code blocks and tables
    /// are depends on their styles, so it is only certain after one has been on screen.
    private var selectableKinds: Set<LazyBlockFragment.Kind>

    /// The layouts of every block that is or was on screen.
    private var builtLayouts: [String: [LiveTextLayout]] = [:]

    private lazy var published = publishedLayouts()
    private lazy var content = makeContent()

    init(
      document: LazyBlocks,
      base: Text.LayoutKey.Value,
      geometry: GeometryProxy,
      selectableKinds: Set<LazyBlockFragment.Kind>
    ) {
      self.document = document
      self.base = base
      self.geometry = geometry
      self.selectableKinds = selectableKinds
    }

    func isEqual(to other: any TextLayoutCollection) -> Bool {
      guard let other = other as? LazyTextLayoutCollection else { return false }
      return document === other.document && base == other.base
    }

    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool {
      true
    }

    func adoptOrigins(from other: any TextLayoutCollection) -> Bool {
      guard
        let other = other as? LazyTextLayoutCollection,
        document === other.document,
        base.map(\.layout) == other.base.map(\.layout)
      else {
        return false
      }

      base = other.base
      geometry = other.geometry
      published = other.published
      if isContentMade {
        // Every layout that was published is the same one, so this only moves them
        content = makeContent()
      }
      return true
    }

    func takeOver(from other: any TextLayoutCollection) {
      guard let other = other as? LazyTextLayoutCollection else { return }

      selectableKinds = other.selectableKinds

      if document === other.document {
        builtLayouts = other.builtLayouts
      } else {
        builtLayouts = other.builtLayouts.filter { id, _ in
          guard
            let index = document.indexByID[id],
            let otherIndex = other.document.indexByID[id]
          else {
            return false
          }
          return document.blocks[index].content == other.document.blocks[otherIndex].content
        }
      }
    }

    func index(of layout: Text.Layout) -> Int? {
      content.indexByLayout[LayoutHashKey(layout)]
    }

    func reconcileRange(_ range: TextRange, from other: any TextLayoutCollection) -> TextRange? {
      guard
        let start = reconcilePosition(range.start, from: other),
        let end = reconcilePosition(range.end, from: other),
        start <= end
      else {
        return nil
      }
      return TextRange(start: start, end: end)
    }

    private func reconcilePosition(
      _ position: TextPosition, from other: any TextLayoutCollection
    ) -> TextPosition? {
      guard let other = other as? LazyTextLayoutCollection, other.contains(position) else {
        return nil
      }

      let otherIndex = position.indexPath.layout
      let otherBlock = other.content.block(at: otherIndex)

      guard
        let block = document.indexByID[other.document.blocks[otherBlock].id],
        isSameText(
          document.blocks[block], as: other.document.blocks[otherBlock], in: other.document)
      else {
        return nil
      }

      let offset = otherIndex - other.content.firstLayout[otherBlock]
      let range = content.firstLayout[block]..<content.firstLayout[block + 1]

      guard !range.isEmpty else {
        return nil
      }

      let index = min(range.lowerBound + offset, range.upperBound - 1)

      if layouts[index].isSameLayout(as: other.layouts[otherIndex]) {
        let indexPath = position.indexPath
        return TextPosition(
          indexPath: .init(
            runSlice: indexPath.runSlice, run: indexPath.run, line: indexPath.line, layout: index),
          affinity: position.affinity
        )
      }

      return self.position(
        at: index,
        localCharacterIndex: min(
          other.localCharacterIndex(at: position), layouts[index].attributedString.length)
      )
    }

    // Inserting a block gives its identity to another one, so compare the text as well. It can grow
    // at the end while a document streams in, and an edit that keeps the number of blocks leaves
    // each of them in its place.
    private func isSameText(
      _ block: LazyBlock, as otherBlock: LazyBlock, in otherDocument: LazyBlocks
    ) -> Bool {
      document === otherDocument
        || document.blocks.count == otherDocument.blocks.count
        || block.content.characters.starts(with: otherBlock.content.characters)
    }

    // MARK: - Contents

    private struct Content {
      var layouts: [any TextLayout] = []
      /// The index of the first layout of each block, and the number of layouts at the end.
      var firstLayout: [Int] = []
      var indexByLayout: [LayoutHashKey: Int] = [:]

      func block(at layoutIndex: Int) -> Int {
        // The last block that starts at or before the layout
        var (low, high) = (0, firstLayout.count - 1)
        while low < high {
          let middle = (low + high + 1) / 2
          if firstLayout[middle] <= layoutIndex {
            low = middle
          } else {
            high = middle - 1
          }
        }
        return low
      }
    }

    private var isContentMade = false

    private func publishedLayouts() -> [String: [Text.LayoutKey.AnchoredLayout]] {
      var published: [String: [Text.LayoutKey.AnchoredLayout]] = [:]
      for anchoredLayout in base {
        if let id = anchoredLayout.layout.textFragmentAttribute?.lazyBlockID {
          published[id, default: []].append(anchoredLayout)
        }
      }
      return published
    }

    private func makeContent() -> Content {
      isContentMade = true

      let onScreen = published.keys.compactMap { document.indexByID[$0] }.sorted()
      learnSelectableKinds(onScreen: onScreen)

      var content = Content()
      content.layouts.reserveCapacity(document.blocks.count)
      content.firstLayout.reserveCapacity(document.blocks.count + 1)

      for block in document.blocks {
        content.firstLayout.append(content.layouts.count)

        if let published = published[block.id] {
          let layouts = liveLayouts(for: published, replacing: builtLayouts[block.id] ?? [])
          builtLayouts[block.id] = layouts

          for (anchoredLayout, layout) in zip(published, layouts) {
            content.indexByLayout[LayoutHashKey(anchoredLayout.layout)] = content.layouts.count
            content.layouts.append(layout)
          }
        } else if let layouts = builtLayouts[block.id] {
          content.layouts += layouts.map { OffscreenTextLayout($0) }
        } else {
          for fragment in document.fragments(at: block.index)
          where selectableKinds.contains(fragment.kind) {
            content.layouts.append(OffscreenTextLayout(fragment))
          }
        }
      }

      content.firstLayout.append(content.layouts.count)
      placeOffscreenLayouts(in: content, onScreen: onScreen)
      return content
    }

    // A layout that hasn't changed keeps what it has materialized
    private func liveLayouts(
      for published: [Text.LayoutKey.AnchoredLayout], replacing layouts: [LiveTextLayout]
    ) -> [LiveTextLayout] {
      published.enumerated().map { index, anchoredLayout in
        let origin = geometry[anchoredLayout.origin]
        if layouts.indices.contains(index), layouts[index].base == anchoredLayout.layout {
          layouts[index].origin = origin
          return layouts[index]
        }
        return LiveTextLayout(base: anchoredLayout.layout, origin: origin)
      }
    }

    // A code block or a table right between two blocks that published a layout is on screen as well,
    // so it only has no layouts when its style gives it a selection of its own
    private func learnSelectableKinds(onScreen: [Int]) {
      guard let first = onScreen.first, let last = onScreen.last else { return }

      for index in first...last {
        let kind: LazyBlockFragment.Kind
        switch document.blocks[index].intent?.kind {
        case .codeBlock(let languageHint) where languageHint?.lowercased() != "math":
          kind = .code
        case .table:
          kind = .table
        default:
          continue
        }

        func isPublished(_ index: Int) -> Bool { published[document.blocks[index].id] != nil }
        if isPublished(index) {
          selectableKinds.insert(kind)
        } else if isPublished(index - 1), isPublished(index + 1) {
          selectableKinds.remove(kind)
        }
      }
    }

    private func placeOffscreenLayouts(in content: Content, onScreen: [Int]) {
      guard let first = onScreen.first, let last = onScreen.last else { return }

      // An estimate that is good enough to scroll in the right direction
      let blockHeight: CGFloat = 40
      let firstOrigin = content.layouts[content.firstLayout[first]].frame.origin
      let maxY =
        content.layouts[content.firstLayout[last]..<content.firstLayout[last + 1]]
        .map(\.frame.maxY).max() ?? firstOrigin.y

      for block in document.blocks.indices {
        for index in content.firstLayout[block]..<content.firstLayout[block + 1] {
          guard let layout = content.layouts[index] as? OffscreenTextLayout else { continue }
          let y =
            block < first
            ? firstOrigin.y - CGFloat(first - block) * blockHeight
            : maxY + CGFloat(max(block - last, 1)) * blockHeight - blockHeight / 2
          layout.origin = CGPoint(x: firstOrigin.x, y: y)
        }
      }
    }
  }

  /// A layout of a block that isn't on screen.
  private final class OffscreenTextLayout: TextLayout {
    let base: any TextLayout
    var origin = CGPoint.zero
    let bounds = CGRect.null

    var attributedString: NSAttributedString { base.attributedString }
    var lines: [any TextLine] { base.lines }

    init(_ base: any TextLayout) {
      self.base = base
    }
  }

  extension TextLayout {
    /// Whether positions in `other` are positions in this layout.
    fileprivate func isSameLayout(as other: any TextLayout) -> Bool {
      func identity(_ layout: any TextLayout) -> AnyObject {
        ((layout as? OffscreenTextLayout)?.base ?? layout) as AnyObject
      }
      return identity(self) === identity(other)
    }
  }
#endif
