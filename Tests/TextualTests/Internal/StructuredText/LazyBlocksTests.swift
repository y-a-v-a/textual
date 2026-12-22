import Foundation
import Testing

@testable import Textual

struct LazyBlocksTests {
  private func blocks(_ markdown: String) throws -> [LazyBlock] {
    LazyBlocks(try AttributedString(markdown: markdown)).blocks
  }

  @MainActor @Test func scrollTargetsCoverTheText() throws {
    let list = (1...30).map { "- Item \($0)" }.joined(separator: "\n")
    let content = try AttributedStringMarkdownParser(baseURL: nil)
      .attributedString(for: "Intro\n\n# One\n\nText\n\n" + list + "\n\n# One\n\n> Quote")
    let targets = StructuredText.scrollTargets(in: content)

    #expect(targets.first?.range.lowerBound == content.startIndex)
    #expect(targets.last?.range.upperBound == content.endIndex)
    #expect(
      zip(targets, targets.dropFirst()).allSatisfy { $0.range.upperBound == $1.range.lowerBound })
    #expect(Set(targets.map(\.id)).count == targets.count)
    #expect(targets.contains { $0.id == "one" })
  }

  @Test func headingsAreIdentifiedByTheirSlug() throws {
    let blocks = try blocks("# Getting Started\n\nText\n\n## Getting Started\n\nMore text")

    #expect(blocks[0].id == "getting-started")
    #expect(blocks.filter { $0.id == "getting-started" }.count == 1)
  }

  @Test func identifiersAreUnique() throws {
    let list = (1...30).map { "\($0). Item" }.joined(separator: "\n")
    let blocks = try blocks(
      "Text\n\n# A\n\n# A\n\n# A\n\nText\n\nText\n\n# !\n\n# ?\n\n\(list)\n\n- a\n\n# A 1\n\n---")

    #expect(Set(blocks.map(\.id)).count == blocks.count)
    #expect(blocks.map(\.index) == Array(blocks.indices))
  }

  @Test func editingASectionKeepsTheIdentityOfTheOthers() throws {
    let before = try blocks("# A\n\nOne\n\n# B\n\nTwo\n\n- Three")
    let after = try blocks("# A\n\nOne\n\nInserted\n\n# B\n\nTwo\n\n- Three")

    #expect(before.suffix(3).map(\.id) == after.suffix(3).map(\.id))
  }

  @Test func longListsAreCutIntoSegments() throws {
    let markdown = (1...20).map { "\($0). Item \($0)" }.joined(separator: "\n")
    let blocks = try blocks(markdown)

    #expect(blocks.count == 4)
    #expect(blocks.map { String($0.content.characters) }.joined().contains("Item 20"))
    #expect(blocks.map { $0.listSegment?.isFirst } == [true, false, false, false])
    #expect(blocks.allSatisfy { $0.listSegment?.lastOrdinal == 20 })
  }

  @Test func shortListsAreKeptWhole() throws {
    #expect(try blocks("- a\n- b\n- c").count == 1)
  }
}
