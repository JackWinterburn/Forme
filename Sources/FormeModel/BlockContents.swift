import Foundation


/// A heading, as it's listed in an outline or a table of contents.
public struct BlockHeading: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// 1 for the biggest.
    public var level: Int
    public var title: String

    public init(id: UUID, level: Int, title: String) {
        self.id = id
        self.level = level
        self.title = title
    }
}

extension BlockKind {
    /// A table of contents. It holds nothing itself, as what it lists is worked out from the document's headings.
    public static let contents = BlockKind("contents")
}

extension Block {
    /// The document's own title, put above it for printing. It isn't one of the headings a table of contents lists.
    public var isTitle: Bool {
        get { props["isTitle"]?.bool ?? false }
        set { props["isTitle"] = newValue ? .bool(true) : nil }
    }
}

extension DocumentSettings {
    /// Whether the headings are listed beside the document when there's room. Nil if nobody has said.
    public var floatingContents: Bool? { self["floatingContents"]?.bool }
    public static let floatingContentsKey = "floatingContents"
}

extension [BlockHeading] {
    /// The biggest one used, so a document without a heading 1 isn't all indented.
    public var topLevel: Int { map(\.level).min() ?? 1 }
}

extension [Block] {
    /// The headings a table of contents lists: those with words in.
    public var listedHeadings: [BlockHeading] {
        compactMap { block in
            guard let level = block.kind.headingLevel, !block.isTitle else { return nil }
            return BlockHeading(id: block.id, level: level, title: block.text.plain).listed
        }
    }

    /// The blocks with each table of contents written out as a list of links, for formats that have nothing like one, and the
    /// name each heading is linked to by. Changes nothing if there's no table of contents.
    func writingOutContents() -> (blocks: [Block], anchors: [UUID: String]) {
        let all = BlockTree.flatten(self)
        guard all.contains(where: { $0.kind == .contents }) else { return (self, [:]) }
        var anchors: [UUID: String] = [:], used: [String: Int] = [:], above: [Int] = []
        let list = all.listedHeadings.map { heading in
            let name = Self.anchor(heading.title), count = used[name, default: 0]
            used[name] = count + 1
            let anchor = count == 0 ? name : "\(name)-\(count)"
            anchors[heading.id] = anchor
            // One step in at a time, even from a heading 1 to a heading 3, or Markdown takes it for something else.
            while let last = above.last, last >= heading.level { above.removeLast() }
            above.append(heading.level)
            return Block(.bullet, RichText([.init(heading.title, link: "#\(anchor)")]), indent: Swift.min(above.count - 1, Block.maxIndent))
        }
        return (all.flatMap { block in
            guard block.kind == .contents else { return [block] }
            // In the same column.
            return list.map { var item = $0; item.place = block.place; return item }
        }, anchors)
    }

    /// The name GitHub and most Markdown apps give a heading.
    private static func anchor(_ title: String) -> String {
        String(title.lowercased().compactMap { $0 == " " ? "-" : $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : nil })
    }
}

extension BlockHeading {
    /// On one line, or nil if there's nothing to read.
    public var listed: BlockHeading? {
        let words = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : BlockHeading(id: id, level: level, title: words)
    }
}
