import Foundation

/// What's in a table. Kept in the block's `props`, so to anything that doesn't know about tables it's just another block.
public struct BlockTable: Hashable, Sendable {
    /// Never empty, and every row as long as the others.
    public private(set) var rows: [[RichText]]
    /// The first row says what the columns are.
    public var hasHeader: Bool

    public init(_ rows: [[RichText]], hasHeader: Bool = true) {
        let width = max(rows.map(\.count).max() ?? 0, 1)
        self.rows = rows.isEmpty ? [[RichText()]] : rows.map { $0 + Array(repeating: RichText(), count: width - $0.count) }
        self.hasHeader = hasHeader
    }

    public init(rows: Int, columns: Int) { self.init(Array(repeating: Array(repeating: RichText(), count: max(columns, 1)), count: max(rows, 1))) }

    public init(_ block: Block) {
        let rows: [[RichText]] = (block.props["rows"]?.array ?? []).map { ($0.array ?? []).map(RichText.init(json:)) }
        self.init(rows, hasHeader: block.props["header"]?.bool ?? false)
    }

    public var columnCount: Int { rows[0].count }
    public var isEmpty: Bool { rows.allSatisfy { $0.allSatisfy(\.isEmpty) } }

    public subscript(row: Int, column: Int) -> RichText {
        get { rows[row][column] }
        set { rows[row][column] = newValue }
    }

    public mutating func insertRow(at index: Int) { rows.insert(Array(repeating: RichText(), count: columnCount), at: min(max(index, 0), rows.count)) }
    public mutating func insertColumn(at index: Int) { for row in rows.indices { rows[row].insert(RichText(), at: min(max(index, 0), rows[row].count)) } }

    /// The last row or column can't go; take the block away instead.
    public mutating func removeRow(at index: Int) { if rows.count > 1, rows.indices.contains(index) { rows.remove(at: index) } }
    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, rows[0].indices.contains(index) else { return }
        for row in rows.indices { rows[row].remove(at: index) }
    }

    /// Writes cells over those from one corner on, adding rows and columns if they don't fit.
    public mutating func fill(_ cells: [[RichText]], row: Int, column: Int) {
        while rows.count < row + cells.count { insertRow(at: rows.count) }
        while columnCount < column + (cells.map(\.count).max() ?? 0) { insertColumn(at: columnCount) }
        for (down, line) in cells.enumerated() { for (along, cell) in line.enumerated() { rows[row + down][column + along] = cell } }
    }

    var props: [String: JSONValue] {
        var props: [String: JSONValue] = ["rows": .array(rows.map { .array($0.map(\.json)) })]
        if hasHeader { props["header"] = .bool(true) }
        return props
    }
}

extension Block {
    public static func table(_ table: BlockTable) -> Block { Block(.table, props: table.props) }

    /// Nil for other kinds.
    public var table: BlockTable? {
        get { kind == .table ? BlockTable(self) : nil }
        set { if let newValue { props.merge(newValue.props) { $1 }; if !newValue.hasHeader { props["header"] = nil } } }
    }

    /// Everything there is to read in the block, wherever it's kept.
    public var texts: [RichText] { written + named }

    /// Only what somebody wrote.
    var written: [RichText] { [text] + (table?.rows.flatMap(\.self) ?? []) }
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
