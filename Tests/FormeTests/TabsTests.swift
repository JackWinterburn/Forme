#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

/// For documents with containers in them.
@MainActor
extension Typist {
    /// Lays out the parts as well as the main text.
    func layOut(width: CGFloat? = nil) {
        if let width { view.host?.frame.size.width = width }
        for _ in 0..<2 {
            view.setNeedsLayout()
            view.host?.layoutIfNeeded()
            view.layoutIfNeeded()
            for text in view.partTexts { text.container?.layoutIfNeeded(); text.layoutIfNeeded() }
        }
    }

    /// No container is as tall as something it held before.
    func checkHeights(_ comment: Comment? = nil) { editor.checkHeights(comment) }

    func write(_ text: String, in view: BlockTextView) {
        for character in text.map(String.init) where view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: character) { view.insertText(character) }
    }

    /// Every part shows what the document says is in it, and no block is there twice.
    func checkParts(_ comment: Comment? = nil) {
        check(comment)
        var ids: Set<UUID> = []
        for block in editor.document.blocks { #expect(ids.insert(block.id).inserted, comment) }
        for block in view.blocks where block.kind.isContainer {
            guard let parts = view.embedViews[block.id]?.view as? PartsView else { continue }
            for part in block.parts { if let text = parts.texts[part.id] { #expect(BlockTextView.same(text.blocks, block.contents(of: part.id)), comment) } }
        }
    }
}

@MainActor
extension BlockEditor {
    /// Call it once everything has been laid out.
    func checkHeights(_ comment: Comment? = nil) {
        for block in view.blocks where block.kind.isContainer {
            guard let parts = view.embedViews[block.id]?.view as? PartsView, !parts.isHidden, parts.bounds.width > 0 else { continue }
            let width = parts.bounds.width, now = PartHeights.afresh { (format.embed(block.kind) as? PartsEmbed)?.layout(block, width: width, format: format) }
            #expect(format.height(of: block, width: width) == now?.height && parts.arrangement == now, comment)
            #expect(abs(parts.bounds.height - (now?.height ?? 0)) < 1, comment)
        }
    }
}

@MainActor @Suite(.serialized)
struct TabsTests {
    private func words(_ texts: String...) -> [Block] { texts.map { Block(.paragraph, RichText($0)) } }

    private func open(_ before: [Block], _ contents: [[Block]], _ after: [Block], width: CGFloat = 834) throws -> (typist: Typist, tabs: UUID) {
        var tabs = Block.tabs(contents.indices.map { "T\($0 + 1)" })
        for (part, blocks) in zip(tabs.parts, contents) { tabs.setContents(blocks, of: part.id) }
        let typist = Typist(BlockTree.flatten(before + [tabs] + after))
        typist.window.makeKeyAndVisible()
        typist.layOut(width: width)
        try #require(typist.view.embedViews[tabs.id]?.view is TabsView)
        return (typist, tabs.id)
    }

    private func view(_ typist: Typist, _ id: UUID) throws -> TabsView {
        typist.layOut()
        return try #require(typist.view.embedViews[id]?.view as? TabsView)
    }

    /// The tab on show.
    private func text(_ typist: Typist, _ id: UUID) throws -> BlockTextView {
        let view = try view(typist, id)
        #expect(view.shownTexts.count == 1 && view.texts.values.filter { !$0.isHidden }.count == 1)
        return try #require(view.shownTexts.first)
    }

    private func press(_ typist: Typist, _ id: UUID, _ index: Int) throws {
        let part = try #require(typist.editor.block(id)?.parts[index].id)
        typist.view.open(tab: part, of: id, takingCaret: true)
        typist.layOut()
        #expect(try view(typist, id).open == part)
    }

    /// The document with tabs as [name:a,b|name:c], and a star by the one on show.
    private func shape(_ editor: BlockEditor) -> [String] {
        BlockTree.nest(editor.document.blocks).map { block in
            guard block.kind.isContainer else { return block.kind.isText ? block.text.plain : block.kind.rawValue }
            let open = block.kind == .tabs ? editor.format.openTab(block) : nil
            return "[" + block.parts.map { part in (part.id == open ? "*" : "") + part.name + ":" + block.contents(of: part.id).map { $0.kind.isText ? $0.text.plain : $0.kind.rawValue }.joined(separator: ",") }.joined(separator: "|") + "]"
        }
    }

    private func wait(_ condition: () -> Bool) async throws { for _ in 0..<50 where !condition() { try await Task.sleep(for: .milliseconds(20)) } }

    @Test func madeFromTheMenu() async throws {
        let typist = Typist([Block()])
        typist.window.makeKeyAndVisible()
        _ = typist.view.becomeFirstResponder()
        typist.type("/tabs")
        #expect(typist.view.slash?.menu.shown == [.tabs])
        typist.type("\n")
        try await wait { typist.editor.text.isPart }
        #expect(typist.editor.text.isFirstResponder && shape(typist.editor) == ["[*Tab 1:|Tab 2:]", ""])
        let text = typist.editor.text
        typist.write("/", in: text)
        #expect(text.slash?.menu.shown.contains { $0.makesContainer } == false)
        typist.write("to-do\nmilk", in: text)
        #expect(shape(typist.editor) == ["[*Tab 1:milk|Tab 2:]", ""] && text.blocks[0].kind == .todo)
        typist.checkParts()
    }

    @Test func goingBetweenThemChangesNothing() throws {
        let (typist, id) = try open(words("top"), [words("one", "two", "three", "four"), words("b")], words("end"))
        var changes = 0, opened = 0
        typist.editor.onChange = { changes += 1 }
        typist.editor.onOpenTab = { opened += 1 }
        let before = typist.editor.document, tall = try view(typist, id).bounds.height, first = try text(typist, id)
        _ = first.becomeFirstResponder()
        try press(typist, id, 1)
        let second = try text(typist, id)
        #expect(second !== first && second.isFirstResponder && typist.editor.text === second && first.isHidden)
        #expect(try view(typist, id).bounds.height < tall - 40, "only as tall as the tab on show")
        #expect(typist.editor.document == before && !typist.view.history.canUndo && changes == 0 && opened == 1)
        #expect(second.keyCommands?.contains { $0.input == "\t" && $0.modifierFlags == .control } == true)
        typist.editor.run(.tab(.next))
        #expect(try text(typist, id) === first && first.isFirstResponder)
        typist.editor.run(.tab(.previous))
        typist.write("x", in: second)
        #expect(shape(typist.editor) == ["top", "[T1:one,two,three,four|*T2:xb]", "end"])
        // The caret elsewhere stays there.
        _ = typist.view.becomeFirstResponder()
        typist.caret(0, 1)
        try press(typist, id, 0)
        #expect(typist.view.isFirstResponder && typist.view.selectedRange.location == 1)
        typist.checkParts()
    }

    @Test func undoGoesToTheTabItWasIn() throws {
        let (typist, id) = try open(words("top"), [words("a"), words("b"), words("c")], words("end"))
        _ = try text(typist, id).becomeFirstResponder()
        typist.write("1", in: try text(typist, id))
        try press(typist, id, 1)
        typist.write("2", in: try text(typist, id))
        try press(typist, id, 2)
        #expect(shape(typist.editor)[1] == "[T1:1a|T2:2b|*T3:c]")
        typist.editor.run(.undo)
        typist.layOut()
        #expect(try shape(typist.editor)[1] == "[T1:1a|*T2:b|T3:c]" && typist.editor.text === text(typist, id) && typist.editor.text.isFirstResponder)
        _ = typist.view.becomeFirstResponder()
        typist.editor.run(.undo)
        typist.layOut()
        #expect(try shape(typist.editor)[1] == "[*T1:a|T2:b|T3:c]" && typist.editor.text === text(typist, id))
        typist.editor.run(.redo)
        typist.editor.run(.redo)
        typist.layOut()
        #expect(shape(typist.editor)[1] == "[T1:1a|*T2:2b|T3:c]")
        typist.checkParts()
    }

    @Test func addRenameMoveAndDelete() throws {
        let (typist, id) = try open(words("top"), [words("a"), words("b")], words("end"))
        _ = try text(typist, id).becomeFirstResponder()
        typist.editor.run(.tab(.add))
        typist.layOut()
        #expect(shape(typist.editor)[1] == "[T1:a|*Tab 3:|T2:b]" && typist.editor.text.isFirstResponder && typist.editor.text.isPart)
        typist.write("new", in: typist.editor.text)
        typist.view.rename(tab: try #require(view(typist, id).open), of: id, to: " Plans  🎈 ")
        #expect(shape(typist.editor)[1] == "[T1:a|*Plans 🎈:new|T2:b]")
        typist.editor.run(.tab(.moveRight))
        #expect(shape(typist.editor)[1] == "[T1:a|T2:b|*Plans 🎈:new]")
        #expect(!typist.view.canRun(.moveRight, tab: try #require(view(typist, id).open), of: id))
        typist.checkParts()
        typist.editor.run(.tab(.delete))
        typist.layOut()
        #expect(shape(typist.editor)[1] == "[T1:a|*T2:b]" && typist.editor.text.isFirstResponder && typist.editor.text.blocks[0].text.plain == "b")
        typist.editor.run(.undo)
        typist.layOut()
        #expect(shape(typist.editor)[1] == "[T1:a|T2:b|*Plans 🎈:new]" && typist.editor.text.isFirstResponder, "back, and on show")
        for _ in 0..<10 where typist.view.history.canUndo { typist.editor.run(.undo) }
        #expect(shape(typist.editor) == ["top", "[*T1:a|T2:b]", "end"])
        for _ in 0..<10 where typist.view.history.canRedo { typist.editor.run(.redo) }
        #expect(shape(typist.editor) == ["top", "[T1:a|*T2:b]", "end"])
        typist.checkParts()
        // Without the caret in them, as from the tab's own menu.
        _ = typist.view.becomeFirstResponder()
        typist.view.run(.delete, tab: try #require(typist.editor.block(id)?.parts[0].id), of: id)
        #expect(shape(typist.editor)[1] == "[*T2:b]")
        #expect(!typist.view.canRun(.delete, tab: try #require(view(typist, id).open), of: id), "the last one goes with the tabs")
        typist.editor.run(.undo)
        #expect(shape(typist.editor)[1] == "[*T1:a|T2:b]")
        typist.checkParts()
    }

    @Test func allOfThemAtOnce() throws {
        let (typist, id) = try open(words("top"), [words("a", "a2"), words("b")], words("end"))
        _ = try text(typist, id).becomeFirstResponder()
        typist.editor.run(.tab(.moveUp))
        #expect(shape(typist.editor) == ["[*T1:a,a2|T2:b]", "top", "end"] && typist.editor.text.isPart && typist.editor.text.isFirstResponder)
        typist.editor.run(.tab(.moveDown))
        typist.editor.run(.tab(.duplicate))
        #expect(shape(typist.editor) == ["top", "[*T1:a,a2|T2:b]", "[*T1:a,a2|T2:b]", "end"])
        typist.checkParts()
        typist.editor.run(.undo)
        typist.editor.run(.tab(.moveOut))
        #expect(shape(typist.editor) == ["top", "[*T1:a2|T2:b]", "a", "end"])
        typist.editor.run(.undo)
        _ = try text(typist, id).becomeFirstResponder()
        typist.editor.run(.tab(.takeApart))
        #expect(shape(typist.editor) == ["top", "T1", "a", "a2", "T2", "b", "end"] && typist.view.isFirstResponder)
        typist.editor.run(.undo)
        typist.layOut()
        _ = try text(typist, id).becomeFirstResponder()
        typist.editor.run(.tab(.deleteAll))
        #expect(shape(typist.editor) == ["top", "end"] && typist.view.isFirstResponder)
        for _ in 0..<10 where typist.view.history.canUndo { typist.editor.run(.undo) }
        #expect(shape(typist.editor) == ["top", "[*T1:a,a2|T2:b]", "end"])
        typist.checkParts()
    }

    @Test func goingToABlockOpensItsTab() throws {
        let heading = Block(.heading1, "Hidden"), (typist, id) = try open([Block(.contents)] + words("top"), [words("a"), [heading] + words("under")], words("end"))
        #expect(typist.editor.headings.map(\.title) == ["Hidden"])
        let list = try #require(typist.view.embedViews[typist.view.blocks[0].id]?.view as? ContentsBlockView)
        list.layoutIfNeeded()
        list.rows[0].sendActions(for: .touchUpInside)
        typist.layOut()
        #expect(shape(typist.editor)[2] == "[T1:a|*T2:Hidden,under]" && typist.editor.text.selection.start.block == heading.id)
        try press(typist, id, 0)
        typist.editor.reveal(heading.id, flashing: true)
        #expect(try text(typist, id).subviews.contains { $0.accessibilityIdentifier == "flash" })
        // Folded there, and unfolded to get to what's under it.
        let under = try #require(typist.editor.block(id)?.contents[2].id)
        typist.editor.folded = [heading.id]
        try press(typist, id, 0)
        typist.editor.reveal(under)
        #expect(typist.editor.folded.isEmpty && typist.editor.text.selection.start.block == under)
        typist.checkParts()
    }

    @Test func changesFromAnotherDevice() throws {
        let (typist, id) = try open(words("top"), [words("a"), words("b")], words("end"))
        try press(typist, id, 1)
        let second = try text(typist, id)
        _ = second.becomeFirstResponder()
        second.selectedRange = NSRange(location: 1, length: 0)
        var other = typist.editor.document, tree = BlockTree.nest(other.blocks)
        tree[1].renameTab(tree[1].parts[0].id, to: "Theirs")
        tree[1].change(tree[1].contents[0].id) { $0.text = "a more" }
        other.update(to: tree, by: "other")
        typist.write("!", in: second)
        typist.editor.merge(other)
        typist.layOut()
        #expect(shape(typist.editor)[1] == "[Theirs:a more|*T2:b!]" && second.isFirstResponder && second.selectedRange.location == 2)
        // Theirs deletes the tab being written in, before hearing of that.
        BlockTree.remove(part: tree[1].parts[1].id, of: id, in: &tree)
        other.update(to: tree, by: "other")
        typist.editor.merge(other)
        typist.layOut()
        #expect(shape(typist.editor)[1] == "[*Theirs:a more,b!]" && typist.editor.text.isFirstResponder)
        typist.checkParts()
    }

    // MARK: Dragging

    private final class Drag: UIPanGestureRecognizer {
        var now = UIGestureRecognizer.State.possible, point = CGPoint.zero
        override var state: UIGestureRecognizer.State { get { now } set { now = newValue } }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    @Test func draggingIntoATab() async throws {
        let (typist, id) = try open(words("top", "next"), [words("a"), words("b")], words("end"))
        let host = try #require(typist.view.host), tabs = try view(typist, id), pan = Drag(), ids = typist.view.blocks.map(\.id)
        func go(_ state: UIGestureRecognizer.State, _ point: CGPoint) { (pan.now, pan.point) = (state, point); host.dragged(pan) }
        func pick(_ id: UUID) { typist.layOut(); host.hovered = id; host.placeHandle(); #expect(!host.handle.isHidden); go(.began, host.handle.center) }
        let button = try #require(tabs.bar.subviews.first { $0.accessibilityLabel == "T2" }), over = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: host.overlay)
        pick(ids[0])
        go(.changed, over)
        #expect(!host.dropLine.isHidden)
        go(.ended, over)
        #expect(shape(typist.editor) == ["next", "[T1:a|*T2:b,top]", "end"], "and shown where it went")
        // Waiting over it opens it.
        try press(typist, id, 0)
        pick(ids[1])
        typist.layOut()
        let there = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: host.overlay)
        go(.changed, there)
        let part = try #require(typist.editor.block(id)?.parts[1].id)
        try await wait { typist.editor.openTabs[id] == part }
        typist.layOut()
        let second = try text(typist, id), first = try #require(second.visibleBlocks().first), frame = host.frame(of: first.fragment, in: second)
        go(.changed, CGPoint(x: frame.midX, y: frame.minY + 2))
        go(.ended, CGPoint(x: frame.midX, y: frame.minY + 2))
        #expect(shape(typist.editor) == ["[T1:a|*T2:next,b,top]", "end"])
        #expect(host.hoveredTab == nil)
        // The row of names has the handle for all of it.
        typist.layOut()
        host.hovered = id
        host.placeHandle()
        #expect(host.handledBlocks?.text === typist.view && !tabs.options.isEmpty)
        pick(id)
        let last = try #require(host.shown(ids[3])), end = host.frame(of: last.block, in: last.text)
        go(.changed, CGPoint(x: end.minX, y: end.maxY + 5))
        go(.ended, CGPoint(x: end.minX, y: end.maxY + 5))
        #expect(shape(typist.editor) == ["end", "[T1:a|*T2:next,b,top]"])
        for _ in 0..<3 { typist.editor.run(.undo) }
        #expect(shape(typist.editor) == ["top", "next", "[T1:a|*T2:b]", "end"])
        typist.checkParts()
    }

    // MARK: Looks

    @Test func manyTabsScrollOnANarrowScreen() throws {
        let (typist, id) = try open(words("top"), (0..<12).map { words("\($0)") }, words("end"), width: 375)
        let bar = try view(typist, id).bar
        #expect(bar.contentSize.width > bar.bounds.width + 100 && bar.frame.width == typist.view.textContainer.size.width)
        try press(typist, id, 11)
        let last = try #require(bar.subviews.first { $0.accessibilityLabel == "T12" })
        #expect(last.accessibilityTraits.contains(.selected) && last.accessibilityValue == "12 of 12" && bar.accessibilityTraits.contains(.tabBar))
        #expect(last.accessibilityCustomActions?.map(\.name) == ["Rename tab…", "Move tab left", "Delete tab"])
        #expect(last.frame.maxX <= bar.contentSize.width && last.frame.height >= 34)
    }

    @Test func printsOneAfterAnother() throws {
        var tabs = Block.tabs(["Outward", "Return"])
        tabs.setContents([Block(.heading2, "Trains")] + (0..<40).map { Block(.paragraph, RichText("Line \($0)")) }, of: tabs.parts[0].id)
        tabs.setContents(words("Boats"), of: tabs.parts[1].id)
        let document = BlockDocument([Block(.contents), tabs] + words("After"))
        let pdf = try #require(PDFDocument(data: BlockRenderer(document, width: 451) { _ in nil }.pdf(title: "Test")))
        func place(_ words: String) throws -> (page: Int, up: CGFloat) {
            let found = try #require(pdf.findString(words).last), page = try #require(found.pages.first)
            return (pdf.index(for: page), found.bounds(for: page).midY)
        }
        let places = try ["Outward", "Trains", "Line 39", "Return", "Boats", "After"].map(place)
        #expect(zip(places, places.dropFirst()).allSatisfy { $0.page < $1.page || ($0.page == $1.page && $0.up > $1.up) }, "\(places)")
        #expect(pdf.findString("Outward").count == 1 && pdf.findString("Trains").count == 2, "the contents list the headings and not the names")
    }

    /// As for columns: hundreds of random edits, never a contradiction, and undo finds its way back.
    @Test(arguments: 0..<10) func survivesAnything(seed: Int) throws {
        var random = EditorDocumentTests.SystemSeed(state: UInt64(seed * 719 + 3)), columns = Block.columns(2)
        columns.setContents(words("in a column"), of: columns.parts[0].id)
        let (typist, _) = try open([Block(.heading1, "Title")] + words("some words"), [[Block(.bullet, "one"), Block(.todo, "two", indent: 1)], words("right"), [Block(.divider)] + words("c")], [columns] + words("end"))
        let start = typist.view.blocks
        var log: [String] = []
        for _ in 0..<70 {
            typist.layOut()
            typist.checkHeights("\(log.suffix(6))")
            let texts = [typist.view] + typist.view.partTexts, text = texts.randomElement(using: &random)!
            _ = text.becomeFirstResponder()
            let a = Int.random(in: 0..<text.string.length, using: &random), b = min(a + Int.random(in: 0..<12, using: &random), text.string.length - 1)
            text.selectedRange = NSRange(location: a, length: Bool.random(using: &random) ? b - a : 0)
            log.append("\(text.isPart ? "part" : "main") \(a)-\(b)")
            switch Int.random(in: 0..<10, using: &random) {
            case 0, 1: let words = ["x", "\n", "- ", "**b**", " ", "---"].randomElement(using: &random)!; log.append("type \(words)"); typist.write(words, in: text)
            case 2: log.append("delete"); if text.textView(text, shouldChangeTextIn: text.selectedRange, replacementText: "") { text.deleteBackward() }
            case 3: let kind = BlockCommand.insertable.filter { $0 != .addImage }.randomElement(using: &random)!; log.append(kind.title); text.run(kind)
            case 4: let command = [BlockCommand.moveUp, .moveDown, .indent, .outdent, .putBeside, .delete].randomElement(using: &random)!; log.append(command.title); text.run(command)
            case 5, 6: let command = TabCommand.allCases.filter { $0 != .rename }.randomElement(using: &random)!; log.append(command.title); if typist.editor.document.blocks.count < 60 || command != .duplicate { text.run(.tab(command)) }
            case 7:
                let list = BlockTree.flatten(typist.view.blocks), moved = list.randomElement(using: &random)!, target = list.randomElement(using: &random)!
                log.append("move \(moved.kind.rawValue)")
                if moved.id != target.id, target.place?.container != moved.id {
                    let spot: BlockTree.Spot = [.before(target.id), .after(target.id), .leftOf(target.id), .rightOf(target.id)].randomElement(using: &random)!
                    typist.view.rearrange("Move") { $0 = BlockTree.move([moved.id], to: spot, in: $0) }
                }
            case 8:
                guard let (id, info) = typist.view.tabs.randomElement(using: &random) else { continue }
                let part = info.block(RichText()).parts.randomElement(using: &random)!.id
                log.append("open or rename")
                if Bool.random(using: &random) { typist.view.open(tab: part, of: id, takingCaret: true) } else { typist.view.rename(tab: part, of: id, to: "Name \(a)") }
            default: log.append("undo"); if Bool.random(using: &random) { typist.editor.run(.undo) } else { typist.editor.run(.undo); typist.editor.run(.redo) }
            }
            typist.checkParts("\(log.suffix(6))")
        }
        let end = typist.view.blocks
        var steps = 0
        while typist.view.history.canUndo, steps < 400 { typist.view.history.undo(); steps += 1 }
        #expect(BlockTextView.same(typist.view.blocks, start), "\(log)")
        for _ in 0..<steps { typist.view.history.redo() }
        #expect(BlockTextView.same(typist.view.blocks, end), "\(log.suffix(8))")
        typist.checkParts()
    }
}
#endif
