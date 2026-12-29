import Foundation

extension BlockKind {
    /// A button that adds a copy of the blocks it holds. Its label is the block's text.
    public static let template = BlockKind("template")
}

extension Block {
    /// - Parameter above: Puts the copies above the button instead of below it.
    public static func template(_ label: String, _ blocks: [Block], above: Bool = false) -> Block {
        var block = Block(.template, RichText(label))
        block.templateBlocks = blocks
        block.addsAbove = above
        return block
    }

    /// What a template button adds. They're in the block itself, as they're changed rarely and all at once. Empty for other kinds.
    public var templateBlocks: [Block] {
        get { kind == .template ? (props["blocks"]?.array ?? []).compactMap(Block.init(json:)) : [] }
        set {
            props["blocks"] = .array(newValue.compactMap { block in
                var block = block
                // Merging goes by the button's own.
                block.version = Version()
                return block.json
            })
        }
    }

    public var addsAbove: Bool {
        get { props["above"]?.bool ?? false }
        set { props["above"] = newValue ? .bool(true) : nil }
    }

    /// The files it shows, and those of the blocks it would add.
    public var sources: [String] { [source].compactMap(\.self) + templateBlocks.flatMap(\.sources) }

    private init?(json: JSONValue) {
        guard let data = try? JSONEncoder().encode(json), let block = try? JSONDecoder().decode(Block.self, from: data) else { return nil }
        self = block
    }

    private var json: JSONValue? { (try? JSONEncoder().encode(self)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } }
}

extension [Block] {
    /// The same blocks with ids of their own. Where one of them mentions another by its id, the copy mentions the copy. They
    /// share their files, as duplicates do.
    public func renewed() -> [Block] {
        let ids = Dictionary(map { ($0.id.uuidString, UUID()) }) { first, _ in first }
        return map { block in
            var copy = block
            copy.id = ids[block.id.uuidString] ?? UUID()
            copy.version = Version()
            copy.props = block.props.mapValues { $0.renaming(ids) }
            return copy
        }
    }
}

private extension JSONValue {
    func renaming(_ ids: [String: UUID]) -> JSONValue {
        switch self {
        case .string(let text): ids[text].map { .string($0.uuidString) } ?? self
        case .array(let values): .array(values.map { $0.renaming(ids) })
        case .object(let values): .object(values.mapValues { $0.renaming(ids) })
        default: self
        }
    }
}
