# Textual
[![CI](https://github.com/gonzalezreal/textual/workflows/CI/badge.svg)](https://github.com/gonzalezreal/textual/actions?query=workflow%3ACI)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fgonzalezreal%2Ftextual%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/gonzalezreal/textual)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fgonzalezreal%2Ftextual%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/gonzalezreal/textual)

Render and customize rich attributed text in SwiftUI.

- [About this fork](#about-this-fork)
- [Overview](#overview)
- [Getting Started](#getting-started)
- [Demos](#demos)
- [Documentation](#documentation)
- [Installation](#installation)
- [License](#license)

## About this fork

This repository is a fork of [gonzalezreal/textual](https://github.com/gonzalezreal/textual) that has
diverged significantly from upstream. It started from upstream 0.5.0 and has since grown by close to
5,000 lines across about 90 files, so it is no longer a thin patch set on top of the original.

Treat it as a moving fork:

- **No releases.** The fork publishes no tags of its own and `main` moves as work lands. Pin a
  commit rather than following the branch if you need a stable build (see
  [Installation](#installation)).
- **Upstream is merged selectively.** Upstream releases and open pull requests are reviewed as they
  appear. Fixes are merged and adapted where they overlap with the fork's own changes; larger
  features are left out until upstream settles on them. The last review covered upstream 0.5.0 and
  the pull requests open in December 2026.
- **The API can drift.** Fork-only APIs, such as task lists and `TextRunEffect`, may change between commits, and
  code written against this fork will not always build against upstream, or the other way around.

The divergence lies in five areas:

- **New features** — GitHub-flavored Markdown task lists rendered as checkboxes with customizable
  markers, custom text run effects drawn behind or in front of the glyphs through the `TextRunEffect`
  protocol, and a synchronous syntax highlighting mode for offscreen rendering such as `ImageRenderer`
  or PDF export.
- **Streaming performance** — a series of optimizations for re-rendering markup that streams in
  incrementally: memoized block decomposition and inline feature scans, throttled re-parsing of
  streamed markup changes, a token cache shared by both code tokenizers, adopting new layout origins
  instead of rebuilding the layout collection, dictionary-based layout index lookups, and hashing
  images by their first frame's identity. Renderer benchmarks with before/after results live in
  [`TEXTUAL_PERF.md`](./TEXTUAL_PERF.md). Its streaming figures overstate the gain: the benchmark
  never gives throttled updates a chance to run, so it largely times an empty document.
- **Long documents** — an opt-in lazy mode that builds blocks as they scroll into view, with text
  selection and copying that still cover the whole document (see [Long Documents](#long-documents)),
  and a Markdown parser that works on sections concurrently and reuses the ones that didn't change.
  In a reader app, a new 47 KB document opens 16 times faster than before, and a 188 KB one 44 times.
  The [measurements](./TEXTUAL_PERF.md#long-documents-2026-12-19-perffaster-rendering) also list what
  improves less, such as short documents.
- **Fixes** — list item spacing reacts to environment changes, escaped task list markers stay
  literal instead of turning into checkboxes, text selection lets go of the previous layout
  when the content becomes empty, and copying part of a list item, quote, or table cell copies
  only the selected text, without the list marker or number in front of it. Math expressions reach
  the typesetter as written, so `\,`, `\{`, `a*b*c`, and multi-line `$$` blocks survive Markdown
  parsing, while prose like "$5 and $10" stays text. Math rendering comes from a
  [fork of swiftui-math](https://github.com/y-a-v-a/swiftui-math) that fixes scripted letters such
  as `$r^2$`, including in PDF output.
- **Open upstream pull requests** — fixes still under review upstream, merged here and adapted to
  the fork where they overlap with it: content that is there on the first layout pass, so `List`
  rows keep their height and `ImageRenderer` draws text
  ([#84](https://github.com/gonzalezreal/textual/pull/84),
  [#90](https://github.com/gonzalezreal/textual/pull/90)); crash and selection fixes
  ([#67](https://github.com/gonzalezreal/textual/pull/67),
  [#70](https://github.com/gonzalezreal/textual/pull/70),
  [#71](https://github.com/gonzalezreal/textual/pull/71),
  [#80](https://github.com/gonzalezreal/textual/pull/80),
  [#92](https://github.com/gonzalezreal/textual/pull/92),
  [#100](https://github.com/gonzalezreal/textual/pull/100),
  [#102](https://github.com/gonzalezreal/textual/pull/102), and the empty paragraph fix from
  [#88](https://github.com/gonzalezreal/textual/pull/88)); stale content after markup changes
  ([#86](https://github.com/gonzalezreal/textual/pull/86)); caller attributes kept on code blocks
  ([#83](https://github.com/gonzalezreal/textual/pull/83)); attachment accessibility labels
  ([#91](https://github.com/gonzalezreal/textual/pull/91)); an opt-in
  `.textual.softBreakMode(.lineBreak)` that keeps single newlines as line breaks
  ([#96](https://github.com/gonzalezreal/textual/pull/96)); and bold, italic, and code formatting
  kept when copying a selection on macOS
  ([#103](https://github.com/gonzalezreal/textual/pull/103)).

The rest of this README documents the fork as it stands. The badges above and the documentation link
below still point at the upstream project and do not cover the changes listed here.

## Overview

**Textual** is the spiritual successor to [MarkdownUI](https://github.com/gonzalezreal/swift-markdown-ui), reimagined
from the ground up to address the lessons learned from community feedback. While MarkdownUI focuses on Markdown
rendering, Textual is designed as a SwiftUI text rendering engine that happens to support Markdown. This shift in
perspective influenced every design decision.

Textual preserves SwiftUI's `Text` rendering pipeline so you can get performance, composability, and automatic
platform adaptations. The rendering flow transforms markup into attributed content, resolves attachments asynchronously,
applies styling through environment values, and uses SwiftUI's layout system to position everything.

### Key features

- **Specialized views** with `InlineText` for inline-formatted text and `StructuredText` for block-based documents
- **Native text selection** with proper copy-paste support
- **Markdown support** via Foundation's `AttributedString` built-in parser
- **Custom markup parser support** through the `MarkupParser` protocol
- **Inline attachments** that flow with the text, such as images and custom emoji, with optional
  VoiceOver labels for custom attachments
- **Math expressions** rendered as inline or block attachments
- **Animated image support** (GIF, APNG, WebP)
- **Syntax highlighting** with customizable themes, including a synchronous mode for offscreen rendering
- **Task lists** rendered as checkboxes, with a customizable marker
- **Custom text run effects** drawn behind or in front of the glyphs with `GraphicsContext`
- **Comprehensive styling** for headings, code blocks, tables, links, lists, and more
- **Font-relative** layout measurements that scale with text size and accessibility settings

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Examples/TextualDemo/DemoDark.gif">
  <img alt="Demo" src="./Examples/TextualDemo/DemoLight.gif" width="322" height="700">
</picture>

## Getting started

For inline content with formatting, images, and links, use `InlineText`:

```swift
InlineText(
  markdown: """
    This is a *lighthearted* but **perfectly serious** paragraph where `inline code` lives \
    happily alongside ~~a terrible idea~~ a better one, a [useful link](https://example.com), \
    and a bit of _extra emphasis_ just for style. To keep things interesting without overdoing \
    it, here’s a completely random image that adapts to the container width:

    ![Random image](https://picsum.photos/seed/textual/400/250)
    """
)
```

This creates a view that renders formatted text and flows naturally within its container. `InlineText` is a drop-in
replacement for SwiftUI's `Text` with attachment support and comprehensive styling.

You can customize `InlineText` with standard SwiftUI modifiers (like `.font()` and `.foregroundStyle()`) or use
Textual's inline styling system:

```swift
InlineText(
  markdown: "Use `git status` to check _uncommitted changes_"
)
.font(.custom("Avenir Next", size: 18))
.textual.inlineStyle(
  InlineStyle()
    .code(
      .monospaced,
      .fontScale(0.85),
      .backgroundColor(.purple),
      .foregroundColor(.white)
    )
    .emphasis(.italic, .underlineStyle(.single))
)
```

For structured content with headings, paragraphs, lists, code blocks, and tables, use `StructuredText`:

```swift
StructuredText(
  markdown: """
    ## The Problem

    > After merging PR #347, users reported that tapping "Back" from the detail view would sometimes
    > navigate to a completely random screen. One user ended up in Settings while trying to return to
    > their inbox. Another saw the onboarding flow. Creative, but not ideal.

    Here's what we knew going in:

    - The issue only appeared **after** the state restoration changes
    - It happened _inconsistently_—maybe 1 in 5 back navigations
    - The stack trace was... let's call it "unhelpful"
    """
)
```

This renders a heading, a blockquote, a paragraph, and a bulleted list with appropriate spacing and styling. Each
block can be customized independently.

### The `MarkupParser` protocol

Textual ships with Markdown support built on top of Foundation's `AttributedString` markdown parser, but you can
plug in any format that can produce strings with [`PresentationIntent`](https://developer.apple.com/documentation/foundation/presentationintent)
attributes by conforming your parser to the `MarkupParser` protocol.

The built-in Markdown parser supports syntax extensions, like custom emoji. You can define emoji with
shortcodes that will be substituted after parsing:

```swift
let emoji: Set<Emoji> = [
  Emoji(
    shortcode: "rocket",
    url: URL(string: "https://example.com/rocket.png")!
  ),
  Emoji(
    shortcode: "sparkles",
    url: URL(string: "https://example.com/sparkles.gif")!
  ),
]

InlineText(
  markdown: "Shipped the new feature :rocket: and it's working :sparkles:",
  syntaxExtensions: [.emoji(emoji)]
)
```

Math expressions are also supported when you include `.math` in `syntaxExtensions`:

```swift
StructuredText(
  markdown: "The area is $A = \\pi r^2$.",
  syntaxExtensions: [.math]
)
```

### Text Selection

You can control whether users can select text within `InlineText` or `StructuredText` views with the
`textual.textSelection(_:)` modifier:

```swift
StructuredText(
  markdown: """
    ## The Problem
    ...
    """
)
.textual.textSelection(.enabled)
```

On macOS, copying a selection into a rich text editor preserves emphasis, code formatting and table cells.

Scrollable regions like code blocks handle their own selection contexts. When you select text in a scrollable area,
any document-level selection clears automatically, and vice versa.

### Custom Text Effects

When the standard text attributes are not enough — a highlight behind a search match, a
hand-drawn underline, a cross-out — conform to `TextRunEffect` and draw the run yourself:

```swift
struct HighlightEffect: TextRunEffect {
  var color: Color

  func draw(_ run: Text.Layout.Run, in context: inout GraphicsContext) {
    context.fill(
      Path(roundedRect: run.typographicBounds.rect, cornerRadius: 3),
      with: .color(color)
    )
  }
}

InlineText(markdown: "This is **highlighted** text")
  .textual.inlineStyle(
    InlineStyle().strong(.bold, .textRunEffect(HighlightEffect(color: .yellow)))
  )
```

Textual draws a fragment in three passes: every `.behind` effect, then all of the text, then
every `.inFront` effect. Pass `placement: .inFront` for effects that belong over the glyphs:

```swift
InlineStyle().strikethrough(.textRunEffect(CrossOutEffect(color: .red), placement: .inFront))
```

To decorate ranges that do not correspond to a markup span — search results, for example — set
the attribute on the attributed string instead:

```swift
attributedString[range].textual.textRunEffect = AnyTextRunEffect(
  HighlightEffect(color: .yellow)
)
```

### Task Lists

A list item whose text starts with `[ ]`, `[x]`, or `[X]` renders as a checkbox, following
GitHub-flavored Markdown:

```swift
StructuredText(
  markdown: """
    - [x] Pick a date
    - [ ] Book the hotel
    """
)
```

Checkboxes are display only. Use the `textual.taskListMarker(_:)` modifier to change the symbols:

```swift
StructuredText(markdown: markdown)
  .textual.taskListMarker(
    .checkbox(incompleteSymbolName: "circle", completeSymbolName: "checkmark.circle.fill")
  )
```

### Long Documents

`StructuredText` builds every block of a document at once, which takes longer the longer the document
is. For a long document in a vertical `ScrollView`, build blocks as they scroll into view instead:

```swift
ScrollView {
  StructuredText(markdown: longDocument)
    .textual.blockLayoutMode(.lazy)
    .textual.textSelection(.enabled)
}
```

Text selection, copying, and scrolling to a heading with `ScrollViewReader` include the blocks that
haven't been built yet. In this mode the view takes all of the width it is offered, and its height is
an estimate until every block has been on screen. To scroll to a search match, scroll to its block,
which `StructuredText.scrollTargets(in:)` identifies, and not to a fraction of the height. Keep the default `.eager` mode for short content,
for rows in a `List`, and for offscreen rendering.

### Offscreen Rendering

`InlineText` and `StructuredText` have their content from the very first layout pass, so offscreen
renderers — `ImageRenderer`, PDF export, printing — draw the text, and rows in a self-sizing
container such as `List` measure at their final height.

Code blocks are tokenized asynchronously so that scrolling stays smooth. Offscreen renderers draw
a single frame before that work can finish, so code comes out uncolored. Switch to synchronous
highlighting for those cases:

```swift
StructuredText(markdown: markdown)
  .textual.syntaxHighlightingMode(.synchronous)
```

In this mode, code blocks are highlighted while the view body is evaluated, so the very first
drawn frame is already colored. Tokenization runs on the main actor, so keep the default
`.asynchronous` mode for content that is on screen.

### Styling

Textual provides a flexible styling system that lets you customize every aspect of structured text rendering. At the
highest level, you can apply a complete style preset with a single modifier. For finer control, you can override
individual block types or create fully custom styles.

#### Built-in Styles

Textual includes two complete style presets: `.default` and `.gitHub`. Apply them using the
`textual.structuredTextStyle(_:)` modifier:

```swift
StructuredText(
  markdown: """
    ## The Problem
    ...
    """
)
.textual.structuredTextStyle(.gitHub)
```

This single modifier configures the entire rendering stack: inline styles (code, emphasis, strong, links), block styles
(headings, paragraphs, blockquotes, code blocks, tables), and list markers.

#### Customizing Individual Elements

You can override specific aspects of a style without rebuilding everything. Each block type has its own modifier:

```swift
StructuredText(markdown: content)
  .textual.structuredTextStyle(.gitHub)
  .textual.headingStyle(
    CustomHeadingStyle()
  )
  .textual.codeBlockStyle(
    CustomCodeBlockStyle()
  )
```

Here's a practical example, a custom heading style that adds a subtle underline to H1:

```swift
struct CustomHeadingStyle: StructuredText.HeadingStyle {
  private static let fontScales: [CGFloat] = [2, 1.5, 1.25, 1, 0.875, 0.85]
  
  func makeBody(configuration: Configuration) -> some View {
    let headingLevel = min(configuration.headingLevel, 6)
    let fontScale = Self.fontScales[headingLevel - 1]
    
    VStack(alignment: .leading, spacing: 0) {
      configuration.label
        .textual.fontScale(fontScale)
        .fontWeight(.semibold)

      if headingLevel == 1 {
        Divider()
          .textual.padding(.top, .fontScaled(0.25))
      }
    }
    .textual.blockSpacing(.fontScaled(top: 1.5, bottom: 0.5))
  }
}
```

The configuration provides the rendered label and context like heading level and indentation, which you can use to
build custom layouts and apply additional styling.

#### Font-Relative Measurements

Notice the `.fontScaled()` values in the example above. Textual's font-relative measurement system ensures your layouts
scale harmoniously with text size:

```swift
.textual.padding(.fontScaled(1.0))
.textual.blockSpacing(.fontScaled(top: 0.8, bottom: 1.2))
```

These measurements adapt automatically to the current font size, dynamic type settings, and accessibility preferences.
A padding of `.fontScaled(0.5)` creates padding that is half of the current font size. As users adjust text size, your
spacing scales proportionally.

You may have noticed the `.textual` prefix on modifiers throughout these examples. Textual organizes its view modifiers
under this namespace, making them easy to discover through autocomplete while avoiding potential naming conflicts with
SwiftUI or other libraries. When you type `.textual`, you see only Textual-specific capabilities.

Many modifiers in the `.textual` namespace accept font-relative measurements through `.fontScaled()` values. Beyond
padding and spacing, you can use these measurements for frame sizes, insets, and any numeric value where scaling with
text size makes sense.

#### Complete Custom Styles

For full control, implement the `StructuredText.Style` protocol. This lets you define every aspect of rendering in one
cohesive theme:

```swift
struct CompactStyle: StructuredText.Style {
  var inlineStyle: InlineStyle {
    InlineStyle()
      .code(.monospaced, .fontScale(0.9))
      .strong(.fontWeight(.semibold))
  }

  var headingStyle: some StructuredText.HeadingStyle {
    CompactHeadingStyle()
  }

  var paragraphStyle: some StructuredText.ParagraphStyle {
    CompactParagraphStyle()
  }

  // ... other block styles

  var unorderedListMarker: StructuredText.UnorderedListMarker {
    .hierarchical(.disc, .circle, .square)
  }

  var orderedListMarker: StructuredText.OrderedListMarker {
    .decimal
  }
}

// Then apply it:
StructuredText(markdown: content)
  .textual.structuredTextStyle(CompactStyle())
```

The protocol requires implementations for all block types, list markers, and inline styles. This ensures visual
consistency across your entire document.

## Demos

This repository includes a demo app that showcases all of Textual's features, from inline formatting and custom emoji
to advanced styling and syntax highlighting. Each feature is demonstrated in focused, isolated examples that are easy
to explore and reference.

The demo lives in [`Examples/TextualDemo`](./Examples/TextualDemo) and is included in `Textual.xcworkspace` at the
repository root. Open the workspace to browse the library source and run the demo side-by-side.

## Documentation

The latest documentation for Textual is available [here](https://swiftpackageindex.com/gonzalezreal/textual/main/documentation/textual).

## Installation

You can add this fork to an Xcode project by adding it to your project as a package and choosing a
branch or commit as the dependency rule, since the fork has no version tags:

> https://github.com/y-a-v-a/textual

If you want to use the fork in a [SwiftPM](https://swift.org/package-manager/) project, add it to
your `Package.swift`. Because `main` moves, pin a commit for builds that must be reproducible:

``` swift
dependencies: [
  // Follow the fork as it moves
  .package(url: "https://github.com/y-a-v-a/textual", branch: "main"),
  // Or pin a commit
  // .package(url: "https://github.com/y-a-v-a/textual", revision: "<commit>"),
]
```

To use the upstream project instead, depend on
[gonzalezreal/textual](https://github.com/gonzalezreal/textual) with a version requirement such as
`from: "0.5.0"`. It does not include the changes listed in [About this fork](#about-this-fork).

Then add the product to any target that needs access to the library:

```swift
.product(name: "Textual", package: "textual"),
```

## License

This library is released under the MIT license. See [LICENSE](LICENSE) for details.
