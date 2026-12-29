#if canImport(UIKit)
import FormeModel
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor
private extension Typist {
    /// Every block with how far in it is and its kind, and an x before those out of sight.
    var shape: [String] { view.blocks.map { "\(view.foldedAway.contains($0.id) ? "x" : "")\($0.indent) \($0.kind.rawValue) \($0.text.plain)" } }
    func fold(_ index: Int) { view.toggleFold(view.blocks[index].id) }
    func item(_ title: String, in menu: UIMenu) -> UIMenuElement? {
        menu.children.lazy.compactMap { ($0.title == title ? $0 : nil) ?? ($0 as? UIMenu).flatMap { self.item(title, in: $0) } }.first
    }
    func options(_ index: Int) -> UIMenu {
        host.options(view.blocks[index].id, view.range(of: view.blocks[index].id)!, in: view)
    }
    var host: BlockEditorHost { view.host! }
    /// A block in the colours it's drawn in.
    func painted(_ index: Int) -> NSAttributedString? {
        view.layoutIfNeeded()
        let id = view.blocks[index].id
        guard let fragment = view.visibleBlocks().first(where: { $0.info.id == id })?.fragment else { return nil }
        let whole = NSMutableAttributedString()
        for line in fragment.writtenLines { whole.append(fragment.paint(line, fragment.codeTokens ?? [])) }
        return whole
    }
}

private func toggle(_ words: String, _ indent: Int = 0) -> Block { Block(.toggle, RichText(words), indent: indent) }
private func text(_ words: String, _ indent: Int = 0) -> Block { Block(.paragraph, RichText(words), indent: indent) }

@MainActor @Suite(.serialized)
struct ToggleEditorTests {
    @Test func typingMakesOneAndFillsIt() {
        let typist = Typist()
        typist.type(">> Title\ninside\n- item\nmore")
        #expect(typist.shape == ["0 toggle Title", "1 paragraph inside", "1 bullet item", "1 bullet more"])
        typist.check()
        while typist.editor.state.canUndo { typist.editor.run(.undo) }
        #expect(typist.shape == ["0 paragraph "])
        typist.type("/toggle\n")
        #expect(typist.shape == ["0 toggle "])
        typist.type("\n")
        #expect(typist.shape == ["0 paragraph "], "an empty one steps out, as in any list")
        typist.type("> ")
        #expect(typist.shape == ["0 quote "])
    }

    @Test func returnSplitsTheWords() {
        let typist = Typist([toggle("onetwo"), text("a", 1)])
        typist.caret(0, 3)
        typist.type("\n")
        #expect(typist.shape == ["0 toggle one", "1 paragraph two", "1 paragraph a"])
        typist.editor.run(.undo)
        #expect(typist.shape == ["0 toggle onetwo", "1 paragraph a"])
        typist.fold(0)
        typist.caret(0, 6)
        typist.type("\nnew")
        #expect(typist.shape == ["0 toggle onetwo", "x1 paragraph a", "0 toggle new"])
        typist.caret(0, 0)
        typist.type("\n")
        #expect(typist.shape == ["0 toggle ", "0 toggle onetwo", "x1 paragraph a", "0 toggle new"])
        typist.check()
    }

    @Test func foldingHidesWhatsInside() {
        let typist = Typist([toggle("A"), text("a", 1), toggle("B", 1), text("b", 2), text("after")])
        typist.fold(2)
        #expect(typist.shape == ["0 toggle A", "1 paragraph a", "1 toggle B", "x2 paragraph b", "0 paragraph after"])
        typist.fold(0)
        #expect(typist.shape == ["0 toggle A", "x1 paragraph a", "x1 toggle B", "x2 paragraph b", "0 paragraph after"])
        typist.fold(0)
        #expect(typist.view.foldedAway.count == 1, "the one inside is still folded")
        typist.caret(1, 0)
        typist.editor.run(.fold)
        #expect(typist.view.foldedAway.count == 3 && typist.view.selection.start.block == typist.view.blocks[0].id, "the command folds the one the caret is in")
        typist.view.reveal(typist.view.blocks[3].id)
        #expect(typist.view.foldedAway.isEmpty)
        #expect(typist.editor.foldable == [typist.view.blocks[0].id, typist.view.blocks[2].id])
    }

    @Test func headingsAndTogglesKeepOutOfEachOther() {
        let typist = Typist([Block(.heading1, "One"), toggle("T"), Block(.heading1, "In", indent: 1), Block(.heading4, "Four", indent: 1), text("a", 1), text("b"), Block(.heading1, "Two")])
        typist.fold(2)
        #expect(typist.view.foldedAway == Set([3, 4].map { typist.view.blocks[$0].id }), "a heading in a toggle ends with it")
        typist.fold(2)
        typist.fold(3)
        #expect(typist.view.foldedAway == [typist.view.blocks[4].id])
        typist.fold(3)
        typist.fold(0)
        #expect(typist.view.foldedAway == Set((1...5).map { typist.view.blocks[$0].id }), "and doesn't end the section that the toggle is in")
        typist.fold(0)
        typist.fold(1)
        #expect(typist.view.foldedAway == Set((2...4).map { typist.view.blocks[$0].id }))
        #expect(typist.editor.headings.count == 4, "all of them are listed")
        typist.editor.folded = typist.editor.foldable
        #expect(typist.view.foldedAway.count == 5)
        typist.editor.folded = []
        #expect(typist.view.foldedAway.isEmpty)
    }

    @Test func aHeadingThatEndsAToggleHasNothingUnderIt() {
        let typist = Typist([toggle("T"), Block(.heading2, "H", indent: 1), text("after")])
        let heading = typist.view.blocks[1]
        #expect(!typist.view.hasSection(BlockInfo(heading), at: typist.view.range(of: heading.id)!.location))
    }

    @Test func aFoldedOneGoesAsAWhole() {
        let blocks = [text("first"), toggle("T"), text("a", 1), text("b", 2), text("last")]
        func start() -> Typist {
            let typist = Typist(blocks)
            typist.fold(1)
            typist.caret(1, 1)
            return typist
        }
        var typist = start()
        typist.editor.run(.moveDown)
        #expect(typist.shape == ["0 paragraph first", "0 paragraph last", "0 toggle T", "x1 paragraph a", "x2 paragraph b"])
        typist.editor.run(.moveUp)
        typist.editor.run(.moveUp)
        #expect(typist.shape == ["0 toggle T", "x1 paragraph a", "x2 paragraph b", "0 paragraph first", "0 paragraph last"])
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.view.blocks.map(\.id) == blocks.map(\.id))
        typist = start()
        typist.editor.run(.duplicate)
        #expect(typist.shape.filter { $0.contains("toggle T") }.count == 2 && typist.shape.filter { $0.contains("paragraph b") }.count == 2)
        typist = start()
        typist.editor.run(.delete)
        #expect(typist.shape == ["0 paragraph first", "0 paragraph last"])
        typist = start()
        typist.caret(1, 0, to: (1, 1))
        #expect(typist.view.selectedBlocks.map(\.text.plain) == ["T", "a", "b"])
        typist.caret(0, 2, to: (1, 1))
        typist.delete()
        #expect(typist.shape == ["0 paragraph fi", "0 paragraph last"])
        typist.editor.run(.undo)
        #expect(typist.view.blocks.map(\.id) == blocks.map(\.id))
        typist = start()
        typist.caret(1, 0, to: (1, 1))
        typist.type("X")
        #expect(typist.shape == ["0 paragraph first", "0 toggle X", "x1 paragraph a", "x2 paragraph b", "0 paragraph last"], "only its words are replaced")
        typist.check()
    }

    @Test func nothingIsCutInTwoByMoving() {
        let typist = Typist([toggle("A"), text("a", 1), toggle("B"), text("b", 1), text("c")])
        typist.caret(2, 0)
        typist.editor.run(.moveUp)
        #expect(typist.shape == ["0 toggle B", "1 paragraph b", "0 toggle A", "1 paragraph a", "0 paragraph c"])
        typist.caret(4, 0)
        typist.editor.run(.moveUp)
        #expect(typist.shape == ["0 toggle B", "1 paragraph b", "0 paragraph c", "0 toggle A", "1 paragraph a"])
        typist.editor.run(.moveDown)
        #expect(typist.shape == ["0 toggle B", "1 paragraph b", "0 toggle A", "1 paragraph a", "0 paragraph c"])
        let view = typist.view
        view.drop(view.range(of: view.blocks[4].id)!, at: view.range(of: view.blocks[3].id)!.location)
        #expect(typist.shape == ["0 toggle B", "1 paragraph b", "0 toggle A", "1 paragraph c", "1 paragraph a"], "dropped among what's inside, it's inside")
        view.drop(view.range(of: view.blocks[0].id)!.union(view.range(of: view.blocks[1].id)!), at: view.string.length)
        #expect(typist.shape == ["0 toggle A", "1 paragraph c", "1 paragraph a", "0 toggle B", "1 paragraph b"])
        typist.check()
    }

    @Test func whatsPutInsideStaysInside() {
        let typist = Typist([toggle("A"), text("a", 1), text("b", 1)])
        typist.caret(1, 1)
        typist.view.insert([Block(.bullet, "x"), Block(.bullet, "y", indent: 1), Block(.divider)])
        #expect(typist.shape.allSatisfy { !$0.hasPrefix("0") || $0 == "0 toggle A" }, "\(typist.shape)")
        #expect(typist.shape.last == "1 paragraph b")
        typist.caret(0, 1)
        typist.editor.run(.addBlock)
        #expect(typist.shape[1] == "1 paragraph ")
        typist.view.closeSlash()
        typist.fold(0)
        typist.caret(0, 1)
        typist.editor.run(.addBlock)
        #expect(typist.shape.last == "0 paragraph " && typist.shape[1].hasPrefix("x"))
        typist.check()
    }

    @Test func anEmptyOneSaysSo() {
        let typist = Typist([toggle("A"), text("b")])
        let view = typist.view, id = view.blocks[0].id
        view.layoutIfNeeded()
        #expect(view.hollows[id] != nil && view.toggles[id]?.accessibilityLabel == "Fold toggle")
        #expect(!typist.editor.state.canUndo, "the room for it isn't a change to the document")
        let hint = view.hollows[id]!.frame, next = view.frame(of: view.visibleBlocks()[1].fragment)
        #expect(hint.maxY <= next.minY + 1 && hint.height > 15)
        view.writeInside(id)
        view.layoutIfNeeded()
        #expect(typist.shape == ["0 toggle A", "1 paragraph ", "0 paragraph b"] && view.hollows.isEmpty)
        typist.editor.run(.undo)
        view.layoutIfNeeded()
        #expect(view.hollows[id] != nil)
        typist.fold(0)
        view.layoutIfNeeded()
        #expect(view.hollows.isEmpty && view.toggles[id]?.accessibilityLabel == "Unfold toggle")
    }

    @Test func pdfShowsEverythingOpen() {
        let renderer = BlockRenderer(BlockDocument([toggle("Title"), text("inside", 1), toggle("", 0)]), width: 451) { _ in nil }
        let words = PDFDocument(data: renderer.pdf(title: "t"))?.string ?? ""
        #expect(words.contains("Title") && words.contains("inside") && !words.contains("Empty"))
    }
}

@MainActor @Suite(.serialized)
struct CodeEditorTests {
    @Test func theFenceNamesTheLanguage() {
        let typist = Typist()
        typist.type("```swift\nlet a = 1")
        #expect(typist.view.blocks.map(\.language) == ["swift"] && typist.page == ["` let a = 1|"])
        typist.type("\nswift\nx")
        #expect(typist.page == ["` let a = 1\nswift\nx|"], "only the first line can be")
        let other = Typist()
        other.type("```hello\nthere")
        #expect(other.page == ["` hello\nthere|"] && other.view.blocks[0].language == nil)
        let plain = Typist([Block(.code, "")])
        plain.type("swift\n")
        #expect(plain.page == ["` swift\n|"], "without a fence it's code")
        typist.editor.run(.turnInto(.paragraph))
        #expect(typist.view.blocks.allSatisfy { $0.props.isEmpty })
    }

    @Test func choosingALanguage() {
        let typist = Typist([Block(.code, "let a = 1")])
        let view = typist.view, id = view.blocks[0].id
        view.layoutIfNeeded()
        #expect(view.codeBars[id]?.language.accessibilityValue == "Plain text")
        #expect(view.codeBars[id]!.frame.minY > 8 && view.codeBars[id]!.frame.maxY <= view.frame(of: view.visibleBlocks()[0].fragment).minY, "above the words, and not off the top")
        guard let menu = typist.item("Language", in: typist.options(0)) as? UIMenu else { Issue.record("no menu"); return }
        #expect(menu.children.count == CodeLanguage.allCases.count + 1 && typist.item("Copy code", in: typist.options(0)) != nil)
        view.setLanguage("swift", on: id)
        view.layoutIfNeeded()
        #expect(view.blocks[0].language == "swift" && view.codeBars[id]?.language.accessibilityValue == "Swift")
        typist.editor.run(.undo)
        view.layoutIfNeeded()
        #expect(view.blocks[0].props.isEmpty && view.codeBars[id]?.language.accessibilityValue == "Plain text")
        view.setLanguage("haskell", on: id)
        #expect(typist.item("Haskell", in: typist.options(0)) != nil, "one that isn't known is still there to keep")
    }

    @Test func coloursAreOnlyForLookingAt() throws {
        var block = Block(.code, "let a = \"b\" // c")
        block.language = "swift"
        let typist = Typist([block, Block(.code, "let a")])
        func color(_ text: NSAttributedString?, _ index: Int) -> UIColor? { text?.attribute(.foregroundColor, at: index, effectiveRange: nil) as? UIColor }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style), theme = typist.view.theme, painted = typist.painted(0)
            for (index, name) in [(0, BlockColor.purple), (4, nil), (8, .green), (13, .gray)] as [(Int, BlockColor?)] {
                #expect(color(painted, index)?.resolvedColor(with: traits) == (name.map(theme.color) ?? theme.text).resolvedColor(with: traits), "\(index)")
            }
        }
        #expect(color(typist.painted(1), 0) == typist.view.theme.text, "plain text has none")
        #expect(color(typist.view.textStorage, 0) == typist.view.theme.text && typist.view.blocks[0].text.runs.count == 1, "and the text itself doesn't know")
        typist.caret(0, 3)
        typist.type("x")
        #expect(color(typist.painted(0), 0) == typist.view.theme.text, "letx is no keyword")
        typist.editor.run(.undo)
        #expect(color(typist.painted(0), 0) != typist.view.theme.text)
    }

    @Test func inOtherFontsAndOnPaper() {
        var block = Block(.code, "let a = 1")
        block.language = "swift"
        let typist = Typist([block])
        let height = typist.view.visibleBlocks().first?.fragment.textBounds.height
        typist.editor.pageStyle.font = .mono
        #expect((typist.painted(0)?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
        #expect(typist.painted(0)?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor != typist.view.theme.text)
        #expect(typist.view.visibleBlocks().first?.fragment.textBounds.height == height)
        // On paper it's as tall as code in plain text is, for there are no buttons.
        func bottom(_ block: Block) -> CGFloat { BlockRenderer(BlockDocument([Block(.paragraph, "a"), block]), width: 451) { _ in nil }.slices(height: 5000)[0].upperBound }
        #expect(bottom(block) == bottom(Block(.code, "let a = 1")))
    }

    @Test func coloursDontMoveTheWords() throws {
        // Everything that isn't the panel or the page, whatever colour it is.
        func ink(_ language: String?) throws -> [Bool] {
            var block = Block(.code, "let a = \"é🙂\" // some words that are long enough to go on to another line\n\n\tfunc b() { 42 }", indent: 1)
            block.language = language
            let picture = BlockRenderer(BlockDocument([block]), width: 300) { _ in nil }.picture(size: CGSize(width: 340, height: 200), margin: 20)
            let image = try #require(picture.cgImage), size = image.width * image.height
            var bytes = [UInt8](repeating: 0, count: size * 4)
            let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return (0..<size).map { pixel in (0..<3).contains { bytes[pixel * 4 + $0] < 170 } }
        }
        let plain = try ink(nil), coloured = try ink("swift"), count = plain.count { $0 }
        #expect(count > 300)
        #expect(zip(plain, coloured).count { $0 != $1 } < count / 4, "\(zip(plain, coloured).count { $0 != $1 }) of \(count)")
    }

    @Test func typingInLongCodeIsQuick() {
        var block = Block(.code, RichText((0..<500).map { "    let value\($0) = compute(\"text \($0)\", with: \($0)) // note" }.joined(separator: "\n")))
        func time(_ block: Block) -> Duration {
            let typist = Typist([block]), clock = ContinuousClock()
            typist.view.layoutIfNeeded()
            typist.caret(0, 200)
            return (0..<12).map { index in clock.measure { typist.type(index % 5 == 4 ? " " : "x"); typist.view.layoutIfNeeded() } }.sorted()[6]
        }
        let plain = time(block)
        block.language = "swift"
        let coloured = time(block)
        #expect(coloured < plain * 2 + .milliseconds(40), "\(coloured), and \(plain) without colours")
    }

    @Test func pasteKeepsCodeAsItIs() {
        var block = Block(.code, "a")
        block.language = "python"
        let typist = Typist([block])
        typist.caret(0, 1)
        typist.view.insert(plain: "\n@x: 1\n  y")
        #expect(typist.page == ["` a\n@x: 1\n  y|"] && typist.view.blocks[0].language == "python")
        typist.type("\n@today :tada:")
        #expect(typist.view.picking == nil && typist.view.blocks[0].text.plain.hasSuffix("@today :tada:"), "nothing is offered in code")
        typist.view.copyCode(typist.view.blocks[0].id)
    }
}

@MainActor @Suite(.serialized)
struct DateAndEmojiEditorTests {
    private func dates(_ typist: Typist) -> [DateStamp] { typist.view.blocks.flatMap(\.text.runs).compactMap(\.styles.date) }

    @Test func aDateIsOfferedAndPutIn() {
        let typist = Typist(), today = DateStamp(.now)
        typist.type("Due @tod")
        #expect((typist.view.picking?.menu as? DateMenu)?.items.first?.title == "Today")
        typist.type("\n")
        #expect(typist.page == ["Due \(today.words())|"] && dates(typist) == [today] && typist.view.picking == nil)
        typist.type(" at noon")
        #expect(typist.view.blocks[0].text.runs.last?.styles.isEmpty == true, "what comes after isn't part of it")
        typist.editor.run(.undo)
        typist.editor.run(.undo)
        #expect(typist.page == ["Due @tod|"])
        typist.type(" @tod\t")
        #expect(dates(typist) == [today], "Tab picks too")
        typist.check()
    }

    @Test func arrowsAndEscape() {
        let typist = Typist()
        typist.type("@")
        #expect(typist.view.isPicking)
        typist.view.picking?.menu.step(1)
        typist.type("\n")
        #expect(dates(typist) == [DateStamp(.now.addingTimeInterval(86400))])
        typist.type(" @2027-01-05")
        #expect(typist.view.isPicking)
        typist.view.perform(NSSelectorFromString("escapePressed"))
        #expect(typist.view.picking == nil && typist.view.blocks[0].text.plain.hasSuffix("@2027-01-05"))
        typist.type("\n")
        #expect(typist.view.blocks.count == 2, "and Return is Return again")
    }

    @Test func addressesTimesAndSentencesAreLeftAlone() {
        for words in ["jack@example.com", "me@today.com", "10:30", "http://a.b", "note: this", "a :b c", "yes :)", "@jack said"] {
            let typist = Typist()
            for character in words {
                typist.type(String(character))
                if words != "@jack said" { #expect(!typist.view.isPicking, "\(words) at \(character)") }
            }
            #expect(!typist.view.isPicking)
            typist.type("\n")
            #expect(typist.view.blocks.count == 2 && typist.view.blocks[0].text.plain == words, "\(words)")
        }
    }

    @Test func changingADate() {
        let old = DateStamp("2027-01-05")!, new = DateStamp("2027-02-06T09:30")!
        let typist = Typist([Block(.paragraph, RichText([.init("on "), .init(old.words(), [.date(old), .bold]), .init(" ok")]))])
        let view = typist.view, index = view.date(around: 5)!.range.location
        #expect(typist.item("Change date…", in: typist.options(0)) != nil && view.dateToChange(in: view.range(of: view.blocks[0].id)!) == 3)
        view.setDate(new, at: view.place(at: index))
        #expect(view.blocks[0].text.plain == "on \(new.words()) ok" && view.blocks[0].text.runs[1].styles == [.date(new), .bold])
        typist.editor.run(.undo)
        #expect(view.blocks[0].text.plain == "on \(old.words()) ok")
        typist.caret(0, 3 + (old.words() as NSString).length)
        typist.delete()
        #expect(typist.page == ["on | ok"], "Delete takes the whole of it")
        typist.editor.run(.undo)
        typist.caret(0, 5)
        typist.type("x")
        #expect(dates(typist).isEmpty && view.blocks[0].text.runs[1].styles == [.bold], "written into, it's words")
        typist.editor.run(.undo)
        #expect(dates(typist) == [old], "\(typist.page)")
        typist.caret(0, 5)
        typist.type("\n")
        #expect(dates(typist).isEmpty && view.blocks.count == 2)
        typist.check()
    }

    @Test func aDateIsCopiedAndPasted() {
        let stamp = DateStamp("2027-01-05")!
        let typist = Typist([Block(.paragraph, RichText([.init(stamp.words(), [.date(stamp)])])), Block()])
        typist.caret(0, 0, to: (0, (stamp.words() as NSString).length))
        let copied = typist.view.selectedBlocks
        typist.caret(1, 0)
        typist.view.insert(copied)
        #expect(dates(typist) == [stamp, stamp])
    }

    @Test func emojiByName() {
        let typist = Typist()
        typist.type("Hi :t")
        #expect(!typist.view.isPicking, "one letter isn't enough")
        typist.type("ad")
        #expect((typist.view.picking?.menu as? EmojiMenu)?.shown.first?.emoji == "🎉")
        typist.type("\n")
        #expect(typist.page == ["Hi 🎉|"])
        typist.type(" :rocket:")
        #expect(typist.page == ["Hi 🎉 🚀|"], "a second colon will do")
        typist.editor.run(.undo)
        #expect(typist.page == ["Hi 🎉 :rocket|"])
        typist.check()
    }

    @Test func commandsOpenTheMenus() {
        let typist = Typist()
        typist.type("a /emoji\n")
        #expect(typist.page == ["a |"] && (typist.view.picking?.menu as? EmojiMenu)?.isOffering == true)
        typist.type("fire\n")
        #expect(typist.page == ["a 🔥|"])
        typist.type(" /date\n")
        #expect(typist.view.picking?.menu.items.last?.title == "Pick a date…")
        typist.type("tomorrow\n")
        #expect(dates(typist).count == 1 && typist.page.count == 1)
        typist.type(" /tomo")
        #expect(typist.view.slash?.menu.shown == [.date])
    }
}

/// All of these in a column, which is a text of its own, and columns among them.
@MainActor @Suite(.serialized)
struct CodeAndListsInColumnsTests {
    private final class Drag: UIPanGestureRecognizer {
        var now = UIGestureRecognizer.State.possible, point = CGPoint.zero
        override var state: UIGestureRecognizer.State { get { now } set { now = newValue } }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    private func columns(_ left: [Block], _ right: [Block], indent: Int = 0) -> Block {
        var columns = Block.columns(2)
        columns.indent = indent
        for (part, blocks) in zip(columns.parts, [left, right]) { columns.setContents(blocks, of: part.id) }
        return columns
    }

    private func open(_ blocks: [Block]) -> Typist {
        let typist = Typist(BlockTree.flatten(blocks))
        typist.window.makeKeyAndVisible()
        layOut(typist)
        return typist
    }

    private func layOut(_ typist: Typist) {
        for _ in 0..<2 {
            typist.view.setNeedsLayout()
            typist.view.host?.layoutIfNeeded()
            typist.view.layoutIfNeeded()
            for text in typist.view.partTexts { text.container?.layoutIfNeeded(); text.setNeedsLayout(); text.layoutIfNeeded() }
        }
    }

    private func part(_ typist: Typist, _ column: Int = 0) throws -> BlockTextView {
        layOut(typist)
        return try #require(typist.view.embedViews.values.compactMap { $0.view as? PartsView }.first?.shownTexts[column])
    }

    private func write(_ text: String, in view: BlockTextView) {
        for character in text.map(String.init) where view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: character) { view.insertText(character) }
    }

    private func shape(_ view: BlockTextView) -> [String] { view.blocks.map { "\(view.foldedAway.contains($0.id) ? "x" : "")\($0.indent) \($0.kind.rawValue) \($0.text.plain)" } }

    /// The room a column is given is what its text takes up.
    private func checkHeight(_ typist: Typist, _ comment: Comment? = nil) throws {
        let text = try part(typist), last = try #require(text.visibleBlocks().last), info = last.info
        let padding = info.kind == .code ? BlockTheme.boxPadding : last.fragment.attributes[.hollow] != nil ? text.theme.hollowRoom : 0
        let needed = text.frame(of: last.fragment).maxY + padding, given = typist.editor.format.height(of: text.blocks, width: text.bounds.width)
        #expect(abs(given - needed) <= 2, comment)
    }

    @Test func aToggleInAColumn() throws {
        let typist = open([columns([Block()], [text("right")]), text("end")]), left = try part(typist)
        #expect(left.becomeFirstResponder())
        write(">> Title", in: left)
        layOut(typist)
        #expect(shape(left) == ["0 toggle Title"] && left.hollows.count == 1 && left.toggles.count == 1, "the hint shows")
        try checkHeight(typist, "with a hint")
        write("\ninside", in: left)
        layOut(typist)
        #expect(shape(left) == ["0 toggle Title", "1 paragraph inside"] && left.hollows.isEmpty)
        try checkHeight(typist)
        let tall = left.bounds.height, id = left.blocks[0].id
        left.toggleFold(id)
        layOut(typist)
        #expect(shape(left) == ["0 toggle Title", "x1 paragraph inside"] && typist.editor.folded == [id] && left.bounds.height < tall)
        try checkHeight(typist, "folded")
        #expect(typist.editor.foldable.contains(id), "fold all finds it")
        typist.editor.folded = []
        layOut(typist)
        #expect(shape(left) == ["0 toggle Title", "1 paragraph inside"] && abs(left.bounds.height - tall) < 1)
        for _ in 0..<20 where typist.view.history.canUndo { typist.editor.run(.undo) }
        layOut(typist)
        #expect(shape(left) == ["0 paragraph "] && left.toggles.isEmpty && left.hollows.isEmpty)
        for _ in 0..<20 where typist.view.history.canRedo { typist.editor.run(.redo) }
        #expect(shape(left) == ["0 toggle Title", "1 paragraph inside"])
        typist.check()
    }

    @Test func codeInAColumn() throws {
        let typist = open([columns([Block()], [text("right")])]), left = try part(typist)
        #expect(left.becomeFirstResponder())
        write("``` swift\nlet a = 1", in: left)
        layOut(typist)
        #expect(left.blocks[0].kind == .code && left.blocks[0].text.plain.hasSuffix("let a = 1"))
        left.setLanguage("swift", on: left.blocks[0].id)
        layOut(typist)
        let fragment = try #require(left.visibleBlocks().first?.fragment)
        #expect(left.codeBars.count == 1 && fragment.codeTokens?.isEmpty == false && left.textContainerInset.top == left.theme.codeHeader)
        #expect(typist.editor.document.blocks[1].language == "swift")
        try checkHeight(typist)
        typist.editor.run(.undo)
        #expect(typist.editor.document.blocks[1].language != "swift" || left.blocks[0].text.plain == "let a = 1")
        typist.check()
    }

    @Test func codeUnderAnIcon() {
        let typist = Typist([Block(.code, "a"), text("b")]), view = typist.view
        view.layoutIfNeeded()
        let plain = view.textContainerInset.top
        #expect(plain == 20 + view.theme.codeHeader)
        typist.editor.icon = "🚀"
        view.layoutIfNeeded()
        #expect(view.textContainerInset.top == view.header.layout.words + view.theme.codeHeader && view.textContainerInset.top > plain, "room for both")
    }

    @Test func datesAndEmojiInAColumn() throws {
        let typist = open([columns([Block()], [text("right")])]), left = try part(typist)
        func dates() -> [DateStamp] { typist.editor.document.blocks.flatMap(\.text.runs).compactMap(\.styles.date) }
        #expect(left.becomeFirstResponder())
        write("On @tod", in: left)
        #expect(left.isPicking && left.edgeKeys.isEmpty, "the arrows are the menu's")
        write("\n", in: left)
        #expect(dates() == [DateStamp(.now)] && typist.editor.document.blocks[1].text.plain == left.blocks[0].text.plain)
        write(" :rocket:", in: left)
        #expect(left.blocks[0].text.plain.hasSuffix(" 🚀"))
        left.selectedRange = NSRange(location: 5, length: 0)
        write("x", in: left)
        #expect(dates().isEmpty && left.selectedRange.location == 6)
        typist.editor.run(.undo)
        #expect(dates() == [DateStamp(.now)] && left.blocks[0].text.runs.contains { $0.styles.date != nil }, "one step, date and all")
        typist.check()
    }

    @Test func draggingIntoATogglesContents() throws {
        let typist = open([toggle("T"), text("a", 1), text("b", 1), columns([text("c")], [text("d"), text("e")])])
        let host = try #require(typist.view.host), right = try part(typist, 1), pan = Drag()
        host.hovered = right.blocks[1].id
        host.placeHandle()
        try #require(!host.handle.isHidden)
        let shown = try #require(host.shown(typist.view.blocks[1].id)), frame = host.frame(of: shown.block, in: shown.text)
        for (state, point) in [(UIGestureRecognizer.State.began, host.handle.center), (.changed, CGPoint(x: 420, y: frame.maxY - 1)), (.ended, CGPoint(x: 420, y: frame.maxY - 1))] {
            (pan.now, pan.point) = (state, point)
            host.dragged(pan)
        }
        #expect(typist.shape.prefix(4) == ["0 toggle T", "1 paragraph a", "1 paragraph e", "1 paragraph b"])
        typist.editor.run(.undo)
        #expect(typist.shape.prefix(3) == ["0 toggle T", "1 paragraph a", "1 paragraph b"] && right.blocks.count == 2)
        typist.check()
    }

    @Test func columnsInAToggle() throws {
        let typist = open([toggle("T"), text("a", 1), columns([text("l")], [text("r")], indent: 1), text("b", 1), text("end")])
        typist.fold(0)
        layOut(typist)
        #expect(typist.view.foldedAway.count == 3)
        typist.editor.reveal(try #require(typist.view.blocks[2].contents.first?.id))
        #expect(typist.view.foldedAway.isEmpty && typist.editor.text.isPart, "going to one unfolds it")
        // Side by side with the block above, inside the toggle.
        typist.caret(3, 0)
        typist.view.takeFocus()
        typist.editor.run(.putBeside)
        #expect(typist.shape == ["0 toggle T", "1 paragraph a", "1 columns ", "0 paragraph end"])
        #expect(typist.view.blocks[2].parts.count == 3)
        #expect(!typist.view.canPutBeside(try #require(typist.view.range(of: typist.view.blocks[1].id))), "not beside its own toggle")
        typist.check()
    }

    @Test func aContentsListReachesIntoToggles() throws {
        let typist = open([Block(.contents), toggle("T"), Block(.heading1, "In", indent: 1), text("a", 1), Block(.heading1, "Out")])
        #expect(typist.editor.headings.map(\.title) == ["In", "Out"])
        typist.fold(1)
        #expect(typist.view.foldedAway.count == 2)
        typist.editor.reveal(typist.view.blocks[2].id)
        #expect(typist.view.foldedAway.isEmpty && typist.view.selectedRange.location == typist.view.range(of: typist.view.blocks[2].id)!.location + 2)
        typist.fold(2)
        #expect(typist.shape == ["0 contents ", "0 toggle T", "1 heading1 In", "x1 paragraph a", "0 heading1 Out"], "a heading in one folds no further than its end")
        typist.check()
    }
}
#endif
