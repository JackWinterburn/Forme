/// The band across the top of a document.
public enum PageCover: Hashable, Sendable {
    /// One is plain. More run into one another from left to right.
    case colors([BlockColor])
    /// A file kept as an image's is, and how far down it the band is: 0 shows its top and 1 its bottom.
    case picture(String, position: Double)

    /// The ones on offer besides pictures.
    public static let choices: [[BlockColor]] = BlockColor.allCases.map { [$0] } + [[.yellow, .orange], [.orange, .pink], [.pink, .purple], [.purple, .blue], [.blue, .green], [.green, .yellow]]

    /// Nil if there's none, or it's something only a newer version knows. That stays in the document until it's changed.
    public init?(_ value: JSONValue?) {
        guard case .object(let values)? = value else { return nil }
        let colors = (values["colors"]?.array ?? []).compactMap(\.string).compactMap(BlockColor.init)
        if let source = values["source"]?.string, !source.isEmpty {
            self = .picture(source, position: min(max(values["position"]?.number ?? 0.5, 0), 1))
        } else if !colors.isEmpty {
            self = .colors(colors)
        } else {
            return nil
        }
    }

    public var value: JSONValue {
        switch self {
        case .colors(let colors): .object(["colors": .array(colors.map { .string($0.rawValue) })])
        case .picture(let source, let position): .object(["source": .string(source), "position": .number(position)])
        }
    }

    /// The picture's file.
    public var source: String? { if case .picture(let source, _) = self { source } else { nil } }

    public var title: String {
        guard case .colors(let colors) = self else { return "Picture" }
        return colors.enumerated().map { $0 == 0 ? $1.title : $1.title.lowercased() }.joined(separator: " to ")
    }
}

extension DocumentSettings {
    public static let iconKey = "icon", coverKey = "cover"
    /// What's shown above the words. Changing these leaves the words as they are.
    public static let headerKeys: Set<String> = [iconKey, coverKey]

    /// The emoji that stands for the document.
    public var icon: String? { self[Self.iconKey]?.string?.first.map(String.init) }
    public var cover: PageCover? { PageCover(self[Self.coverKey]) }

    /// Whether anything but the icon and cover is different.
    public func differsBelowHeader(from other: DocumentSettings) -> Bool {
        Set(keys).union(other.keys).subtracting(Self.headerKeys).contains { self[$0] != other[$0] }
    }
}
