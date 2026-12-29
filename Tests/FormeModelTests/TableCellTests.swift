import Foundation
import Testing
@testable import FormeModel

struct TableCellTests {
    typealias Area = BlockTable.Area

    /// Every cell named after where it is.
    private func named(_ rows: Int, _ columns: Int) -> BlockTable { BlockTable((0..<rows).map { row in (0..<columns).map { RichText("\(row)\($0)") } }) }

    /// Nothing about a table may contradict itself, whatever has been done to it.
    private func check(_ table: BlockTable, _ comment: Comment? = nil) {
        #expect(table.rows.allSatisfy { $0.count == table.columnCount } && table.widths.count == table.columnCount, comment)
        #expect(table.details.count == table.rows.count && table.details.allSatisfy { $0.count == table.columnCount }, comment)
        for (index, area) in table.merges.enumerated() {
            #expect(!area.isSingle && !area.rows.isEmpty && !area.columns.isEmpty && area.rows.upperBound <= table.rows.count && area.columns.upperBound <= table.columnCount, comment)
            #expect(!table.merges[..<index].contains { $0.overlaps(area) }, comment)
            #expect(area.covered.allSatisfy { table.rows[$0.row][$0.column].isEmpty }, comment)
        }
        #expect(Block.table(table).table == table, comment)
    }

    @Test func aPlainTableIsWrittenAsItAlwaysWas() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"table","props":{"header":true,"rows":[["a","b"],["c",""]]}}"#
        var block = try JSONDecoder().decode(Block.self, from: Data(old.utf8))
        let table = try #require(block.table)
        #expect(table.hasHeader && !table.hasHeaderColumn && !table.fitsWidth && table.merges.isEmpty && table.widths == [nil, nil])
        block.table = table
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(block), as: UTF8.self) == old)
        // Using something and then not again leaves nothing behind.
        block.table?.setWidth(100, column: 0); block.table?.merge(Area(rows: 1..<2, columns: 0..<2)); block.table?.setColor(.red, Area(row: 0, column: 0))
        block.table?.hasHeaderColumn = true; block.table?.fitsWidth = true
        #expect(block.props.count == 7)
        block.table?.setWidth(nil, column: 0); block.table?.unmerge(Area(row: 1, column: 1)); block.table?.setColor(nil, Area(row: 0, column: 0))
        block.table?.hasHeaderColumn = false; block.table?.fitsWidth = false
        #expect(String(decoding: try encoder.encode(block), as: UTF8.self) == old)
    }

    @Test func everythingNewSurvivesBeingSaved() throws {
        var table = named(3, 3)
        table.hasHeaderColumn = true; table.fitsWidth = true
        table.setWidth(123.4, column: 1); table.setWidth(5, column: 2)
        table.setBackground(.blue, Area(rows: 0..<1, columns: 0..<3)); table.setColor(.red, Area(row: 2, column: 2))
        table.merge(Area(rows: 1..<3, columns: 1..<3))
        #expect(table.widths == [nil, 123, 40] && table[1, 1] == "11\n12\n21\n22" && table[2, 2].isEmpty)
        var block = Block.table(table)
        block.props["later"] = .string("kept")
        block = try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(block))
        #expect(block.table == table)
        block.table?[0, 0] = "x"
        #expect(block.props["later"] == .string("kept") && block.table?.merges == table.merges)
        // What a newer version said about a cell goes where the cell goes.
        block.props["cells"] = .array([.object(["row": .number(0), "column": .number(0), "note": .string("n"), "background": .string("mauve")])])
        block.table?.insertRow(at: 0)
        #expect(block.props["cells"] == .array([.object(["row": .number(1), "column": .number(0), "note": .string("n"), "background": .string("mauve")])]))
        check(table)
    }

    @Test func mergingAndUnmerging() {
        var table = named(3, 3)
        table.merge(Area(rows: 0..<2, columns: 0..<2))
        #expect(table.rows == [["00\n01\n10\n11", "", "02"], ["", "", "12"], ["20", "21", "22"]], "nobody's words are lost")
        #expect(table.area(1, 1) == Area(rows: 0..<2, columns: 0..<2) && table.isCovered(1, 1) && !table.isCovered(0, 0) && table.area(2, 2).isSingle)
        // Taking in part of a joined cell takes in all of it.
        #expect(table.grown(Area(rows: 1..<3, columns: 1..<2)) == Area(rows: 0..<3, columns: 0..<2))
        table.merge(Area(rows: 1..<3, columns: 1..<2))
        #expect(table.merges == [Area(rows: 0..<3, columns: 0..<2)] && table[0, 0] == "00\n01\n10\n11\n20\n21")
        check(table)
        table.unmerge(Area(row: 2, column: 1))
        #expect(table.merges.isEmpty && table.rows == [["00\n01\n10\n11\n20\n21", "", "02"], ["", "", "12"], ["", "", "22"]])
        // Words put under a joined cell take it apart, or nobody would see them.
        table.merge(Area(rows: 0..<1, columns: 0..<2))
        table[0, 1] = "seen"
        #expect(table.merges.isEmpty && table[0, 1] == "seen")
        table.merge(Area(row: 1, column: 1))
        #expect(table.merges.isEmpty)
        check(table)
    }

    @Test func rowsAndColumnsComeAndGoAcrossAMerge() {
        var table = named(4, 4)
        table.setBackground(.green, Area(row: 1, column: 1))
        table.merge(Area(rows: 1..<3, columns: 1..<3))
        var inside = table
        inside.insertRow(at: 2); inside.insertColumn(at: 2)
        #expect(inside.merges == [Area(rows: 1..<4, columns: 1..<4)])
        check(inside)
        var before = table
        before.insertRow(at: 1); before.insertColumn(at: 1)
        #expect(before.merges == [Area(rows: 2..<4, columns: 2..<4)] && before[2, 2] == "11\n12\n21\n22")
        var after = table
        after.insertRow(at: 3); after.insertColumn(at: 3)
        #expect(after.merges == table.merges)
        // The words outlive the row and the column they were in.
        table.removeRow(at: 1)
        #expect(table.merges == [Area(rows: 1..<2, columns: 1..<3)] && table[1, 1] == "11\n12\n21\n22" && table.background(1, 1) == .green)
        check(table)
        table.removeColumn(at: 1)
        #expect(table.merges.isEmpty && table[1, 1] == "11\n12\n21\n22" && table.background(1, 1) == .green && table[1, 2] == "23")
        check(table)
        var gone = named(3, 3)
        gone.merge(Area(rows: 1..<2, columns: 0..<3))
        gone.removeRow(at: 1)
        #expect(gone.merges.isEmpty && gone.rows == [["00", "01", "02"], ["20", "21", "22"]])
    }

    @Test func rowsAndColumnsMove() {
        var table = named(4, 2)
        table.setWidth(200, column: 0)
        #expect(table.moveRows(1..<2, up: true) == -1 && table.rows.map { $0[0] } == ["10", "00", "20", "30"])
        #expect(table.moveRows(0..<1, up: true) == 0 && table.moveRows(3..<4, up: false) == 0)
        #expect(table.moveRows(0..<2, up: false) == 1 && table.rows.map { $0[0] } == ["20", "10", "00", "30"])
        #expect(table.moveColumns(0..<1, left: false) == 1 && table.widths == [nil, 200] && table.rows[0] == ["21", "20"])
        // Rows held together by a joined cell go together, whichever of them is moved and whatever passes them.
        table = named(4, 2)
        table.merge(Area(rows: 1..<3, columns: 0..<1))
        var passed = table
        #expect(passed.moveRows(3..<4, up: true) == -2 && passed.rows.map { $0[1] } == ["01", "31", "11", "21"] && passed.merges == [Area(rows: 2..<4, columns: 0..<1)])
        check(passed)
        #expect(table.moveRows(2..<3, up: true) == -1 && table.rows.map { $0[1] } == ["11", "21", "01", "31"] && table.merges == [Area(rows: 0..<2, columns: 0..<1)])
        check(table)
    }

    @Test func coloursFollowTheirCells() {
        var table = named(3, 3)
        table.setBackground(.yellow, Area(rows: 0..<3, columns: 1..<2)); table.setColor(.red, Area(rows: 2..<3, columns: 0..<3))
        table.insertRow(at: 3)
        #expect(table.background(3, 1) == .yellow && table.background(3, 0) == nil && table.color(3, 1) == nil, "a coloured column goes on down")
        table.moveRows(2..<3, up: true)
        #expect(table.color(1, 0) == .red && table.color(2, 0) == nil)
        table.insertColumn(at: 0)
        #expect(table.background(0, 2) == .yellow && table.color(1, 0) == .red)
        table.merge(Area(rows: 0..<2, columns: 2..<4))
        table.setBackground(.pink, Area(rows: 0..<4, columns: 0..<4))
        table.unmerge(table.whole)
        #expect((0..<4).allSatisfy { row in (0..<4).allSatisfy { table.background(row, $0) == .pink } })
        check(table)
    }

    @Test func oldVersionsCannotHideWords() {
        var table = named(3, 3)
        table.merge(Area(rows: 0..<2, columns: 0..<2))
        var block = Block.table(table)
        // Someone without joined cells wrote in one that's covered.
        guard case .array(var rows) = block.props["rows"]! else { return }
        rows[1] = .array([.string(""), .string("hello"), .string("12")])
        block.props["rows"] = .array(rows)
        #expect(block.table?.merges.isEmpty == true && block.table?[1, 1] == "hello")
        // Nor does nonsense do any harm.
        for bad in [["row": -1, "column": 0, "rows": 2, "columns": 2], ["row": 9, "column": 0, "rows": 2, "columns": 2], ["row": 0, "column": 0, "rows": 0, "columns": 2], ["row": 2, "column": 2, "rows": 900, "columns": 900], ["row": 0, "column": 1e300, "rows": 1, "columns": 1]] as [[String: Double]] {
            var block = Block.table(BlockTable(rows: 3, columns: 3))
            block.props["merges"] = .array([.object(bad.mapValues(JSONValue.number)), .string("x")])
            block.props["cells"] = .array([.object(bad.mapValues(JSONValue.number)), .null])
            block.props["widths"] = .array(Array(repeating: .number(100), count: 9))
            check(block.table!)
            #expect(block.table!.merges.isEmpty)
        }
    }

    @Test func pastingACopiedPart() {
        var table = named(3, 3)
        table.setBackground(.blue, Area(row: 0, column: 0))
        table.merge(Area(rows: 0..<1, columns: 0..<2))
        let part = table.part(Area(rows: 0..<2, columns: 1..<2))
        #expect(part.rows == [["00\n01", ""], ["10", "11"]] && part.merges == [Area(rows: 0..<1, columns: 0..<2)] && part.background(0, 0) == .blue)
        var other = named(2, 2)
        other.fill(part, row: 1, column: 1)
        #expect(other.rows == [["00", "01", ""], ["10", "00\n01", ""], ["", "10", "11"]] && other.merges == [Area(rows: 1..<2, columns: 1..<3)] && other.background(1, 1) == .blue)
        check(other)
        other.fill([["a", "b"]], row: 1, column: 1)
        #expect(other.merges.isEmpty && other.rows[1] == ["10", "a", "b"] && other.background(1, 1) == .blue)
        check(other)
    }

    /// A few thousand changes in no sensible order.
    @Test func nothingBreaksIt() {
        var random = Seeded(state: 7)
        for _ in 0..<60 {
            var table = named(.random(in: 1...5, using: &random), .random(in: 1...5, using: &random)), log = ""
            for _ in 0..<40 {
                let row = Int.random(in: 0..<table.rows.count, using: &random), column = Int.random(in: 0..<table.columnCount, using: &random)
                let area = Area(row: row, column: column).union(Area(row: .random(in: 0..<table.rows.count, using: &random), column: .random(in: 0..<table.columnCount, using: &random)))
                let words = Set(table.rows.flatMap(\.self).map(\.plain)), step = Int.random(in: 0..<11, using: &random)
                log += "\(step) \(area.rows) \(area.columns); "
                switch step {
                case 0: table.insertRow(at: row)
                case 1: table.insertColumn(at: column)
                case 2: table.removeRow(at: row)
                case 3: table.removeColumn(at: column)
                case 4: table.moveRows(area.rows, up: .random(using: &random))
                case 5: table.moveColumns(area.columns, left: .random(using: &random))
                case 6, 7: table.merge(area)
                case 8: table.unmerge(area)
                case 9: table.setBackground(BlockColor.allCases.randomElement(using: &random), area)
                default: table.setWidth(Double(100 + column), column: column)
                }
                if ![2, 3, 6, 7].contains(step) { #expect(words.subtracting([""]).isSubset(of: Set(table.rows.flatMap(\.self).map(\.plain))), "\(log)") }
                check(table, "\(log)")
            }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    // MARK: HTML

    @Test func comesBackFromHTML() {
        var table = named(4, 4)
        table.hasHeaderColumn = true
        table.setBackground(.blue, Area(row: 0, column: 0)); table.setColor(.red, Area(row: 3, column: 3))
        table.merge(Area(rows: 1..<3, columns: 1..<3)); table.merge(Area(rows: 0..<1, columns: 2..<4)); table.merge(Area(rows: 2..<4, columns: 0..<1))
        for header in [true, false] {
            table.hasHeader = header
            let html = HTML.write([.table(table)])
            #expect(html.contains("colspan=\"2\"") && html.contains("rowspan=\"2\"") && html.contains("<th") && html.contains("background-color:#DCEBF8"))
            #expect(HTML.read(html).first?.table == table, "\(html)")
        }
        // Markdown has none of this, but loses no words.
        #expect(Markdown.read(Markdown.write([.table(table)])).first?.table?.rows == table.rows)
    }

    @Test func aCellsColoursStayApartFromItsWords() throws {
        var table = named(2, 2)
        table[1, 1] = RichText([.init("red", [.color(.red)]), .init(" plain")])
        table.setColor(.blue, Area(row: 1, column: 1)); table.setBackground(.green, Area(row: 1, column: 1))
        #expect(HTML.read(HTML.write([.table(table)])).first?.table == table)
        // Other editors use the same name for something of their own.
        #expect(HTML.read("<p><span data-color=\"x\" style=\"color:#B73831\">a</span></p>")[0].text.runs[0].styles == [.color(.red)])
    }

    @Test func readsSpansFromElsewhere() {
        let html = HTML.read("<table><tr><td rowspan=3>a</td><td>b</td></tr><tr></tr><tr><td>c</td></tr><tr><td>d</td><td>e</td></tr></table>")
        #expect(html.first?.table?.rows == [["a", "b"], ["", "c"], ["d", "e"]] && html.first?.table?.merges == [Area(rows: 0..<2, columns: 0..<1)], "\(html)")
        #expect(HTML.read("<table><tr><td rowspan=0 colspan=-4>a<td rowspan=99999999>b<tr><td>c<td>d</table>").first?.table?.rows.count == 2)
    }

    // MARK: Images

    @Test func captionsAndDescriptions() throws {
        var image = Block.image("https://a.com/x.png", width: 40, height: 20)
        let plain = image.props
        #expect(image.caption == nil && image.imageScale == nil && image.imageAlignment == .left)
        image.imageScale = 0.333; image.imageAlignment = .center; image.text = "A red \"box\""
        image.caption = RichText([.init("The "), .init("best", [.bold]), .init(" \"box\"")])
        #expect(image.props["scale"] == .number(0.33) && image.texts.map(\.plain) == ["A red \"box\"", "The best \"box\""])
        #expect(BlockDocument([image]).plainText.contains("The best"))
        let read = Markdown.read(Markdown.write([image, Block(.paragraph, "x")]))
        #expect(read.count == 2 && read[0].caption == image.caption && read[0].text == image.text && read[0].source == image.source, "\(Markdown.write([image]))")
        #expect(HTML.write([image]) == "<figure style=\"text-align:center\"><img src=\"https://a.com/x.png\" alt=\"A red &quot;box&quot;\" style=\"width:33%\"><figcaption>The <strong>best</strong> &quot;box&quot;</figcaption></figure>")
        #expect(try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(image)).hasSameContent(as: image))
        // A file only this app has gives a page nothing to show but the caption.
        image.source = "x.png"
        #expect(HTML.write([image]).contains("<img") == false && HTML.write([image]).contains("best"))
        #expect(HTML.write([.image("x.png", width: 1, height: 1)]).isEmpty)
        #expect(Markdown.read("![d](a.png)")[0].caption == nil)
        image.imageScale = nil; image.imageAlignment = .left; image.caption = nil; image.source = "https://a.com/x.png"
        #expect(image.props == plain)
    }
}
