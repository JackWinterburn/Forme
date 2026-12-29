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

    /// What a template button adds. They're in the block itself, as they're changed rarely and all at once. A synced block is made
    /// ordinary ones, as nothing would keep its copy here up to date. Empty for other kinds.
    public var templateBlocks: [Block] {
        get { kind == .template ? BlockTree.flatten(BlockTree.unsynced((props["blocks"]?.array ?? []).compactMap(Block.init(json:)))) : [] }
        set {
            props["blocks"] = .array(BlockTree.flatten(BlockTree.unsynced(newValue)).compactMap { block in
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
