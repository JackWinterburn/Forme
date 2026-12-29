#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct TableCellTests {
    typealias Area = BlockTable.Area

    private func open(_ table: BlockTable) throws -> (Typist, TableBlockView) {
        let typist = Typist([Block(.paragraph, "a"), .table(table), Block(.paragraph, "b")])
        typist.window.makeKeyAndVisible()
        typist.view.layoutIfNeeded()
        let view = try #require(typist.view.embedViews.values.compactMap { $0.view as? TableBlockView }.first)
        view.layoutIfNeeded()
        return (typist, view)
    }

    private func named(_ rows: Int, _ columns: Int) -> BlockTable { BlockTable((0..<rows).map { row in (0..<columns).map { RichText("\(row)\($0)") } }) }
    private func table(_ typist: Typist) -> BlockTable { typist.editor.document.blocks[1].table! }
    private func place(_ typist: Typist) -> [Int]? { (typist.view.field as? TableCell).map { [$0.row, $0.column] } }

    // MARK: Layout

    @Test func columnsKeepTheWidthsTheyAreGiven() {
        let theme = BlockTheme(), scale = TableLayout.scale(theme)
        var table = named(2, 3)
        table.setWidth(200, column: 0)
        for width in [340.0, 700] {
            let layout = TableLayout.of(table, width: width, theme)
            #expect(abs(layout.widths[0] - 200 * scale) < 0.01, "as wide on a phone, where the words are as big")
            #expect(layout.widths[1] == layout.widths[2] && abs(layout.size.width - max(width, 200 * scale + layout.widths[1] * 2)) < 0.01, "the rest share what's left")
        }
        for column in 0..<3 { table.setWidth(100, column: column) }
        #expect(abs(TableLayout.of(table, width: 700, theme).size.width - 300 * scale) < 0.01)
        // Fitted, it's never wider than the page nor narrower.
        table.fitsWidth = true
        table.setWidth(200, column: 1)
        for width in [120.0, 340, 700] {
            let layout = TableLayout.of(table, width: width, theme)
            #expect(abs(layout.size.width - width) < 0.01 && abs(layout.widths[1] - width / 2) < 0.01)
        }
        // Wide columns don't squeeze the others until their words break.
        var some = named(2, 4)
        some.fitsWidth = true
        some.setWidth(600, column: 3)
        let shared = TableLayout.of(some, width: 700, theme)
        #expect(shared.widths[0] >= 56 && abs(shared.size.width - 700) < 0.01)
        var many = BlockTable([Array(repeating: "several words here to see", count: 8)])
        many.fitsWidth = true
        #expect(abs(TableLayout.of(many, width: 400, theme).size.width - 400) < 0.01)
    }

    @Test func joinedCellsHaveRoomForTheirWords() {
        let theme = BlockTheme()
        var table = BlockTable([["a", "b", "c"], ["d", "e", "f"], ["g", "h", "i"]])
        let before = TableLayout.of(table, width: 600, theme)
        table[0, 0] = RichText(String(repeating: "a good many words ", count: 20))
        table.merge(Area(rows: 0..<2, columns: 0..<2))
        let layout = TableLayout.of(table, width: 600, theme)
        #expect(layout.frame(1, 1) == layout.frame(0, 0) && abs(layout.frame(0, 0).width - layout.widths[0] - layout.widths[1]) < 0.01)
        #expect(layout.heights[0] == before.heights[0] && layout.heights[1] > before.heights[1], "the last row gives what it needs")
        let words = TableLayout.text(table[0, 0], isHeader: true, theme).boundingRect(with: CGSize(width: layout.frame(0, 0).width - 20, height: 9999), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        #expect(layout.frame(0, 0).height >= words.height + 16)
        #expect(layout.cuts == [layout.tops[2]], "a page never ends in the middle of one")
    }

    // MARK: Commands

    @Test func movingRowsAndColumnsTakesTheCaretAlong() throws {
        let (typist, view) = try open(named(3, 3))
        view.focus(1, 1)
        typist.editor.run(.table(.moveRowUp))
        #expect(place(typist) == [0, 1] && table(typist).rows.map { $0[0] } == ["10", "00", "20"])
        #expect(typist.editor.state.table?.canMoveUp == false && typist.editor.state.table?.canMoveDown == true)
        typist.editor.run(.table(.moveColumnRight))
        #expect(place(typist) == [0, 2] && table(typist).rows[0] == ["10", "12", "11"])
        typist.editor.run(.table(.moveColumnRight))
        #expect(place(typist) == [0, 2])
        typist.editor.run(.undo); typist.editor.run(.undo)
        #expect(table(typist) == named(3, 3))
    }

    @Test func coloursAndHeaders() throws {
        let (typist, view) = try open(named(3, 3))
        view.focus(1, 1)
        typist.editor.run(.table(.background(.blue, .rows))); typist.editor.run(.table(.color(.red, .cells))); typist.editor.run(.table(.background(.pink, .columns)))
        var table = table(typist)
        #expect(table.background(1, 0) == .blue && table.background(1, 1) == .pink && table.background(2, 1) == .pink && table.color(1, 1) == .red && table.color(1, 0) == nil)
        #expect(typist.editor.state.table?.color == .red && typist.editor.state.table?.background == .pink)
        #expect(view.cells[1][1].textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor != UIColor.label)
        // Typing carries on in the same colour, which isn't written down as the words' own.
        view.cells[1][1].insertText("x")
        table = self.table(typist)
        #expect(table[1, 1] == "11x")
        typist.editor.run(.table(.headerColumn))
        #expect(typist.editor.state.table?.hasHeaderColumn == true && self.table(typist).hasHeaderColumn)
        #expect((view.cells[2][0].textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        typist.editor.run(.table(.background(nil, .cells)))
        #expect(self.table(typist).background(1, 1) == nil)
        typist.check()
    }

    @Test func aHighlightTakesTheBackgroundsPlace() throws {
        let (typist, view) = try open(named(2, 2))
        view.focus(1, 1)
        let cell = try #require(typist.view.field as? TableCell)
        cell.selectAll(nil)
        _ = cell.run(.color(.background(.blue)))
        #expect(table(typist)[1, 1].runs[0].styles == [.background(.blue)])
        _ = cell.run(.style(.highlight))
        #expect(table(typist)[1, 1].runs[0].styles == [.highlight])
        _ = cell.run(.color(.background(.red)))
        #expect(table(typist)[1, 1].runs[0].styles == [.background(.red)])
    }

    @Test func theMenuStaysShort() {
        func count(_ groups: [[TableCommand.Item]]) -> Int { groups.flatMap(\.self).count }
        var state = TableState()
        #expect(count(TableCommand.menu(state)) == 6)
        (state.rows, state.canMerge) = (2, true)
        let text = "\(TableCommand.menu(state))"
        #expect(text.contains("Delete 2 rows") && text.contains("Merge cells") && !text.contains("Unmerge"))
    }

    @Test func draggingAColumnsEdge() throws {
        let (typist, view) = try open(named(2, 3))
        let scale = TableLayout.scale(view.theme), before = view.layout.widths
        let edge = view.edges[0]
        edge.begin()
        for step in 1...50 { edge.move(by: CGFloat(step)) }
        edge.end(keeping: true)
        let widths = table(typist).widths
        #expect(widths[1] == nil && widths[2] == nil && abs(widths[0]! - Double((before[0] + 50) / scale)) < 1)
        typist.editor.run(.undo)
        #expect(table(typist).widths == [nil, nil, nil] && !typist.view.history.canUndo)
        typist.editor.run(.redo)
        view.edges[0].reset()
        #expect(table(typist).widths == [nil, nil, nil])
        // Fitted to the page, one side gives what the other gains.
        view.focus(0, 0)
        typist.editor.run(.table(.fitWidth))
        typist.view.layoutIfNeeded(); view.layoutIfNeeded()
        edge.begin(); edge.move(by: 60); edge.end(keeping: true)
        typist.view.layoutIfNeeded(); view.layoutIfNeeded()
        let after = view.layout.widths
        #expect(abs(after[0] - before[0] - 60) < 2 && abs(after[1] - before[1] + 60) < 2 && abs(after[2] - before[2]) < 2 && table(typist).widths[2] != nil)
        edge.begin(); edge.move(by: -5000); edge.end(keeping: false)
        #expect(view.edges[2].isHidden)
        typist.check()
    }

    // MARK: Several cells

    @Test func choosingWithTheKeyboard() throws {
        let (typist, view) = try open(named(3, 3))
        view.focus(0, 0)
        let cell = view.cells[0][0]
        #expect(cell.keyCommands?.contains { $0.input == UIKeyCommand.inputRightArrow && $0.modifierFlags == .shift } == true)
        view.extend(down: 0, along: 1, from: cell); view.extend(down: 1, along: 0, from: cell)
        #expect(view.chosenArea == Area(rows: 0..<2, columns: 0..<2) && typist.editor.state.table?.canMerge == true && !view.frameOfChosen.isHidden)
        view.extend(down: -1, along: 0, from: cell); view.extend(down: 0, along: -1, from: cell)
        #expect(view.chosen == nil && view.frameOfChosen.isHidden, "back to where it began")
        view.extend(down: -1, along: 0, from: cell)
        #expect(view.chosen == nil)
        view.extend(down: 1, along: 0, from: cell); view.extend(down: 1, along: 0, from: cell)
        typist.editor.run(.style(.bold))
        #expect(table(typist).rows.allSatisfy { $0[0].runs[0].styles == [.bold] && $0[1].runs[0].styles.isEmpty })
        typist.editor.run(.table(.background(.green, .cells)))
        #expect(view.chosen != nil && table(typist).background(2, 0) == .green)
        cell.deleteBackward()
        #expect(table(typist).rows.map { $0[0] } == ["", "", ""])
        typist.editor.run(.undo)
        // Going to another cell lets go of them.
        view.extend(down: 1, along: 0, from: cell)
        view.focus(2, 2)
        #expect(view.chosen == nil)
        view.focus(0, 0)
        view.extend(down: 1, along: 0, from: cell)
        typist.editor.run(.table(.deleteRow))
        #expect(table(typist).rows.count == 1)
        typist.check()
    }

    @Test func mergingAndMovingThroughMergedCells() async throws {
        let (typist, view) = try open(named(3, 3))
        view.focus(0, 1)
        view.extend(down: 0, along: 1, from: view.cells[0][1]); view.extend(down: 1, along: 0, from: view.cells[0][1])
        typist.editor.run(.table(.merge))
        var table = table(typist)
        #expect(table.merges == [Area(rows: 0..<2, columns: 1..<3)] && table[0, 1] == "01\n02\n11\n12" && table[1, 2].isEmpty)
        #expect(place(typist) == [0, 1] && view.chosen == nil && view.cells[1][2].isHidden && view.cells[1][1].isHidden && !view.cells[0][1].isHidden)
        #expect(typist.editor.state.table?.canUnmerge == true && typist.editor.state.table?.canMerge == false)
        #expect(view.cells[0][1].frame == view.layout.frame(0, 1) && view.cells[0][1].accessibilityLabel?.contains("2 by 2") == true)
        // Tab, back and down all pass over what can't be seen.
        view.step(1, from: view.cells[0][1])
        #expect(place(typist) == [1, 0])
        view.step(1, from: view.cells[1][0])
        #expect(place(typist) == [2, 0])
        view.step(-1, from: view.cells[2][0])
        #expect(place(typist) == [1, 0])
        view.focus(1, 2)
        #expect(place(typist) == [0, 1])
        view.goDown(from: view.cells[0][1])
        #expect(place(typist) == [2, 1])
        // Choosing part of one takes in all of it.
        view.focus(1, 0)
        view.extend(down: 0, along: 1, from: view.cells[1][0])
        #expect(view.chosenArea == Area(rows: 0..<2, columns: 0..<3))
        view.focus(0, 1)
        typist.editor.run(.table(.addRowBelow))
        #expect(place(typist) == [2, 1] && self.table(typist).merges == [Area(rows: 0..<2, columns: 1..<3)])
        view.focus(0, 0)
        typist.editor.run(.table(.addRowBelow))
        #expect(self.table(typist).merges == [Area(rows: 0..<3, columns: 1..<3)])
        view.focus(0, 1)
        typist.editor.run(.table(.unmerge))
        table = self.table(typist)
        #expect(table.merges.isEmpty && table[0, 1] == "01\n02\n11\n12" && !view.cells[1][2].isHidden)
        for _ in 0..<4 { typist.editor.run(.undo) }
        #expect(self.table(typist) == named(3, 3))
        #expect(view.cells.allSatisfy { $0.allSatisfy { !$0.isHidden } })
        typist.check()
    }

    @Test func copyingAndPastingSeveral() throws {
        var start = named(3, 3)
        start.setBackground(.blue, Area(row: 0, column: 0))
        let (typist, view) = try open(start)
        view.focus(2, 2)
        view.cells[2][2].take([.table(start.part(Area(rows: 0..<2, columns: 0..<2)))], or: nil)
        let table = table(typist)
        #expect(table.rows.count == 4 && table.columnCount == 4 && table[2, 2] == "00" && table[3, 3] == "11" && table.background(2, 2) == .blue)
    }

    @Test func mergedTablesArePrinted() throws {
        var table = named(3, 3)
        table[0, 0] = "Across the top"
        table.merge(Area(rows: 0..<1, columns: 0..<3)); table.setBackground(.yellow, Area(row: 1, column: 1)); table.setColor(.red, Area(row: 1, column: 1))
        let pdf = try #require(PDFDocument(data: BlockRenderer(BlockDocument([.table(table)]), width: 451) { _ in nil }.pdf(title: "Test")))
        #expect(pdf.page(at: 0)?.string?.contains("Across the top") == true && pdf.page(at: 0)?.string?.contains("22") == true)
    }
}
#endif
