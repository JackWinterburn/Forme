import CryptoKit
import Foundation

/// A whole document: blocks in order, and enough history to combine copies that were changed apart.
public struct BlockDocument: Hashable, Codable, Sendable {
    /// Goes up only if an older version could no longer read the file safely.
    public static let format = 1

    public private(set) var format = Self.format
    public private(set) var blocks: [Block]
    /// Changes when blocks are added, removed or moved.
    public private(set) var order: Version
    /// Blocks that were deleted, so a copy from another device can't bring them back.
    public private(set) var deleted: [String: Version]

    /// Its font and the like.
    public private(set) var settings: DocumentSettings

    public init(_ blocks: [Block] = [], settings: DocumentSettings = DocumentSettings()) {
        self.blocks = BlockTree.flatten(blocks)
        self.settings = settings
        order = Version()
        deleted = [:]
    }

    private enum Key: String, CodingKey { case format, blocks, order, deleted, settings }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        format = try values.decode(Int.self, forKey: .format)
        blocks = try values.decode([Block].self, forKey: .blocks)
        order = try values.decode(Version.self, forKey: .order)
        deleted = try values.decode([String: Version].self, forKey: .deleted)
        settings = try values.decodeIfPresent(DocumentSettings.self, forKey: .settings) ?? DocumentSettings()
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(format, forKey: .format)
        try values.encode(blocks, forKey: .blocks)
        try values.encode(order, forKey: .order)
        try values.encode(deleted, forKey: .deleted)
        if !settings.isEmpty { try values.encode(settings, forKey: .settings) }
    }

    /// Everything written in it, one block to a line, for searching.
    public var plainText: String { blocks.flatMap(\.texts).map(\.plain).filter { !$0.isEmpty }.joined(separator: "\n") }

    // MARK: Changing

    /// Takes on new contents, noting which blocks `device` changed. The versions in `new` are ignored.
    @discardableResult
    public mutating func update(to new: [Block], by device: String) -> Bool {
        let old = Dictionary(blocks.map { ($0.id, $0) }) { first, _ in first }, flat = BlockTree.flatten(new)
        let copies = Self.idsOfCopies(in: flat), new = copies.isEmpty ? flat : Self.makingWay(flat, for: copies), oldCopies = Self.idsOfCopies(in: blocks)
        var changed = false
        var seen: Set<UUID> = []
        var result: [Block] = []
        for var block in new where seen.insert(block.id).inserted {
            if copies.contains(block.id) {
                // Its version is the one it has in the synced block, if whoever changed it knew.
                let before = oldCopies.contains(block.id) ? old[block.id] : nil, known = before?.version ?? Version()
                if block.version.compared(to: known) != .newer {
                    block.version = known
                    if before?.hasSameContent(as: block) != true { block.version.bump(device) }
                }
                if before != block { changed = true }
                deleted[block.id.uuidString] = nil
            } else if let before = old[block.id] {
                block.version = before.version
                if !block.hasSameContent(as: before) {
                    block.version.bump(device)
                    changed = true
                }
            } else {
                // Undoing a deletion: later than both the block and its deletion.
                block.version = deleted.removeValue(forKey: block.id.uuidString) ?? Version()
                block.version.bump(device)
                changed = true
            }
            result.append(block)
        }
        for block in blocks where !seen.contains(block.id) {
            var version = block.version
            // Nobody has changed the synced block itself by taking it away from here.
            if !oldCopies.contains(block.id) { version.bump(device) }
            deleted[block.id.uuidString] = version
            changed = true
        }
        if blocks.map(\.id).filter({ !oldCopies.contains($0) }) != result.map(\.id).filter({ !copies.contains($0) }) {
            order.bump(device)
            changed = true
        }
        blocks = result
        return changed
    }

    /// Changes one setting of the document, or with nil goes back to the usual.
    @discardableResult
    public mutating func set(_ key: String, to value: JSONValue?, by device: String) -> Bool { settings.set(key, to: value, by: device) }

    // MARK: Merging

    /// Combines two copies. The result is the same whichever way round they are given, so every device that merges the same
    /// copies ends up with the same document.
    ///
    /// Changes to different blocks are all kept. If both changed the words of one block, both are kept, one after the other.
    /// A deletion counts only if the block wasn't changed elsewhere in the meantime.
    public static func merge(_ a: BlockDocument, _ b: BlockDocument) -> BlockDocument {
        let copies = idsOfCopies(in: a.blocks).union(idsOfCopies(in: b.blocks))
        guard !copies.isEmpty else { return mergeBlocks(a, b) }
        // What's in synced blocks is merged by itself. The rest must be merged as if it weren't there.
        let (a, b) = (a.keepingPlaces(changedSince: b), b.keepingPlaces(changedSince: a))
        let first = a.split(copies), second = b.split(copies)
        var result = mergeBlocks(first.rest, second.rest)
        var groups: [UUID: [Block]] = [:]
        for id in places(in: result.blocks).keys {
            let both = [first.groups[id], second.groups[id]].compactMap(\.self).map { blocks in
                var copy = BlockDocument(copyOf: blocks.map { $0.shared(in: id) })
                // The one that has seen more goes first.
                copy.order = Version(["seen": blocks.flatMap(\.version.counts.values).reduce(0, +)])
                return copy
            }
            guard var merged = both.first, let part = result.blocks.first(where: { $0.id == id })?.parts.first?.id else { continue }
            if both.count > 1 { merged = mergeBlocks(both[0], both[1]) }
            groups[id] = merged.blocks.map { $0.copy(in: id, part) }
        }
        result.put(groups)
        return result
    }

    private static func mergeBlocks(_ a: BlockDocument, _ b: BlockDocument) -> BlockDocument {
        let aLeads: Bool
        switch a.order.compared(to: b.order) {
        case .newer: aLeads = true
        case .older: aLeads = false
        case .same, .apart: aLeads = a.leadingKey <= b.leadingKey
        }
        let first = aLeads ? a : b, second = aLeads ? b : a
        let theirs = Dictionary(second.blocks.map { ($0.id, $0) }) { first, _ in first }
        let ours = Set(first.blocks.map(\.id))
        var result = first
        result.blocks = []
        result.order = first.order.merged(with: second.order)
        result.deleted = first.deleted.merging(second.deleted) { $0.merged(with: $1) }
        result.settings = first.settings.merged(with: second.settings)

        /// Nil when the other copy deleted the block knowing about every change to it.
        func surviving(_ block: Block, in other: BlockDocument) -> Block? {
            guard let deletion = other.deleted[block.id.uuidString] else { return block }
            switch deletion.compared(to: block.version) {
            case .same, .newer: return nil
            case .older, .apart:
                var block = block
                block.version = block.version.merged(with: deletion)
                return block
            }
        }

        for block in first.blocks {
            if let other = theirs[block.id] {
                result.blocks += combined(block, other)
            } else if let block = surviving(block, in: second) {
                result.blocks.append(block)
            }
        }
        // Blocks only the other copy has go after whatever came before them there.
        var previous: UUID?
        for block in second.blocks {
            if !ours.contains(block.id), let block = surviving(block, in: first) {
                let index = previous.flatMap { id in result.blocks.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
                result.blocks.insert(block, at: index)
            }
            if result.blocks.contains(where: { $0.id == block.id }) { previous = block.id }
        }
        // A copy kept from an earlier clash can arrive from both sides, or have been deleted since.
        var seen: Set<UUID> = []
        result.blocks = result.blocks.filter { block in
            guard seen.insert(block.id).inserted else { return false }
            guard let deletion = result.deleted[block.id.uuidString] else { return true }
            return deletion.compared(to: block.version) == .older
        }
        for block in result.blocks { result.deleted[block.id.uuidString] = nil }
        return result
    }

    // MARK: Copies of synced blocks

    /// A copy of a synced block's document, going by what a place for it says.
    init(copyOf blocks: [Block]) {
        self.init()
        self.blocks = blocks
    }

    private static func idsOfCopies(in blocks: [Block]) -> Set<UUID> {
        let places = places(in: blocks)
        guard !places.isEmpty else { return [] }
        return Set(blocks.filter { $0.place.map { places[$0.container] != nil } == true }.map(\.id))
    }

    /// What's in each place for a synced block, and the document without any of it.
    private func split(_ copies: Set<UUID>) -> (rest: BlockDocument, groups: [UUID: [Block]]) {
        let places = Self.places(in: blocks)
        var rest = self, groups: [UUID: [Block]] = [:]
        rest.blocks = []
        for block in blocks {
            if let id = block.place?.container, places[id] != nil { groups[id, default: []].append(block) } else { rest.blocks.append(block) }
        }
        rest.blocks = Self.makingWay(rest.blocks, for: copies)
        return (rest, groups)
    }

    /// A block that was taken out of a synced block here, and went on being written in there, can come back with the same id. The
    /// one here gets another, worked out from it.
    private static func makingWay(_ blocks: [Block], for copies: Set<UUID>) -> [Block] {
        let places = places(in: blocks)
        func isInWay(_ block: Block) -> Bool { copies.contains(block.id) && block.place.map { places[$0.container] == nil } ?? true }
        guard blocks.contains(where: isInWay) else { return blocks }
        var blocks = blocks, taken = Set(blocks.map(\.id)).union(copies)
        for index in blocks.indices where isInWay(blocks[index]) {
            repeat { blocks[index].id = UUID(from: "\(blocks[index].id.uuidString)|taken out") } while taken.contains(blocks[index].id)
            taken.insert(blocks[index].id)
        }
        return blocks
    }

    /// Puts copies in their places, instead of what's there.
    mutating func put(_ groups: [UUID: [Block]]) {
        let new = Set(groups.values.flatMap { $0.map(\.id) })
        var rest = self
        rest.blocks = blocks.filter { block in
            guard let id = block.place?.container, groups[id] != nil else { return true }
            if !new.contains(block.id) { rest.deleted[block.id.uuidString] = block.version }
            return false
        }
        rest.blocks = Self.makingWay(rest.blocks, for: new)
        blocks = rest.blocks.flatMap { [$0] + (groups[$0.id] ?? []) }
        deleted = rest.deleted.filter { id, _ in UUID(uuidString: id).map { !new.contains($0) } ?? true }
    }

    /// A place that was deleted stays if anything in it has been changed since, as any other block would. The version it gets
    /// says so to whoever deleted it.
    private func keepingPlaces(changedSince other: BlockDocument) -> BlockDocument {
        let places = Self.places(in: blocks), theirs = Dictionary(other.blocks.map { ($0.id, $0.version) }) { first, _ in first }
        var result = self
        for index in blocks.indices where places[blocks[index].id] != nil && theirs[blocks[index].id] == nil {
            guard let deletion = other.deleted[blocks[index].id.uuidString], [.same, .newer].contains(deletion.compared(to: blocks[index].version)) else { continue }
            let isChanged = blocks.contains { block in
                guard block.place?.container == blocks[index].id else { return false }
                guard let seen = other.deleted[block.id.uuidString] ?? theirs[block.id] else { return true }
                return ![.same, .newer].contains(seen.compared(to: block.version))
            }
            guard isChanged else { continue }
            result.blocks[index].version = blocks[index].version.merged(with: deletion)
            result.blocks[index].version.bump("kept")
        }
        return result
    }

    private var leadingKey: String { order.tieBreaker + "|" + blocks.map(\.id.uuidString).joined() }

    private static func combined(_ a: Block, _ b: Block) -> [Block] {
        switch a.version.compared(to: b.version) {
        case .newer: return [a]
        case .older: return [b]
        case .same where a.hasSameContent(as: b): return [a]
        case .same, .apart: break
        }
        let version = a.version.merged(with: b.version)
        let aText = a.text.plain, bText = b.text.plain
        var kept: Block, other: Block
        if aText != bText, aText.contains(bText) {
            (kept, other) = (a, b)
        } else if aText != bText, bText.contains(aText) {
            (kept, other) = (b, a)
        } else {
            (kept, other) = a.tieBreaker >= b.tieBreaker ? (a, b) : (b, a)
        }
        kept.version = version
        // What's in them is merged by itself.
        if kept.kind.isContainer, kept.kind == other.kind { kept.takeParts(from: other); return [kept] }
        // Two views of the same file, one perhaps taller than the other. What's in the file is the app's to merge.
        if !kept.kind.isText, kept.kind == other.kind, let source = kept.source, source == other.source, aText == bText {
            kept.takeThings(from: other)
            return [kept]
        }
        // Nobody wrote what's on a bookmark, so looking the page up on both isn't worth two of them.
        if let bookmark = kept.bookmark, bookmark.address == other.bookmark?.address { return [kept] }
        // The same goes for how a database is shown. What's in it isn't in the block.
        if let database = kept.databaseID, database == other.databaseID { return [kept] }
        // Only losing words is worth showing twice. A box ticked on one device and not the other isn't.
        guard !kept.text.plain.contains(other.text.plain) || (!kept.kind.isText && kept.props != other.props) else { return [kept] }
        other.id = copyID(of: other)
        other.version = Version(["copy": 1])
        return [kept, other]
    }

    /// Worked out from the block, so two devices that keep the same copy give it the same id.
    private static func copyID(of block: Block) -> UUID {
        let hash = Array(SHA256.hash(data: Data("\(block.id.uuidString)|\(block.version.tieBreaker)".utf8)))
        return UUID(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                           hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
    }
}

private extension Block {
    /// Lists in it of things with ids, such as the shapes in a drawing, get those that only the other copy has.
    mutating func takeThings(from other: Block) {
        for (key, value) in other.props {
            guard let theirs = value.array, !theirs.isEmpty else { continue }
            let ours = props[key]?.array ?? []
            if key == "files" {
                props[key] = .array(ours + theirs.filter { !ours.contains($0) })
            } else if (ours + theirs).allSatisfy({ $0.object?["id"] != nil }) {
                let known = Set(ours.map { $0.object?["id"] })
                props[key] = .array(ours + theirs.filter { !known.contains($0.object?["id"]) })
            }
        }
    }

    /// Differs whenever the blocks do.
    var tieBreaker: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return version.tieBreaker + "|" + ((try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
}
