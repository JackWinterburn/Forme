import Foundation

/// What's in a table. Kept in the block's `props`, so to anything that doesn't know about tables it's just another block.
public struct BlockTable: Hashable, Sendable {
    /// Never empty, and every row as long as the others.
    public internal(set) var rows: [[RichText]]
    /// The first row says what the columns are.
    public var hasHeader: Bool
    /// The first column says what the rows are.
    public var hasHeaderColumn = false
    /// Exactly as wide as the page, however narrow that makes the columns.
    public var fitsWidth = false
    /// How wide each column was made, or nil for one that looks after itself. In points beside words of `BlockTable.textSize`,
    /// not a share of the page: a column is as wide as its words need, and those are as big on a phone as on a Mac.
    public internal(set) var widths: [Double?]
    /// Cells joined into one, in reading order. They never overlap, and only the first cell of each has words.
    public internal(set) var merges: [Area] = []
    /// What else is known about each cell, such as its colour, and anything a newer version put there.
    var details: [[[String: JSONValue]]]

    /// The size of words that `widths` are for.
    public static let textSize = 17.0

    public init(_ rows: [[RichText]], hasHeader: Bool = true) {
        let width = max(rows.map(\.count).max() ?? 0, 1)
        self.rows = rows.isEmpty ? [[RichText()]] : rows.map { $0 + Array(repeating: RichText(), count: width - $0.count) }
        self.hasHeader = hasHeader
        widths = Array(repeating: nil, count: width)
        details = Array(repeating: Array(repeating: [:], count: width), count: max(rows.count, 1))
    }

    public init(rows: Int, columns: Int) { self.init(Array(repeating: Array(repeating: RichText(), count: max(columns, 1)), count: max(rows, 1))) }

    public init(_ block: Block) {
        let rows: [[RichText]] = (block.props["rows"]?.array ?? []).map { ($0.array ?? []).map(RichText.init(json:)) }
        self.init(rows, hasHeader: block.props["header"]?.bool ?? false)
        hasHeaderColumn = block.props["headerColumn"]?.bool ?? false
        fitsWidth = block.props["fitsWidth"]?.bool ?? false
        for (column, width) in (block.props["widths"]?.array ?? []).enumerated() { setWidth(width.number, column: column) }
        readCells(block.props["cells"]?.array ?? [])
        readMerges(block.props["merges"]?.array ?? [])
    }

    public var columnCount: Int { rows[0].count }
    public var isEmpty: Bool { rows.allSatisfy { $0.allSatisfy(\.isEmpty) } }

    public subscript(row: Int, column: Int) -> RichText {
        get { rows[row][column] }
        set {
            // Words are never put where they can't be seen.
            if isCovered(row, column) { unmerge(Area(row: row, column: column)) }
            rows[row][column] = newValue
        }
    }

    public func isHeader(_ row: Int, _ column: Int) -> Bool { (hasHeader && row == 0) || (hasHeaderColumn && column == 0) }

    /// Nil goes back to a width that looks after itself.
    public mutating func setWidth(_ width: Double?, column: Int) {
        guard widths.indices.contains(column) else { return }
        widths[column] = width.flatMap { $0.isFinite ? min(max($0.rounded(), 40), 2000) : nil }
    }

    /// Writes cells over those from one corner on, adding rows and columns if they don't fit.
    public mutating func fill(_ cells: [[RichText]], row: Int, column: Int) {
        while rows.count < row + cells.count { insertRow(at: rows.count) }
        while columnCount < column + (cells.map(\.count).max() ?? 0) { insertColumn(at: columnCount) }
        for (down, line) in cells.enumerated() { for (along, cell) in line.enumerated() { self[row + down, column + along] = cell } }
    }

    static let keys = ["rows", "header", "headerColumn", "fitsWidth", "widths", "cells", "merges"]

    /// Only what's used is written, so a plain table is the same as it always was.
    var props: [String: JSONValue] {
        var props: [String: JSONValue] = ["rows": .array(rows.map { .array($0.map(\.json)) })]
        if hasHeader { props["header"] = .bool(true) }
        if hasHeaderColumn { props["headerColumn"] = .bool(true) }
        if fitsWidth { props["fitsWidth"] = .bool(true) }
        if widths.contains(where: { $0 != nil }) { props["widths"] = .array(widths.map { $0.map(JSONValue.number) ?? .null }) }
        let cells = cellsWritten, merges = mergesWritten
        if !cells.isEmpty { props["cells"] = .array(cells) }
        if !merges.isEmpty { props["merges"] = .array(merges) }
        return props
    }
}

extension Block {
    public static func table(_ table: BlockTable) -> Block { Block(.table, props: table.props) }

    /// Nil for other kinds.
    public var table: BlockTable? {
        get { kind == .table ? BlockTable(self) : nil }
        set {
            guard let new = newValue?.props else { return }
            for key in BlockTable.keys { props[key] = new[key] }
        }
    }

    /// Everything there is to read in the block, wherever it's kept.
    public var texts: [RichText] { own + named + templateBlocks.flatMap(\.texts) + contents.flatMap(\.texts) }

    /// Only what somebody wrote. What a template button would add isn't there yet, and a formula isn't words.
    var written: [RichText] { (kind == .equation ? [] : own) + contents.flatMap(\.written) }

    private var own: [RichText] { [text] + (caption.map { [$0] } ?? []) + (table?.rows.flatMap(\.self) ?? []) + (kind == .tabs ? parts.map { RichText($0.name) } : []) }
}

extension RichText {
    /// Plain text as a string, anything else as a list of runs: the same as it's written in a file.
    var json: JSONValue {
        if runs.allSatisfy({ $0.styles.isEmpty && $0.link == nil }) { return .string(plain) }
        return .array(runs.map { run in
            var value: [String: JSONValue] = ["text": .string(run.text)]
            if !run.styles.isEmpty { value["styles"] = .array(run.styles.map(\.rawValue).sorted().map(JSONValue.string)) }
            if let link = run.link { value["link"] = .string(link) }
            return .object(value)
        })
    }

    init(json: JSONValue) {
        self.init()
        if let text = json.string { append(Run(text)) }
        for case .object(let value) in json.array ?? [] {
            append(Run(value["text"]?.string ?? "", Set((value["styles"]?.array ?? []).compactMap(\.string).map(TextStyle.init(rawValue:))), link: value["link"]?.string))
        }
    }
}
