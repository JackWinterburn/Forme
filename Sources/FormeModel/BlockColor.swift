/// The colours on offer for words, whole blocks, callouts and table cells. A name and not a value, so each has its own shade in
/// light and in dark. `BlockTheme` says what they look like.
public enum BlockColor: String, CaseIterable, Codable, Hashable, Sendable {
    case gray, brown, orange, yellow, green, blue, purple, pink, red

    public var title: String { self == .gray ? "Grey" : rawValue.capitalized }
}

extension TextStyle {
    public static func color(_ color: BlockColor) -> TextStyle { TextStyle(rawValue: "color:\(color.rawValue)") }
    public static func background(_ color: BlockColor) -> TextStyle { TextStyle(rawValue: "background:\(color.rawValue)") }

    public var color: BlockColor? { named("color:") }
    public var background: BlockColor? { named("background:") }

    private func named(_ prefix: String) -> BlockColor? { rawValue.hasPrefix(prefix) ? BlockColor(rawValue: String(rawValue.dropFirst(prefix.count))) : nil }
}

extension Block {
    /// The colour of all its words.
    public var color: BlockColor? {
        get { props["color"]?.string.flatMap(BlockColor.init) }
        set { props["color"] = newValue.map { .string($0.rawValue) } }
    }

    /// The colour behind it.
    public var background: BlockColor? {
        get { props["background"]?.string.flatMap(BlockColor.init) }
        set { props["background"] = newValue.map { .string($0.rawValue) } }
    }
}
