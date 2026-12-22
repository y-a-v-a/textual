// Benchmarks for a document reader: a long, mixed document in a scroll view, with text selection
// and math enabled. They only use public API, so the same file measures any revision. Not
// assertions; they print BENCH lines, and only run when asked to. Run them optimized:
//
//   TEXTUAL_BENCH=1 swift test -c release -Xswiftc -enable-testing --no-parallel \
//     --filter ReaderBenchmarks
//
// TEXTUAL_BENCH_SECTIONS picks the document sizes, such as "25,100", and TEXTUAL_BENCH_MODE=eager
// measures the default layout mode instead of the lazy one. TEXTUAL_BENCH_FILE opens a Markdown file
// as well, next to the same lines as plain `Text`. Instruction counts (in millions) depend much less
// on what else the machine is doing than times do. To measure a revision without layout
// modes, remove the line that sets the mode.
#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing
  import Textual

  @MainActor
  struct ReaderBenchmarks {
    nonisolated static let environment = ProcessInfo.processInfo.environment
    nonisolated static let isEnabled = environment["TEXTUAL_BENCH"] == "1"
    nonisolated static let sections = (environment["TEXTUAL_BENCH_SECTIONS"] ?? "25,100,400")
      .split(separator: ",").compactMap { Int($0) }
    nonisolated static let scenarios = environment["TEXTUAL_BENCH_SCENARIOS"]
      .map { Set($0.split(separator: ",").map(String.init)) }

    @Test(.enabled(if: ReaderBenchmarks.isEnabled)) func reader() async throws {
      // Fonts, frameworks and the code highlighter load once per process
      await open(Self.document(sections: 2), label: nil)

      for sections in Self.sections {
        let document = Self.document(sections: sections)
        print("BENCH [\(sections)] document \(document.utf8.count) bytes")

        if runs("parse") { parse(sections: sections) }
        if runs("open") {
          for run in 1...3 {
            await open(
              Self.document(sections: sections, name: "open \(run)"), label: "[\(sections)] open")
          }
        }
        if runs("changes") { await changes(sections: sections) }
        if runs("scroll") {
          await scroll(
            Self.document(sections: sections, name: "scroll"), label: "[\(sections)] scroll")
        }
        if runs("floor") { await floor(document, label: "[\(sections)] plain-text-floor") }
      }

      if let path = Self.environment["TEXTUAL_BENCH_FILE"] {
        let document = try String(contentsOfFile: path, encoding: .utf8)
        for run in 1...5 {
          // New text in every section, as in `document(sections:name:)`
          let lines = document.components(separatedBy: "\n")
            .map { $0.hasPrefix("#") ? "\($0) \(run)" : $0 }
          await open(lines.joined(separator: "\n"), label: "[file] open")
        }
        await floor(document, label: "[file] plain-text-floor")
      }
    }

    private func runs(_ scenario: String) -> Bool {
      Self.scenarios?.contains(scenario) ?? true
    }

    // MARK: - Scenarios

    private func parse(sections: Int) {
      let parser = AttributedStringMarkdownParser(baseURL: nil, syntaxExtensions: [.math])
      var new = Double.infinity
      var again = Double.infinity
      for run in 1...5 {
        let document = Self.document(sections: sections, name: "parse \(run)")
        new = min(new, milliseconds { _ = try? parser.attributedString(for: document) })
        again = min(again, milliseconds { _ = try? parser.attributedString(for: document) })
      }
      report("[\(sections)] parse new", new)
      report("[\(sections)] parse again", again)
    }

    // From nothing to the first frame, and the work that follows it until the window is idle
    private func open(_ document: String, label: String?) async {
      await idle(0.3)
      let cpu = processCPU()
      let work = instructions()
      var host: ReaderHost?
      let first = milliseconds {
        host = ReaderHost(Reader(markdown: document))
        host?.frame()
      }
      await host?.settle()
      let total = processCPU() - cpu
      let totalWork = instructions() - work
      if let label {
        report("\(label) first-frame", first)
        report("\(label) cpu-until-idle", total)
        print("BENCH \(label) instructions \(Int(totalWork))M")
        print("BENCH \(label) content-height \(Int(host?.contentHeight ?? 0))pt")
      }
      host?.close()
    }

    private func changes(sections: Int) async {
      let document = Self.document(sections: sections)
      let host = ReaderHost(Reader(markdown: document))
      host.frame()
      await host.settle()

      // Saving the file after an edit halfway
      let edits = (0...4).map { step in
        document.replacing(
          "section \(sections / 2)\n", with: "section \(sections / 2), edited \(step)\n")
      }
      await change(host, label: "[\(sections)] reload-after-edit") { reader, step in
        reader.markdown = edits[step]
      }
      // Search highlights touch blocks all over the document
      await change(host, label: "[\(sections)] search-highlight") { reader, step in
        reader.markdown = document
        reader.query = ["the", "fox", "quick", "dog"][step % 4]
      }
      await change(host, label: "[\(sections)] resize") { reader, step in
        reader.width = 700 - CGFloat(step) * 12
      }
      await change(host, label: "[\(sections)] font-size") { reader, step in
        reader.fontSize = 16 + CGFloat(step)
      }
      host.close()
    }

    private func change(
      _ host: ReaderHost, label: String, _ apply: (inout Reader, Int) -> Void
    ) async {
      var frames: [Double] = []
      var totals: [Double] = []
      var work: [Double] = []
      for step in 1...4 {
        await idle(0.1)
        let cpu = processCPU()
        let before = instructions()
        frames.append(
          milliseconds {
            apply(&host.reader, step)
            host.frame()
          })
        await host.settle()
        totals.append(processCPU() - cpu)
        work.append(instructions() - before)
      }
      report("\(label) first-frame", frames.sorted()[1])
      report("\(label) cpu-until-idle", totals.sorted()[1])
      print("BENCH \(label) instructions \(Int(work.sorted()[1]))M")
    }

    // Scrolls through the whole document, a third of a screen per frame
    private func scroll(_ document: String, label: String) async {
      let host = ReaderHost(Reader(markdown: document))
      host.frame()
      await host.settle()

      var frames: [Double] = []
      let work = instructions()
      for step in 0..<240 {
        frames.append(
          milliseconds {
            host.scroll(to: CGFloat(step) * 260)
            host.frame()
          })
        await idle(0.004)
      }
      print("BENCH \(label) instructions \(Int(instructions() - work))M")
      frames.sort()
      report("\(label) frame-median", frames[frames.count / 2])
      report("\(label) frame-p95", frames[frames.count * 95 / 100])
      report("\(label) frame-max", frames[frames.count - 1])
      host.close()
    }

    // One unstyled `Text` per line of the document: about the least SwiftUI can do for it
    private func floor(_ document: String, label: String) async {
      let lines = document.split(separator: "\n").filter { $0 != "```" && !$0.hasPrefix("| ---") }
        .map(String.init)
      for _ in 0..<3 {
        await idle(0.3)
        let cpu = processCPU()
        var window: NSWindow?
        let first = milliseconds {
          let view = NSHostingView(
            rootView: ScrollView {
              VStack(alignment: .leading) {
                ForEach(lines.indices, id: \.self) { Text(lines[$0]) }
              }
            }
            .frame(width: 700, height: 800))
          window = makeWindow(view)
          view.layoutSubtreeIfNeeded()
          window?.displayIfNeeded()
        }
        await idle(0.5)
        report("\(label) first-frame", first)
        report("\(label) cpu-until-idle", processCPU() - cpu)
        window?.close()
      }
    }

    // MARK: - Document

    /// The mixed document of Twain's benchmarks: headings, prose, task lists, tables, code, quotes.
    ///
    /// The parser keeps sections it has seen before. A `name` of its own gives a document different
    /// text in every section, so that opening it measures a document that's really new.
    static func document(sections: Int, name: String = "the benchmark") -> String {
      var out = ""
      for section in 0..<sections {
        out += "## Section \(section) of \(name)\n\n"
        out +=
          "The quick brown fox jumps over the lazy dog, and **the** dog does *not* mind at all. "
        out +=
          "See [the link](https://example.com/\(section)) or `the code` for more — naïve café 👍.\n\n"
        out += "- [x] the first task of section \(section)\n- [ ] the second task\n"
        out += "- a plain item with the word the\n\n"
        out +=
          "| Name | Value |\n| --- | --- |\n| the row \(section) | one |\n| another | the two |\n\n"
        out += "```swift\nlet the = \(section)\nprint(the)\nfunc f() { return }\n```\n\n"
        out += "> A quote that mentions the fox again.\n\n"
      }
      return out
    }
  }

  // MARK: - Measuring

  private func milliseconds(_ body: () -> Void) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
  }

  /// The instructions that this process has executed, in millions.
  private func instructions() -> Double {
    var usage = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &usage) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
      }
    }
    return Double(usage.ri_instructions) / 1e6
  }

  private func processCPU() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6
  }

  private func report(_ label: String, _ milliseconds: Double) {
    print("BENCH \(label) \(String(format: "%.2f", milliseconds))ms")
  }

  // Pumping the run loop alone doesn't run main-actor tasks, so this also yields to them
  @MainActor private func idle(_ seconds: TimeInterval) async {
    let deadline = Date(timeIntervalSinceNow: seconds)
    repeat {
      pump(0.004)
      await Task.yield()
    } while Date() < deadline
  }

  private func pump(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
  }

  @MainActor private func makeWindow(_ view: NSView) -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 800), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    return window
  }

  @MainActor private final class ReaderHost {
    private let window: NSWindow
    private let view: NSHostingView<Reader>
    var reader: Reader {
      didSet { view.rootView = reader }
    }

    init(_ reader: Reader) {
      self.reader = reader
      view = NSHostingView(rootView: reader)
      window = makeWindow(view)
    }

    func frame() {
      view.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }

    // Until a tenth of a second passes with next to nothing to do
    func settle() async {
      var quiet = 0
      while quiet < 5 {
        let cpu = processCPU()
        await idle(0.02)
        view.layoutSubtreeIfNeeded()
        quiet = processCPU() - cpu < 4 ? quiet + 1 : 0
      }
    }

    var contentHeight: CGFloat { scrollView?.documentView?.frame.height ?? 0 }

    func scroll(to y: CGFloat) {
      guard let scrollView else { return }
      let limit = max(contentHeight - scrollView.contentSize.height, 0)
      scrollView.contentView.scroll(
        to: CGPoint(x: 0, y: limit > 0 ? y.truncatingRemainder(dividingBy: limit) : 0))
      scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // The document's scroll view, not one of a code block's
    private var scrollView: NSScrollView? {
      var queue: [NSView] = [view]
      while !queue.isEmpty {
        let next = queue.removeFirst()
        if let scrollView = next as? NSScrollView { return scrollView }
        queue += next.subviews
      }
      return nil
    }

    func close() {
      window.contentView = nil
      window.close()
    }
  }

  private struct Reader: View {
    var markdown: String
    var query: String?
    var width: CGFloat = 700
    var fontSize: CGFloat = 16

    var body: some View {
      ScrollView {
        // The change of markup is what makes `StructuredText` parse again
        StructuredText(
          query.map { markdown + "\u{0}" + $0 } ?? markdown, parser: ReaderParser(query: query)
        )
        .font(.system(size: fontSize))
        .modifier(ReaderSelection())
        .textual.blockLayoutMode(
          ReaderBenchmarks.environment["TEXTUAL_BENCH_MODE"] == "eager" ? .eager : .lazy
        )
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textual.structuredTextStyle(.gitHub)
      }
      .frame(width: width, height: 800)
    }
  }

  private struct ReaderSelection: ViewModifier {
    func body(content: Content) -> some View {
      if ReaderBenchmarks.environment["TEXTUAL_BENCH_SELECTION"] == "off" {
        content
      } else {
        content.textual.textSelection(.enabled)
      }
    }
  }

  private struct ReaderParser: MarkupParser {
    var query: String?

    func attributedString(for input: String) throws -> AttributedString {
      let source = input.utf8.firstIndex(of: 0).map { String(input[..<$0]) } ?? input
      var output = try AttributedStringMarkdownParser(baseURL: nil, syntaxExtensions: [.math])
        .attributedString(for: source)
      guard let query else { return output }

      let text = String(output.characters)
      var ranges: [Range<AttributedString.Index>] = []
      var start = text.startIndex
      var index = output.startIndex
      while let match = text.range(of: query, range: start..<text.endIndex) {
        let lower = output.index(
          index, offsetByCharacters: text.distance(from: start, to: match.lowerBound))
        let upper = output.index(lower, offsetByCharacters: query.count)
        ranges.append(lower..<upper)
        (start, index) = (match.upperBound, upper)
      }
      for range in ranges { output[range].swiftUI.backgroundColor = .yellow }
      return output
    }
  }
#endif
