/// How one document is set up, such as its font, as opposed to what's in it. Each setting is merged by itself, so changing the
/// font on one device and the width on another keeps both.
///
/// Name yours in an extension, beside the code that uses them:
///
///     extension DocumentSettings {
///         public var isWide: Bool { self["wide"]?.bool ?? false }
///     }
public struct DocumentSettings: Hashable, Codable, Sendable {
    private struct Entry: Hashable, Codable, Sendable {
        /// Null once it's been taken away, which has to be remembered for as long as another copy might still have it.
        var value: JSONValue
        var version: Version
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Never been changed.
    public var isEmpty: Bool { entries.isEmpty }
    var keys: [String] { Array(entries.keys) }

    /// Nil unless someone has chosen it for this document.
    public subscript(key: String) -> JSONValue? {
        guard let value = entries[key]?.value, value != .null else { return nil }
        return value
    }

    /// False if it was like that already.
    @discardableResult
    public mutating func set(_ key: String, to value: JSONValue?, by device: String) -> Bool {
        guard self[key] != value else { return false }
        var entry = entries[key] ?? Entry(value: .null, version: Version())
        entry.value = value ?? .null
        entry.version.bump(device)
        entries[key] = entry
        return true
    }

    /// The same whichever way round they are.
    public func merged(with other: DocumentSettings) -> DocumentSettings {
        var result = self
        result.entries.merge(other.entries) { mine, theirs in
            switch mine.version.compared(to: theirs.version) {
            case .newer: return mine
            case .older: return theirs
            case .same, .apart:
                let mineLeads = (mine.version.tieBreaker, "\(mine.value)") >= (theirs.version.tieBreaker, "\(theirs.value)")
                return Entry(value: (mineLeads ? mine : theirs).value, version: mine.version.merged(with: theirs.version))
            }
        }
        return result
    }

    public init(from decoder: Decoder) throws { entries = try decoder.singleValueContainer().decode([String: Entry].self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(entries)
    }
}
