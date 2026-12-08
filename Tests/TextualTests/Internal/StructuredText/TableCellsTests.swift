import Foundation
import Testing

@testable import Textual

struct TableCellsTests {
  @Test func emptyFirstCellKeepsItsColumn() throws {
    let rows = try Self.rows(
      """
      | | B1 | C1 |
      |---|---|---|
      | A2 | B2 | C2 |
      """
    )

    #expect(rows == [["", "B1", "C1"], ["A2", "B2", "C2"]])
  }

  @Test func emptyCellsAnywhereKeepTheirColumn() throws {
    let rows = try Self.rows(
      """
      | A1 | | C1 |
      |---|---|---|
      | | | C2 |
      | A3 | B3 | |
      | A4 | | |
      """
    )

    #expect(
      rows == [
        ["A1", "", "C1"],
        ["", "", "C2"],
        ["A3", "B3", ""],
        ["A4", "", ""],
      ]
    )
  }

  @Test func emptyRowsKeepTheirPlace() throws {
    let rows = try Self.rows(
      """
      | | | |
      |---|---|---|
      | A2 | B2 | C2 |
      | | | |
      | A4 | B4 | C4 |
      """
    )

    #expect(
      rows == [
        ["", "", ""],
        ["A2", "B2", "C2"],
        ["", "", ""],
        ["A4", "B4", "C4"],
      ]
    )
  }

  @Test func unchangedCellsAreReused() throws {
    let cells = StructuredText.TableCells()

    let first = try Self.rows("| | B1 |\n|---|---|\n| A2 | B2 |", cells: cells)
    let second = try Self.rows("| | B1 |\n|---|---|\n| A2 | changed |", cells: cells)

    #expect(first == [["", "B1"], ["A2", "B2"]])
    #expect(second == [["", "B1"], ["A2", "changed"]])
  }

  private static func rows(
    _ markdown: String,
    cells: StructuredText.TableCells = .init()
  ) throws -> [[String]] {
    let attributedString = try AttributedString(
      markdown: markdown,
      options: .init(interpretedSyntax: .full)
    )
    let table = try #require(attributedString.blockRuns().first)

    return cells(attributedString[table.range], intent: table.intent).map { row in
      row.map { String($0.text.characters) }
    }
  }
}
