#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme
@testable import FormeModel

@MainActor @Suite(.serialized)
struct SyncedTests {
    /// Two documents open at once, with the same synced blocks.
    @MainActor
    private final class Pair {
        let synced = SyncedBlocks(device: "test")
        let editors: [BlockEditor], windows: [UIWindow]

        init(_ documents: [[Block]], width: CGFloat = 834) {
            let synced = synced
            editors = documents.map { BlockEditor(BlockDocument($0), device: "test", synced: synced) }
            windows = editors.map { editor in
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 1194)), host = BlockEditorHost(editor.view)
                host.frame = window.bounds
                window.addSubview(host)
                window.isHidden = false
                host.layoutIfNeeded()
                return window
            }
            layOut()
        }

        func layOut() {
            for editor in editors {
                for _ in 0..<2 {
                    editor.view.setNeedsLayout()
                    editor.view.host?.layoutIfNeeded()
                    editor.view.layoutIfNeeded()
                    for text in editor.view.partTexts { text.container?.layoutIfNeeded(); text.layoutIfNeeded() }
                }
            }
        }

        /// No place says anything else than its synced block does, whether on screen or in what would be saved.
        func check(_ comment: Comment? = nil) {
            for editor in editors {
                #expect(BlockText.misnumbered(editor.view.textStorage).isEmpty && BlockText.misjoined(editor.view.textStorage).isEmpty, comment)
                var ids: Set<UUID> = []
                for block in editor.document.blocks { #expect(ids.insert(block.id).inserted, comment) }
                #expect(BlockTextView.same(BlockTree.nest(editor.document.blocks), editor.view.blocks), comment)
                for place in editor.view.syncedPlaces {
                    guard let id = place.syncedID else { continue }
                    #expect(BlockTextView.same(place.sharedBlocks, synced.document(id)?.blocks ?? []), comment)
                    for text in (editor.view.embedViews[place.id]?.view as? PartsView)?.texts.values.map(\.self) ?? [] { #expect(BlockTextView.same(text.blocks, place.contents(of: "blocks")), comment) }
                }
                for (id, copy) in editor.document.copies { #expect(synced.document(id)?.blocks == copy.blocks, "with its versions \(comment.map(String.init(describing:)) ?? "")") }
            }
        }

        func shape(_ index: Int) -> String {
            editors[index].view.blocks.map { $0.kind.isContainer ? "[" + $0.contents.map(\.text.plain).joined(separator: " ") + "]" : $0.text.plain }.joined(separator: " ")
        }

        func text(_ editor: Int, _ place: Int = 0) throws -> BlockTextView {
            layOut()
            let id = editors[editor].view.syncedPlaces[place].id
            return try #require((editors[editor].view.embedViews[id]?.view as? SyncedView)?.shownTexts.first)
        }

        func write(_ words: String, in view: BlockTextView) {
            for character in words.map(String.init) where view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: character) { view.insertText(character) }
        }
    }

    private func words(_ texts: String...) -> [Block] { texts.map { Block(.paragraph, RichText($0)) } }

    private func pair() throws -> Pair {
        let pair = Pair([words("a", "b", "c", "d"), words("x")]), view = pair.editors[0].view!
        view.select(.init(.init(block: view.blocks[1].id, offset: 0), .init(block: view.blocks[2].id, offset: 1)))
        pair.editors[0].run(.sync)
        #expect(pair.shape(0) == "a [b c] d")
        let place = try #require(view.syncedPlaces.first)
        pair.editors[1].view.select(.init(pair.editors[1].view.blocks[0].id, 1))
        pair.editors[1].view.insert(copied: BlockTree.flatten([place]), as: nil)
        #expect(pair.shape(1).hasPrefix("x [b c]"))
        pair.check()
        return pair
    }

    @Test func typingInOneIsInAll() throws {
        let pair = try pair(), first = try pair.text(0), second = try pair.text(1)
        #expect(pair.editors[0].text === first, "the caret went in with its words")
        var changes = [0, 0]
        for index in 0..<2 { pair.editors[index].onChange = { changes[index] += 1 } }
        _ = second.becomeFirstResponder()
        second.selectedRange = NSRange(location: 1, length: 0)
        pair.write("ee\nnew", in: second)
        #expect(pair.shape(0) == "a [bee new c] d" && pair.shape(1).hasPrefix("x [bee new c]"))
        #expect(changes[1] > 0 && changes[0] == 0, "the other document hasn't changed")
        pair.check()
        #expect(!pair.editors[0].view.history.canUndo && pair.editors[1].view.history.canUndo)
        while pair.editors[1].view.history.canUndo { pair.editors[1].run(.undo) }
        #expect(pair.shape(0) == "a [b c] d" && pair.shape(1) == "x")
        pair.check()
        while pair.editors[1].view.history.canRedo { pair.editors[1].run(.redo) }
        #expect(pair.shape(0) == "a [bee new c] d")
        pair.check()
    }

    @Test func twiceInOneDocument() throws {
        let pair = try pair(), editor = pair.editors[0], view = editor.view!
        view.select(.init(view.blocks[2].id, 1))
        view.insert(copied: BlockTree.flatten([view.syncedPlaces[0]]), as: nil)
        #expect(pair.shape(0).hasPrefix("a [b c] d [b c]"))
        let first = try pair.text(0, 0), second = try pair.text(0, 1), before = editor.view.blocks
        _ = second.becomeFirstResponder()
        second.selectedRange = NSRange(location: 0, length: 0)
        pair.write("12", in: second)
        #expect(first.blocks[0].text.plain == "12b" && second.selectedRange.location == 2)
        pair.check()
        editor.run(.undo)
        #expect(BlockTextView.same(editor.view.blocks, before) && first.blocks[0].text.plain == "b", "one step for both")
        editor.run(.redo)
        #expect(first.blocks[0].text.plain == "12b" && pair.shape(1).hasPrefix("x [12b c]"))
        pair.check()
    }

    /// They don't go inside one another, whichever way they arrive.
    @Test func pastedIntoItself() throws {
        let pair = try pair(), copied = BlockTree.flatten([pair.editors[0].view.syncedPlaces[0]]), text = try pair.text(0)
        for count in 1...3 {
            _ = text.becomeFirstResponder()
            text.selectedRange = NSRange(location: text.string.length - 1, length: 0)
            text.insert(copied: copied, as: nil)
            #expect(pair.editors[0].view.syncedPlaces[0].contents.count == 2 + count && pair.editors[0].view.syncedPlaces.count == 1)
            pair.check()
        }
        #expect(pair.shape(1).hasPrefix("x " + pair.shape(0).dropFirst(2).dropLast(2)))
    }

    @Test func menuCommands() async throws {
        let pair = Pair([[Block()], words("x")]), editor = pair.editors[0]
        pair.windows[0].makeKeyAndVisible()
        _ = editor.view.becomeFirstResponder()
        pair.write("/synced", in: editor.view)
        #expect(editor.view.slash?.menu.shown == [.synced])
        pair.write("\n", in: editor.view)
        for _ in 0..<50 where !editor.text.isPart { try await Task.sleep(for: .milliseconds(20)) }
        let text = try pair.text(0)
        #expect(editor.text === text && text.isFirstResponder)
        pair.write("/", in: text)
        #expect(text.slash?.menu.shown.contains { $0.makesContainer } == false)
        pair.write("to-do\nmilk\neggs", in: text)
        #expect(pair.shape(0).hasPrefix("[milk eggs]") && text.blocks[0].kind == .todo)
        pair.check()
        // Out with the last one, and off with the rest.
        editor.run(.syncedBlock(.moveOut))
        #expect(pair.shape(0).hasPrefix("[milk] eggs") && editor.text === editor.view && editor.view.selection.start.offset == 4)
        pair.check()
        _ = try pair.text(0).becomeFirstResponder()
        editor.run(.syncedBlock(.unsync))
        #expect(pair.shape(0).hasPrefix("milk eggs") && editor.view.syncedPlaces.isEmpty && editor.view.isFirstResponder)
        pair.check()
        editor.run(.undo)
        #expect(pair.shape(0).hasPrefix("[milk] eggs"))
        _ = try pair.text(0).becomeFirstResponder()
        editor.run(.syncedBlock(.delete))
        #expect(editor.view.syncedPlaces.isEmpty && pair.synced.documents.count == 1, "the words are kept")
        editor.run(.undo)
        #expect(pair.shape(0).hasPrefix("[milk] eggs"))
        pair.check()
    }

    @Test func linksToABlockStillFindIt() throws {
        let pair = Pair([words("a", "b"), words("x")]), editor = pair.editors[0], id = editor.view.blocks[1].id
        editor.view.select(.init(id, 0))
        editor.run(.sync)
        let inside = try #require(editor.current(id))
        #expect(inside != id && editor.block(inside)?.text.plain == "b")
        _ = try pair.text(0).becomeFirstResponder()
        editor.run(.syncedBlock(.unsync))
        #expect(editor.current(id) == id)
    }

    @Test func aPlaceThatComesBackShowsWhatItSaysNow() throws {
        let pair = try pair(), first = pair.editors[0], second = pair.editors[1]
        second.view.run(.delete, synced: second.view.syncedPlaces[0].id)
        #expect(second.view.syncedPlaces.isEmpty)
        let text = try pair.text(0)
        _ = text.becomeFirstResponder()
        text.selectedRange = NSRange(location: 1, length: 0)
        pair.write("!", in: text)
        second.run(.undo)
        #expect(pair.shape(0) == "a [b! c] d" && pair.shape(1).hasPrefix("x [b! c]"))
        pair.check()
        #expect(first.view.history.canUndo)
    }

    @Test func fromAnotherDevice() throws {
        let pair = try pair(), id = try #require(pair.editors[0].view.syncedPlaces.first?.syncedID), text = try pair.text(0)
        var other = try #require(pair.synced.document(id))
        other.update(to: [other.blocks[0]] + words("theirs") + [other.blocks[1]], by: "other+")
        _ = text.becomeFirstResponder()
        text.selectedRange = NSRange(location: 3, length: 0)
        pair.write("!", in: text)
        pair.synced.merge(id, other)
        #expect(pair.shape(0) == "a [b theirs c!] d" && pair.shape(1).hasPrefix("x [b theirs c!]") && pair.synced.unsaved.contains(id))
        #expect(text.isFirstResponder && text.selection.start.offset == 2, "the caret stays with its words")
        pair.check()
        // The document that arrives with it says the same.
        var host = pair.editors[0].document
        host.update(to: host.blocks + words("e"), by: "other")
        pair.editors[0].merge(host)
        #expect(pair.shape(0) == "a [b theirs c!] d e")
        pair.check()
    }

    @Test func exportsAndLooks() throws {
        let pair = try pair(), document = pair.editors[0].document
        #expect(Markdown.write(document.blocks) == "a\n\nb\n\nc\n\nd")
        let pdf = try #require(PDFDocument(data: BlockRenderer(document, width: 451) { _ in nil }.pdf(title: "Test")))
        #expect(pdf.string?.split(whereSeparator: \.isWhitespace).map(String.init) == ["a", "b", "c", "d"])
        let view = try #require(pair.editors[0].view.embedViews[pair.editors[0].view.syncedPlaces[0].id]?.view as? SyncedView)
        #expect(view.options.count == 2 && view.isEdge(CGPoint(x: 0, y: 3)) && !view.isEdge(CGPoint(x: 0, y: 20)))
        pair.editors[0].syncedActions = { _ in [UIAction(title: "Elsewhere") { _ in }] }
        #expect(view.options.count == 3)
    }

    /// Hundreds of random edits in two documents open at once. Every place always says the same, and undo gets back to the start
    /// if all of them were made in one.
    @Test(arguments: 0..<12) func survivesAnything(seed: Int) throws {
        var random = EditorDocumentTests.SystemSeed(state: UInt64(seed * 877 + 5)), columns = Block.columns(2)
        columns.setContents(words("in a column"), of: columns.parts[0].id)
        let place = Block.synced(UUID(), [Block(.bullet, "one"), Block(.todo, "two", indent: 1), Block(.divider), Block(.paragraph, "three")])
        let pair = Pair([BlockTree.flatten([Block(.heading1, "Title")] + words("some words") + [place, columns] + words("end")), BlockTree.flatten(words("x") + [place.renewed()] + words("y"))])
        let isAlone = seed % 2 == 0, start = pair.editors[0].view.blocks
        pair.check()
        var log: [String] = []
        for _ in 0..<70 {
            pair.layOut()
            for editor in pair.editors { editor.checkHeights("\(log.suffix(6))") }
            let index = isAlone ? 0 : Int.random(in: 0..<2, using: &random), editor = pair.editors[index], main = editor.view!
            let texts = [main] + main.partTexts, text = texts.randomElement(using: &random)!
            _ = text.becomeFirstResponder()
            text.takeFocus()
            let a = Int.random(in: 0..<text.string.length, using: &random), b = min(a + Int.random(in: 0..<12, using: &random), text.string.length - 1)
            text.selectedRange = NSRange(location: a, length: Bool.random(using: &random) ? b - a : 0)
            log.append("\(index) \(text.isPart ? "part" : "main") \(a)-\(b)")
            let isSmall = editor.document.blocks.count < 50
            switch Int.random(in: 0..<10, using: &random) {
            case 0, 1: let words = ["x", "\n", "- ", "**b**", " ", "---"].randomElement(using: &random)!; log.append("type \(words)"); pair.write(words, in: text)
            case 2: log.append("delete"); if text.textView(text, shouldChangeTextIn: text.selectedRange, replacementText: "") { text.deleteBackward() }
            case 3: let kind = BlockCommand.insertable.filter { $0 != .addImage }.randomElement(using: &random)!; log.append(kind.title); text.run(kind)
            case 4: let command = [BlockCommand.moveUp, .moveDown, .indent, .outdent, .putBeside, .delete, .duplicate, .sync].randomElement(using: &random)!; log.append(command.title); if isSmall || command != .duplicate { text.run(command) }
            case 5: let command = SyncedCommand.allCases.filter { $0 != .copy }.randomElement(using: &random)!; log.append(command.title); text.run(.syncedBlock(command))
            case 6:
                guard isSmall, let copied = pair.editors.flatMap(\.view.syncedPlaces).randomElement(using: &random) else { continue }
                log.append("paste")
                text.insert(copied: BlockTree.flatten([copied]), as: nil)
            case 7:
                let list = BlockTree.flatten(main.blocks), moved = list.randomElement(using: &random)!, target = list.randomElement(using: &random)!
                log.append("move \(moved.kind.rawValue)")
                if moved.id != target.id, target.place?.container != moved.id {
                    let spot: BlockTree.Spot = [.before(target.id), .after(target.id), .leftOf(target.id), .rightOf(target.id)].randomElement(using: &random)!
                    main.rearrange("Move") { $0 = BlockTree.move([moved.id], to: spot, in: $0) }
                }
            default: log.append("undo"); editor.run(.undo); if Bool.random(using: &random) { editor.run(.redo) }
            }
            pair.check("\(log.suffix(8))")
        }
        guard isAlone else { return }
        let history = pair.editors[0].view.history, end = pair.editors[0].view.blocks
        var steps = 0
        while history.canUndo, steps < 400 { history.undo(); steps += 1; pair.check("undo \(steps)") }
        #expect(BlockTextView.same(pair.editors[0].view.blocks, start), "\(log)")
        for _ in 0..<steps { history.redo() }
        #expect(BlockTextView.same(pair.editors[0].view.blocks, end), "\(log.suffix(8))")
        pair.check()
    }
}
#endif
