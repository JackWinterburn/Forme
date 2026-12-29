import Foundation

extension HTML {
    /// `inline` writes a cell's words.
    static func table(_ table: BlockTable, inline: (RichText) -> String) -> String {
        var result = "<table\(table.hasHeader ? " data-header=\"true\"" : "")\(table.hasHeaderColumn ? " data-header-column=\"true\"" : "")\(table.fitsWidth ? " style=\"width:100%\"" : "")>"
        if table.widths.contains(where: { $0 != nil }) {
            result += "<colgroup>" + table.widths.map { $0.map { "<col style=\"width:\(Int($0))px\">" } ?? "<col>" }.joined() + "</colgroup>"
        }
        for (row, cells) in table.rows.enumerated() {
            result += "<tr>"
            for (column, text) in cells.enumerated() where !table.isCovered(row, column) {
                let tag = table.isHeader(row, column) ? "th" : "td", area = table.area(row, column)
                var attributes = ""
                if area.columns.count > 1 { attributes += " colspan=\"\(area.columns.count)\"" }
                if area.rows.count > 1 { attributes += " rowspan=\"\(area.rows.count)\"" }
                // The name is for reading back here, and the shade for everything else.
                let color = table.color(row, column), background = table.background(row, column)
                if let color { attributes += " data-color=\"\(color.rawValue)\"" }
                if let background { attributes += " data-background=\"\(background.rawValue)\"" }
                let css = [color.map { "color:\(shades($0).words)" }, background.map { "background-color:\(shades($0).fill)" }].compactMap(\.self)
                if !css.isEmpty { attributes += " style=\"\(css.joined(separator: ";"))\"" }
                result += "<\(tag)\(attributes)>\(inline(text))</\(tag)>"
            }
            result += "</tr>"
        }
        return result + "</table>"
    }

    /// The light shades of `BlockTheme`, which needs UIKit.
    private static func shades(_ color: BlockColor) -> (words: String, fill: String) {
        switch color {
        case .gray: ("#6F6E69", "#EDEDEB")
        case .brown: ("#8A5A3C", "#F2E8E1")
        case .orange: ("#B85C00", "#FBE6D3")
        case .yellow: ("#8F6A00", "#FBF0C4")
        case .green: ("#2F7D4F", "#DFF0E5")
        case .blue: ("#2468A8", "#DCEBF8")
        case .purple: ("#7748A8", "#ECE2F6")
        case .pink: ("#B03A78", "#F8E0EC")
        case .red: ("#C23B34", "#FBE1DF")
        }
    }

    /// An image with its caption. `source` is nil when the file is only here, and then there's just the caption to give.
    static func figure(_ block: Block, source: String?, inline: (RichText) -> String) -> String {
        let caption = block.caption.flatMap { $0.isEmpty ? nil : "<figcaption>\(inline($0))</figcaption>" } ?? ""
        guard source != nil || !caption.isEmpty else { return "" }
        let width = block.imageScale.map { " style=\"width:\(Int(($0 * 100).rounded()))%\"" } ?? ""
        let image = source.map { "<img src=\"\(escaped($0))\" alt=\"\(escaped(block.text.plain))\"\(width)>" } ?? ""
        let align = block.imageAlignment == .left ? "" : " style=\"text-align:\(block.imageAlignment.rawValue)\""
        return "<figure\(align)>\(image)\(caption)</figure>"
    }

    /// A table while it's being read.
    struct TableReader {
        /// How many tags it's inside.
        let depth: Int
        private(set) var rows: [[RichText]] = []
        private var isHead: [[Bool]] = []
        private var merges: [BlockTable.Area] = []
        private var colors: [(area: BlockTable.Area, color: BlockColor?, background: BlockColor?)] = []
        private let header: Bool?, headerColumn: Bool?
        /// How far down a cell from an earlier row reaches into each column.
        private var taken: [Int: Int] = [:]
        private var written: Set<Int> = []

        init(depth: Int, attributes: [String: String] = [:]) {
            self.depth = depth
            header = attributes["data-header"].map { $0 == "true" }
            headerColumn = attributes["data-header-column"].map { $0 == "true" }
        }

        mutating func startRow() {
            rows.append([])
            isHead.append([])
        }

        /// The column the cell is in.
        mutating func startCell(_ name: String, _ attributes: [String: String]) -> Int {
            if rows.isEmpty { startRow() }
            let row = rows.count - 1
            written.insert(row)
            func add(_ head: Bool) { rows[row].append(RichText()); isHead[row].append(head) }
            while taken[rows[row].count, default: 0] > row { add(isHead[row - 1].indices.contains(rows[row].count) && isHead[row - 1][rows[row].count]) }
            func span(_ key: String, _ most: Int) -> Int { min(max(Int(attributes[key] ?? "") ?? 1, 1), most) }
            let column = rows[row].count, along = span("colspan", 50), down = span("rowspan", 1000)
            for _ in 0..<along { add(name == "th") }
            let area = BlockTable.Area(rows: row..<(row + down), columns: column..<(column + along))
            if down > 1 { for column in area.columns { taken[column] = area.rows.upperBound } }
            if !area.isSingle { merges.append(area) }
            let color = attributes["data-color"].flatMap(BlockColor.init), background = attributes["data-background"].flatMap(BlockColor.init)
            if color != nil || background != nil { colors.append((area, color, background)) }
            return column
        }

        mutating func add(_ text: RichText, column: Int) {
            guard !rows.isEmpty, rows[rows.count - 1].indices.contains(column) else { return }
            let row = rows.count - 1
            rows[row][column] = rows[row][column].isEmpty ? text : .joined([rows[row][column], text])
        }

        var blocks: [Block] {
            guard !written.isEmpty else { return [] }
            // Web pages and emails use tables of one column to lay things out.
            guard rows.contains(where: { $0.count > 1 }) else { return rows.flatMap(\.self).filter { !$0.isEmpty }.map { Block(.paragraph, $0) } }
            let kept = isHead.enumerated().filter { written.contains($0.offset) }.map(\.element)
            var table = BlockTable(rows, hasHeader: false)
            table.hasHeaderColumn = headerColumn ?? (kept.count > 1 && kept.allSatisfy { $0.first == true })
            table.hasHeader = header ?? (table.hasHeaderColumn ? kept[0].allSatisfy(\.self) : kept[0].contains(true))
            for (area, color, background) in colors {
                if let color { table.setColor(color, area) }
                if let background { table.setBackground(background, area) }
            }
            for area in merges { table.join(area) }
            for row in rows.indices.reversed() where !written.contains(row) { table.removeRow(at: row) }
            return [.table(table)]
        }
    }
}
