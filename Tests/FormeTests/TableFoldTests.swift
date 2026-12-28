#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor struct TableEditingTests {
    private func open(_ blocks: [Block]) throws -> (Typist, TableBlockView) {
        let typist = Typist(blocks)
        typist.window.makeKeyAndVisible()
        typist.view.layoutIfNeeded()
        return (typist, try #require(typist.view.embedViews.values.compactMap { $0.view as? TableBlockView }.first))
    }

    private func type(_ text: String, in typist: Typist) async throws {
        for character in text {
            try #require(typist.view.field as? TableCell).insertText(String(character))
            if character == "\t" || character == "\n" { try await Task.sleep(for: .milliseconds(20)) }
        }
    }

    @Test func typingInCellsChangesTheDocument() async throws {
        let (typist, table) = try open([Block(.paragraph, "a"), .table(BlockTable(rows: 2, columns: 2)), Block(.paragraph, "b")])
        #expect(table.focus(0, 0))
        #expect(typist.editor.state.isInTable && typist.editor.state.isEditing)
        try await type("Name\tCost\tTea\t2", in: typist)
        #expect(typist.editor.document.blocks[1].table?.rows == [["Name", "Cost"], ["Tea", "2"]])
        // Tab from the last cell and Return from the last row both add one.
        try await type("\tMilk\n", in: typist)
        #expect(typist.editor.document.blocks[1].table?.rows.count == 4)
        #expect((typist.view.field as? TableCell)?.row == 3 && (typist.view.field as? TableCell)?.column == 0)
        typist.check()
        typist.editor.run(.undo); typist.editor.run(.undo)
        #expect(typist.editor.document.blocks[1].table?.rows == [["Name", "Cost"], ["Tea", "2"], ["", ""]])
        typist.view.layoutIfNeeded()
        #expect(table.cells.count == 3 && table.cells[1][0].content == "Tea")
        typist.editor.run(.undo); typist.editor.run(.undo)
        #expect(typist.editor.document.blocks[1].table?.rows == [["Name", "Cost"], ["Tea", ""]])
        typist.editor.run(.redo)
        #expect(typist.editor.document.blocks[1].table?.rows == [["Name", "Cost"], ["Tea", "2"]])
    }

    @Test func typingOverEverythingTakesTheTableToo() throws {
        let (typist, _) = try open([Block(.paragraph, "a"), .table(BlockTable(rows: 2, columns: 2)), Block(.paragraph, "b")])
        typist.view.selectedRange = NSRange(location: 0, length: typist.view.textStorage.length)
        typist.type("x")
        typist.view.layoutIfNeeded()
        #expect(typist.editor.document.blocks.map(\.text.plain) == ["x"])
        #expect(typist.view.embedViews.isEmpty)
        typist.check()
        typist.editor.run(.undo)
        #expect(typist.editor.document.blocks.count == 3 && typist.editor.document.blocks[1].table != nil)
    }

    @Test func rowsColumnsAndStyles() async throws {
        let (typist, table) = try open([.table(BlockTable([["a", "b"], ["c", "d"]])), Block(.paragraph, "end")])
        table.focus(0, 1)
        typist.editor.run(.table(.addColumnAfter))
        #expect((typist.view.field as? TableCell)?.column == 2)
        try await type("x", in: typist)
        typist.editor.run(.table(.addRowAbove))
        #expect(typist.editor.document.blocks[0].table?.rows == [["", "", ""], ["a", "b", "x"], ["c", "d", ""]])
        typist.editor.run(.table(.deleteRow)); typist.editor.run(.table(.deleteColumn)); typist.editor.run(.table(.header))
        #expect(typist.editor.document.blocks[0].table == BlockTable([["a", "b"], ["c", "d"]], hasHeader: false))
        table.focus(1, 0)
        let cell = try #require(typist.view.field as? TableCell)
        cell.selectedRange = NSRange(location: 0, length: 1)
        typist.editor.run(.style(.bold))
        #expect(typist.editor.document.blocks[0].table?[1, 0] == RichText([.init("c", [.bold])]) && typist.editor.state.styles == [.bold])
        typist.editor.insertLink("app://note", title: "unused")
        #expect(typist.editor.document.blocks[0].table?[1, 0].runs.first?.link == "app://note")
        cell.selectedRange = NSRange(location: 1, length: 0)
        typist.editor.run(.style(.italic))
        try await type("i", in: typist)
        #expect(typist.editor.document.blocks[0].table?[1, 0].runs.last?.styles == [.bold, .italic])
        // Choosing what to link to takes the caret away for a while.
        cell.selectedRange = NSRange(location: 2, length: 0)
        let search = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        typist.window.addSubview(search)
        #expect(search.becomeFirstResponder() && typist.view.field == nil)
        typist.editor.insertLink("app://2", title: "Other")
        #expect(typist.editor.document.blocks[0].table?[1, 0].runs.last == .init("Other", link: "app://2"))
        typist.editor.focus()
        #expect(typist.view.field === cell)
        for _ in 0..<2 { typist.editor.run(.table(.deleteRow)) }
        #expect(typist.editor.document.blocks.map(\.kind) == [.paragraph] && typist.view.isFirstResponder)
        typist.check()
    }

    @Test func insertingOneStartsInItsFirstCell() async throws {
        let typist = Typist([Block(.paragraph, "")])
        typist.window.makeKeyAndVisible()
        _ = typist.view.becomeFirstResponder()
        typist.type("/tab\n")
        #expect(typist.editor.document.blocks.map(\.kind) == [.table, .paragraph])
        for _ in 0..<20 where typist.view.field == nil { try await Task.sleep(for: .milliseconds(20)) }
        let cell = try #require(typist.view.field as? TableCell)
        #expect(cell.row == 0 && cell.column == 0)
        (cell.superview?.superview as? TableBlockView)?.leave(up: false)
        #expect(typist.view.isFirstResponder && typist.view.field == nil && typist.view.info(at: typist.view.selectedRange.location).kind == .paragraph)
    }

    @Test func pastingCellsFillsCells() throws {
        let (typist, table) = try open([.table(BlockTable([["a", "b"]])), Block(.paragraph, "end")])
        table.focus(0, 1)
        // Not by way of the clipboard, which asks for permission and waits.
        let cell = try #require(typist.view.field as? TableCell)
        cell.take([], or: "1\t2\n3\t4\n")
        #expect(typist.editor.document.blocks[0].table?.rows == [["a", "1", "2"], ["", "3", "4"]])
        cell.take([.table(BlockTable([["x"], ["y"]]))], or: "x")
        #expect(typist.editor.document.blocks[0].table?.rows == [["a", "x", "2"], ["", "y", "4"]])
        cell.selectedRange = NSRange(location: 0, length: 1)
        cell.take(HTML.read("<p>some <b>words</b></p>"), or: "some words")
        #expect(typist.editor.document.blocks[0].table?[0, 1] == RichText([.init("some "), .init("words", [.bold])]))
    }

    @Test func longTablesBreakBetweenRows() throws {
        let rows = (0..<120).map { [RichText("Row \($0)"), RichText("Some words that go with it")] }
        let block = Block.table(BlockTable(rows)), renderer = BlockRenderer(BlockDocument([Block(.heading1, "Title"), block]), width: 451) { _ in nil }
        let slices = renderer.slices(height: 698)
        #expect(slices.count > 3 && slices.allSatisfy { $0.upperBound - $0.lowerBound <= 698.5 })
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "Test"))), text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect((0..<120).allSatisfy { text.contains("Row \($0)") })
    }

    @Test func theLayoutFillsTheWidthAndNoMoreThanItMust() {
        let theme = BlockTheme()
        for (rows, width) in [([["a", "b"]], 700.0), ([["a much longer cell than the other one is", "b"]], 700), ([Array(repeating: "several words here to see", count: 3)], 400)] as [([[RichText]], Double)] {
            #expect(abs(TableLayout.of(BlockTable(rows), width: width, theme).size.width - width) < 1)
        }
        #expect(TableLayout.of(BlockTable([Array(repeating: "several words here to see", count: 8)]), width: 400, theme).size.width > 800)
    }
}

@MainActor struct FoldingTests {
    private let blocks = [Block(.heading1, "One"), Block(.paragraph, "a"), Block(.heading2, "Inner"), Block(.paragraph, "b"), Block(.heading1, "Two"), Block(.paragraph, "c")]

    private func shown(_ typist: Typist) -> [String] {
        typist.view.layoutIfNeeded()
        return typist.view.visibleBlocks().map { typist.view.string.substring(with: typist.view.paragraph(at: $0.location)).trimmingCharacters(in: .newlines) }
    }

    @Test func hidesWhatIsUnderAHeading() {
        let typist = Typist(blocks)
        let height = typist.view.textLayoutManager!.usageBoundsForTextContainer.height
        var told = 0
        typist.editor.onFold = { told += 1 }
        #expect(shown(typist).count == 6)
        typist.view.toggleFold(blocks[0].id)
        #expect(shown(typist) == ["One", "Two", "c"] && told == 1)
        #expect(typist.view.textLayoutManager!.usageBoundsForTextContainer.height < height - 50)
        #expect(typist.editor.document.blocks.count == 6, "nothing is changed")
        typist.view.toggleFold(blocks[0].id)
        #expect(shown(typist).count == 6)
        typist.editor.folded = [blocks[2].id, blocks[4].id]
        #expect(shown(typist) == ["One", "a", "Inner", "Two"])
        typist.editor.reveal(blocks[3].id)
        #expect(shown(typist) == ["One", "a", "Inner", "b", "Two"])
        #expect(typist.editor.headings.map(\.title) == ["One", "Inner", "Two"] && typist.editor.headings.map(\.level) == [1, 2, 1])
    }

    @Test func movingAFoldedHeadingTakesItsSection() {
        let typist = Typist(blocks)
        typist.editor.folded = [blocks[0].id]
        typist.caret(0, 0)
        typist.editor.run(.moveDown)
        #expect(typist.view.blocks.map(\.text.plain) == ["Two", "c", "One", "a", "Inner", "b"] && shown(typist) == ["Two", "c", "One"])
        typist.editor.run(.moveUp)
        #expect(typist.view.blocks.map(\.text.plain) == ["One", "a", "Inner", "b", "Two", "c"], "\(typist.view.blocks.map(\.text.plain))")
        // Nothing that was in sight goes out of it: with "c" now under it, the folded heading opens.
        typist.caret(4, 0)
        typist.editor.run(.moveUp)
        #expect(typist.view.blocks.map(\.text.plain) == ["Two", "One", "a", "Inner", "b", "c"])
        #expect(shown(typist).count == 6 && typist.editor.folded.isEmpty)
        typist.check()
    }

    @Test func theCaretIsNeverOutOfSight() {
        let typist = Typist(blocks)
        typist.editor.folded = [blocks[0].id]
        typist.caret(0, 3)
        typist.type("\nnew")
        #expect(shown(typist) == ["One", "new", "a", "Inner", "b", "Two", "c"] && typist.editor.folded.isEmpty)
        typist.editor.folded = [blocks[0].id]
        typist.caret(6, 0)
        typist.editor.run(.undo)
        #expect(!typist.view.foldedAway.contains(typist.view.info(at: typist.view.selectedRange.location).id))
        typist.caret(3, 0)
        typist.view.toggleFold()
        #expect(typist.view.folded.count == 1 && !typist.view.foldedAway.contains(typist.view.info(at: typist.view.selectedRange.location).id))
        typist.check()
    }
}

@MainActor struct EmbedTests {
    private struct Counter: BlockEmbed {
        final class Shown: UIView { var count = 0.0 }
        var isInteractive: Bool { true }
        func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { 40 + (block.props["count"]?.number ?? 0) }
        func makeView(_ block: Block, editor: BlockEditor) -> UIView { let view = Shown(); update(view, block, editor: editor); return view }
        func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? Shown)?.count = block.props["count"]?.number ?? 0 }
        func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {}
    }

    @Test func aViewCanChangeItsOwnBlock() throws {
        let kind = BlockKind("counter"), block = Block(kind)
        let editor = BlockEditor(BlockDocument([Block(.paragraph, "words"), block, Block(.paragraph, "more")]), device: "test", embeds: [kind: Counter()])
        let host = BlockEditorHost(editor.view), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 900))
        host.frame = window.bounds
        window.addSubview(host)
        window.isHidden = false
        host.layoutIfNeeded()
        editor.view.setNeedsLayout()
        host.layoutIfNeeded()
        let view = try #require(editor.view.embedViews[block.id]?.view as? Counter.Shown)
        editor.view.selectedRange = NSRange(location: 9, length: 0)
        var changes = 0
        editor.onChange = { changes += 1 }
        for count in 1...3 { editor.change(block.id, name: "Count", joining: "count") { $0.props["count"] = .number(Double(count) * 10) } }
        editor.change(block.id) { _ in }
        host.layoutIfNeeded()
        #expect(changes == 3 && view.count == 30 && view.frame.height == 70 && editor.view.selectedRange.location == 9)
        editor.run(.undo)
        host.layoutIfNeeded()
        #expect(view.count == 0 && editor.document.blocks[1].props.isEmpty && !editor.view.history.canUndo)
        var log: [String] = []
        editor.recordUndo("Ink", undo: { log.append("undo") }, redo: { log.append("redo") })
        editor.run(.undo); editor.run(.redo); editor.run(.undo)
        #expect(log == ["undo", "redo", "undo"])
    }

    @Test func anAppsOwnInserts() {
        let typist = Typist([Block(.paragraph, "")])
        typist.editor.inserts = [BlockInsert("Link to note", symbol: "link", aliases: ["page"], typed: "[[") { $0.insertLink("app://1", title: "Note") }]
        typist.type("See [[")
        #expect(typist.editor.document.blocks[0].text.runs == [.init("See "), .init("Note", link: "app://1")])
        typist.type(" and /page\n")
        #expect(typist.editor.document.blocks[0].text.runs == [.init("See "), .init("Note", link: "app://1"), .init(" and "), .init("Note", link: "app://1")])
    }
}
#endif
