#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

/// Types as a person would, by way of the same questions the system asks before each change.
@MainActor
final class Typist {
    let editor: BlockEditor
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
    var view: BlockTextView { editor.view }

    init(_ blocks: [Block] = []) {
        editor = BlockEditor(BlockDocument(blocks), device: "test")
        let host = BlockEditorHost(editor.view)
        host.frame = window.bounds
        window.addSubview(host)
        window.isHidden = false
        host.layoutIfNeeded()
    }

    func type(_ text: String) {
        for character in text {
            let character = String(character)
            if view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: character) { view.insertText(character) }
        }
    }

    func delete(_ times: Int = 1) {
        for _ in 0..<times {
            if view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: "") { view.deleteBackward() }
        }
    }

    func caret(_ block: Int, _ offset: Int, to end: (Int, Int)? = nil) {
        let blocks = view.blocks
        let start = BlockTextView.Place(block: blocks[block].id, offset: offset)
        view.select(.init(start, end.map { .init(block: blocks[$0.0].id, offset: $0.1) }))
    }

    /// The document as Markdown-like lines, with the caret as |.
    var page: [String] {
        let selection = view.selection
        return view.blocks.map { block in
            var text = block.text.plain as NSString
            if !block.kind.isText { text = "~" }
            for place in [selection.end, selection.start] where place.block == block.id { text = text.replacingCharacters(in: NSRange(location: min(place.offset, text.length), length: 0), with: "|") as NSString }
            if view.selectedRange.length == 0 { text = text.replacingOccurrences(of: "||", with: "|") as NSString }
            let mark = [BlockKind.heading1: "# ", .heading2: "## ", .heading3: "### ", .bullet: "- ", .numbered: "1. ", .todo: block.isDone ? "[x] " : "[] ", .quote: "> ", .callout: "! ", .code: "` ", .divider: "---", .image: "img"][block.kind] ?? ""
            return String(repeating: "  ", count: block.indent) + mark + (text as String)
        }
    }

    /// Nothing about the text may contradict itself, whatever has been done to it.
    func check(_ comment: Comment? = nil) {
        let string = view.string
        #expect(string.length > 0 && string.character(at: string.length - 1) == 10, comment)
        var ids: Set<UUID> = []
        BlockText.eachBlock(in: view.textStorage) { info, range in
            #expect(ids.insert(info.id).inserted, comment)
            var covered = NSRange()
            _ = self.view.textStorage.attribute(.block, at: range.location, longestEffectiveRange: &covered, in: range)
            #expect(covered == range, comment)
            let hasObject = string.substring(with: range).contains(BlockText.object)
            #expect(hasObject == !info.kind.isText, comment)
        }
        #expect(NSMaxRange(self.view.selectedRange) < string.length, comment)
        #expect(view.textLayoutManager != nil, "still on TextKit 2")
    }
}

@MainActor @Suite(.serialized)
struct TypingTests {
    @Test func markdownStartsBlocks() {
        for (typed, expected) in [("# T", "# T|"), ("## T", "## T|"), ("### T", "### T|"), ("- a", "- a|"), ("* a", "- a|"), ("1. a", "1. a|"), ("[] a", "[] a|"),
                                  ("[x] a", "[x] a|"), ("> a", "> a|"), ("```a", "` a|"), ("#a b", "#a b|")] {
            let typist = Typist()
            typist.type(typed)
            #expect(typist.page == [expected], "\(typed)")
            typist.check()
        }
        let typist = Typist()
        typist.type("---after")
        #expect(typist.page == ["---~", "after|"])
        typist.check()
    }

    @Test func markdownStylesWords() {
        let typist = Typist()
        typist.type("a **bold** b *it* c `code` d ~~no~~ e ==hi== 2 * 3 * 4 snake_case_x ")
        let runs = typist.view.blocks[0].text.runs
        #expect(runs.filter { !$0.styles.isEmpty } == [.init("bold", [.bold]), .init("it", [.italic]), .init("code", [.code]), .init("no", [.strikethrough]), .init("hi", [.highlight])])
        #expect(typist.view.blocks[0].text.plain == "a bold b it c code d no e hi 2 * 3 * 4 snake_case_x ")
    }

    @Test func returnSplitsAndContinues() {
        let typist = Typist()
        typist.type("# Title\nwords\n- one\ntwo\n\nafter")
        #expect(typist.page == ["# Title", "words", "- one", "- two", "after|"])
        typist.caret(1, 3)
        typist.type("\n")
        #expect(typist.page == ["# Title", "wor", "|ds", "- one", "- two", "after"])
        typist.caret(0, 0)
        typist.type("\n")
        #expect(typist.page[0...1] == ["", "# |Title"])
        typist.check()
    }

    @Test func aNewItemIsNotDone() {
        let typist = Typist([Block(.todo, "one", props: ["done": .bool(true)])])
        typist.caret(0, 3)
        typist.type("\ntwo")
        #expect(typist.page == ["[x] one", "[] two|"])
    }

    @Test func boxesHoldLinesUntilTwoReturns() {
        let typist = Typist()
        typist.type("> one\ntwo\n\nout")
        #expect(typist.page == ["> one\ntwo", "out|"])
        typist.check()
    }

    @Test func deleteAtTheStartUndoesOneThingAtATime() {
        let typist = Typist([Block(.paragraph, "above"), Block(.bullet, "item", indent: 1)])
        typist.caret(1, 0)
        typist.delete()
        #expect(typist.page == ["above", "- |item"])
        typist.delete()
        #expect(typist.page == ["above", "|item"])
        typist.delete()
        #expect(typist.page == ["above|item"])
        typist.check()
    }

    @Test func deletingAcrossBlocksJoinsThem() {
        let typist = Typist([Block(.heading1, "Title"), Block(.bullet, "gone"), Block(.paragraph, "the end")])
        typist.caret(0, 2, to: (2, 4))
        typist.delete()
        #expect(typist.page == ["# Ti|end"])
        typist.view.undoManager?.undo()
        #expect(typist.view.blocks.map(\.text.plain) == ["Title", "gone", "the end"])
        typist.caret(0, 2, to: (2, 4))
        typist.type("X")
        #expect(typist.page == ["# TiX|end"])
        typist.check()
    }

    @Test func imagesAreNeverJoinedToWords() {
        let picture = Block.image("a.png", width: 100, height: 50)
        let typist = Typist([Block(.paragraph, "a"), picture, Block(.paragraph, "b")])
        typist.caret(2, 0)
        typist.delete()
        #expect(typist.view.selectedRange == NSRange(location: 2, length: 1), "selected first")
        typist.type("x")
        #expect(typist.view.blocks.map(\.text.plain) == ["a", "x", "b"] && !typist.view.blocks.contains { $0.kind == .image })
        typist.view.undoManager?.undo()
        #expect(typist.view.blocks[1].hasSameContent(as: picture) && typist.view.blocks[1].id == picture.id)
        typist.caret(1, 1)
        typist.type("after")
        #expect(typist.view.blocks.map(\.text.plain) == ["a", "", "after", "b"])
        typist.check()
    }

    @Test func undoTakesTypingBackInPieces() {
        let typist = Typist()
        typist.type("one two")
        typist.caret(0, 0)
        typist.type("X")
        typist.view.undoManager?.undo()
        #expect(typist.page == ["|one two"])
        typist.view.undoManager?.undo()
        #expect(typist.page == ["|"] && typist.view.undoManager?.canUndo == false)
        typist.view.undoManager?.redo()
        #expect(typist.page == ["one two|"])
        typist.type("!")
        #expect(typist.view.undoManager?.canRedo == false)
    }

    /// As ⌥⌫ does, without asking the editor.
    @Test func wordsTheSystemJoinsToAnImageComeApart() {
        let picture = Block.image("a.png", width: 100, height: 50)
        let typist = Typist([picture, Block(.quote, "b")])
        let view = typist.view, start = view.position(from: view.beginningOfDocument, offset: 1)!
        view.replace(view.textRange(from: start, to: view.position(from: start, offset: 1)!)!, withText: "")
        #expect(typist.view.blocks.map(\.kind) == [.image, .quote] && typist.view.blocks[1].text == "b")
        typist.check()
        typist.view.undoManager?.undo()
        #expect(typist.view.blocks.map(\.kind) == [.image, .quote])
        typist.check()
    }

    @Test func undoGoesAllTheWayBack() {
        let start = [Block(.paragraph, "start"), Block(.numbered, "one")]
        let typist = Typist(start)
        typist.caret(0, 5)
        typist.type(" more")
        typist.type("\n# ")
        typist.type("Head")
        for command in [BlockCommand.moveDown, .turnInto(.quote), .duplicate] { typist.view.run(command) }
        let end = typist.view.blocks
        for _ in 0..<12 where typist.view.undoManager?.canUndo == true { typist.view.undoManager?.undo() }
        #expect(typist.view.blocks == start)
        typist.check()
        for _ in 0..<12 where typist.view.undoManager?.canRedo == true { typist.view.undoManager?.redo() }
        #expect(typist.view.blocks == end)
    }
}

@MainActor @Suite(.serialized)
struct CommandTests {
    @Test func stylesSelectedWordsAcrossBlocks() {
        let typist = Typist([Block(.paragraph, "one two"), Block(.bullet, "three")])
        typist.caret(0, 4, to: (1, 3))
        typist.editor.run(.style(.bold))
        #expect(typist.view.blocks[0].text.runs == [.init("one "), .init("two", [.bold])] && typist.view.blocks[1].text.runs == [.init("thr", [.bold]), .init("ee")])
        #expect(typist.editor.state.styles == [.bold] && typist.view.selectedRange.length == 7)
        typist.editor.run(.style(.bold))
        #expect(typist.view.blocks.allSatisfy { $0.text.runs.count == 1 })
    }

    @Test func choosesAStyleForTheNextWords() {
        let typist = Typist()
        typist.type("a ")
        typist.editor.run(.style(.italic))
        typist.type("b")
        typist.editor.run(.style(.italic))
        typist.type("c")
        #expect(typist.view.blocks[0].text.runs == [.init("a "), .init("b", [.italic]), .init("c")])
    }

    @Test func movesABlockWithWhatIsBeneathIt() {
        let typist = Typist([Block(.bullet, "a"), Block(.bullet, "a1", indent: 1), Block(.bullet, "b"), Block(.bullet, "b1", indent: 1), Block(.paragraph, "c")])
        typist.caret(0, 1)
        typist.editor.run(.moveDown)
        #expect(typist.page == ["- b", "  - b1", "- a|", "  - a1", "c"])
        typist.editor.run(.moveDown)
        #expect(typist.page == ["- b", "  - b1", "c", "- a|", "  - a1"])
        typist.editor.run(.moveUp)
        typist.view.move(typist.view.paragraph(at: 0), to: typist.view.string.length)
        #expect(typist.page.last == "- b")
        typist.check()
    }

    @Test func indentsOneStepAtMost() {
        let typist = Typist([Block(.bullet, "a"), Block(.bullet, "b")])
        typist.caret(0, 0)
        typist.editor.run(.indent)
        typist.caret(1, 0)
        typist.editor.run(.indent)
        typist.editor.run(.indent)
        #expect(typist.page == ["- a", "  - |b"])
    }

    /// The number is drawn from the first character, so typing one mustn't lose it.
    @Test func typingKeepsAnItemsNumber() {
        let typist = Typist()
        func numbers() -> [Int?] {
            var result: [Int?] = []
            BlockText.eachBlock(in: typist.view.textStorage) { _, range in result.append(typist.view.textStorage.attribute(.number, at: range.location, effectiveRange: nil) as? Int) }
            return result
        }
        typist.type("1. a\n")
        #expect(numbers() == [1, 2])
        typist.type("b")
        #expect(numbers() == [1, 2])
        typist.type("c\nd")
        #expect(numbers() == [1, 2, 3])
        typist.caret(1, 0)
        typist.type("x")
        #expect(numbers() == [1, 2, 3])
        typist.delete()
        typist.view.undoManager?.undo()
        #expect(numbers() == [1, 2, 3])
        // The system can delete the end of an item by itself, as when deleting back a word.
        typist.view.textStorage.replaceCharacters(in: NSRange(location: 1, length: 1), with: "")
        typist.view.textViewDidChange(typist.view)
        #expect(numbers() == [1, 2])
        typist.check()
    }

    @Test func draggingTheHandleMovesABlock() throws {
        final class Drag: UIPanGestureRecognizer {
            var now = UIGestureRecognizer.State.possible, y: CGFloat = 0
            override var state: UIGestureRecognizer.State { get { now } set { now = newValue } }
            override func location(in view: UIView?) -> CGPoint { CGPoint(x: 40, y: y) }
        }
        let typist = Typist([Block(.numbered, "one"), Block(.numbered, "two"), Block(.numbered, "three")])
        let host = try #require(typist.view.host)
        _ = typist.view.becomeFirstResponder()
        typist.caret(0, 0)
        host.layoutIfNeeded()
        typist.view.layoutIfNeeded()
        // A Mac's buttons keep the mouse to themselves.
        #expect(!((host.handle as UIView) is UIControl))
        #expect(!host.handle.isHidden)
        #expect(host.hitTest(host.handle.center, with: nil) === host.handle)
        let drag = Drag()
        func go(_ state: UIGestureRecognizer.State, _ y: CGFloat) {
            (drag.now, drag.y) = (state, y)
            host.dragged(drag)
        }
        go(.began, host.handle.center.y)
        go(.changed, 600)
        go(.ended, 600)
        #expect(typist.view.blocks.map(\.text.plain) == ["two", "three", "one"])
        typist.check()
    }

    @Test func numbersFollowTheList() {
        let typist = Typist([Block(.numbered, "a"), Block(.numbered, "a1", indent: 1), Block(.numbered, "b"), Block(.paragraph, "x"), Block(.numbered, "c")])
        func numbers() -> [Int?] {
            var result: [Int?] = []
            BlockText.eachBlock(in: typist.view.textStorage) { _, range in result.append(typist.view.textStorage.attribute(.number, at: range.location, effectiveRange: nil) as? Int) }
            return result
        }
        #expect(numbers() == [1, 1, 2, nil, 1])
        typist.caret(3, 0)
        typist.editor.run(.delete)
        #expect(numbers() == [1, 1, 2, 3])
    }

    @Test func deletesTheLastBlockLeft() {
        let typist = Typist([Block(.heading1, "only")])
        typist.editor.run(.delete)
        #expect(typist.page == ["|"])
        typist.check()
    }

    @Test func slashMenuNarrowsAndPicks() {
        let typist = Typist()
        typist.type("/")
        #expect(typist.view.slash?.menu.shown.count == BlockCommand.insertable.count - 1, "no images without somewhere to get them")
        typist.type("h2")
        #expect(typist.view.slash?.menu.shown == [.turnInto(.heading2)])
        typist.type("\n")
        #expect(typist.page == ["## |"] && typist.view.slash == nil)
        typist.type("a and/or b")
        #expect(typist.view.slash == nil && typist.page == ["## a and/or b|"])
        typist.type(" /zzz")
        #expect(typist.view.slash == nil)
        typist.check()
    }

    @Test func pastesBlocksIntoWords() {
        let typist = Typist([Block(.paragraph, "start end")])
        typist.caret(0, 6)
        typist.view.insert([Block(.paragraph, "one"), Block(.bullet, "two"), Block(.paragraph, "three ")])
        #expect(typist.page == ["start one", "- two", "three |end"])
        typist.caret(1, 1)
        typist.view.insert([Block(.paragraph, RichText([.init("B", [.bold])]))])
        #expect(typist.page[1] == "- tB|wo")
        typist.view.insert([.image("a.png", width: 10, height: 10)])
        #expect(typist.page == ["start one", "- tB", "img~|", "- wo", "three end"])
        typist.check()
    }

    @Test func pastingInAnEmptyItemLeavesNoneBehind() {
        let typist = Typist([Block(.todo, "shoes")])
        typist.caret(0, 5)
        typist.type("\n")
        typist.view.insert(markdown: "# Title\n\n- one\n\n```\ncode\n```\n")
        #expect(typist.page.count == 4 && typist.page.last?.contains("code") == true, "\(typist.page)")
        typist.check()
    }

    @Test func pasteReadsHTMLAndMarkdown() {
        let typist = Typist()
        typist.editor.insert(markdown: "# Title\n\n- a\n- b")
        #expect(typist.page == ["# Title", "- a", "- b|"])
        typist.caret(2, 1)
        typist.type("\n\n")
        typist.view.insert(HTML.read("<h2>Web</h2><p>Some <b>bold</b></p>"))
        #expect(typist.page == ["# Title", "- a", "- b", "## Web", "Some bold|"])
    }

    @Test func pastingPartOfALineKeepsItsSpaces() {
        let typist = Typist([Block(.paragraph, "one")])
        typist.caret(0, 3)
        typist.editor.insert(markdown: " **two** ")
        #expect(typist.page == ["one two |"])
    }

    @Test func linksNeedARealAddress() {
        #expect(BlockTextView.address("example.com/a") == "https://example.com/a" && BlockTextView.address("me@a.com") == "mailto:me@a.com")
        #expect(BlockTextView.address("javascript:alert(1)") == nil && BlockTextView.address("file:///etc") == nil && BlockTextView.address("two words") == nil)
    }
}

@MainActor @Suite(.serialized)
struct EditorDocumentTests {
    @Test func savesOnlyWhatChanged() {
        let typist = Typist([Block(.paragraph, "one"), Block(.paragraph, "two")])
        var changes = 0
        typist.editor.onChange = { changes += 1 }
        typist.caret(1, 3)
        typist.type("!")
        let document = typist.editor.document
        #expect(changes > 0 && document.blocks[0].version.isEmpty && document.blocks[1].version.counts == ["test": 1] && document.order.isEmpty)
    }

    @Test func mergingKeepsTheCaretAndUnsavedWords() {
        let typist = Typist([Block(.paragraph, "one"), Block(.paragraph, "two")])
        var other = typist.editor.document
        other.update(to: [Block(.heading1, "New")] + other.blocks, by: "pad")
        typist.caret(1, 3)
        typist.type("!")
        typist.editor.merge(other)
        #expect(typist.page == ["# New", "one", "two!|"])
        let versions = typist.editor.document
        typist.editor.merge(other)
        #expect(typist.editor.document == versions)
        typist.check()
    }

    @Test func unknownBlocksSurviveEditing() {
        let board = Block(BlockKind("board"), "Sprint", props: ["columns": .array([.string("Doing")])])
        let typist = Typist([Block(.paragraph, "a"), board])
        typist.caret(0, 1)
        typist.type("bc")
        typist.editor.run(.moveDown)
        #expect(typist.editor.document.blocks[0].hasSameContent(as: board))
    }

    /// Hundreds of random edits: never a contradiction, and undo always finds its way back.
    @Test(arguments: 0..<12) func survivesAnything(seed: Int) {
        var random = SystemSeed(state: UInt64(seed * 977 + 3))
        let start = [Block(.heading1, "Title"), Block(.paragraph, "Some words 👨‍👩‍👧 here"), Block(.bullet, "one"), Block(.todo, "two", indent: 1), .image("x", width: 30, height: 20),
                     Block(.code, "a\nb"), Block(.numbered, "n"), Block(.divider), Block(.callout, "note")]
        let typist = Typist(start), view = typist.view
        func whole(_ location: Int) -> Int { location >= view.string.length ? location : view.string.rangeOfComposedCharacterSequence(at: location).location }
        var log: [String] = []
        for _ in 0..<90 {
            let a = whole(Int.random(in: 0..<view.string.length, using: &random)), b = whole(min(a + Int.random(in: 0..<20, using: &random), view.string.length - 1))
            view.selectedRange = NSRange(location: a, length: Bool.random(using: &random) ? b - a : 0)
            switch Int.random(in: 0..<9, using: &random) {
            case 0: let text = ["x", "\n", "- ", "/", "**b**", " ", "é", "```", "---"].randomElement(using: &random)!; log.append("type \(text)"); typist.type(text)
            case 1, 2: log.append("delete"); typist.delete()
            case 3: log.append("return"); typist.type("\n")
            case 4: let kind = BlockCommand.insertable.filter { $0 != .addImage }.randomElement(using: &random)!; log.append(kind.title); view.run(kind)
            case 5: let command = [BlockCommand.moveUp, .moveDown, .indent, .outdent, .duplicate, .toggleDone].randomElement(using: &random)!; log.append(command.title); if view.string.length < 900 || command != .duplicate { view.run(command) }
            case 6: log.append("style"); view.run(.style(TextStyle.all.randomElement(using: &random)!))
            case 7: log.append("paste"); view.insert([[Block(.paragraph, "p")], [Block(.bullet, "q"), .image("y", width: 9, height: 9)], [Block(.divider)]].randomElement(using: &random)!)
            default: log.append("delete block"); view.run(.delete)
            }
            typist.check("\(log.suffix(4)) at \(a)-\(b)")
        }
        view.layoutIfNeeded()
        let end = view.blocks
        #expect(BlockText.blocks(in: view.format.attributed(end)) == end)
        var steps = 0
        while view.undoManager?.canUndo == true, steps < 400 { view.undoManager?.undo(); steps += 1 }
        #expect(view.blocks == start, "\(log)")
        while view.undoManager?.canRedo == true, steps < 800 { view.undoManager?.redo(); steps += 1 }
        #expect(view.blocks == end)
    }

    struct SystemSeed: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}

@MainActor @Suite(.serialized)
struct RendererTests {
    @Test func breaksPagesInSensiblePlaces() throws {
        var blocks: [Block] = []
        for index in 0..<40 {
            blocks.append(Block(.heading2, RichText("Heading \(index)")))
            blocks.append(Block(.paragraph, RichText(String(repeating: "Some ordinary words to fill a line or two. ", count: 6))))
        }
        blocks.append(Block(.paragraph, RichText([.init("a link", link: "https://example.com/")])))
        let renderer = BlockRenderer(BlockDocument(blocks), width: 451) { _ in nil }
        let slices = renderer.slices(height: 698)
        #expect(slices.count > 2 && slices.allSatisfy { $0.upperBound - $0.lowerBound <= 698.5 } && zip(slices, slices.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        let pdf = try #require(PDFDocument(data: renderer.pdf(title: "Test")))
        #expect(pdf.pageCount == slices.count)
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }
        for page in text { #expect(page.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").last?.hasPrefix("Heading") != true, "a heading left at the foot of a page") }
        #expect((0..<40).allSatisfy { index in text.joined(separator: "\n").contains("Heading \(index)") })
        let page = try #require(pdf.page(at: pdf.pageCount - 1)), link = try #require(page.annotations.first)
        let words = try #require(pdf.findString("a link").first).bounds(for: page)
        #expect(link.bounds.insetBy(dx: -3, dy: -5).contains(words), "\(link.bounds) \(words)")
    }

    @Test func tickBoxesInAPDFAreNotSolid() throws {
        let renderer = BlockRenderer(BlockDocument([Block(.todo, RichText("Milk"))]), width: 475) { _ in nil }
        let page = try #require(PDFDocument(data: renderer.pdf(title: "Test"))?.page(at: 0)), size = page.bounds(for: .mediaBox).size
        // One byte of grey for each point of the page, drawn as other apps would.
        let width = Int(size.width), height = Int(size.height)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        page.draw(with: .mediaBox, to: context)
        let greys = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(greys[0] > 250, "the page is white")
        // The box is in the first 22 points of the line, and nearly all of it is empty.
        var dark = 0, light = 0
        for y in 0..<height { for x in 58..<82 { if greys[y * width + x] < 200 { dark += 1 } else { light += 1 } } }
        #expect(dark > 10 && dark < 110, "\(dark) dark points")
    }

    @Test func theSystemTouchingUpFontsIsNotAStepToUndo() {
        let typist = Typist([Block(.paragraph, RichText("Milk"))])
        typist.view.textStorage.addAttribute(.font, value: UIFont.systemFont(ofSize: 31), range: NSRange(location: 0, length: 5))
        #expect(!typist.view.history.canUndo)
        typist.caret(0, 4)
        typist.type("s")
        #expect(typist.view.history.canUndo)
        typist.view.history.undo()
        #expect(typist.editor.document.blocks.map(\.text.plain) == ["Milk"])
    }

    @Test func aLongDocumentOpensQuickly() {
        let blocks = (0..<2000).map { Block([.paragraph, .bullet, .numbered, .todo][$0 % 4], RichText("Block \($0) with a sentence or so of words in it, as most have.")) }
        let clock = ContinuousClock()
        var typist: Typist!
        let open = clock.measure { typist = Typist(blocks) }
        typist.caret(1000, 5)
        let type = clock.measure { typist.type("abcdefghij") }
        let split = clock.measure { typist.type("\n") }
        print("TIMING open \(open) ten letters \(type) return \(split)")
        #expect(open < .seconds(3) && type < .seconds(1.5) && split < .seconds(0.7))
    }
}

@MainActor struct LongDocumentTests {
    @Test func onlyBlocksOnScreenAreLookedAt() async throws {
        let typist = Typist((0..<1500).map { Block($0 % 10 == 0 ? .todo : .paragraph, RichText("Line \($0)")) })
        #expect((1..<150).contains(typist.view.visibleBlocks().count))
        for _ in 0..<12 {
            typist.view.contentOffset.y += 400
            typist.window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            #expect(typist.view.visibleBlocks().count < 150)
        }
        // And those that are get their tick boxes.
        try await Task.sleep(for: .milliseconds(200))
        typist.view.setNeedsLayout(); typist.view.layoutIfNeeded()
        let todos = typist.view.visibleBlocks().filter { $0.info.kind == .todo }
        #expect(!todos.isEmpty)
    }

    @Test func blocksAreFoundByIdAndSource() throws {
        let picture = Block(.image, props: ["source": .string("a.png")])
        let typist = Typist([Block(.paragraph, "one"), picture, Block(.image, props: ["source": .string("a.png")]), Block(.paragraph, "two")])
        let blocks = typist.editor.document.blocks
        for block in blocks { #expect(typist.editor.block(block.id) == block) }
        #expect(typist.editor.block(UUID()) == nil)
        #expect(typist.editor.count(ofSource: "a.png") == 2 && typist.editor.count(ofSource: "b.png") == 0)
    }

    @Test func focusStaysAwayWhenAsked() {
        let typist = Typist([Block(.paragraph, "one")])
        typist.window.makeKeyAndVisible()
        typist.editor.keepsFocusAway = true
        #expect(!typist.view.becomeFirstResponder())
        typist.editor.keepsFocusAway = false
        #expect(typist.view.becomeFirstResponder())
    }
}
#endif
