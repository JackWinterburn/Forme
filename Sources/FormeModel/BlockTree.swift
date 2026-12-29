import CryptoKit
import Foundation

/// One of the places for blocks within a container, such as one column.
public struct BlockPart: Identifiable, Hashable, Sendable {
    /// Never changes, and never the same as another in the same container.
    public var id: String
    /// Whatever else goes with it, such as how wide it is.
    public var props: [String: JSONValue]

    public init(id: String = UUID().uuidString, props: [String: JSONValue] = [:]) { (self.id, self.props) = (id, props) }

    fileprivate init?(json: JSONValue) {
        guard case .object(var values) = json, let id = values.removeValue(forKey: "id")?.string else { return nil }
        self.init(id: id, props: values)
    }

    fileprivate var json: JSONValue { .object(props.merging(["id": .string(id)]) { $1 }) }
}

/// Which part of which container a block is in.
public struct BlockPlace: Hashable, Sendable {
    public var container: UUID
    public var part: String

    public init(container: UUID, part: String) { (self.container, self.part) = (container, part) }
}

extension BlockKind {
    /// Kinds with parts that hold other blocks. They never hold one another.
    public static let containers: Set<BlockKind> = [.columns, .tabs, .synced]

    public var isContainer: Bool { Self.containers.contains(self) }
    /// With fewer parts than this it's no use, and its blocks go back to being ordinary ones.
    var fewestParts: Int { self == .columns ? 2 : 1 }
    /// A column with nothing in it is no use. A tab still has its name.
    var keepsEmptyParts: Bool { self != .columns }
}

/// What's in a container. It goes along with the container every time that's copied, compared or measured, which is several times
/// for each letter typed in it. So copies share one of these, and which block is in which part is only worked out once.
final class HeldBlocks: Hashable, @unchecked Sendable {
    let blocks: [Block]
    private var parts: [String: [Block]]?
    private let lock = NSLock()

    init(_ blocks: [Block], parts: [String: [Block]]? = nil) { (self.blocks, self.parts) = (blocks, parts) }

    /// The blocks in each part, as they'd be on their own.
    var byPart: [String: [Block]] {
        lock.withLock {
            if let parts { return parts }
            var found: [String: [Block]] = [:]
            for block in blocks { if let part = block.place?.part { found[part, default: []].append(block.unplaced) } }
            parts = found
            return found
        }
    }

    static func == (a: HeldBlocks, b: HeldBlocks) -> Bool { a === b || a.blocks == b.blocks }
    func hash(into hasher: inout Hasher) { hasher.combine(blocks.count) }
}

extension Block {
    /// Where the block is, or nil if it's in the main text.
    public var place: BlockPlace? {
        get {
            guard case .object(let values)? = props["in"], let id = values["id"]?.string.flatMap(UUID.init), let part = values["part"]?.string else { return nil }
            return BlockPlace(container: id, part: part)
        }
        set { props["in"] = newValue.map { .object(["id": .string($0.container.uuidString), "part": .string($0.part)]) } }
    }

    /// A container's parts, in order.
    public var parts: [BlockPart] {
        get {
            var seen: Set<String> = []
            return (props["parts"]?.array ?? []).compactMap(BlockPart.init).filter { seen.insert($0.id).inserted }
        }
        set { props["parts"] = .array(newValue.map(\.json)) }
    }

    /// The blocks in one part, as they'd be on their own.
    public func contents(of part: String) -> [Block] { held?.byPart[part] ?? [] }

    public mutating func setContents(_ blocks: [Block], of part: String) {
        let parts = parts.map(\.id), new = blocks.map { $0.placed(in: id, part) }
        // The other parts' are the same ones as before, so comparing them takes no time.
        var known = held?.byPart.filter { parts.contains($0.key) } ?? [:]
        if parts.contains(part) { known[part] = blocks.map(\.unplaced) }
        let list = parts.flatMap { other in other == part ? new : contents.filter { $0.partName == other } }
        held = list.isEmpty ? nil : HeldBlocks(list, parts: known)
    }

    /// `place?.part`, without reading the rest.
    private var partName: String? { if case .object(let values)? = props["in"] { values["part"]?.string } else { nil } }

    /// Changes one of the blocks within, wherever it is.
    public mutating func change(_ id: UUID, _ change: (inout Block) -> Void) {
        guard let index = contents.firstIndex(where: { $0.id == id }) else { return }
        var block = contents[index]
        let place = block.place
        change(&block)
        (block.id, block.place) = (id, place)
        contents[index] = block
    }

    /// The same block and contents under new ids, or only those whose id is `taken`.
    public func renewed(where taken: (UUID) -> Bool = { _ in true }) -> Block {
        var copy = self
        if kind == .synced {
            // Another place for the same one. What's in it goes by the place's id.
            guard taken(id) || contents.contains(where: { taken($0.id) }) else { return self }
            copy.id = UUID()
            copy.sharedBlocks = sharedBlocks
            return copy
        }
        if taken(id) { copy.id = UUID() }
        copy.contents = contents.map { block in
            var block = block.renewed(where: taken)
            block.place?.container = copy.id
            return block
        }
        return copy
    }

    var isBlank: Bool { kind == .paragraph && text.isEmpty }

    fileprivate func placed(in container: UUID, _ part: String) -> Block {
        var block = self
        block.place = BlockPlace(container: container, part: part)
        return block
    }

    fileprivate var unplaced: Block {
        var block = self
        block.place = nil
        return block
    }

    /// As far in as its container was, or a toggle that held that would be cut in two.
    fileprivate func unplaced(indent: Int) -> Block {
        var block = unplaced
        if indent > 0 { block.indent = min(block.indent + indent, Block.maxIndent) }
        return block
    }
}

/// Goes between the two ways of writing down blocks that hold others.
///
/// A document is one flat list: a container, then the blocks in it, each of which says where it is. So every block is merged by
/// itself, and an app that doesn't know the container still shows the words. To edit or draw them, `nest` puts the blocks in
/// their container's `contents` instead, and `flatten` puts them back.
public enum BlockTree {
    /// Tidies a list that merging has left untidy. No words are ever lost, and it's the same on every device.
    ///
    /// - A block goes with the rest of its part, wherever in the list it was.
    /// - One whose container is gone stays where it is, as an ordinary block. One whose part is gone goes in with its neighbour.
    /// - A part with nothing in it is given an empty paragraph.
    /// - A container in another comes out of it, and one with too few parts comes apart.
    public static func tidy(_ blocks: [Block]) -> [Block] { flatten(nest(blocks)) }

    /// Puts blocks in the containers they say they're in.
    public static func nest(_ blocks: [Block]) -> [Block] {
        guard blocks.contains(where: { $0.kind.isContainer || $0.props["in"] != nil }) else { return blocks }
        let list = flatten(blocks), taken = Set(list.map(\.id))
        let parts = Dictionary(list.filter(\.kind.isContainer).map { ($0.id, $0.parts.map(\.id)) }) { first, _ in first }.filter { !$0.value.isEmpty }
        var inside: [UUID: [String: [Block]]] = [:], last: [UUID: String] = [:]

        func home(_ block: Block) -> [String]? { block.kind.isContainer ? nil : block.place.flatMap { parts[$0.container] } }

        for block in list {
            guard let known = home(block), let place = block.place else { continue }
            let part = known.contains(place.part) ? place.part : last[place.container] ?? known[0]
            last[place.container] = part
            inside[place.container, default: [:]][part, default: []].append(block.placed(in: place.container, part))
        }
        var result: [Block] = []
        for block in list where home(block) == nil {
            var block = block.unplaced
            guard block.kind.isContainer else { result.append(block); continue }
            let known = parts[block.id] ?? [], found = inside[block.id] ?? [:]
            guard known.count >= block.kind.fewestParts else {
                result += known.flatMap { found[$0] ?? [] }.map { $0.unplaced(indent: block.indent) }
                continue
            }
            block.contents = known.flatMap { part in found[part] ?? [Block(id: filler(block, part, taken)).placed(in: block.id, part)] }
            result.append(block)
        }
        return result
    }

    /// Puts what containers hold back in the list, after each of them.
    public static func flatten(_ blocks: [Block]) -> [Block] {
        guard blocks.contains(where: { !$0.contents.isEmpty }) else { return blocks }
        return blocks.flatMap { block -> [Block] in
            var alone = block
            alone.contents = []
            return [alone] + flatten(block.contents).map { inner in
                var inner = inner
                inner.place?.container = block.id
                return inner
            }
        }
    }

    /// The same blocks with none inside another, for somewhere that can't have containers.
    public static func dissolve(_ blocks: [Block]) -> [Block] {
        guard blocks.contains(where: { $0.kind.isContainer || $0.props["in"] != nil }) else { return blocks }
        // Copied blocks come as a list, and a container has to know what's in it.
        return nest(blocks).flatMap { block in block.kind.isContainer ? loose(block) : [block.unplaced] }
    }

    /// With synced blocks made ordinary ones, for somewhere that's only copied from. Columns and tabs stay.
    package static func unsynced(_ blocks: [Block]) -> [Block] {
        guard blocks.contains(where: { $0.kind == .synced }) else { return blocks }
        return distinct(nest(blocks).flatMap { $0.kind == .synced ? loose($0) : [$0] })
    }

    /// Worked out from where it goes, so two devices that fill the same gap fill it with the same block.
    private static func filler(_ container: Block, _ part: String, _ taken: Set<UUID>) -> UUID {
        // The same in every place it's shown.
        if let synced = container.syncedID { return UUID(from: "\(synced.uuidString)|\(part)").crossing(container.id) }
        let container = container.id
        for attempt in 0... {
            let hash = Array(SHA256.hash(data: Data("\(container.uuidString)|\(part)|\(attempt)".utf8)))
            let id = UUID(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                                 hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
            if !taken.contains(id) { return id }
        }
        return UUID()
    }

    // MARK: Moving

    public enum Spot: Hashable, Sendable {
        /// Next to a block, in the main text or in a container.
        case before(UUID), after(UUID)
        /// To the left or right of a block in the main text, making columns of the two.
        case leftOf(UUID), rightOf(UUID)
        /// In a new part of a container, before the one now at that place.
        case part(of: UUID, at: Int)
    }

    /// Moves blocks to another place in a tree. A column they leave empty goes, and so do columns that are no longer needed.
    public static func move(_ ids: Set<UUID>, to spot: Spot, in tree: [Block]) -> [Block] {
        var result = tree, moved: [Block] = [], left: Set<UUID> = []
        for index in result.indices {
            let taken = result[index].contents.filter { ids.contains($0.id) }
            if ids.contains(result[index].id) {
                moved.append(result[index])
            } else if !taken.isEmpty {
                moved += out(of: result[index], taken)
                left.insert(result[index].id)
                result[index].contents.removeAll { ids.contains($0.id) }
            }
        }
        result.removeAll { ids.contains($0.id) }
        guard !moved.isEmpty else { return tree }
        /// What's in a synced block has other ids there.
        func fitted(_ blocks: [Block], in container: Block) -> [Block] { container.kind == .synced ? dissolve(blocks).map { $0.crossing(container.id) } : dissolve(blocks) }

        /// Without the indent they had where they came from, or as much of it as makes sense.
        func set(in most: Int, least: Int = 0) -> [Block] {
            var step = min(most - moved[0].indent, 0)
            step += max(least - max((moved.map(\.indent).min() ?? 0) + step, 0), 0)
            return moved.map { block in
                var block = block
                block.indent = min(max(block.indent + step, 0), Block.maxIndent)
                return block
            }
        }

        switch spot {
        case .before(let id), .after(let id):
            var isAfter = false
            if case .after = spot { isAfter = true }
            if let index = result.firstIndex(where: { $0.id == id }) {
                let place = index + (isAfter ? 1 : 0)
                result.insert(contentsOf: set(in: place > 0 ? result[place - 1].indent + 1 : 0, least: leastIndent(at: place, in: result)), at: place)
            } else if let outer = result.firstIndex(where: { $0.contents.contains { $0.id == id } }),
                      let part = result[outer].contents.first(where: { $0.id == id })?.place?.part {
                var blocks = result[outer].contents(of: part)
                if blocks.count == 1, blocks[0].isBlank {
                    // It was only there because the part was empty.
                    result[outer].setContents(fitted(set(in: 0), in: result[outer]), of: part)
                    break
                }
                let place = blocks.firstIndex { $0.id == id }! + (isAfter ? 1 : 0)
                blocks.insert(contentsOf: fitted(set(in: place > 0 ? blocks[place - 1].indent + 1 : 0, least: leastIndent(at: place, in: blocks)), in: result[outer]), at: place)
                result[outer].setContents(blocks, of: part)
            } else { return tree }
        case .leftOf(let id), .rightOf(let id):
            guard let index = result.firstIndex(where: { $0.id == id }), !result[index].kind.isContainer else { return tree }
            // What's indented beneath the block stays with it.
            let end = result[(index + 1)...].firstIndex { $0.indent <= result[index].indent || $0.kind.isContainer } ?? result.endIndex
            let target = result[index..<end].map { block in
                var block = block
                block.indent -= result[index].indent
                return block
            }
            var columns = Block.columns(2), sides = [target, dissolve(set(in: 0))]
            if case .leftOf = spot { sides.reverse() }
            columns.indent = leastIndent(at: index, in: result)
            for (part, blocks) in zip(columns.parts, sides) { columns.setContents(blocks, of: part.id) }
            result.replaceSubrange(index..<end, with: [columns])
        case .part(let id, let place):
            guard let index = result.firstIndex(where: { $0.id == id }), result[index].kind.isContainer, result[index].kind != .synced else { return tree }
            let part = result[index].addPart(at: place)
            result[index].setContents(dissolve(set(in: 0)), of: part)
        }
        for id in left { neaten(id, in: &result) }
        return distinct(result)
    }

    /// Blocks from a container as they are in the main text.
    private static func out(of container: Block, _ blocks: [Block]) -> [Block] {
        blocks.map { container.kind == .synced ? $0.shared(in: container.id) : $0.unplaced }
    }

    /// The same one can come out of a synced block twice, if it's shown in two places.
    private static func distinct(_ tree: [Block]) -> [Block] {
        var seen: Set<UUID> = []
        let ids = flatten(tree).map(\.id)
        guard Set(ids).count < ids.count else { return tree }
        return tree.map { block in
            var block = block
            if !seen.insert(block.id).inserted { block.id = UUID() }
            for index in block.contents.indices where !seen.insert(block.contents[index].id).inserted { block.contents[index].id = UUID() }
            return block
        }
    }

    /// How far in blocks have to be to go in at a place without cutting a toggle in two.
    static func leastIndent(at place: Int, in blocks: [Block]) -> Int {
        guard blocks.indices.contains(place) else { return 0 }
        var indent = blocks[place].indent
        for block in blocks[..<place].reversed() where block.indent < indent {
            if block.kind == .toggle { return min(block.indent + 1, Block.maxIndent) }
            indent = block.indent
        }
        return 0
    }

    /// Takes blocks away, wherever they are. As with `move`, a column they leave empty goes too.
    public static func remove(_ ids: Set<UUID>, from tree: [Block]) -> [Block] {
        var result = tree.filter { !ids.contains($0.id) }, left: Set<UUID> = []
        for index in result.indices where result[index].contents.contains(where: { ids.contains($0.id) }) {
            left.insert(result[index].id)
            result[index].contents.removeAll { ids.contains($0.id) }
        }
        for id in left { neaten(id, in: &result) }
        return result.isEmpty ? [Block()] : result
    }

    /// Takes away the columns with nothing in them, and all of them if too few are left or they're all blank. Other containers
    /// stay, with an empty block to write in.
    private static func neaten(_ id: UUID, in tree: inout [Block]) {
        guard let index = tree.firstIndex(where: { $0.id == id }) else { return }
        let empty = tree[index].parts.map(\.id).filter { tree[index].contents(of: $0).isEmpty }
        if tree[index].kind.keepsEmptyParts {
            for part in empty { tree[index].setContents([Block()], of: part) }
            return
        }
        for part in empty { tree[index].removePart(part) }
        if tree[index].parts.count < tree[index].kind.fewestParts || tree[index].contents.allSatisfy(\.isBlank) { takeApart(id, in: &tree, leavingOne: false) }
    }

    /// Takes one part away with everything in it.
    public static func remove(part: String, of id: UUID, in tree: inout [Block]) {
        guard let index = tree.firstIndex(where: { $0.id == id }) else { return }
        tree[index].removePart(part)
        if tree[index].parts.count < tree[index].kind.fewestParts { takeApart(id, in: &tree) }
    }

    /// Leaves what a container held as ordinary blocks, one after the other.
    /// - Parameter leavingOne: Whether to leave an empty block if that's all there was.
    public static func takeApart(_ id: UUID, in tree: inout [Block], leavingOne: Bool = true) {
        guard let index = tree.firstIndex(where: { $0.id == id }) else { return }
        var blocks = loose(tree[index])
        if blocks.isEmpty, leavingOne || tree.count == 1 { blocks = [tree[index].contents.first?.unplaced ?? Block()] }
        tree.replaceSubrange(index...index, with: blocks)
        tree = distinct(tree)
    }

    /// What's in a container, as ordinary blocks. Tabs leave their names above it.
    private static func loose(_ block: Block) -> [Block] {
        let kept = kept(block.contents, indent: block.indent)
        if block.kind == .synced { return kept.map { $0.crossing(block.id) } }
        guard block.kind == .tabs else { return kept }
        let ids = Set(kept.map(\.id))
        return block.writtenOut.filter { !$0.isBlank || ids.contains($0.id) }.map { $0.unplaced(indent: block.indent) }
    }

    /// Without the empty blocks that only kept a part from being empty.
    private static func kept(_ contents: [Block], indent: Int) -> [Block] {
        let parts = Dictionary(grouping: contents) { $0.place?.part }
        return contents.filter { !$0.isBlank || (parts[$0.place?.part]?.count ?? 0) > 1 }.map { $0.unplaced(indent: indent) }
    }
}

extension Block {
    /// - Returns: The new part's id. It has nothing in it yet.
    @discardableResult
    public mutating func addPart(at index: Int, props: [String: JSONValue] = [:]) -> String {
        let part = BlockPart(props: props), widths = columnWidths
        var parts = parts
        let index = min(max(index, 0), parts.count)
        parts.insert(part, at: index)
        self.parts = parts
        if kind == .columns, !widths.isEmpty {
            let share = 1 / Double(parts.count)
            var widths = widths.map { $0 * (1 - share) }
            widths.insert(share, at: index)
            columnWidths = widths
        }
        return part.id
    }

    mutating func removePart(_ id: String) {
        parts.removeAll { $0.id == id }
        contents.removeAll { $0.place?.part == id }
    }

    /// Both copies' parts, for when a container was changed on two devices. Nothing says whether a part only one of them has is
    /// new there or was removed here, so it stays.
    mutating func takeParts(from other: Block) {
        var parts = parts, previous: String?
        for part in other.parts {
            if let index = parts.firstIndex(where: { $0.id == part.id }) {
                if kind == .tabs { parts[index].takeName(from: part) }
            } else {
                parts.insert(part, at: previous.flatMap { id in parts.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0)
            }
            previous = part.id
        }
        if parts != self.parts { self.parts = parts }
    }
}

// MARK: - Columns

extension Block {
    /// The most there can be side by side.
    public static let mostColumns = 5

    /// Empty columns, all as wide as each other.
    public static func columns(_ count: Int) -> Block {
        var block = Block(.columns)
        block.parts = (0..<count).map { _ in BlockPart() }
        for part in block.parts { block.setContents([Block()], of: part.id) }
        return block
    }

    /// How much of the room each column has. They add up to 1.
    public var columnWidths: [Double] {
        get {
            let parts = parts, even = 1 / Double(max(parts.count, 1))
            let widths = parts.map { part in part.props["width"]?.number.flatMap { $0.isFinite && $0 > 0.01 && $0 <= 1 ? $0 : nil } ?? even }
            let total = widths.reduce(0, +)
            // Nothing changes by being read and written back.
            return abs(total - 1) < 0.0001 ? widths : widths.map { $0 / total }
        }
        set {
            var parts = parts
            guard newValue.count == parts.count else { return }
            let isEven = newValue.allSatisfy { abs($0 * Double(parts.count) - 1) < 0.001 }
            for index in parts.indices { parts[index].props["width"] = isEven ? nil : .number((newValue[index] * 10000).rounded() / 10000) }
            self.parts = parts
        }
    }
}
