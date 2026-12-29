#if canImport(UIKit)
import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct ColourEditorTests {
    @Test func wordsAreColouredAndUncoloured() {
        let typist = Typist([Block(.paragraph, "one two three")]), editor = typist.editor
        typist.caret(0, 4, to: (0, 7))
        editor.run(.color(.text(.red)))
        #expect(typist.view.blocks[0].text.runs == [.init("one "), .init("two", [.color(.red)]), .init(" three")])
        #expect(editor.state.color == .red && editor.state.background == nil && ColorChoice.lastUsed == .text(.red))
        editor.run(.style(.highlight)); editor.run(.color(.background(.blue)))
        #expect(typist.view.blocks[0].text.runs[1].styles == [.color(.red), .background(.blue)], "in place of the highlight")
        editor.run(.style(.highlight))
        #expect(typist.view.blocks[0].text.runs[1].styles == [.color(.red), .highlight])
        editor.run(.color(.text(.red)))
        #expect(typist.view.blocks[0].text.runs[1].styles == [.highlight], "the same again takes it away")
        editor.run(.color(.text(.green))); editor.run(.color(.text(nil)))
        #expect(typist.view.blocks[0].text.runs[1].styles == [.highlight])
        editor.run(.undo)
        #expect(typist.view.blocks[0].text.runs[1].styles == [.highlight, .color(.green)])
        typist.caret(0, 0, to: (0, 7))
        #expect(editor.state.color == nil, "only some of them are")
        editor.run(.lastColor)
        #expect(editor.state.color == .green)
        typist.check()
    }

    @Test func theNextWordsTypedAreColoured() {
        let typist = Typist()
        typist.type("a ")
        typist.editor.run(.color(.text(.purple)))
        #expect(typist.editor.state.color == .purple)
        typist.type("bc")
        typist.editor.run(.color(.text(nil)))
        typist.type(" d")
        #expect(typist.view.blocks[0].text.runs == [.init("a "), .init("bc", [.color(.purple)]), .init(" d")])
    }

    private func look(_ typist: Typist, _ key: NSAttributedString.Key, _ block: Int, _ offset: Int = 0) -> UIColor? {
        guard let range = typist.view.range(of: typist.view.blocks[block].id) else { return nil }
        return typist.view.textStorage.attribute(key, at: range.location + offset, effectiveRange: nil) as? UIColor
    }

    private func same(_ a: UIColor?, _ b: UIColor) -> Bool {
        let light = UITraitCollection(userInterfaceStyle: .light)
        return a?.resolvedColor(with: light) == b.resolvedColor(with: light)
    }

    @Test func theWordsColourWinsOverTheBlocks() {
        var block = Block(.paragraph, RichText([.init("plain"), .init("red", [.color(.red)]), .init("link", link: "https://a.com"), .init("both", [.color(.green)], link: "https://a.com")]))
        block.color = .blue
        var done = Block(.todo, "done", props: ["done": .bool(true)])
        done.color = .blue
        let typist = Typist([block, done]), theme = typist.editor.theme
        #expect(same(look(typist, .foregroundColor, 0), theme.color(.blue)) && same(look(typist, .foregroundColor, 0, 5), theme.color(.red)))
        #expect(same(look(typist, .foregroundColor, 0, 8), theme.accent) && same(look(typist, .foregroundColor, 0, 12), theme.color(.green)))
        #expect(same(look(typist, .foregroundColor, 1), theme.quiet))
    }

    private func joins(_ typist: Typist) -> [String] {
        var result: [String] = []
        BlockText.eachBlock(in: typist.view.textStorage) { info, range in
            let joins = typist.view.textStorage.attribute(.joins, at: range.location, effectiveRange: nil) as? BlockJoins
            result.append("\(joins?.above == nil ? "-" : "^")\(joins?.below == nil ? "-" : "v")")
        }
        return result
    }

    @Test func blocksWithTheSameBackgroundJoinUp() {
        let typist = Typist(["a", "b", "c", "d"].map { Block(.paragraph, RichText($0)) })
        #expect(joins(typist) == ["--", "--", "--", "--"])
        typist.caret(0, 0, to: (2, 1))
        typist.editor.run(.blockColor(.background(.green)))
        #expect(joins(typist) == ["-v", "^v", "^-", "--"] && typist.editor.state.blockBackground == .green)
        typist.caret(1, 0)
        typist.editor.run(.blockColor(.background(.blue)))
        #expect(joins(typist) == ["--", "--", "--", "--"])
        typist.editor.run(.undo)
        #expect(joins(typist) == ["-v", "^v", "^-", "--"])
        // As an embed's view changes its own block.
        typist.editor.change(typist.view.blocks[1].id) { $0.background = nil }
        #expect(joins(typist) == ["--", "--", "--", "--"])
        typist.editor.run(.undo)
        typist.caret(1, 1)
        typist.type("\nx")
        #expect(joins(typist) == ["-v", "^v", "^v", "^-", "--"] && typist.view.blocks[2].background == .green, "a new block carries on")
        typist.type("\n\n")
        #expect(typist.view.blocks[3].background == nil, "Return in an empty one steps out")
        typist.view.selectedRange = NSRange(location: 0, length: 1)
        typist.editor.run(.delete)
        #expect(joins(typist) == ["-v", "^-", "--", "--", "--"])
        typist.check()
    }

    @Test func bandsMeetWithoutAGap() throws {
        var blocks = [Block(.heading2, "One"), Block(.bullet, "two"), Block(.bullet, "three", indent: 1), Block(.quote, "four"), Block(.todo, "five")]
        for index in blocks.indices { blocks[index].background = .yellow }
        let typist = Typist(blocks)
        typist.view.layoutIfNeeded()
        let fragments = typist.view.visibleBlocks().map(\.fragment)
        try #require(fragments.count == 5)
        let bands = fragments.compactMap { fragment in fragment.info.flatMap { fragment.band($0)?.rect.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY) } }
        for (upper, lower) in zip(bands, bands.dropFirst()) {
            #expect(upper.maxY >= lower.minY && upper.minX == lower.minX && upper.width == lower.width, "\(bands)")
        }
    }

    @Test func slashColoursTheBlock() throws {
        let typist = Typist()
        typist.type("Words /")
        #expect(typist.view.slash?.menu.shown.contains { BlockCommand.colors.contains($0) } == false, "not until one is typed")
        typist.type("red")
        #expect(typist.view.slash?.menu.shown.prefix(2) == [.blockColor(.text(.red)), .blockColor(.background(.red))])
        typist.type("\n")
        #expect(typist.view.blocks[0].color == .red && typist.view.blocks[0].text.plain == "Words ")
        typist.type("/blue background\n")
        #expect(typist.view.blocks[0].background == .blue && typist.page == ["Words |"])
        typist.type("/gray")
        #expect(typist.view.slash?.menu.shown.first == .blockColor(.text(.gray)))
        for _ in 0..<4 { typist.delete() }
        typist.type("default colour\n")
        #expect(typist.view.blocks[0].color == nil && typist.view.blocks[0].background == .blue)
        typist.type("/li")
        #expect(typist.view.slash?.menu.shown.allSatisfy { !BlockCommand.colors.contains($0) } == true)
        typist.check()
    }

    @Test func wordsInCellsAreColoured() throws {
        let typist = Typist([.table(BlockTable([["one two", "b"]])), Block(.paragraph, "end")])
        typist.window.makeKeyAndVisible()
        typist.view.layoutIfNeeded()
        let table = try #require(typist.view.embedViews.values.compactMap { $0.view as? TableBlockView }.first)
        table.focus(0, 0)
        let cell = try #require(typist.view.field as? TableCell)
        cell.selectedRange = NSRange(location: 4, length: 3)
        typist.editor.run(.color(.background(.pink)))
        #expect(typist.editor.document.blocks[0].table?[0, 0] == RichText([.init("one "), .init("two", [.background(.pink)])]) && typist.editor.state.background == .pink)
        // As when a popover has the keyboard.
        typist.editor.keepsFocusAway = true
        _ = cell.resignFirstResponder()
        typist.editor.run(.color(.text(.blue)))
        #expect(typist.editor.document.blocks[0].table?[0, 0].runs.last?.styles == [.background(.pink), .color(.blue)])
        typist.editor.run(.undo); typist.editor.run(.undo)
        #expect(typist.editor.document.blocks[0].table?[0, 0] == "one two")
    }

    @Test func calloutsTakeAnIconAndAColour() throws {
        let typist = Typist([Block(.callout, "careful"), Block(.paragraph, "after")]), id = typist.view.blocks[0].id
        typist.window.makeKeyAndVisible()
        typist.view.layoutIfNeeded()
        #expect(typist.view.icons[id] != nil && typist.view.blocks[0].props.isEmpty)
        let inset = typist.view.caretRect(for: typist.view.beginningOfDocument).minX
        typist.editor.change(id, name: "Icon") { $0.icon = .none }
        typist.view.layoutIfNeeded()
        #expect(typist.view.icons[id] == nil && typist.view.caretRect(for: typist.view.beginningOfDocument).minX < inset - 20, "no room is kept for it")
        typist.editor.run(.undo)
        typist.editor.change(id) { $0.icon = .emoji("🔥"); $0.background = .orange }
        #expect(typist.view.blocks[0].icon == .emoji("🔥") && joins(typist) == ["--", "--"])
        typist.caret(0, 0)
        typist.editor.run(.turnInto(.paragraph))
        #expect(typist.view.blocks[0].props["icon"] == nil && typist.view.blocks[0].background == .orange)
        typist.check()
    }

    @Test func iconsExist() {
        for name in CalloutIcon.symbols + ["paintpalette", "paintbrush.pointed", "nosign"] { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }

    /// Pixels of a page that are about a colour.
    private func count(_ data: Data, _ test: (Int, Int, Int) -> Bool) throws -> Int {
        let image = try #require(PDFDocument(data: data)?.page(at: 0)?.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox).cgImage)
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<(image.width * image.height)).count { test(Int(bytes[$0 * 4]), Int(bytes[$0 * 4 + 1]), Int(bytes[$0 * 4 + 2])) }
    }

    @Test func coloursAndEmojiAreInThePDF() throws {
        func pdf(_ block: Block) -> Data { BlockRenderer(BlockDocument([block]), width: 475) { _ in nil }.pdf(title: "x") }
        var band = Block(.paragraph, "words")
        band.background = .blue
        #expect(try count(pdf(band)) { abs($0 - 0xDC) < 6 && abs($1 - 0xEB) < 6 && abs($2 - 0xF8) < 6 } > 5000)
        #expect(try count(pdf(Block(.paragraph, RichText([.init("wwwww", [.color(.red), .bold])])))) { $0 > 150 && $1 < 110 && $2 < 110 } > 20)
        var callout = Block(.callout, "")
        callout.icon = .emoji("🔴")
        #expect(try count(pdf(callout)) { $0 > 180 && $1 < 90 && $2 < 90 } > 40, "an emoji keeps its own colours")
    }

    @Test func optionsAreWellGrouped() throws {
        let typist = Typist([Block(.callout, "a"), Block(.paragraph, "b", indent: 1), Block(.divider)]), host = try #require(typist.view.host)
        var given: [Block] = []
        typist.editor.blockActions = [BlockAction("Copy link to block", symbol: "link") { _, blocks in given = blocks }]
        func titles(_ menu: UIMenu) -> [[String]] { menu.children.map { ($0 as? UIMenu).map { $0.options.contains(.displayInline) ? $0.children.map(\.title) : [$0.title] } ?? [$0.title] } }
        let blocks = typist.view.blocks
        typist.caret(0, 0)
        let menu = host.options(blocks[0].id, try #require(typist.view.range(of: blocks[0].id)), in: typist.view)
        #expect(titles(menu) == [["Turn into"], ["Colour"], ["Icon and colour…"], ["Copy link to block"], ["Add a block", "Duplicate", "Move up", "Move down"], ["Turn into synced block"], ["Delete"]])
        #expect(titles(host.options(blocks[2].id, try #require(typist.view.range(of: blocks[2].id)), in: typist.view)).first == ["Colour"])
        let actions = typist.view.appActions(typist.view.family(of: NSRange(location: 0, length: 0)))
        try #require(actions.first?.children.first as? UIAction).performWithSender(nil, target: nil)
        #expect(given.map(\.id) == blocks.prefix(2).map(\.id), "with what's indented beneath")
    }

    @Test func blocksCanBeTakenOut() {
        let typist = Typist(["a", "b", "c", "d"].map { Block(.paragraph, RichText($0)) }), blocks = typist.view.blocks
        typist.editor.remove([blocks[1].id, blocks[3].id], name: "Move")
        #expect(typist.view.blocks.map(\.text.plain) == ["a", "c"])
        typist.check()
        typist.editor.run(.undo)
        #expect(typist.view.blocks == blocks)
        typist.editor.remove(Set(blocks.map(\.id)), name: "Move")
        #expect(typist.view.blocks.count == 1 && typist.editor.isEmpty)
        typist.check()
    }

    @Test func aCopiedLinkIsPastedAsWords() {
        let typist = Typist([Block(.paragraph, "go ")])
        // Not by way of the clipboard, which the system asks about before it can be read.
        let copied = [BlockTextView.linked("app://note/1#2", "Plan")]
        typist.caret(0, 3)
        typist.view.insert(copied: copied, as: "app://note/1#2")
        #expect(typist.view.blocks[0].text.runs.last == .init("Plan", link: "app://note/1#2"))
        typist.caret(0, 0, to: (0, 2))
        typist.view.insert(copied: copied, as: "app://note/1#2")
        #expect(typist.view.blocks[0].text.runs.first == .init("go", link: "app://note/1#2"))
    }

    @Test func revealingLightsUpTheBlock() throws {
        let typist = Typist((0..<80).map { Block(.paragraph, RichText("Line \($0)")) }), id = typist.view.blocks[60].id
        typist.editor.reveal(id, flashing: true)
        let light = try #require(typist.view.subviews.first { $0.accessibilityIdentifier == "flash" })
        #expect(typist.view.bounds.intersects(light.frame))
    }
}
#endif
