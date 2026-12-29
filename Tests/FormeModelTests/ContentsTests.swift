import Foundation
import Testing
@testable import FormeModel

struct ContentsTests {
    private let blocks = [
        Block(.contents), Block(.heading1, "Plan & budget"), Block(.paragraph, "Words"), Block(.heading3, "Où aller?"), Block(.heading2, "Plan & budget"), Block(.heading2, "  "), Block(.heading1, "End"),
    ]

    @Test func markdownListsTheHeadings() {
        let text = Markdown.write(blocks)
        #expect(text.hasPrefix("""
        - [Plan & budget](#plan--budget)
            - [Où aller?](#où-aller)
            - [Plan & budget](#plan--budget-1)
        - [End](#end)

        # Plan & budget
        """), "\(text)")
        let read = Markdown.read(text)
        #expect(read.prefix(4).map(\.kind) == [.bullet, .bullet, .bullet, .bullet] && read.prefix(4).map(\.indent) == [0, 1, 1, 0])
        #expect(read[1].text.plain == "Où aller?")
    }

    @Test func htmlLinksToTheHeadings() {
        let html = HTML.write(blocks)
        #expect(html.contains("<a href=\"#où-aller\">Où aller?</a>") && html.contains("<h3 id=\"où-aller\">Où aller?</h3>"), "\(html)")
        #expect(html.contains("<h2 id=\"plan--budget-1\">Plan &amp; budget</h2>") && html.contains("<p>Words</p>"), "\(html)")
        let read = HTML.read(html)
        #expect(read.prefix(4).map(\.kind) == [.bullet, .bullet, .bullet, .bullet] && read[0].text.runs.allSatisfy { $0.link == nil })
    }

    @Test func documentsWithoutOneAreWrittenAsBefore() {
        #expect(HTML.write([Block(.heading1, "One")]) == "<h1>One</h1>")
        #expect(Markdown.write([Block(.contents), Block(.paragraph, "One")]) == "One")
        #expect(Markdown.write([Block(.heading1, "One")]) == "# One")
    }

    @Test func theTitleOfTheDocumentIsNotListed() {
        var title = Block(.heading1, "Trip")
        title.isTitle = true
        #expect([title, Block(.heading1, "\nDay\n one ")].listedHeadings.map(\.title) == ["Day one"])
        #expect(Markdown.write([title, Block(.contents), Block(.heading1, "Day")]) == "# Trip\n\n- [Day](#day)\n\n# Day")
    }

    @Test func survivesSavingAndMerging() throws {
        let block = Block(.contents)
        var one = BlockDocument()
        one.update(to: [block, Block(.heading1, "A")], by: "a")
        let saved = try JSONDecoder().decode(BlockDocument.self, from: JSONEncoder().encode(one))
        #expect(saved == one && saved.format == 1)
        var two = saved
        two.update(to: saved.blocks + [Block(.heading1, "B")], by: "b")
        one.update(to: one.blocks + [Block(.heading1, "C")], by: "a")
        let merged = BlockDocument.merge(one, two)
        #expect(merged.blocks.filter { $0.kind == .contents }.count == 1 && Set(merged.blocks.listedHeadings.map(\.title)) == ["A", "B", "C"])
    }
}
