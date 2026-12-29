import Foundation
import Testing
@testable import FormeModel

struct CoverAndTemplateTests {
    // MARK: Icon and cover

    @Test func iconAndCoverAreSettingsOfTheirOwn() throws {
        var mine = BlockDocument([Block(.paragraph, "Pears")])
        mine.set(DocumentSettings.iconKey, to: .string("🍐"), by: "a")
        var theirs = mine
        mine.set(DocumentSettings.coverKey, to: PageCover.colors([.green, .blue]).value, by: "a")
        theirs.set(DocumentSettings.iconKey, to: .string("🌳"), by: "b")
        let both = BlockDocument.merge(mine, theirs)
        #expect(both.settings.icon == "🌳" && both.settings.cover == .colors([.green, .blue]))
        #expect(BlockDocument.merge(theirs, mine).settings == both.settings)
        let read = try JSONDecoder().decode(BlockDocument.self, from: JSONEncoder().encode(both))
        #expect(read.settings.icon == "🌳" && read.settings.cover == .colors([.green, .blue]))
    }

    @Test func coversAreReadBackAsTheyWereWritten() {
        for cover in PageCover.choices.map(PageCover.colors) + [.picture("a.heic", position: 0.25)] { #expect(PageCover(cover.value) == cover) }
        #expect(PageCover(nil) == nil && PageCover(.string("blue")) == nil && PageCover(.object([:])) == nil)
        #expect(PageCover(.object(["colors": .array([.string("ultraviolet")])])) == nil)
        #expect(PageCover(.object(["source": .string("a"), "position": .number(7)])) == .picture("a", position: 1))
        #expect(PageCover(.object(["source": .string("a")])) == .picture("a", position: 0.5))
        #expect(PageCover.colors([.blue, .green]).title == "Blue to green" && Set(PageCover.choices).count == PageCover.choices.count)
    }

    @Test func onlyOtherSettingsChangeTheWords() {
        var document = BlockDocument()
        let before = document.settings
        document.set(DocumentSettings.iconKey, to: .string("🍐"), by: "a")
        #expect(!document.settings.differsBelowHeader(from: before))
        document.set("font", to: .string("serif"), by: "a")
        #expect(document.settings.differsBelowHeader(from: before) && before.differsBelowHeader(from: document.settings))
    }

    // MARK: Template buttons

    @Test func aTemplateKeepsItsBlocks() throws {
        var blocks = [Block(.todo, "Water the pears"), Block(.bullet, RichText([.init("Well", [.bold])]), indent: 1), .image("a.png", width: 10, height: 20)]
        blocks[0].props["later"] = .string("kept")
        blocks[0].version = Version(["a": 9])
        let button = Block.template("Garden", blocks, above: true)
        let read = try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(button))
        #expect(read.hasSameContent(as: button) && read.text.plain == "Garden" && read.addsAbove)
        #expect(read.templateBlocks.count == 3 && zip(read.templateBlocks, blocks).allSatisfy { $0.id == $1.id && $0.hasSameContent(as: $1) })
        #expect(read.templateBlocks[0].version == Version() && read.sources == ["a.png"])
        #expect(Block(.paragraph, "no").templateBlocks.isEmpty && Block.template("", []).templateBlocks.isEmpty)
    }

    @Test func aTemplateIsFoundExportedAndCountedByItsLabel() {
        let button = Block.template("New day", [Block(.heading2, "Morning"), Block.template("Inner", [Block(.paragraph, "deep")])])
        #expect(button.texts.map(\.plain) == ["New day", "Morning", "Inner", "deep"])
        #expect(WordCount([button]) == WordCount([Block(.paragraph, "New day")]))
        #expect(Markdown.write([button]).trimmingCharacters(in: .newlines) == "New day")
        #expect(HTML.write([button]).contains("New day") && !HTML.write([button]).contains("Morning"))
    }

    @Test func copiesHaveIdsOfTheirOwn() {
        let first = Block(.paragraph, "a")
        var second = Block(.paragraph, "b")
        // As a block in a column says which columns it's in.
        second.props["in"] = .object(["id": .string(first.id.uuidString), "part": .string("left")])
        let copies = [first, second].renewed()
        #expect(Set(copies.map(\.id)).isDisjoint(with: [first.id, second.id]) && copies.map(\.text.plain) == ["a", "b"])
        #expect(copies[1].props["in"] == .object(["id": .string(copies[0].id.uuidString), "part": .string("left")]))
        let inner = Block.template("x", [Block(.paragraph, "y")]), outer = [inner].renewed()[0]
        #expect(outer.templateBlocks.map(\.text.plain) == ["y"])
    }
}
