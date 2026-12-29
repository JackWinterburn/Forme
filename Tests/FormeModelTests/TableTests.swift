import Foundation
import Testing
@testable import FormeModel

struct TableTests {
    private let table = BlockTable([["Name", "Cost"], [RichText([.init("Fli"), .init("ght", [.bold])]), RichText([.init("a|b", [.code]), .init("\nnext")])], ["", RichText([.init("site", link: "https://a.com")])]])

    @Test func survivesBeingSaved() throws {
        let block = Block.table(table)
        let again = try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(block))
        #expect(again.table == table && again.hasSameContent(as: block))
        #expect(BlockDocument([block]).plainText == "Name\nCost\nFlight\na|b\nnext\nsite")
    }

    @Test func comesBackFromMarkdownAndHTML() {
        let blocks = [Block(.paragraph, "before"), .table(table), Block(.paragraph, "after")]
        let markdown = Markdown.write(blocks), read = Markdown.read(markdown)
        #expect(read.map(\.kind) == [.paragraph, .table, .paragraph] && read[1].table == table, "\(markdown)")
        let html = HTML.read(HTML.write(blocks))
        #expect(html.map(\.kind) == [.paragraph, .table, .paragraph] && html[1].table == table, "\(HTML.write(blocks))")
    }

    @Test func readsTablesFromElsewhere() {
        let loose = Markdown.read("a | b\n:-- | --:\n1 | 2 | 3\n4\nnot a | row\n\nend")
        #expect(loose[0].table == BlockTable([["a", "b"], ["1", "2"]]) && loose.count == 4, "\(loose)")
        let html = HTML.read("<p>x</p><table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td><p>one</p><p>two</p></td><td><b>c</b></td></tr><tr><td colspan=2>wide</td></tr></tbody></table><p>y</p>")
        #expect(html.map(\.kind) == [.paragraph, .table, .paragraph])
        var expected = BlockTable([["A", "B"], ["one\ntwo", RichText([.init("c", [.bold])])], ["wide", ""]])
        expected.merge(.init(rows: 2..<3, columns: 0..<2))
        #expect(html[1].table == expected)
        // One column is only there to lay a page out.
        #expect(HTML.read("<table><tr><td><h1>Title</h1></td></tr><tr><td>words</td></tr></table>").map(\.kind) == [.paragraph, .paragraph])
        // Whatever is written, nothing is lost or crashes.
        for text in ["<table>", "<td>a</td>", "<table><td>a<td>b", "<table><tr><td><table><tr><td>a</td><td>b</td></tr></table></td><td>c</td></tr></table>", "</table></td>"] { _ = HTML.read(text) }
    }

    @Test func rowsAndColumns() {
        var table = BlockTable(rows: 2, columns: 2)
        table.fill([["1", "2"], ["3", "4"]], row: 1, column: 1)
        #expect(table.rows == [["", "", ""], ["", "1", "2"], ["", "3", "4"]])
        table.removeRow(at: 0); table.removeColumn(at: 0); table.insertRow(at: 1); table.insertColumn(at: 2)
        #expect(table.rows == [["1", "2", ""], ["", "", ""], ["3", "4", ""]])
        for _ in 0..<5 { table.removeRow(at: 0); table.removeColumn(at: 0) }
        #expect(table.rows == [[""]])
    }

    @Test func twoViewsOfOneFileAreNotKeptTwice() {
        var a = BlockDocument()
        a.update(to: [Block(BlockKind("drawing"), props: ["source": .string("x.ink"), "height": .number(200)])], by: "a")
        var b = a
        var block = a.blocks[0]
        block.props["height"] = .number(300); a.update(to: [block], by: "a")
        block.props["height"] = .number(400); b.update(to: [block], by: "b")
        let merged = BlockDocument.merge(a, b)
        #expect(merged.blocks.count == 1 && merged == BlockDocument.merge(b, a))
        // Two changes to one table are two tables, because either might have words the other lacks.
        var c = BlockDocument()
        c.update(to: [.table(table)], by: "a")
        var d = c, one = c.blocks[0], two = c.blocks[0]
        one.table?[0, 0] = "Mine"; two.table?[0, 0] = "Yours"
        c.update(to: [one], by: "a"); d.update(to: [two], by: "b")
        #expect(BlockDocument.merge(c, d).blocks.count == 2)
    }
}
