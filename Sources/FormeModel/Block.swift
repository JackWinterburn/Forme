import Foundation

/// What a block is. Open on purpose: a kind this version doesn't know is kept as it is, so a document written by a newer
/// version survives being edited by an older one.
public struct BlockKind: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let paragraph = BlockKind("paragraph")
    public static let heading1 = BlockKind("heading1")
    public static let heading2 = BlockKind("heading2")
    public static let heading3 = BlockKind("heading3")
    public static let heading4 = BlockKind("heading4")
    public static let bullet = BlockKind("bullet")
    public static let numbered = BlockKind("numbered")
    public static let todo = BlockKind("todo")
    /// Hides or shows what's indented beneath it.
    public static let toggle = BlockKind("toggle")
    public static let quote = BlockKind("quote")
    public static let callout = BlockKind("callout")
    public static let code = BlockKind("code")
    public static let divider = BlockKind("divider")
    public static let image = BlockKind("image")
    public static let table = BlockKind("table")
    /// Blocks side by side. See `BlockTree`.
    public static let columns = BlockKind("columns")

    /// Something the app keeps outside the document, whose id is in `databaseID`. Its view is the app's to give.
    public static let database = BlockKind("database")

    /// Kinds made of words. Everything else is an embed: one object in the text, drawn by its own view.
    public static let textKinds: Set<BlockKind> = [.paragraph, .heading1, .heading2, .heading3, .heading4, .bullet, .numbered, .todo, .toggle, .quote, .callout, .code]

    public var isText: Bool { Self.textKinds.contains(self) }
    public var isHeading: Bool { headingLevel != nil }
    /// 1 for the biggest.
    public var headingLevel: Int? { self == .heading1 ? 1 : self == .heading2 ? 2 : self == .heading3 ? 3 : self == .heading4 ? 4 : nil }
    public var isList: Bool { self == .bullet || self == .numbered || self == .todo }
    /// Boxes that hold several lines, where Return starts a line instead of a block.
    public var holdsLines: Bool { self == .quote || self == .callout || self == .code }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// One piece of a document: a paragraph, a list item, an image.
public struct Block: Identifiable, Hashable, Sendable {
    /// The deepest a block can be indented.
    public static let maxIndent = 8

    /// Never changes, whatever happens to the block. Merging, links and views all rely on it.
    public var id: UUID
    public var kind: BlockKind
    /// Lines within the block are separated by "\n".
    public var text: RichText
    public var indent: Int
    /// Whatever else this kind needs, such as whether a to-do is done.
    public var props: [String: JSONValue]
    /// Who has changed this block, and how often. Kept by `BlockDocument.update`.
    public var version: Version
    /// The blocks in this one's parts, while it's being edited or drawn. In a document they follow it in the list instead, so
    /// this isn't saved. See `BlockTree`.
    public internal(set) var contents: [Block] {
        get { held?.blocks ?? [] }
        set { held = newValue.isEmpty ? nil : HeldBlocks(newValue) }
    }
    var held: HeldBlocks?

    public init(id: UUID = UUID(), _ kind: BlockKind = .paragraph, _ text: RichText = RichText(), indent: Int = 0,
                props: [String: JSONValue] = [:], version: Version = Version(), contents: [Block] = []) {
        self.id = id
        self.kind = kind
        self.text = text
        self.indent = indent
        self.props = props
        self.version = version
        self.contents = contents
    }

    /// Everything but the version.
    public func hasSameContent(as other: Block) -> Bool {
        kind == other.kind && text == other.text && indent == other.indent && props == other.props
            && (held === other.held || (contents.count == other.contents.count && zip(contents, other.contents).allSatisfy { $0.id == $1.id && $0.hasSameContent(as: $1) }))
    }

    public var isDone: Bool {
        get { props["done"]?.bool ?? false }
        set { props["done"] = newValue ? .bool(true) : nil }
    }

    /// The name of the file an image or another block shows, which the app looks after, or a web address.
    public var source: String? {
        get { props["source"]?.string }
        set { props["source"] = newValue.map(JSONValue.string) }
    }

    /// Which database a `.database` block shows.
    public var databaseID: UUID? { kind == .database ? props["database"]?.string.flatMap(UUID.init) : nil }

    public static func image(_ source: String, width: Double, height: Double) -> Block {
        Block(.image, props: ["source": .string(source), "width": .number(width), "height": .number(height)])
    }
}

extension Block: Codable {
    private enum Key: String, CodingKey { case id, kind, text, indent, props, version }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(BlockKind.self, forKey: .kind)
        text = try values.decodeIfPresent(RichText.self, forKey: .text) ?? RichText()
        indent = min(max(try values.decodeIfPresent(Int.self, forKey: .indent) ?? 0, 0), Self.maxIndent)
        props = try values.decodeIfPresent([String: JSONValue].self, forKey: .props) ?? [:]
        version = try values.decodeIfPresent(Version.self, forKey: .version) ?? Version()
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(id, forKey: .id)
        try values.encode(kind, forKey: .kind)
        if !text.isEmpty { try values.encode(text, forKey: .text) }
        if indent > 0 { try values.encode(indent, forKey: .indent) }
        if !props.isEmpty { try values.encode(props, forKey: .props) }
        if !version.isEmpty { try values.encode(version, forKey: .version) }
    }
}

/// Any JSON, so a block can carry details this version knows nothing about.
public enum JSONValue: Hashable, Codable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var number: Double? { if case .number(let value) = self { value } else { nil } }
    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var array: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    public var object: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let array = try? value.decode([JSONValue].self) { self = .array(array) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
