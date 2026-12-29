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

    @Test func columnsInATemplateAreCopiedWhole() {
        var columns = Block.columns(2)
        columns.setContents([Block(.paragraph, "left")], of: columns.parts[0].id)
        columns.setContents([Block(.paragraph, "right")], of: columns.parts[1].id)
        let button = Block.template("Two", [columns]), copy = BlockTree.nest(button.templateBlocks).map { $0.renewed() }
        #expect(button.templateBlocks.count == 3 && copy.count == 1 && copy[0].contents.map(\.text.plain) == ["left", "right"])
        #expect(Set(BlockTree.flatten(copy).map(\.id)).isDisjoint(with: button.templateBlocks.map(\.id)))
        #expect(copy[0].contents.allSatisfy { $0.place?.container == copy[0].id })
    }
}
