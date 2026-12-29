import Foundation
import Testing
@testable import FormeModel

struct PageStyleTests {
    @Test func readsAndWritesSettings() {
        var document = BlockDocument([Block(.paragraph, "One")])
        #expect(PageStyle(document.settings) == PageStyle() && PageStyle().values.isEmpty)
        document.set(PageStyle(), by: "a")
        #expect(document.settings.isEmpty, "an ordinary document is written as it always was")
        var style = PageStyle()
        (style.font, style.isSmall, style.isWide) = (.mono, true, true)
        document.set(style, by: "a")
        #expect(document.settings["font"] == .string("mono") && document.settings["small"] == .bool(true) && document.settings["wide"] == .bool(true))
        #expect(PageStyle(document.settings) == style && PageStyle(style.values) == style)
        document.set(PageStyle(), by: "a")
        #expect(document.settings["font"] == nil && document.settings["small"] == nil && document.settings["wide"] == nil)
    }

    @Test func aFontFromANewerVersionIsKept() {
        var document = BlockDocument()
        document.set("font", to: .string("rounded"), by: "a")
        var style = PageStyle(document.settings)
        #expect(style.font == .standard)
        style.isSmall = true
        document.set(style, by: "a")
        #expect(document.settings["font"] == .string("rounded") && document.settings["small"] == .bool(true))
    }

    @Test func partsChangedApartAreCombined() {
        var a = BlockDocument([Block(.paragraph, "One")]), b = a, style = PageStyle()
        style.font = .serif
        a.set(style, by: "a")
        style = PageStyle()
        style.isWide = true
        b.set(style, by: "b")
        let merged = PageStyle(BlockDocument.merge(a, b).settings)
        #expect(merged.font == .serif && merged.isWide && !merged.isSmall)
    }

    // MARK: Heading 4

    @Test func headingFourGoesEverywhereTheOthersDo() {
        let kinds: [BlockKind] = [.heading1, .heading2, .heading3, .heading4]
        #expect(kinds.map(\.headingLevel) == [1, 2, 3, 4] && kinds.allSatisfy { $0.isText && $0.isHeading })
        let blocks = kinds.map { Block($0, "Title") }
        #expect(Markdown.write(blocks).hasSuffix("#### Title") && HTML.write(blocks).hasSuffix("<h4>Title</h4>"))
        #expect(Markdown.read(Markdown.write(blocks)).map(\.kind) == kinds && HTML.read(HTML.write(blocks)).map(\.kind) == kinds)
        #expect(Markdown.read("###### Deep").map(\.kind) == [.heading4] && HTML.read("<h6>Deep</h6>").map(\.kind) == [.heading4])
    }

    // MARK: Counting

    @Test func countsWords() {
        func words(_ text: String) -> Int { WordCount([text]).words }
        #expect(words("") == 0 && words("  \n ") == 0 && words("— … !") == 0)
        #expect(words("One, two; three.") == 3 && words("one\ntwo") == 2)
        #expect(words("It isn’t a well-known state-of-the-art 3.5 idea") == 7)
        #expect(words("a - b") == 2 && words("one—two") == 2)
        #expect(words("私は学生です") > 1, "words without spaces between them")
        #expect(WordCount(["Café 👩‍👩‍👧"]).characters == 6)
    }

    @Test func countsWhateverBlocksHold() {
        let blocks = [Block(.heading1, "A plan"), Block(.divider), Block.table(BlockTable([["one", "two three"]])), Block(.image, "The view")]
        #expect(WordCount(blocks).words == 7 && WordCount(blocks).characters == 26)
    }

    @Test func readingTimeIsRough() {
        #expect(WordCount([""]).minutes == 0 && WordCount(["one"]).minutes == 1)
        #expect(WordCount([String(repeating: "word ", count: 1000)]).minutes == 4)
    }
}
