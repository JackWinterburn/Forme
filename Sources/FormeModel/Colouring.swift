/// Something that can be coloured, and the colour for it. Nil is the usual one.
public enum ColorChoice: Hashable, Sendable {
    case text(BlockColor?), background(BlockColor?)

    public var color: BlockColor? { switch self { case .text(let color), .background(let color): color } }
    public var isBackground: Bool { if case .background = self { true } else { false } }

    public var title: String { isBackground ? "\(color?.title ?? "Default") background" : color?.title ?? "Default colour" }

    /// For keeping, such as the last one used.
    public init?(_ stored: String) {
        let style = TextStyle(rawValue: stored)
        if let color = style.color { self = .text(color) } else if let color = style.background { self = .background(color) } else { return nil }
    }

    /// Nil for the usual colours, which are the lack of a style.
    public var style: TextStyle? { color.map { isBackground ? .background($0) : .color($0) } }
}

extension Set<TextStyle> {
    public var color: BlockColor? { lazy.compactMap(\.color).min { $0.rawValue < $1.rawValue } }
    public var background: BlockColor? { lazy.compactMap(\.background).min { $0.rawValue < $1.rawValue } }

    /// Adds a style. Words have one colour, and one thing behind them, so it takes the place of any other. That goes for
    /// colours from a newer version too.
    public mutating func put(_ style: TextStyle) {
        if style.isColor { self = filter { !$0.isColor } }
        if style.isBackground || style == .highlight { self = filter { !$0.isBackground && $0 != .highlight } }
        if style.isDate { self = withoutDate }
        insert(style)
    }

    /// Adds a colour, or takes away the one there is.
    public mutating func put(_ choice: ColorChoice) {
        if let style = choice.style { return put(style) }
        self = filter { choice.isBackground ? !$0.isBackground : !$0.isColor }
    }

    public func has(_ choice: ColorChoice) -> Bool { choice.isBackground ? background == choice.color : color == choice.color }
}

extension TextStyle {
    var isColor: Bool { rawValue.hasPrefix("color:") }
    var isBackground: Bool { rawValue.hasPrefix("background:") }
}

extension RichText {
    /// The words as they'd be without any colours.
    public var withoutColors: RichText {
        guard runs.contains(where: { $0.styles.contains { $0.isColor || $0.isBackground } }) else { return self }
        return RichText(runs.map { Run($0.text, $0.styles.filter { !$0.isColor && !$0.isBackground }, link: $0.link) })
    }
}

extension Block {
    public func has(_ choice: ColorChoice) -> Bool { choice.isBackground ? background == choice.color : color == choice.color }
    public mutating func put(_ choice: ColorChoice) { if choice.isBackground { background = choice.color } else { color = choice.color } }

    /// What a block that carries on from this one takes with it.
    public var colorProps: [String: JSONValue] { props.filter { $0.key == "color" || $0.key == "background" } }
}

// MARK: - Callouts

/// What's at the front of a callout, kept in its `icon`: an emoji as it is, a system symbol by name, or nothing at all.
public enum CalloutIcon: Hashable, Sendable {
    case none, symbol(String), emoji(String)

    public static let usual = CalloutIcon.symbol("lightbulb")
    public static let symbols = ["lightbulb", "info.circle", "exclamationmark.triangle", "checkmark.circle", "questionmark.circle", "star", "flag", "pin", "bookmark", "heart", "bolt"]

    public init(_ stored: String?) {
        guard let stored else { self = .usual; return }
        self = stored.isEmpty ? .none : stored.utf8.allSatisfy { $0 < 128 } ? .symbol(stored) : .emoji(String(stored.prefix(1)))
    }

    /// Nil for the usual one, so that callouts nobody has changed stay as they were.
    public var stored: String? {
        switch self {
        case .usual: nil
        case .none: ""
        case .symbol(let name): name
        case .emoji(let emoji): emoji
        }
    }
}

extension Block {
    public var icon: CalloutIcon {
        get { CalloutIcon(props["icon"]?.string) }
        set { props["icon"] = newValue.stored.map(JSONValue.string) }
    }
}

// MARK: - Shades

extension BlockColor {
    /// 0xRRGGBB, on a light page and on a dark one.
    public struct Shades: Hashable, Sendable {
        public var light: Int, dark: Int
    }

    /// For words. All of them can be read on the page and on every one of the backgrounds (4.5 to 1 or better).
    public var text: Shades {
        switch self {
        case .gray: Shades(light: 0x676661, dark: 0x9F9E9B)
        case .brown: Shades(light: 0x8A5A3C, dark: 0xC09A80)
        case .orange: Shades(light: 0xA15000, dark: 0xE8935A)
        case .yellow: Shades(light: 0x836100, dark: 0xDDB13F)
        case .green: Shades(light: 0x2B7248, dark: 0x62B585)
        case .blue: Shades(light: 0x2468A8, dark: 0x6AAEE8)
        case .purple: Shades(light: 0x7748A8, dark: 0xB68CE1)
        case .pink: Shades(light: 0xAD3976, dark: 0xE284B4)
        case .red: Shades(light: 0xB73831, dark: 0xEE827C)
        }
    }

    /// For behind words, which stay readable on it in their usual colour.
    public var backgroundShades: Shades {
        switch self {
        case .gray: Shades(light: 0xEDEDEB, dark: 0x333333)
        case .brown: Shades(light: 0xF2E8E1, dark: 0x3E3129)
        case .orange: Shades(light: 0xFBE6D3, dark: 0x482D1B)
        case .yellow: Shades(light: 0xFBF0C4, dark: 0x3C3215)
        case .green: Shades(light: 0xDFF0E5, dark: 0x21392D)
        case .blue: Shades(light: 0xDCEBF8, dark: 0x1D364C)
        case .purple: Shades(light: 0xECE2F6, dark: 0x3B2C4F)
        case .pink: Shades(light: 0xF8E0EC, dark: 0x4B283A)
        case .red: Shades(light: 0xFBE1DF, dark: 0x502827)
        }
    }
}

/// Colours as they're written in a page's styles.
enum CSSColor {
    static func write(_ choice: ColorChoice) -> String? {
        choice.color.map { color in
            let hex = String((choice.isBackground ? color.backgroundShades : color.text).light, radix: 16, uppercase: true)
            return "\(choice.isBackground ? "background-color" : "color"):#" + String(repeating: "0", count: 6 - hex.count) + hex
        }
    }

    static func write(_ choices: [ColorChoice]) -> String {
        let css = choices.compactMap(write).joined(separator: ";")
        return css.isEmpty ? "" : " style=\"\(css)\""
    }

    /// The colours in a style that are ours. A page's own black, or a link's blue, says nothing about the words.
    static func read(_ css: String) -> (text: BlockColor?, background: BlockColor?) {
        var result: (text: BlockColor?, background: BlockColor?) = (nil, nil)
        for rule in css.lowercased().split(separator: ";") {
            let parts = rule.split(separator: ":", maxSplits: 1).map { $0.filter { !$0.isWhitespace } }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "color": result.text = nearest(parts[1], \.text)
            case "background", "background-color": result.background = nearest(parts[1], \.backgroundShades)
            default: break
            }
        }
        return result
    }

    private static func nearest(_ value: String, _ shades: KeyPath<BlockColor, BlockColor.Shades>) -> BlockColor? {
        guard let hex = hex(value.replacing("!important", with: "")) else { return nil }
        func apart(_ other: Int) -> Int { [16, 8, 0].map { abs((hex >> $0 & 0xFF) - (other >> $0 & 0xFF)) }.max()! }
        let found = BlockColor.allCases.map { color in (color, min(apart(color[keyPath: shades].light), apart(color[keyPath: shades].dark))) }.min { $0.1 < $1.1 }!
        // Other apps round them, but no more than that.
        return found.1 <= 4 ? found.0 : nil
    }

    /// `#rgb`, `#rrggbb` or `rgb(…)`.
    private static func hex(_ value: String) -> Int? {
        if value.hasPrefix("#") {
            let digits = value.dropFirst()
            let long = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
            return long.count == 6 ? Int(long, radix: 16) : nil
        }
        guard let match = value.wholeMatch(of: /rgba?\((\d{1,3}),(\d{1,3}),(\d{1,3})(?:,([\d.]+))?\)/) else { return nil }
        if let alpha = match.4, Double(alpha) != 1 { return nil }
        let parts = [match.1, match.2, match.3].compactMap { Int($0) }.map { min($0, 255) }
        return parts[0] << 16 | parts[1] << 8 | parts[2]
    }
}
