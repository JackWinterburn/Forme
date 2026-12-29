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
        let old = Dictionary(blocks.map { ($0.id, $0) }) { first, _ in first }
        var changed = false
        var seen: Set<UUID> = []
        var result: [Block] = []
        for var block in BlockTree.flatten(new) where seen.insert(block.id).inserted {
            if let before = old[block.id] {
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
            version.bump(device)
            deleted[block.id.uuidString] = version
            changed = true
        }
        if blocks.map(\.id) != result.map(\.id) {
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
        if !kept.kind.isText, kept.kind == other.kind, let source = kept.source, source == other.source, aText == bText { return [kept] }
        // Nobody wrote what's on a bookmark, so looking the page up on both isn't worth two of them.
        if let bookmark = kept.bookmark, bookmark.address == other.bookmark?.address { return [kept] }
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
    /// Differs whenever the blocks do.
    var tieBreaker: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return version.tieBreaker + "|" + ((try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
}
