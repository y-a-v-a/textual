import SwiftUI

/// Controls when ``StructuredText`` builds the blocks of a document.
///
/// You can set the mode using the ``TextualNamespace/blockLayoutMode(_:)`` modifier. The default is
/// ``BlockLayoutMode/eager``.
public enum BlockLayoutMode: Hashable, Sendable {
  /// Builds and lays out every block at once.
  ///
  /// The view knows its exact size right away and is as wide as its content. This is the right
  /// choice for short content, such as a message, for rows in a `List`, and for anything that is
  /// rendered offscreen.
  case eager

  /// Builds each block when it is about to scroll into view.
  ///
  /// The time to show or change a document then depends on what is on screen rather than on its
  /// length. Use this mode for long documents, directly inside a vertical `ScrollView`:
  ///
  /// ```swift
  /// ScrollView {
  ///   StructuredText(markdown: document)
  ///     .textual.blockLayoutMode(.lazy)
  ///     .padding()
  /// }
  /// ```
  ///
  /// The view differs from an eager one in a few ways:
  ///
  /// - It takes all of the width it is offered, like a `LazyVStack`.
  /// - Its height is an estimate until every block has been on screen.
  /// - The blocks of a list item, a block quote, or a table are built together.
  ///
  /// Text selection, copying, and scrolling to a heading with `ScrollViewReader` include the blocks
  /// that haven't been built yet.
  ///
  /// Use ``StructuredText/scrollTargets(in:)`` to scroll to any other block, such as one with a
  /// search match. Don't scroll to a fraction of the height, because it is an estimate.
  case lazy
}

extension EnvironmentValues {
  @usableFromInline
  @Entry var blockLayoutMode = BlockLayoutMode.eager
}
