#if canImport(UIKit)
import Testing
import UIKit
@testable import Forme

/// Toggles, code, files and template buttons in tabs and synced blocks, and those in template buttons.
@MainActor @Suite(.serialized)
struct InsideContainersTests {
    private func open(_ blocks: [Block], width: CGFloat = 834) -> Typist {
        let typist = Typist(BlockTree.flatten(blocks))
        typist.window.makeKeyAndVisible()
        typist.layOut(width: width)
        return typist
    }

    private func container(_ kind: BlockKind, _ blocks: [Block]) -> Block {
        guard kind == .tabs else { return .synced(UUID(), blocks) }
        var tabs = Block.tabs(["One", "Two"])
        tabs.setContents(blocks, of: tabs.parts[0].id)
        return tabs
    }

    private func inside(_ typist: Typist) throws -> BlockTextView {
        typist.layOut()
        return try #require(typist.view.embedViews.values.compactMap { $0.view as? PartsView }.first?.shownTexts.first)
    }

    private func shape(_ view: BlockTextView) -> [String] { view.blocks.map { "\(view.foldedAway.contains($0.id) ? "x" : "")\($0.indent) \($0.kind.rawValue) \($0.text.plain)" } }

    private func checkHeight(_ typist: Typist, _ comment: Comment? = nil) throws {
        let text = try inside(typist), last = try #require(text.visibleBlocks().last)
        let padding = last.info.kind == .code ? BlockTheme.boxPadding : last.fragment.attributes[.hollow] != nil ? text.theme.hollowRoom : 0
        #expect(abs(typist.editor.format.height(of: text.blocks, width: text.bounds.width) - text.frame(of: last.fragment).maxY - padding) <= 2, comment)
    }

    @Test(arguments: [BlockKind.tabs, .synced]) func aToggle(kind: BlockKind) throws {
        let typist = open([container(kind, [Block()]), Block(.paragraph, "end")]), text = try inside(typist)
        #expect(text.becomeFirstResponder())
        typist.write(">> Title\ninside", in: text)
        #expect(shape(try inside(typist)) == ["0 toggle Title", "1 paragraph inside"] && text.toggles.count == 1)
        try checkHeight(typist)
        let tall = text.bounds.height
        text.toggleFold(text.blocks[0].id)
        #expect(shape(try inside(typist)) == ["0 toggle Title", "x1 paragraph inside"] && text.bounds.height < tall)
        try checkHeight(typist, "folded")
        // Going to what's folded away opens it.
        typist.editor.reveal(text.blocks[1].id)
        #expect(typist.editor.folded.isEmpty && typist.editor.text === text)
        typist.checkParts()
        for _ in 0..<30 where typist.view.history.canUndo { typist.editor.run(.undo) }
        #expect(shape(try inside(typist)) == ["0 paragraph "])
        for _ in 0..<30 where typist.view.history.canRedo { typist.editor.run(.redo) }
        #expect(shape(try inside(typist)) == ["0 toggle Title", "1 paragraph inside"])
        // Coming out keeps the two together.
        let id = typist.view.blocks[0].id
        typist.view.rearrange("Take apart") { BlockTree.takeApart(id, in: &$0) }
        #expect(shape(typist.view) == (kind == .tabs ? ["0 heading3 One", "0 toggle Title", "1 paragraph inside", "0 heading3 Two", "0 paragraph end"] : ["0 toggle Title", "1 paragraph inside", "0 paragraph end"]))
        typist.checkParts()
    }

    @Test(arguments: [BlockKind.tabs, .synced]) func code(kind: BlockKind) throws {
        let typist = open([container(kind, [Block()]), Block(.paragraph, "end")]), text = try inside(typist)
        #expect(text.becomeFirstResponder())
        typist.write("``` swift\nlet a = 1\nlet b = 2", in: text)
        let code = try #require(try inside(typist).blocks.first)
        #expect(code.kind == .code && code.text.plain.hasSuffix("let a = 1\nlet b = 2"))
        text.setLanguage("swift", on: code.id)
        #expect(try inside(typist).codeBars.count == 1 && typist.editor.document.blocks[1].language == "swift")
        try checkHeight(typist)
        // Its panel is clear of the names of the tabs, or of the line around a synced block.
        let panel = try #require(text.codeBars.values.first)
        #expect(text.convert(panel.frame, to: text.container).minY >= (kind == .tabs ? TabBar.height : 4))
        // The buttons for the code and the one for the synced block are both there to be pressed.
        if let view = text.container as? SyncedView, let bar = text.codeBars.values.first {
            view.layoutIfNeeded()
            #expect(!view.badge.frame.intersects(view.convert(bar.bounds, from: bar)))
        }
        #expect(Markdown.write(typist.editor.document.blocks).contains("```swift\n") && HTML.write(typist.editor.document.blocks).contains("language-swift"))
        typist.checkParts()
    }

    /// The whole of a toggle goes in with it, and comes back as it was.
    @Test func syncingAToggle() throws {
        let typist = open([Block(.paragraph, "a"), Block(.toggle, "T"), Block(.paragraph, "in", indent: 1), Block(.code, "let a = 1", indent: 1), Block(.paragraph, "b")]), before = typist.view.blocks
        typist.view.select(.init(typist.view.blocks[1].id, 0))
        typist.editor.run(.sync)
        #expect(typist.view.blocks.map(\.kind) == [.paragraph, .synced, .paragraph])
        #expect(shape(try inside(typist)) == ["0 toggle T", "1 paragraph in", "1 code let a = 1"])
        typist.checkParts()
        typist.editor.run(.undo)
        #expect(BlockTextView.same(typist.view.blocks, before))
        // One in a toggle stays in it.
        typist.view.select(.init(typist.view.blocks[2].id, 0))
        typist.editor.run(.sync)
        let id = typist.view.blocks[2].id
        #expect(typist.view.blocks[2].kind == .synced && typist.view.blocks[2].indent == 1)
        typist.view.run(.unsync, synced: id)
        #expect(shape(typist.view) == ["0 paragraph a", "0 toggle T", "1 paragraph in", "1 code let a = 1", "0 paragraph b"])
        typist.checkParts()
    }

    @Test func aHeadingInAFoldedToggleInAHiddenTab() throws {
        var tabs = Block.tabs(["One", "Two"])
        tabs.setContents([Block(.paragraph, "a")], of: tabs.parts[0].id)
        tabs.setContents([Block(.toggle, "T"), Block(.heading2, "Deep", indent: 1), Block(.paragraph, "under", indent: 1)], of: tabs.parts[1].id)
        let typist = open([Block(.contents), tabs, Block(.paragraph, "end")]), toggle = tabs.contents[1].id, heading = tabs.contents[2].id
        typist.editor.folded = [toggle]
        #expect(typist.editor.headings.map(\.title) == ["Deep"])
        let list = try #require(typist.view.embedViews[typist.view.blocks[0].id]?.view as? ContentsBlockView)
        list.layoutIfNeeded()
        list.rows[0].sendActions(for: .touchUpInside)
        typist.layOut()
        #expect(typist.editor.openTabs[tabs.id] == tabs.parts[1].id && typist.editor.folded.isEmpty && typist.editor.text.selection.start.block == heading)
        #expect(!(try inside(typist)).foldedAway.contains(heading))
        typist.checkParts()
    }

    // MARK: Template buttons

    @Test func tabsInATemplate() throws {
        let tabs = container(.tabs, [Block(.toggle, "T"), Block(.paragraph, "in", indent: 1)]), button = Block.template("Week", [tabs])
        let typist = open([button, Block(.paragraph, "end")])
        for _ in 0..<2 { typist.view.press(template: button.id) }
        let made = typist.view.blocks.filter { $0.kind == .tabs }
        #expect(typist.view.blocks.map(\.kind) == [.template, .tabs, .tabs, .paragraph] && made[0].id != made[1].id)
        #expect(made.allSatisfy { $0.parts.map(\.name) == ["One", "Two"] && $0.contents.map(\.text.plain) == ["T", "in", ""] })
        typist.layOut()
        // Each opens by itself.
        typist.view.open(tab: made[0].parts[1].id, of: made[0].id, takingCaret: false)
        #expect(typist.editor.format.openTab(made[0]) == made[0].parts[1].id && typist.editor.format.openTab(made[1]) == made[1].parts[0].id)
        typist.checkParts()
        // In a tab they come apart, as they can't go inside one another.
        let inner = open([container(.tabs, [button])]), text = try inside(inner)
        text.press(template: button.id)
        #expect(shape(try inside(inner)).contains("0 toggle T") && inner.view.blocks.map(\.kind) == [.tabs])
        inner.checkParts()
    }

    @Test func aSyncedBlockInATemplateIsOrdinary() throws {
        let place = Block.synced(UUID(), [Block(.paragraph, "one"), Block(.todo, "two")]), button = Block.template("Day", [Block(.paragraph, "a"), place])
        #expect(button.templateBlocks.map(\.text.plain) == ["a", "one", "two"] && button.templateBlocks.allSatisfy { !$0.kind.isContainer && $0.place == nil })
        // One that another version of the app put there.
        var other = Block(.template, "Day")
        other.props["blocks"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(BlockTree.flatten([place])))
        #expect(other.templateBlocks.map(\.text.plain) == ["one", "two"])

        let typist = open([button, Block(.paragraph, "end")])
        var draft: TemplateDraft?
        typist.editor.onEditTemplate = { draft = $0 }
        typist.editor.editTemplate(button.id)
        let editor = try #require(draft?.editor), view = editor.view!
        view.insert(copied: BlockTree.flatten([place.renewed()]), as: nil)
        #expect(!view.blocks.contains { $0.kind == .synced } && view.blocks.map(\.text.plain).contains("two"))
        editor.run(.synced)
        #expect(!view.blocks.contains { $0.kind == .synced } && !view.canSync(NSRange(location: 0, length: 0)))
        draft?.save()
        typist.view.press(template: button.id)
        #expect(!typist.view.blocks.contains { $0.kind.isContainer })
        typist.checkParts()
    }

    @Test(arguments: [BlockKind.tabs, .synced]) func aTemplateInside(kind: BlockKind) throws {
        let typist = open([container(kind, [.template("Day", [Block(.toggle, "T"), Block(.paragraph, "in", indent: 1)])]), Block(.paragraph, "end")]), text = try inside(typist)
        text.press(template: text.blocks[0].id)
        #expect(shape(try inside(typist)) == ["0 template Day", "0 toggle T", "1 paragraph in"])
        typist.checkParts()
        typist.editor.run(.undo)
        #expect(shape(try inside(typist)) == ["0 template Day"])
        typist.checkParts()
    }

    @Test func filesAreCountedOnceForASyncedBlock() {
        let film = Block.file(AttachedFile("film.mp4", name: "Film.mp4")), place = Block.synced(UUID(), [film])
        let typist = open([place, place.renewed(), container(.tabs, [film.renewed(), .template("Film", [film])])])
        #expect(typist.editor.count(ofSource: "film.mp4") == 3)
        #expect(Set(typist.editor.document.blocks.flatMap(\.files)) == ["film.mp4"])
        #expect(HTML.write(typist.editor.document.blocks).components(separatedBy: "Film.mp4").count > 3)
    }
}
#endif
