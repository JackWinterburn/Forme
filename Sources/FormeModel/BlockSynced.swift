import CryptoKit
import Foundation

extension BlockKind {
    /// The same blocks shown in several places, in one document or in many.
    ///
    /// The blocks have a small document of their own, which `SyncedBlocks` looks after. Each place is a container with the id of
    /// that document and a copy of the blocks. The copy has the versions the blocks have there, so it can be merged with it like
    /// any other copy of a document. It's never the only thing to go by, but it's there if the document isn't.
    public static let synced = BlockKind("synced")
}

extension Block {
    private static let onlyPart = "blocks"

    /// One place for a synced block. `blocks` have the ids they have in its own document.
    public static func synced(_ id: UUID = UUID(), _ blocks: [Block] = [Block()]) -> Block {
        var block = Block(.synced, props: ["synced": .string(id.uuidString)])
        block.parts = [BlockPart(id: onlyPart)]
        block.sharedBlocks = blocks
        return block
    }

    /// Which synced block this is a place for.
    public var syncedID: UUID? { kind == .synced ? props["synced"]?.string.flatMap(UUID.init) : nil }

    /// What's in this place, as it is in the synced block's own document.
    public var sharedBlocks: [Block] {
        get { contents.map { $0.shared(in: id) } }
        set {
            guard let part = parts.first?.id else { return }
            setContents(newValue.map { $0.crossing(id) }, of: part)
        }
    }

    /// A block needs an id of its own in every place it's shown. It's worked out from the one it has in the synced block and the
    /// place's, and doing the same again goes back. So every device gives it the same one, and nothing has to be noted down.
    package func crossing(_ place: UUID) -> Block {
        var block = self
        block.id = id.crossing(place)
        return block
    }

    /// As it is in one of the places, from the synced block's own document.
    func copy(in container: UUID, _ part: String) -> Block {
        var block = crossing(container)
        block.place = BlockPlace(container: container, part: part)
        return block
    }

    /// As it is in the synced block's own document.
    package func shared(in container: UUID) -> Block {
        var block = crossing(container)
        block.place = nil
        return block
    }
}

extension UUID {
    package func crossing(_ other: UUID) -> UUID {
        var bytes = uuid
        withUnsafeBytes(of: other.uuid) { others in
            withUnsafeMutableBytes(of: &bytes) { bytes in for index in bytes.indices { bytes[index] ^= others[index] } }
        }
        return UUID(uuid: bytes)
    }

    /// Worked out from some words, so it's the same on every device.
    init(from words: String) {
        let hash = Array(SHA256.hash(data: Data(words.utf8)))
        self.init(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                         hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
    }
}

extension BlockTree {
    /// Makes a synced block of blocks in the main text that follow one another. False if they can't be one.
    @discardableResult
    public static func sync(_ ids: Set<UUID>, as id: UUID = UUID(), in tree: inout [Block]) -> Bool {
        guard let start = tree.firstIndex(where: { ids.contains($0.id) }) else { return false }
        let blocks = tree[start...].prefix { ids.contains($0.id) }
        guard blocks.count == ids.count, !blocks.contains(where: \.kind.isContainer) else { return false }
        let indent = blocks.map(\.indent).min() ?? 0
        var place = Block.synced(id, blocks.map { block in
            var block = block
            block.indent -= indent
            return block
        })
        place.indent = indent
        tree.replaceSubrange(start..<(start + blocks.count), with: [place])
        return true
    }

    /// The id a block has now, if it had another before because it has gone into a synced block or come out of one.
    public static func follow(_ id: UUID, from old: [Block], to new: [Block]) -> UUID? {
        let ids = Set(flatten(new).map(\.id))
        if ids.contains(id) { return id }
        let out = old.first { $0.kind == .synced && $0.contents.contains { $0.id == id } }.map { id.crossing($0.id) } ?? id
        if ids.contains(out) { return out }
        return new.lazy.filter { $0.kind == .synced }.map { out.crossing($0.id) }.first { ids.contains($0) }
    }
}

extension [Block] {
    /// New ids for blocks from a document's list that are to go in another, by the ones they have. What's in a synced block goes
    /// by the id its container gets.
    public var renumbered: [UUID: UUID] {
        var ids = Dictionary(map { ($0.id, UUID()) }) { first, _ in first }
        let synced = Set(filter { $0.syncedID != nil }.map(\.id))
        for block in self {
            if let container = block.place?.container, synced.contains(container), let new = ids[container] { ids[block.id] = block.id.crossing(container).crossing(new) }
        }
        return ids
    }
}

// MARK: - Places in a document

extension BlockDocument {
    /// The places for synced blocks among some blocks, and which each is for.
    static func places(in blocks: [Block]) -> [UUID: UUID] {
        blocks.reduce(into: [:]) { places, block in if let id = block.syncedID { places[block.id] = id } }
    }

    /// The synced blocks it shows.
    public var syncedIDs: Set<UUID> { Set(Self.places(in: blocks).values) }

    /// What each place says is in its synced block, as copies of that block's own document.
    ///
    /// They say nothing about what was deleted. A block that isn't in a copy may have been taken out there, or never have
    /// reached it, and only the synced block itself knows which.
    public var copies: [(id: UUID, copy: BlockDocument)] {
        let places = Self.places(in: blocks)
        guard !places.isEmpty else { return [] }
        let groups = Dictionary(grouping: blocks.filter { $0.place.map { places[$0.container] != nil } == true }) { $0.place!.container }
        return blocks.compactMap { block in
            guard let id = block.syncedID, let copy = groups[block.id] else { return nil }
            return (id, BlockDocument(copyOf: copy.map { $0.shared(in: block.id) }))
        }
    }

    /// Brings every place up to date with its synced block. Nobody has changed anything, so no versions go up. Those that aren't
    /// known are left as they are.
    public mutating func show(_ synced: (UUID) -> BlockDocument?) {
        let places = Self.places(in: blocks).compactMapValues { id in synced(id)?.blocks }
        guard !places.isEmpty else { return }
        let groups = places.reduce(into: [UUID: [Block]]()) { groups, place in
            guard let part = blocks.first(where: { $0.id == place.key })?.parts.first?.id else { return }
            groups[place.key] = place.value.map { $0.copy(in: place.key, part) }
        }
        put(groups)
    }
}

// MARK: - The synced blocks themselves

/// The synced blocks that are in use, each a small document of its own. Every editor with the same `SyncedBlocks` shows the
/// same ones, and a change in any of them is in all of them at once.
///
/// It doesn't read or write files. Give it what's in them with `merge`, and save what's in `unsaved`.
@MainActor
public final class SyncedBlocks {
    public private(set) var documents: [UUID: BlockDocument] = [:]
    /// Those with something in them that hasn't been given to `saved` yet.
    public private(set) var unsaved: Set<UUID> = []
    /// Called when a document turns up with one that isn't known, such as when it's pasted. Read it and pass it to `merge`.
    public var onNeeds: ((UUID) -> Void)?
    /// Called when one has changed, by whatever means.
    public var onChange: ((UUID) -> Void)?

    /// Not the device's name in other documents. An older version of the app takes a copy for ordinary blocks, and signs what's
    /// changed there with that. It mustn't look like something already seen here.
    private let device: String
    private let session = UUID().uuidString.prefix(8)
    /// Those read from their file, or made here.
    private var known: Set<UUID> = []
    private var watchers: [(owner: () -> AnyObject?, body: (UUID) -> Void)] = []

    public init(device: String) { self.device = device + "+" }

    public func document(_ id: UUID) -> BlockDocument? { documents[id] }

    /// What to sign changes with. Until its file has been read, there's no telling what was last signed there, so it's a name
    /// that can't have been used.
    private func name(for id: UUID) -> String { known.contains(id) ? device : "\(device)\(session)" }

    /// Tells an editor when one has been changed by anything else.
    package func watch(_ owner: AnyObject, _ body: @escaping (UUID) -> Void) {
        watchers.removeAll { $0.owner() == nil }
        watchers.append(({ [weak owner] in owner }, body))
    }

    private func tell(_ id: UUID, except owner: AnyObject?) {
        for watcher in watchers { if let other = watcher.owner(), other !== owner { watcher.body(id) } }
        onChange?(id)
    }

    // MARK: Taking in

    /// Brings in what's in a synced block's file.
    public func merge(_ id: UUID, _ file: BlockDocument) {
        known.insert(id)
        guard let mine = documents[id] else {
            documents[id] = file
            return tell(id, except: nil)
        }
        let merged = BlockDocument.merge(mine, file)
        if merged != file { unsaved.insert(id) } else { unsaved.remove(id) }
        guard merged != mine else { return }
        documents[id] = merged
        tell(id, except: nil)
    }

    /// Says there's no file for one. It's written from the copy that's in a document.
    public func isMissing(_ id: UUID) { if documents[id] != nil { unsaved.insert(id) } }

    /// Says that one was saved, and what was in the file afterwards.
    public func saved(_ id: UUID, _ file: BlockDocument) {
        unsaved.remove(id)
        merge(id, file)
    }

    /// Takes from a document whatever its copies have that the synced blocks don't. That's nothing, unless an older version of
    /// the app changed one, or a file went missing.
    public func harvest(_ document: BlockDocument) { for (id, copy) in document.copies { harvest(id, copy) } }

    func harvest(_ id: UUID, _ copy: BlockDocument, by owner: AnyObject? = nil) {
        guard let mine = documents[id] else {
            documents[id] = copy
            tell(id, except: owner)
            onNeeds?(id)
            return
        }
        let merged = BlockDocument.merge(mine, copy)
        guard merged.blocks != mine.blocks else { return }
        documents[id] = merged
        unsaved.insert(id)
        tell(id, except: owner)
    }

    /// Makes sure a document says what the synced blocks do, without losing anything only it has.
    /// - Parameter owner: The editor it's for, which needn't be told what it says itself.
    public func settle(_ document: inout BlockDocument, by owner: AnyObject? = nil) {
        for (id, copy) in document.copies where documents[id].map({ !Self.same($0.blocks, copy.blocks) }) ?? true { harvest(id, copy, by: owner) }
        document.show { documents[$0] }
    }

    // MARK: Changing

    /// A new one, made from blocks here.
    package func add(_ id: UUID, _ blocks: [Block], by owner: AnyObject?) {
        guard documents[id] == nil else { return }
        var new = BlockDocument()
        known.insert(id)
        new.update(to: blocks.isEmpty ? [Block()] : blocks, by: device)
        documents[id] = new
        unsaved.insert(id)
        tell(id, except: owner)
    }

    /// Someone changed one in a document. It may be there several times, and each place may have changed in its own way, as when
    /// a block is dragged from one to another.
    func write(_ id: UUID, _ versions: [[Block]], by owner: AnyObject?) {
        guard let before = documents[id] else { return }
        let versions = versions.map { $0.isEmpty ? [Block()] : $0 }.filter { !Self.same($0, before.blocks) }
        guard let first = versions.first else { return }
        var blocks = first
        if !versions.allSatisfy({ Self.same($0, first) }) {
            let all = versions.enumerated().map { index, blocks in
                var copy = before
                copy.update(to: blocks, by: "place \(index)")
                return copy
            }
            blocks = all.dropFirst().reduce(all[0], BlockDocument.merge).blocks
        }
        var document = before
        document.update(to: blocks, by: name(for: id))
        documents[id] = document
        unsaved.insert(id)
        tell(id, except: owner)
    }

    /// Takes in a change to a document.
    ///
    /// What was changed in a place that was there before goes into the synced block. A place that's new, as when it's pasted or
    /// its deletion is undone, changes nothing: the synced block may have moved on.
    /// - Parameters:
    ///   - old: The places before, or everything in the main text.
    ///   - new: All those there are now.
    /// - Returns: What should be in the places where that's something else than there is.
    package func changed(_ old: [Block], to new: [Block], by owner: AnyObject?) -> [UUID: [Block]] {
        let places = new.filter { $0.syncedID != nil }, before = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        guard !places.isEmpty else { return [:] }
        var edits: [UUID: [[Block]]] = [:]
        for place in places {
            guard let id = place.syncedID else { continue }
            if documents[id] == nil { harvest(id, BlockDocument(copyOf: place.sharedBlocks), by: owner) } else if before[place.id]?.syncedID == id { edits[id, default: []].append(place.sharedBlocks) }
        }
        for place in places { if let id = place.syncedID, let versions = edits.removeValue(forKey: id) { write(id, versions, by: owner) } }
        return places.reduce(into: [:]) { shown, place in
            if let id = place.syncedID, let blocks = documents[id]?.blocks, !Self.same(blocks, place.sharedBlocks) { shown[place.id] = blocks }
        }
    }

    static func same(_ a: [Block], _ b: [Block]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.id == $1.id && $0.hasSameContent(as: $1) } }
}
