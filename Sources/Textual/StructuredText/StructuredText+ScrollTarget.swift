import Foundation
import SwiftUI

extension StructuredText {
  /// A block of a document that `ScrollViewReader` can scroll to.
  ///
  /// In a document with the ``BlockLayoutMode/lazy`` layout mode, the positions of blocks that
  /// haven't been on screen are estimates, so scrolling to a fraction of the document's height can
  /// miss. Scroll to the block instead, for example to show a search match:
  ///
  /// ```swift
  /// let targets = StructuredText.scrollTargets(in: attributedString)
  /// let target = targets.first { $0.range.contains(match.lowerBound) }
  /// ```
  ///
  /// SwiftUI occasionally drops a scroll to a block that doesn't exist yet, mostly when the document
  /// changes in the same update, for example to highlight the match. So scroll after the update, and
  /// once more a moment later, which does nothing when the first scroll arrived:
  ///
  /// ```swift
  /// .task(id: target?.id) {
  ///   guard let target else { return }
  ///   withAnimation { proxy.scrollTo(target.id, anchor: .center) }
  ///   try? await Task.sleep(for: .milliseconds(250))
  ///   if !Task.isCancelled { proxy.scrollTo(target.id, anchor: .center) }
  /// }
  /// ```
  public struct ScrollTarget: Identifiable, Equatable, Sendable {
    /// The identifier to pass to `ScrollViewProxy.scrollTo(_:anchor:)`.
    public let id: String

    /// The text of the block in the parsed document.
    public let range: Range<AttributedString.Index>
  }

  /// Returns the blocks that a lazy document can scroll to, in document order.
  ///
  /// The targets cover all of the text. A long list has several of them.
  ///
  /// - Parameter content: The whole document, as the ``MarkupParser`` of the view returns it.
  public static func scrollTargets(in content: AttributedString) -> [ScrollTarget] {
    LazyBlocks(content).blocks.map {
      ScrollTarget(id: $0.id, range: $0.content.startIndex..<$0.content.endIndex)
    }
  }
}
