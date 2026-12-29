#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct ColumnsTests {
    // MARK: Helpers

    private final class Drag: UIPanGestureRecognizer {
        var now = UIGestureRecognizer.State.possible, point = CGPoint.zero
        override var state: UIGestureRecognizer.State { get { now } set { now = newValue } }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    /// An editor with `before`, columns of `parts`, then `after`.
    private func open(_ before: [Block], _ parts: [[Block]], _ after: [Block], width: CGFloat = 834) throws -> (typist: Typist, columns: UUID) {
        var columns = Block.columns(parts.count)
        for (part, blocks) in zip(columns.parts, parts) { columns.setContents(blocks, of: part.id) }
        let typist = Typist(BlockTree.flatten(before + [columns] + after))
        resize(typist, width)
        typist.window.makeKeyAndVisible()
        layOut(typist)
        try #require(typist.view.embedViews[columns.id]?.view is ColumnsView)
        return (typist, columns.id)
    }

    private func words(_ texts: String...) -> [Block] { texts.map { Block(.paragraph, RichText($0)) } }

    private func resize(_ typist: Typist, _ width: CGFloat) {
        typist.view.host?.frame.size.width = width
        layOut(typist)
    }

    private func layOut(_ typist: Typist) {
        for _ in 0..<2 {
            typist.view.setNeedsLayout()
            typist.view.host?.layoutIfNeeded()
            typist.view.layoutIfNeeded()
            for text in typist.view.partTexts { text.container?.layoutIfNeeded(); text.layoutIfNeeded() }
        }
    }

    private func parts(_ typist: Typist, _ id: UUID) throws -> ColumnsView { try #require(typist.view.embedViews[id]?.view as? ColumnsView) }

    private func text(_ typist: Typist, _ column: Int) throws -> BlockTextView {
        layOut(typist)
        let views = typist.view.embedViews.values.compactMap { $0.view as? ColumnsView }
        return try #require(views.first?.shownTexts[column])
    }

    private func write(_ text: String, in view: BlockTextView) {
        for character in text.map(String.init) where view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: character) { view.insertText(character) }
    }

    private func delete(in view: BlockTextView) { if view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: "") { view.deleteBackward() } }

    private func wait(_ condition: () -> Bool) async throws { for _ in 0..<50 where !condition() { try await Task.sleep(for: .milliseconds(20)) } }

    @Test func aPointInAColumnIsInTheBlockThere() throws {
        let typist = try open([], [words("First", "Second block", "Third one here"), words("Other")], []).typist
        let column = try text(typist, 0), manager = try #require(column.textLayoutManager)
        for (info, fragment, start) in column.visibleBlocks() {
            let frame = column.frame(of: fragment), point = CGPoint(x: frame.minX + 30, y: frame.midY)
            let position = try #require(column.closestPosition(to: point))
            #expect(column.info(at: column.offset(from: column.beginningOfDocument, to: position)).id == info.id)
            // What a pointer uses.
            let found = manager.textSelectionNavigation.textSelections(interactingAt: point, inContainerAt: manager.documentRange.location, anchors: [], modifiers: [], selecting: false, bounds: column.bounds)
            let place = try #require(found.first?.textRanges.first?.location)
            #expect(column.info(at: manager.offset(from: manager.documentRange.location, to: place)).id == info.id, "from \(start)")
        }
    }

    /// The document with columns as [left|right], and commas between the blocks of one.
    private func shape(_ editor: BlockEditor) -> [String] {
        BlockTree.nest(editor.document.blocks).map { block in
            guard block.kind == .columns else { return block.kind.isText ? block.text.plain : block.kind.rawValue }
            return "[" + block.parts.map { block.contents(of: $0.id).map { $0.kind.isText ? $0.text.plain : $0.kind.rawValue }.joined(separator: ",") }.joined(separator: "|") + "]"
        }
    }

    /// Every part shows what the document says is in it, and no block is there twice.
    private func check(_ typist: Typist, _ comment: Comment? = nil) {
        typist.check(comment)
        var ids: Set<UUID> = []
        for block in typist.editor.document.blocks { #expect(ids.insert(block.id).inserted, comment) }
        for block in typist.view.blocks where block.kind.isContainer {
            guard let view = typist.view.embedViews[block.id]?.view as? PartsView else { continue }
            for part in block.parts {
                guard let text = view.texts[part.id] else { continue }
                #expect(BlockTextView.same(text.blocks, block.contents(of: part.id)), comment)
            }
        }
    }

    // MARK: Typing

    @Test func oneHistoryForAllOfIt() throws {
        let (typist, id) = try open(words("top"), [words(""), words("")], words("end"))
        let left = try text(typist, 0), right = try text(typist, 1)
        #expect(left.becomeFirstResponder() && typist.editor.text === left && typist.editor.state.isEditing)
        write("# Pears\nripe", in: left)
        #expect(shape(typist.editor) == ["top", "[Pears,ripe|]", "end"] && left.blocks[0].kind == .heading1)
        #expect(right.becomeFirstResponder())
        write("quince", in: right)
        #expect(typist.view.becomeFirstResponder())
        typist.caret(0, 3)
        typist.type("!")
        #expect(shape(typist.editor) == ["top!", "[Pears,ripe|quince]", "end"])
        check(typist)
        let list = typist.editor.document.blocks
        #expect(list.count == 6 && list[1].kind == .columns && list[2...4].allSatisfy { $0.place?.container == id })

        typist.editor.run(.undo)
        #expect(shape(typist.editor)[0] == "top" && typist.view.isFirstResponder)
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["top", "[Pears,ripe|]", "end"])
        #expect(right.isFirstResponder && right.selectedRange.location == 0, "the caret goes back to where the change was")
        typist.editor.run(.undo)
        #expect(shape(typist.editor)[1] != "[Pears,ripe|]" && left.isFirstResponder)
        for _ in 0..<20 where typist.view.history.canUndo { typist.editor.run(.undo) }
        #expect(shape(typist.editor) == ["top", "[|]", "end"])
        for _ in 0..<20 where typist.view.history.canRedo { typist.editor.run(.redo) }
        #expect(shape(typist.editor) == ["top!", "[Pears,ripe|quince]", "end"] && typist.view.isFirstResponder)
        check(typist)
    }

    @Test func typingInAColumnIsUndoneInPieces() throws {
        let (typist, _) = try open([], [words("a"), words("b")], words("end"))
        let left = try text(typist, 0)
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 1, length: 0)
        write(String(repeating: "x", count: 60), in: left)
        var steps = 0
        while typist.view.history.canUndo { typist.editor.run(.undo); steps += 1 }
        #expect((2...4).contains(steps), "\(steps)")
        #expect(shape(typist.editor) == ["[a|b]", "end"] && left.selectedRange.location == 1)
    }

    @Test func madeFromTheMenu() async throws {
        let typist = Typist([Block()])
        typist.window.makeKeyAndVisible()
        _ = typist.view.becomeFirstResponder()
        typist.type("/side")
        #expect(typist.view.slash?.menu.shown == [.columns(2), .columns(3), .columns(4)])
        typist.type("\n")
        try await wait { typist.editor.text.isPart }
        let left = try text(typist, 0)
        #expect(left.isFirstResponder && shape(typist.editor) == ["[|]", ""])
        write("/", in: left)
        #expect(left.slash?.menu.shown.contains(.columns(2)) == false && left.slash?.menu.shown.contains(.turnInto(.todo)) == true)
        write("to-do\nmilk\neggs", in: left)
        #expect(left.blocks.map(\.kind) == [.todo, .todo] && shape(typist.editor) == ["[milk,eggs|]", ""])
        typist.editor.run(.toggleDone)
        #expect(typist.editor.document.blocks[2].isDone && typist.editor.state.kind == .todo)
        check(typist)
    }

    @Test func containersDoNotGoInOneAnother() throws {
        let (typist, _) = try open([], [words("a"), words("b")], words("end"))
        let left = try text(typist, 0)
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 1, length: 0)
        var inner = Block.columns(2)
        for (part, word) in zip(inner.parts, ["x", "y"]) { inner.setContents(words(word), of: part.id) }
        typist.editor.insert(BlockTree.flatten([inner]))
        #expect(shape(typist.editor) == ["[ax,y|b]", "end"])
        check(typist)
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["[a|b]", "end"])
    }

    @Test func backspaceRemovesAnEmptyColumn() async throws {
        let (typist, _) = try open([], [words("a"), words(""), words("c")], words("end"))
        let middle = try text(typist, 1)
        _ = middle.becomeFirstResponder()
        delete(in: middle)
        try await wait { shape(typist.editor)[0] == "[a|c]" }
        #expect(shape(typist.editor) == ["[a|c]", "end"])
        #expect(typist.editor.text === (try text(typist, 0)) && typist.editor.text.selectedRange.location == 1 && typist.editor.text.isFirstResponder)
        check(typist)
        // One column isn't columns.
        let last = try text(typist, 1)
        _ = last.becomeFirstResponder()
        last.selectedRange = NSRange(location: 1, length: 0)
        delete(in: last)
        delete(in: last)
        try await wait { shape(typist.editor).count == 2 && shape(typist.editor)[0] == "a" }
        #expect(shape(typist.editor) == ["a", "end"] && typist.view.isFirstResponder && typist.page == ["a|", "end"])
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["[a|]", "end"])
        check(typist)
    }

    @Test func arrowsAndBackspaceGoBetweenThem() async throws {
        let (typist, _) = try open(words("top"), [words("a", "b"), words("cc")], words("end"))
        let left = try text(typist, 0), right = try text(typist, 1)
        func keys(_ view: BlockTextView) -> Set<PartsView.Direction> { Set(view.edgeKeys.map(\.direction)) }
        _ = typist.view.becomeFirstResponder()
        typist.caret(0, 3)
        #expect(keys(typist.view) == [.down, .right])
        typist.view.goPastEdge(.down)
        #expect(left.isFirstResponder && left.selectedRange.location == 0 && keys(left) == [.up, .left])
        left.goPastEdge(.up)
        #expect(typist.view.isFirstResponder && typist.view.selectedRange.location <= 3)
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 3, length: 0)
        #expect(keys(left) == [.down, .right])
        left.goPastEdge(.right)
        #expect(right.isFirstResponder && right.selectedRange.location == 0)
        right.goPastEdge(.left)
        #expect(left.isFirstResponder && left.selectedRange.location == 3)
        _ = right.becomeFirstResponder()
        right.selectedRange = NSRange(location: 2, length: 0)
        right.goPastEdge(.down)
        #expect(typist.page.last?.contains("|") == true && typist.view.isFirstResponder)
        typist.caret(2, 0)
        #expect(keys(typist.view) == [.up, .left])
        typist.delete()
        try await wait { right.isFirstResponder }
        #expect(right.isFirstResponder && right.selectedRange.location == 2 && shape(typist.editor) == ["top", "[a,b|cc]", "end"])
        resize(typist, 400)
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 3, length: 0)
        left.goPastEdge(.down)
        #expect(right.isFirstResponder, "stacked, the next column is below")
    }

    // MARK: Moving

    /// Drags the handle of a block to a point in the window.
    private func drag(_ typist: Typist, _ id: UUID, to point: CGPoint, sideways: Bool = true) throws {
        let host = try #require(typist.view.host), pan = Drag()
        layOut(typist)
        host.hovered = id
        host.placeHandle()
        try #require(!host.handle.isHidden)
        func go(_ state: UIGestureRecognizer.State, _ point: CGPoint) { (pan.now, pan.point) = (state, point); host.dragged(pan) }
        go(.began, host.handle.center)
        go(.changed, point)
        go(.ended, point)
        layOut(typist)
    }

    private func frame(_ typist: Typist, _ id: UUID) throws -> CGRect {
        let host = try #require(typist.view.host), shown = try #require(host.shown(id))
        return host.frame(of: shown.block, in: shown.text)
    }

    @Test func draggingMakesAndUnmakesColumns() throws {
        let typist = Typist(words("one", "two", "three", "four"))
        layOut(typist)
        let ids = typist.view.blocks.map(\.id)
        var target = try frame(typist, ids[0])
        try drag(typist, ids[1], to: CGPoint(x: 760, y: target.midY))
        #expect(shape(typist.editor) == ["[one|two]", "three", "four"])
        check(typist)
        target = try frame(typist, ids[0])
        try drag(typist, ids[2], to: CGPoint(x: 6, y: target.midY))
        // To its left edge it goes first, wherever the finger can reach.
        #expect(["[three|one|two]", "[one,three|two]", "[three,one|two]"].contains(shape(typist.editor)[0]), "\(shape(typist.editor))")
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["[one|two]", "three", "four"])
        // Under what's in the second column.
        target = try frame(typist, ids[1])
        try drag(typist, ids[3], to: CGPoint(x: target.minX + 120, y: target.midY + 4))
        #expect(shape(typist.editor) == ["[one|two,four]", "three"])
        check(typist)
        // Up within it.
        target = try frame(typist, ids[1])
        try drag(typist, ids[3], to: CGPoint(x: target.minX + 90, y: target.minY + 7))
        #expect(shape(typist.editor) == ["[one|four,two]", "three"])
        // Between columns, which leaves none.
        target = try frame(typist, ids[1])
        try drag(typist, ids[0], to: CGPoint(x: target.minX + 90, y: target.midY + 4))
        #expect(shape(typist.editor) == ["four", "two", "one", "three"])
        check(typist)
        for _ in 0..<4 { typist.editor.run(.undo) }
        #expect(shape(typist.editor) == ["one", "two", "three", "four"])
        for _ in 0..<4 { typist.editor.run(.redo) }
        #expect(shape(typist.editor) == ["four", "two", "one", "three"])
        check(typist)
    }

    @Test func draggingOutToTheMainText() throws {
        let (typist, _) = try open(words("top"), [words("a", "b"), words("c")], words("end", "last"))
        let moved = try #require(typist.editor.document.blocks.first { $0.text.plain == "b" }).id
        let last = try #require(typist.editor.document.blocks.last).id, target = try frame(typist, last)
        try drag(typist, moved, to: CGPoint(x: target.minX + 200, y: target.maxY + 30))
        #expect(shape(typist.editor) == ["top", "[a|c]", "end", "last", "b"])
        check(typist)
    }

    @Test func anExistingColumnsGapTakesAnother() throws {
        let (typist, id) = try open(words("top"), [words("a", "a2"), words("b")], words("end"))
        let view = try parts(typist, id), host = try #require(typist.view.host)
        let gap = view.convert(CGPoint(x: view.arrangement.frames[0].frame.maxX + 22, y: view.bounds.midY), to: host.overlay)
        try drag(typist, try #require(typist.editor.document.blocks.last).id, to: gap)
        #expect(shape(typist.editor) == ["top", "[a,a2|end|b]"])
        let widths = try #require(typist.view.blocks.first { $0.id == id }).columnWidths
        #expect(widths.allSatisfy { abs($0 - 1 / 3) < 0.001 })
        check(typist)
    }

    @Test func commandsForThoseWhoDoNotDrag() throws {
        let typist = Typist(words("one", "two", "three"))
        typist.window.makeKeyAndVisible()
        _ = typist.view.becomeFirstResponder()
        typist.caret(1, 1)
        typist.editor.run(.putBeside)
        #expect(shape(typist.editor) == ["[one|two]", "three"])
        let right = try text(typist, 1)
        #expect(right.isFirstResponder && right.selectedRange.location == 1, "the caret stays with its words")
        typist.editor.run(.column(.moveLeft))
        #expect(shape(typist.editor) == ["one", "two", "three"], "one column left is none")
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["[one|two]", "three"])
        typist.editor.run(.column(.add))
        #expect(shape(typist.editor) == ["[one|two|]", "three"])
        let new = try text(typist, 2)
        #expect(new.isFirstResponder)
        write("x\ny", in: new)
        typist.editor.run(.moveDown)
        #expect(shape(typist.editor) == ["[one|two|x]", "y", "three"])
        typist.editor.run(.undo)
        typist.editor.run(.column(.moveOut))
        #expect(shape(typist.editor) == ["[one|two|x]", "y", "three"])
        typist.editor.run(.undo)
        typist.editor.run(.column(.duplicate))
        #expect(shape(typist.editor) == ["[one|two|x,y]", "[one|two|x,y]", "three"])
        check(typist)
        typist.editor.run(.undo)
        typist.editor.run(.column(.takeApart))
        #expect(shape(typist.editor) == ["one", "two", "x", "y", "three"])
        typist.editor.run(.undo)
        typist.editor.run(.column(.delete))
        #expect(shape(typist.editor) == ["three"] && typist.view.isFirstResponder)
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["[one|two|x,y]", "three"])
        check(typist)
    }

    // MARK: Layout

    @Test func resizingIsOneStepAndSnaps() throws {
        let (typist, id) = try open([], [words("a"), words("b")], words("end"))
        let view = try parts(typist, id)
        #expect(view.widths([0.5, 0.5], moving: 6, over: 0) == [0.5, 0.5], "close to equal is equal")
        let wider = view.widths([0.5, 0.5], moving: 100, over: 0)
        #expect(wider[0] > 0.6 && abs(wider[0] + wider[1] - 1) < 0.0001)
        #expect(view.widths([0.5, 0.5], moving: 5000, over: 0)[1] > 0.08, "never too narrow to use")
        typist.editor.change(id, name: "Resize columns") { $0.columnWidths = wider }
        layOut(typist)
        #expect(view.arrangement.frames[0].frame.width > view.arrangement.frames[1].frame.width + 150)
        typist.editor.run(.undo)
        layOut(typist)
        #expect(view.arrangement.frames[0].frame.width == view.arrangement.frames[1].frame.width && !typist.view.history.canUndo)
    }

    @Test func stacksWhenNarrowAndKeepsTheCaret() throws {
        let (typist, id) = try open(words("top"), [words("a", "b"), words("words here")], words("end"))
        let view = try parts(typist, id), right = try text(typist, 1)
        #expect(right.accessibilityLabel == "Column 2 of 2")
        #expect(!view.arrangement.isStacked && view.shownTexts[0].frame.minY == right.frame.minY && view.shownTexts[0].frame.height == right.frame.height)
        _ = right.becomeFirstResponder()
        right.selectedRange = NSRange(location: 5, length: 0)
        resize(typist, 375)
        #expect(view.arrangement.isStacked && right.frame.minY >= view.shownTexts[0].frame.maxY && right.frame.minX == 0)
        #expect(right.isFirstResponder && right.selectedRange.location == 5)
        write("X", in: right)
        resize(typist, 834)
        #expect(!view.arrangement.isStacked && shape(typist.editor) == ["top", "[a,b|wordsX here]", "end"] && right.isFirstResponder)
        check(typist)
    }

    /// Heights are worked out without a view, so they have to agree with what the view does.
    @Test(arguments: [834, 375] as [CGFloat]) func measuresWhatIsShown(width: CGFloat) throws {
        let long = "Several words that take up more than one line in a column as narrow as this one is, and then some more."
        var banded = Block(.paragraph, RichText(long))
        banded.background = .yellow
        let blocks = [banded, Block(.contents), Block(.heading1, "Title"), Block(.paragraph, RichText(long)), Block(.bullet, "one"), Block(.bullet, RichText(long), indent: 1), Block(.todo, "do"), Block(.code, "a\nb\nc"),
                      Block(.quote, RichText(long)), .table(BlockTable([["a", "b"], ["c", "d"]])), Block(.divider), Block(.callout, RichText(long)), Block(.heading2, "More"), Block(.heading4, "Less"), Block(.numbered, "n")]
        let (typist, id) = try open(words("top"), [blocks, Array(blocks.reversed()), Array(blocks.prefix(6))], words("end"), width: width)
        let view = try parts(typist, id)
        for (index, text) in view.shownTexts.enumerated() {
            let last = try #require(text.visibleBlocks().last), padding = last.info.kind == .code || last.info.kind == .callout ? BlockTheme.boxPadding : last.info.band == nil ? 0 : BlockTheme.bandBottom
            let needed = text.frame(of: last.fragment).maxY + padding
            let given = typist.editor.format.height(of: text.blocks, width: text.frame.width)
            #expect(abs(needed - given) <= 2, "column \(index): \(needed) needed, \(given) given")
        }
    }

    @Test func foldingInAColumn() throws {
        let (typist, id) = try open(words("top"), [[Block(.heading1, "Head")] + words("under", "beneath"), words("x")], words("end"))
        let left = try text(typist, 0), head = left.blocks[0].id, under = left.blocks[1].id, view = try parts(typist, id), tall = view.bounds.height
        #expect(typist.editor.headings.map(\.id) == [head])
        typist.editor.folded = [head]
        layOut(typist)
        #expect(left.foldedAway.count == 2 && view.bounds.height < tall - 40)
        typist.editor.reveal(under)
        layOut(typist)
        #expect(typist.editor.folded.isEmpty && view.bounds.height == tall && typist.editor.text === left && left.selection.start.block == under)
    }

    @Test func embedsWorkInColumns() async throws {
        let (typist, _) = try open(words("top"), [[.table(BlockTable(rows: 2, columns: 2))] + words("after"), [.image("p", width: 300, height: 200)]], words("end"))
        let left = try text(typist, 0), table = try #require(left.embedViews.values.compactMap { $0.view as? TableBlockView }.first)
        #expect(table.focus(0, 0) && typist.editor.state.isInTable && typist.view.field is TableCell)
        for character in "Name\tCost" {
            try #require(typist.view.field as? TableCell).insertText(String(character))
            if character == "\t" { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(typist.editor.document.blocks.first { $0.kind == .table }?.table?.rows[0] == ["Name", "Cost"])
        typist.editor.run(.table(.addRowBelow))
        #expect(typist.editor.document.blocks.first { $0.kind == .table }?.table?.rows.count == 3)
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.editor.document.blocks.first { $0.kind == .table }?.table?.rows == [["Name", ""], ["", ""]])
        check(typist)
        table.leave(up: false)
        #expect(left.isFirstResponder && left.info(at: left.selectedRange.location).kind == .paragraph)
        #expect(typist.editor.count(ofSource: "p") == 1)
        let image = try #require(typist.editor.document.blocks.first { $0.kind == .image })
        var changes = 0
        typist.editor.onChange = { changes += 1 }
        typist.editor.change(image.id, name: "Caption") { $0.text = "Pears" }
        #expect(changes == 1 && typist.editor.block(image.id)?.text.plain == "Pears")
        typist.editor.run(.undo)
        #expect(typist.editor.block(image.id)?.text.isEmpty == true)
        check(typist)
    }

    // MARK: Copying and merging

    @Test func copiesHaveIdsOfTheirOwn() throws {
        let (typist, id) = try open(words("top"), [words("a"), words("b", "c")], words("end"))
        _ = typist.view.becomeFirstResponder()
        typist.view.selectAll(nil)
        let copied = typist.view.selectedBlocks, list = try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(BlockTree.flatten(copied)))
        #expect(list.count == 6)
        typist.caret(2, 3)
        typist.editor.insert(list)
        #expect(shape(typist.editor) == ["top", "[a|b,c]", "endtop", "[a|b,c]", "end"])
        check(typist)
        #expect(typist.view.blocks[3].id != id && typist.view.blocks[3].contents.allSatisfy { $0.place?.container == typist.view.blocks[3].id })
        #expect(Markdown.write(copied).contains("a\n\nb"))
        typist.caret(1, 0)
        typist.editor.run(.duplicate)
        #expect(shape(typist.editor).count { $0 == "[a|b,c]" } == 3)
        check(typist)
        typist.view.selectAll(nil)
        typist.delete()
        #expect(shape(typist.editor) == [""])
        typist.editor.run(.undo)
        #expect(shape(typist.editor).count { $0 == "[a|b,c]" } == 3)
        check(typist)
    }

    @Test func wordsFromElsewhereArriveInColumns() throws {
        let (typist, _) = try open(words("top"), [words("a"), words("b", "c")], words("end"))
        let left = try text(typist, 0)
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 1, length: 0)
        var other = typist.editor.document
        write("mine", in: left)
        var blocks = other.blocks
        blocks[3].text = "theirs"
        other.update(to: blocks, by: "other")
        typist.editor.merge(other)
        #expect(shape(typist.editor) == ["top", "[amine|theirs,c]", "end"])
        #expect(left.isFirstResponder && left.selectedRange.location == 5)
        check(typist)
        // The container goes on the other device, and its words don't.
        var without = typist.editor.document
        without.update(to: BlockTree.dissolve(BlockTree.nest(without.blocks)), by: "other")
        typist.editor.merge(without)
        #expect(shape(typist.editor) == ["top", "amine", "theirs", "c", "end"])
        #expect(typist.view.isFirstResponder && typist.page[1] == "amine|")
        check(typist)
    }

    @Test func aNewThemeKeepsTheCaret() throws {
        let (typist, _) = try open(words("top"), [words("a"), words("bcd")], words("end"))
        let right = try text(typist, 1)
        _ = right.becomeFirstResponder()
        right.selectedRange = NSRange(location: 2, length: 0)
        var theme = typist.editor.baseTheme
        theme.size = 21
        typist.editor.baseTheme = theme
        layOut(typist)
        let now = typist.editor.text
        #expect(now.isPart && now.isFirstResponder && now.selectedRange.location == 2 && now.blocks[0].text.plain == "bcd")
        write("X", in: now)
        #expect(shape(typist.editor) == ["top", "[a|bcXd]", "end"])
        check(typist)
    }

    /// As for ordinary documents: hundreds of random edits, never a contradiction, and undo finds its way back.
    @Test(arguments: 0..<10) func survivesAnything(seed: Int) throws {
        var random = EditorDocumentTests.SystemSeed(state: UInt64(seed * 641 + 5))
        let (typist, _) = try open([Block(.heading1, "Title")] + words("some words"), [[Block(.bullet, "one"), Block(.todo, "two", indent: 1)], words("right"), [Block(.divider)] + words("c")], words("end"))
        let start = typist.view.blocks
        var log: [String] = []
        for _ in 0..<70 {
            layOut(typist)
            let texts = [typist.view] + typist.view.partTexts, text = texts.randomElement(using: &random)!
            _ = text.becomeFirstResponder()
            let a = Int.random(in: 0..<text.string.length, using: &random), b = min(a + Int.random(in: 0..<12, using: &random), text.string.length - 1)
            text.selectedRange = NSRange(location: a, length: Bool.random(using: &random) ? b - a : 0)
            log.append("\(text.isPart ? "part" : "main") \(a)-\(b)")
            switch Int.random(in: 0..<9, using: &random) {
            case 0, 1: let words = ["x", "\n", "- ", "**b**", " ", "---"].randomElement(using: &random)!; log.append("type \(words)"); write(words, in: text)
            case 2, 3: log.append("delete"); delete(in: text)
            case 4: let kind = BlockCommand.insertable.filter { $0 != .addImage }.randomElement(using: &random)!; log.append(kind.title); text.run(kind)
            case 5: let command = [BlockCommand.moveUp, .moveDown, .indent, .outdent, .putBeside, .delete].randomElement(using: &random)!; log.append(command.title); text.run(command)
            case 6: let command = ColumnCommand.allCases.randomElement(using: &random)!; log.append(command.title); if typist.editor.document.blocks.count < 60 || command != .duplicate, text.canRun(command) { text.run(.column(command)) }
            case 7:
                let list = BlockTree.flatten(typist.view.blocks), moved = list.randomElement(using: &random)!, target = list.randomElement(using: &random)!
                log.append("move \(moved.kind.rawValue)")
                if moved.id != target.id, target.place?.container != moved.id {
                    let spot: BlockTree.Spot = [.before(target.id), .after(target.id), .leftOf(target.id), .rightOf(target.id)].randomElement(using: &random)!
                    typist.view.rearrange("Move") { $0 = BlockTree.move([moved.id], to: spot, in: $0) }
                }
            default: log.append("undo"); if Bool.random(using: &random) { typist.editor.run(.undo) } else { typist.editor.run(.undo); typist.editor.run(.redo) }
            }
            check(typist, "\(log.suffix(6))")
        }
        let end = typist.view.blocks
        var steps = 0
        while typist.view.history.canUndo, steps < 400 { typist.view.history.undo(); steps += 1 }
        #expect(BlockTextView.same(typist.view.blocks, start), "\(log)")
        // As many as were undone. The edits may have ended on an undo, with a step beyond the end still to redo.
        for _ in 0..<steps { typist.view.history.redo() }
        #expect(BlockTextView.same(typist.view.blocks, end), "\(log.suffix(8))")
        check(typist)
    }

    @Test func typingStaysQuick() throws {
        let many = (0..<1500).map { Block(.paragraph, RichText("Block \($0) with a sentence or so of words in it, as most have.")) }
        let column = (0..<150).map { Block([.paragraph, .bullet][$0 % 2], RichText("Item \($0) with a few words.")) }
        let (typist, _) = try open([], [column, column.map { Block($0.kind, $0.text) }], many)
        let left = try text(typist, 0), clock = ContinuousClock()
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 4, length: 0)
        let inside = clock.measure { for _ in 0..<10 { write("a", in: left); layOut(typist) } }
        _ = typist.view.becomeFirstResponder()
        typist.caret(700, 4)
        let outside = clock.measure { for _ in 0..<10 { typist.type("a"); layOut(typist) } }
        print("TIMING ten letters in a long column \(inside), in the main text \(outside)")
        #expect(inside < .seconds(1) && outside < .seconds(1.5))
    }

    // MARK: Together with the rest

    @Test func blockOptionsAreForTheBlockInTheColumn() throws {
        let (typist, _) = try open(words("top"), [words("a", "b"), [Block(.callout, "note")]], words("end"))
        let left = try text(typist, 0), right = try text(typist, 1), host = try #require(typist.view.host), blocks = left.blocks
        typist.caret(0, 0)
        func action(_ title: String, _ menu: UIMenu) -> UIAction? {
            for child in menu.children {
                if let found = child as? UIAction, found.title == title { return found }
                if let menu = child as? UIMenu, let found = action(title, menu) { return found }
            }
            return nil
        }
        func options(_ block: UUID, _ text: BlockTextView) throws -> UIMenu {
            let range = try #require(text.range(of: block))
            // As pressing the handle does.
            _ = text.becomeFirstResponder()
            text.selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
            return host.options(block, range, in: text)
        }
        try #require(action("Heading 2", options(blocks[1].id, left))).performWithSender(nil, target: nil)
        #expect(left.blocks.map(\.kind) == [.paragraph, .heading2] && typist.view.blocks[0].kind == .paragraph)
        layOut(typist)
        try #require(action("Delete", options(blocks[0].id, left))).performWithSender(nil, target: nil)
        #expect(shape(typist.editor) == ["top", "[b|note]", "end"])
        layOut(typist)
        #expect(try action("Icon and colour…", options(right.blocks[0].id, right)) != nil)
        #expect(try action("Add a column", options(right.blocks[0].id, right)) != nil)
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["top", "[a,b|note]", "end"] && !typist.view.history.canUndo)
        check(typist)
    }

    @Test func coloursAndCountsInAColumn() throws {
        let (typist, id) = try open(words("one two"), [words("three", "four five"), words("six")], words("end"))
        let left = try text(typist, 0), view = try parts(typist, id), height = view.bounds.height
        #expect(typist.editor.wordCount.words == 7)
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 0, length: left.string.length - 1)
        #expect(typist.editor.selectionWordCount?.words == 3)
        typist.editor.run(.blockColor(.background(.yellow)))
        layOut(typist)
        #expect(left.blocks.map(\.background) == [.yellow, .yellow] && typist.view.blocks.allSatisfy { $0.background == nil })
        #expect(view.bounds.height == height + BlockTheme.bandBottom, "with room for the end of the band")
        let revision = typist.editor.revision
        left.selectedRange = NSRange(location: 0, length: 0)
        write("x", in: left)
        #expect(typist.editor.revision > revision && typist.editor.wordCount.words == 7)
        check(typist)
    }

    @Test func removingAndGoingToBlocksInColumns() throws {
        let (typist, _) = try open(words("top"), [words("a", "b"), words("c")], words("end"))
        let left = try text(typist, 0), ids = left.blocks.map(\.id), c = try text(typist, 1).blocks[0].id
        typist.editor.reveal(ids[1], flashing: true)
        #expect(left.subviews.contains { $0.accessibilityIdentifier == "flash" } && left.selection.start.block == ids[1])
        typist.editor.remove([ids[0], typist.view.blocks[0].id], name: "Move")
        #expect(shape(typist.editor) == ["[b|c]", "end"])
        typist.editor.remove([c], name: "Move")
        #expect(shape(typist.editor) == ["b", "end"])
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(shape(typist.editor) == ["top", "[a,b|c]", "end"])
        check(typist)
    }

    @Test func contentsTakeInTheColumns() throws {
        let heading = Block(.heading1, "In a column")
        let (typist, id) = try open([Block(.contents), Block(.heading1, "Top")], [[heading] + words("x"), [Block(.contents)]], words("end"))
        func titles(_ text: BlockTextView) throws -> [String] {
            layOut(typist)
            let block = try #require(text.blocks.first { $0.kind == .contents }), view = try #require(text.embedViews[block.id]?.view as? ContentsBlockView)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            #expect(view.rows.last.map { abs($0.frame.maxY - view.bounds.height) < 0.5 } ?? true, "as tall as its rows")
            return view.rows.map { $0.accessibilityLabel ?? "" }
        }
        let left = try text(typist, 0), right = try text(typist, 1)
        #expect(try titles(typist.view) == ["Top", "In a column"] && titles(right) == ["Top", "In a column"])
        // Kept up with as it's typed, without reading it all again for the words between.
        _ = left.becomeFirstResponder()
        left.selectedRange = NSRange(location: 11, length: 0)
        write("s", in: left)
        #expect(try titles(typist.view) == ["Top", "In a columns"] && titles(right) == ["Top", "In a columns"])
        let revision = typist.editor.format.outline.revision
        left.selectedRange = NSRange(location: left.string.length - 1, length: 0)
        write("yz", in: left)
        #expect(typist.editor.format.outline.revision == revision && !typist.view.outlineIsStale)
        let tall = try parts(typist, id).bounds.height
        typist.caret(1, 3)
        typist.type("\nMore")
        typist.editor.run(.turnInto(.heading2))
        typist.type("\nYet more")
        typist.editor.run(.turnInto(.heading2))
        #expect(try titles(typist.view) == ["Top", "More", "Yet more", "In a columns"] && titles(right) == ["Top", "More", "Yet more", "In a columns"])
        #expect(try parts(typist, id).bounds.height > tall + 20, "the columns are taller with it")
        check(typist)
        let list = try #require(typist.view.embedViews[typist.view.blocks[0].id]?.view as? ContentsBlockView)
        list.rows[3].sendActions(for: .touchUpInside)
        #expect(typist.editor.text === left && left.selection.start.block == heading.id)
    }

    @Test func aPDFsContentsLeadIntoTheColumns() throws {
        var columns = Block.columns(2)
        columns.setContents([Block(.heading2, "Leftwards")] + words("x"), of: columns.parts[0].id)
        columns.setContents((0..<60).map { Block(.paragraph, RichText("Line \($0)")) } + [Block(.heading2, "Rightwards"), Block(.contents)], of: columns.parts[1].id)
        let renderer = BlockRenderer(BlockDocument(BlockTree.flatten([Block(.contents), columns, Block(.heading1, "Last")])), width: 451) { _ in nil }
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "Test")))
        let links = (0..<pdf.pageCount).compactMap { pdf.page(at: $0) }.flatMap(\.annotations)
        #expect(links.count == 6, "three in each list")
        for (index, title) in ["Leftwards", "Rightwards", "Last", "Leftwards", "Rightwards", "Last"].enumerated() where index < links.count {
            let destination = try #require(links[index].destination ?? (links[index].action as? PDFActionGoTo)?.destination), page = try #require(destination.page)
            // The rows of the lists have the same words, so it's enough that one is just beneath.
            let near = pdf.findString(title).filter { $0.pages.first == page }.map { destination.point.y - $0.bounds(for: page).maxY }
            #expect(near.contains { $0 > -8 && $0 < 45 }, "\(title) \(destination.point) \(near)")
        }
    }

    @Test func fullWidthGivesTheColumnsMore() throws {
        let (typist, id) = try open(words("top"), [words("a"), words("b")], words("end"), width: 1200)
        let width = try parts(typist, id).bounds.width
        typist.editor.pageStyle.isWide = true
        layOut(typist)
        let view = try parts(typist, id)
        #expect(view.bounds.width > width + 100 && abs(view.arrangement.frames[1].frame.maxX - view.bounds.width) < 1)
        typist.editor.pageStyle.isWide = false
        layOut(typist)
        #expect(try parts(typist, id).bounds.width == width)
        check(typist)
    }

    @Test func aCellInAColumnKeepsTheCaretInANewStyle() throws {
        let (typist, _) = try open(words("top"), [[.table(BlockTable([["Name", "b"]]))], words("x")], words("end"))
        let table = try #require(text(typist, 0).embedViews.values.compactMap { $0.view as? TableBlockView }.first)
        #expect(table.focus(0, 1))
        typist.editor.pageStyle.isSmall = true
        layOut(typist)
        let cell = try #require(typist.view.field as? TableCell)
        #expect(cell.column == 1 && cell.isFirstResponder && cell.table !== table)
    }

    @Test func imagesWithAWidthInANarrowColumn() throws {
        var image = Block.image("p", width: 1200, height: 600)
        (image.imageScale, image.imageAlignment, image.caption) = (0.5, .right, "A caption that takes up two lines or more in here")
        let (typist, id) = try open(words("top"), [[image] + words("after"), words("b"), words("c"), words("d")], words("end"))
        let left = try text(typist, 0), view = try #require(left.embedViews[image.id]?.view as? ImageBlockView), width = left.bounds.width
        #expect(abs(view.picture.frame.width - width / 2) < 1 && abs(view.picture.frame.maxX - width) < 1, "half of the column, not of the page")
        view.layoutIfNeeded()
        #expect(abs(view.bounds.height - (view.caption?.frame.maxY ?? 0)) < 1)
        view.choose()
        layOut(typist)
        #expect(left.isFirstResponder && left.selection.start.block == image.id && view.isChosen)
        let height = try parts(typist, id).bounds.height
        view.beginResizing()
        for step in 1...5 { view.resize(by: CGFloat(step * 10)); layOut(typist) }
        view.endResizing(keeping: true)
        layOut(typist)
        #expect(left.embedViews[image.id]?.view === view && abs(view.picture.frame.width - width / 2 - 50) < 3 )
        #expect(try parts(typist, id).bounds.height > height + 20)
        check(typist)
        typist.editor.run(.undo)
        layOut(typist)
        #expect(typist.editor.block(image.id)?.imageScale == 0.5 && !typist.view.history.canUndo)
        #expect(try parts(typist, id).bounds.height == height)
        // Writing in the caption.
        #expect(view.writeCaption() && typist.view.field === view.caption && typist.editor.text === left)
        view.caption?.insertText("!")
        #expect(typist.editor.block(image.id)?.caption?.plain.hasSuffix("here!") == true)
        typist.editor.run(.undo)
        #expect(typist.editor.block(image.id)?.caption?.plain.hasSuffix("here") == true)
        check(typist)
        typist.view.delete(image.id)
        #expect(shape(typist.editor) == ["top", "[after|b|c|d]", "end"])
    }

    @Test func wideAndMergedTablesInANarrowColumn() throws {
        var table = BlockTable([["One", "Two", "Three"], ["a", "b", "c"], ["d", "e", "f"]])
        table.setWidth(200, column: 0)
        table.setWidth(160, column: 2)
        table.merge(.init(rows: 1..<3, columns: 0..<2))
        let block = Block.table(table)
        let (typist, id) = try open(words("top"), [[block] + words("after"), words("b"), words("c")], words("end"))
        let left = try text(typist, 0), view = try #require(left.embedViews[block.id]?.view as? TableBlockView)
        view.layoutIfNeeded()
        #expect(view.bounds.width == left.bounds.width && view.scroll.contentSize.width >= 360 && abs(view.bounds.height - view.scroll.contentSize.height) < 1, "it scrolls sideways")
        #expect(view.focus(1, 1) && (typist.view.field as? TableCell)?.column == 0 && typist.editor.text === left, "the joined cell")
        typist.editor.run(.table(.addRowBelow))
        layOut(typist)
        #expect(typist.editor.block(block.id)?.table?.rows.count == 4 && typist.editor.state.isInTable)
        check(typist)
        #expect(view.focus(1, 0))
        typist.editor.run(.table(.unmerge))
        #expect(typist.editor.block(block.id)?.table?.merges.isEmpty == true)
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.editor.block(block.id)?.table == table)
        layOut(typist)
        let given = typist.editor.format.height(of: left.blocks, width: left.bounds.width), needed = left.frame(of: try #require(left.visibleBlocks().last).fragment).maxY
        #expect(abs(given - needed) <= 2)
        #expect(try parts(typist, id).bounds.height >= needed - 1)
        // On paper it's made to fit, so it doesn't cover the next column.
        let pdf = try #require(PDFDocument(data: BlockRenderer(typist.editor.document, width: 451) { _ in nil }.pdf(title: "Test"))), page = try #require(pdf.page(at: 0))
        let three = try #require(pdf.findString("Three").first).bounds(for: page), next = try #require(pdf.findString("b").first { $0.bounds(for: page).minX > 72 + 100 }).bounds(for: page)
        #expect(three.maxX < next.minX)
    }

    // MARK: Printing

    @Test func printsSideBySide() throws {
        let long = String(repeating: "Some ordinary words to fill a line or two. ", count: 5)
        var columns = Block.columns(2)
        columns.setContents((0..<16).map { Block(.paragraph, RichText("L\($0) " + long)) }, of: columns.parts[0].id)
        columns.setContents((0..<9).map { Block(.paragraph, RichText("R\($0) " + long + long)) } + [Block(.paragraph, RichText([.init("a link", link: "https://example.com/")]))], of: columns.parts[1].id)
        let renderer = BlockRenderer(BlockDocument(BlockTree.flatten([Block(.heading1, "Top"), columns, Block(.paragraph, "Bottom")])), width: 451) { _ in nil }
        let slices = renderer.slices(height: 698)
        #expect(slices.count > 1 && slices.allSatisfy { $0.upperBound - $0.lowerBound <= 698.5 } && zip(slices, slices.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "Test")))
        #expect(pdf.pageCount == slices.count)
        func place(_ words: String) throws -> (page: Int, bounds: CGRect) {
            let found = try #require(pdf.findString(words).first, "\(words) isn't there"), page = try #require(found.pages.first)
            return (pdf.index(for: page), found.bounds(for: page))
        }
        let left = try place("L0 Some"), right = try place("R0 Some")
        #expect(left.page == 0 && right.page == 0 && abs(left.bounds.midY - right.bounds.midY) < 3 && right.bounds.minX > left.bounds.maxX)
        for index in 0..<16 { #expect(pdf.findString("L\(index) Some").count >= 1) }
        for index in 0..<9 { #expect(pdf.findString("R\(index) Some").count >= 1) }
        // Nothing is cut through by the top of a page, or drawn below its foot.
        for index in 0..<pdf.pageCount {
            let page = try #require(pdf.page(at: index))
            let context = try #require(CGContext(data: nil, width: 595, height: 842, bitsPerComponent: 8, bytesPerRow: 595, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            page.draw(with: .mediaBox, to: context)
            let greys = try #require(context.data).assumingMemoryBound(to: UInt8.self), foot = 72 + Int((slices[index].upperBound - slices[index].lowerBound).rounded(.up))
            for y in Array(0..<74) + Array(foot..<842) { #expect(!(0..<595).contains { greys[y * 595 + $0] < 200 }, "page \(index) row \(y)") }
        }
        let bottom = try place("Bottom"), link = try place("a link")
        #expect(bottom.page == pdf.pageCount - 1)
        let annotation = try #require(pdf.page(at: link.page)?.annotations.first)
        #expect(annotation.bounds.insetBy(dx: -3, dy: -5).contains(link.bounds), "\(annotation.bounds) \(link.bounds)")
    }
}
#endif
