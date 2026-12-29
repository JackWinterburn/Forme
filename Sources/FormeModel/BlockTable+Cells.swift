import Foundation

/// Rows and columns coming, going and moving, cells joined into one, and their colours.
extension BlockTable {
    /// A rectangle of cells.
    public struct Area: Hashable, Sendable {
        public var rows: Range<Int>
        public var columns: Range<Int>

        public init(rows: Range<Int>, columns: Range<Int>) { (self.rows, self.columns) = (rows, columns) }
        public init(row: Int, column: Int) { self.init(rows: row..<(row + 1), columns: column..<(column + 1)) }

        public var isSingle: Bool { rows.count == 1 && columns.count == 1 }
        public func contains(_ row: Int, _ column: Int) -> Bool { rows.contains(row) && columns.contains(column) }
        public func overlaps(_ other: Area) -> Bool { rows.overlaps(other.rows) && columns.overlaps(other.columns) }
        /// The smallest one with both in it.
        public func union(_ other: Area) -> Area {
            Area(rows: min(rows.lowerBound, other.rows.lowerBound)..<max(rows.upperBound, other.rows.upperBound),
                 columns: min(columns.lowerBound, other.columns.lowerBound)..<max(columns.upperBound, other.columns.upperBound))
        }
        /// Every cell but the first.
        var covered: [(row: Int, column: Int)] { rows.flatMap { row in columns.map { (row, $0) } }.dropFirst().map(\.self) }
    }

    public var whole: Area { Area(rows: rows.indices, columns: rows[0].indices) }

    // MARK: Merging

    /// What a cell takes up: more than itself if it's joined to others.
    public func area(_ row: Int, _ column: Int) -> Area { merges.first { $0.contains(row, column) } ?? Area(row: row, column: column) }

    /// Whether a cell is under one it's joined to, and so can't be seen.
    public func isCovered(_ row: Int, _ column: Int) -> Bool {
        merges.contains { $0.contains(row, column) && ($0.rows.lowerBound, $0.columns.lowerBound) != (row, column) }
    }

    /// An area grown until it cuts through no joined cell.
    public func grown(_ area: Area) -> Area {
        var area = Area(rows: area.rows.clamped(to: rows.indices), columns: area.columns.clamped(to: rows[0].indices))
        while let more = merges.first(where: { $0.overlaps(area) && area.union($0) != area }) { area = area.union(more) }
        return area
    }

    /// Joins cells into one, with the words of them all, each on a line of its own.
    public mutating func merge(_ area: Area) {
        let area = grown(area)
        guard !area.rows.isEmpty, !area.columns.isEmpty, !area.isSingle else { return }
        var words = RichText()
        for cell in area.rows.flatMap({ row in area.columns.map { rows[row][$0] } }) where !cell.isEmpty {
            if !words.isEmpty { words.append(RichText("\n")) }
            words.append(cell)
        }
        rows[area.rows.lowerBound][area.columns.lowerBound] = words
        merges.removeAll { $0.overlaps(area) }
        merges.append(area)
        settle()
    }

    /// Takes apart every joined cell an area touches. The words stay in the first cell.
    public mutating func unmerge(_ area: Area) { merges.removeAll { $0.overlaps(area) } }

    /// Covered cells have no words, and the colours of the one over them. So a joined cell can be cut down or taken apart
    /// without anything turning up that nobody knew was there.
    private mutating func settle() {
        merges.removeAll { $0.isSingle || $0.rows.isEmpty || $0.columns.isEmpty }
        merges.sort { ($0.rows.lowerBound, $0.columns.lowerBound) < ($1.rows.lowerBound, $1.columns.lowerBound) }
        for area in merges {
            let first = details[area.rows.lowerBound][area.columns.lowerBound]
            for (row, column) in area.covered { (rows[row][column], details[row][column]) = (RichText(), first) }
        }
    }

    // MARK: Rows and columns

    /// A new row takes on a colour that runs all the way down a column, and is part of any joined cell it lands in.
    public mutating func insertRow(at index: Int) {
        let index = min(max(index, 0), rows.count)
        details.insert(rows[0].indices.map { column in shared(details.map { $0[column] }) }, at: index)
        rows.insert(Array(repeating: RichText(), count: columnCount), at: index)
        for merge in merges.indices { merges[merge].rows = merges[merge].rows.inserting(index) }
        settle()
    }

    public mutating func insertColumn(at index: Int) {
        let index = min(max(index, 0), columnCount)
        for row in rows.indices {
            details[row].insert(shared(details[row]), at: index)
            rows[row].insert(RichText(), at: index)
        }
        widths.insert(nil, at: index)
        for merge in merges.indices { merges[merge].columns = merges[merge].columns.inserting(index) }
        settle()
    }

    private func shared(_ cells: [[String: JSONValue]]) -> [String: JSONValue] {
        guard cells.count > 1 else { return [:] }
        return cells[0].filter { key, value in Self.colorKeys.contains(key) && cells.allSatisfy { $0[key] == value } }
    }

    /// The last row or column can't go; take the block away instead. A cell joined to others outlives its own row.
    public mutating func removeRow(at index: Int) {
        guard rows.count > 1, rows.indices.contains(index) else { return }
        for area in merges where area.rows.lowerBound == index && area.rows.count > 1 {
            rows[index + 1][area.columns.lowerBound] = rows[index][area.columns.lowerBound]
        }
        rows.remove(at: index)
        details.remove(at: index)
        for merge in merges.indices { merges[merge].rows = merges[merge].rows.removing(index) }
        settle()
    }

    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, rows[0].indices.contains(index) else { return }
        for area in merges where area.columns.lowerBound == index && area.columns.count > 1 {
            rows[area.rows.lowerBound][index + 1] = rows[area.rows.lowerBound][index]
        }
        for row in rows.indices {
            rows[row].remove(at: index)
            details[row].remove(at: index)
        }
        widths.remove(at: index)
        for merge in merges.indices { merges[merge].columns = merges[merge].columns.removing(index) }
        settle()
    }

    /// Moves rows past the next one up or down, and says how far they went. Rows held together by a joined cell move together,
    /// and are passed together.
    @discardableResult
    public mutating func moveRows(_ range: Range<Int>, up: Bool) -> Int {
        guard let (first, middle, end) = Self.swap(range, up: up, count: rows.count, held: merges.map(\.rows)) else { return 0 }
        rows.swapParts(first, middle, end)
        details.swapParts(first, middle, end)
        for merge in merges.indices { merges[merge].rows = merges[merge].rows.swapping(first, middle, end) }
        settle()
        return up ? first - middle : end - middle
    }

    @discardableResult
    public mutating func moveColumns(_ range: Range<Int>, left: Bool) -> Int {
        guard let (first, middle, end) = Self.swap(range, up: left, count: columnCount, held: merges.map(\.columns)) else { return 0 }
        for row in rows.indices {
            rows[row].swapParts(first, middle, end)
            details[row].swapParts(first, middle, end)
        }
        widths.swapParts(first, middle, end)
        for merge in merges.indices { merges[merge].columns = merges[merge].columns.swapping(first, middle, end) }
        settle()
        return left ? first - middle : end - middle
    }

    /// The two neighbouring parts that change places, as where the first starts, where they meet and where the second ends.
    private static func swap(_ range: Range<Int>, up: Bool, count: Int, held: [Range<Int>]) -> (Int, Int, Int)? {
        let cuts = (0...count).filter { cut in !held.contains { $0.lowerBound < cut && cut < $0.upperBound } }
        guard let start = cuts.last(where: { $0 <= range.lowerBound }), let end = cuts.first(where: { $0 >= range.upperBound }), start < end else { return nil }
        if up { return cuts.last { $0 < start }.map { ($0, start, end) } }
        return cuts.first { $0 > end }.map { (start, end, $0) }
    }

    // MARK: Colours

    static let colorKeys: Set<String> = ["color", "background"]

    public func color(_ row: Int, _ column: Int) -> BlockColor? { details[row][column]["color"]?.string.flatMap(BlockColor.init) }
    public func background(_ row: Int, _ column: Int) -> BlockColor? { details[row][column]["background"]?.string.flatMap(BlockColor.init) }

    /// The colour of the words in every cell of an area.
    public mutating func setColor(_ color: BlockColor?, _ area: Area) { set("color", color, area) }
    /// The colour behind them.
    public mutating func setBackground(_ color: BlockColor?, _ area: Area) { set("background", color, area) }

    private mutating func set(_ key: String, _ color: BlockColor?, _ area: Area) {
        for row in area.rows.clamped(to: rows.indices) {
            for column in area.columns.clamped(to: rows[0].indices) where !isCovered(row, column) { details[row][column][key] = color.map { .string($0.rawValue) } }
        }
        settle()
    }

    // MARK: Parts

    /// Some of the cells as a table of their own.
    public func part(_ area: Area) -> BlockTable {
        let area = grown(area)
        var part = BlockTable(area.rows.map { Array(rows[$0][area.columns]) }, hasHeader: false)
        part.details = area.rows.map { Array(details[$0][area.columns]) }
        part.merges = merges.filter { $0.overlaps(area) }.map { $0.moved(-area.rows.lowerBound, -area.columns.lowerBound) }
        return part
    }

    /// As `fill` with a table's words, and with its colours and joined cells if it has any.
    public mutating func fill(_ other: BlockTable, row: Int, column: Int) {
        fill(other.rows, row: row, column: column)
        guard !other.merges.isEmpty || other.details.contains(where: { $0.contains { !$0.isEmpty } }) else { return }
        unmerge(other.whole.moved(row, column))
        for (down, line) in other.details.enumerated() { for (along, cell) in line.enumerated() { details[row + down][column + along] = cell } }
        merges += other.merges.map { $0.moved(row, column) }
        settle()
    }

    /// Takes the words out of some cells.
    public mutating func clear(_ area: Area) { for row in area.rows { for column in area.columns { rows[row][column] = RichText() } } }

    // MARK: Files

    var cellsWritten: [JSONValue] {
        rows.indices.flatMap { row in
            rows[row].indices.compactMap { column in
                guard !details[row][column].isEmpty, !isCovered(row, column) else { return nil }
                return .object(details[row][column].merging(["row": .number(Double(row)), "column": .number(Double(column))]) { $1 })
            }
        }
    }

    var mergesWritten: [JSONValue] {
        merges.map { .object(["row": .number(Double($0.rows.lowerBound)), "column": .number(Double($0.columns.lowerBound)),
                              "rows": .number(Double($0.rows.count)), "columns": .number(Double($0.columns.count))]) }
    }

    mutating func readCells(_ cells: [JSONValue]) {
        for case .object(var cell) in cells {
            guard let row = Self.index(cell["row"]), let column = Self.index(cell["column"]), rows.indices.contains(row), rows[0].indices.contains(column) else { continue }
            (cell["row"], cell["column"]) = (nil, nil)
            details[row][column] = cell
        }
    }

    /// An older version may have added rows or words since without knowing of these. One that no longer fits is left out,
    /// because words that can't be seen are as good as lost.
    mutating func readMerges(_ all: [JSONValue]) {
        for case .object(let merge) in all {
            guard let row = Self.index(merge["row"]), let column = Self.index(merge["column"]), let down = Self.index(merge["rows"]), let along = Self.index(merge["columns"]) else { continue }
            join(Area(rows: row..<(row + down), columns: column..<(column + along)))
        }
        settle()
    }

    /// Joins cells only if nothing is lost by it.
    mutating func join(_ area: Area) {
        guard whole.contains(area.rows.lowerBound, area.columns.lowerBound) else { return }
        let area = Area(rows: area.rows.clamped(to: rows.indices), columns: area.columns.clamped(to: rows[0].indices))
        guard !area.rows.isEmpty, !area.columns.isEmpty, !area.isSingle, !merges.contains(where: { $0.overlaps(area) }),
              area.covered.allSatisfy({ rows[$0.row][$0.column].isEmpty }) else { return }
        merges.append(area)
        settle()
    }

    private static func index(_ value: JSONValue?) -> Int? { value?.number.flatMap { $0 >= 0 && $0 < 100_000 ? Int($0) : nil } }
}

private extension BlockTable.Area {
    func moved(_ down: Int, _ along: Int) -> Self {
        Self(rows: (rows.lowerBound + down)..<(rows.upperBound + down), columns: (columns.lowerBound + along)..<(columns.upperBound + along))
    }
}

private extension Range<Int> {
    /// Grown by a line put inside it, or moved along by one put before it.
    func inserting(_ index: Int) -> Range { (lowerBound + (index <= lowerBound ? 1 : 0))..<(upperBound + (index < upperBound ? 1 : 0)) }
    func removing(_ index: Int) -> Range { (lowerBound - (index < lowerBound ? 1 : 0))..<(upperBound - (index < upperBound ? 1 : 0)) }
    /// Where it is once the parts either side of `middle` have changed places. It's in one or the other.
    func swapping(_ first: Int, _ middle: Int, _ end: Int) -> Range {
        guard lowerBound >= first, upperBound <= end else { return self }
        let step = lowerBound < middle ? end - middle : first - middle
        return (lowerBound + step)..<(upperBound + step)
    }
}

private extension Array {
    mutating func swapParts(_ first: Int, _ middle: Int, _ end: Int) { self[first..<end] = self[middle..<end] + self[first..<middle] }
}
