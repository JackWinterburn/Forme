/// The typeface of a whole document. Code keeps its own.
public enum DocumentFont: String, CaseIterable, Sendable {
    case standard, serif, mono

    public var title: String {
        switch self {
        case .standard: "Default"
        case .serif: "Serif"
        case .mono: "Mono"
        }
    }
}

/// How the words of one document are set out. Read from its settings, where each part is kept, undone and merged by itself.
public struct PageStyle: Hashable, Sendable {
    public var font = DocumentFont.standard
    /// A step smaller than the app's own size.
    public var isSmall = false
    /// Lines as long as the screen allows. Paper has its own width.
    public var isWide = false

    public init() {}
    public init(_ settings: DocumentSettings) { self.init { settings[$0] } }
    /// The other way from `values`, for an app that keeps one for its new documents.
    public init(_ values: [String: JSONValue]) { self.init { values[$0] } }

    private init(_ value: (String) -> JSONValue?) {
        font = value("font")?.string.flatMap(DocumentFont.init) ?? .standard
        isSmall = value("small")?.bool ?? false
        isWide = value("wide")?.bool ?? false
    }

    /// The settings it's made of. Whatever is as usual is left out.
    public var values: [String: JSONValue] {
        var values: [String: JSONValue] = [:]
        if font != .standard { values["font"] = .string(font.rawValue) }
        if isSmall { values["small"] = .bool(true) }
        if isWide { values["wide"] = .bool(true) }
        return values
    }

    /// What has to be set to get here from another. The rest is left alone, as it may be something only a newer version knows.
    public func changes(from old: PageStyle) -> [(key: String, value: JSONValue?)] {
        let new = values, old = old.values
        return ["font", "small", "wide"].filter { new[$0] != old[$0] }.map { ($0, new[$0]) }
    }
}

extension BlockDocument {
    /// Gives it a style, such as the one an app starts new documents with.
    public mutating func set(_ style: PageStyle, by device: String) {
        for (key, value) in style.changes(from: PageStyle(settings)) { set(key, to: value, by: device) }
    }
}
