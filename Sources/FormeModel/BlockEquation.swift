import Foundation

extension BlockKind {
    /// A formula on a line of its own. Its LaTeX is the block's text, so search and older versions find it there.
    public static let equation = BlockKind("equation")

    /// Whether a colour for words means anything to it.
    public var takesColor: Bool { isText || self == .equation }
}

extension TextStyle {
    /// A formula within a line. The words are its LaTeX between dollar signs, `$x^2$`, which is all that apps without
    /// formulas see. The dollar signs also keep two formulas side by side from becoming one.
    public static let equation = TextStyle(rawValue: "equation")
}

extension Block {
    public static func equation(_ source: String) -> Block { Block(.equation, RichText(source)) }
}

extension RichText.Run {
    public static func equation(_ source: String, _ styles: Set<TextStyle> = [], link: String? = nil) -> Self { .init(InlineEquation.wrapped(source), styles.union([.equation]), link: link) }

    /// The formulas in it, or nil if it has none or has been cut into.
    public var equations: [String]? { styles.contains(.equation) ? InlineEquation.pieces(in: text)?.map(\.source) : nil }
}

/// Formulas between dollar signs, among words that may have dollars of their own.
public enum InlineEquation {
    /// The source as it's kept, on one line and between dollar signs.
    public static func wrapped(_ source: String) -> String { "$" + tidied(source) + "$" }

    /// Without the marks that people copy along with a formula, and with nothing in it that would end it early.
    public static func tidied(_ source: String) -> String {
        var text = source.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("$$", "$$"), ("$", "$"), ("\\(", "\\)"), ("\\[", "\\]")] where text.hasPrefix(open) && text.hasSuffix(close) && text.count > open.count + close.count {
            text = String(text.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        var result = "", isEscaped = false
        for character in text {
            if character == "$", !isEscaped { result += "\\" }
            isEscaped = character == "\\" && !isEscaped
            result.append(character)
        }
        return isEscaped ? result + " " : result
    }

    /// The formulas a run is made of, each with its place in UTF-16 units, dollar signs included. Nil if it's anything else,
    /// such as half of one.
    public static func pieces(in text: String) -> [(range: NSRange, source: String)]? {
        let units = Array(text.utf16), dollar = UInt16(36), backslash = UInt16(92)
        var pieces: [(NSRange, String)] = [], index = 0
        while index < units.count {
            guard units[index] == dollar else { return nil }
            var end = index + 1
            while end < units.count, units[end] != dollar { end += units[end] == backslash ? 2 : 1 }
            guard end < units.count, end > index + 1 else { return nil }
            pieces.append((NSRange(location: index, length: end + 1 - index), String(decoding: units[(index + 1)..<end], as: UTF16.self)))
            index = end + 1
        }
        return pieces.isEmpty ? nil : pieces
    }

    // MARK: Telling them from money

    /// The formula that starts at a place in some Markdown, and where it ends.
    static func found(in text: [Character], at start: Int) -> (source: String, end: Int)? {
        func result(_ from: Int, _ to: Int, _ end: Int) -> (String, Int)? {
            let source = tidied(String(text[from..<to]))
            return source.isEmpty ? nil : (source, end)
        }
        func next(_ mark: [Character], from: Int) -> Int? {
            var index = from
            while index + mark.count <= text.count, index - from < longest {
                if text[index...].starts(with: mark) { return index }
                index += text[index] == "\\" ? 2 : 1
            }
            return nil
        }
        let rest = text[start...]
        if rest.starts(with: ["\\", "("]) {
            guard let end = next(["\\", ")"], from: start + 2) else { return nil }
            return result(start + 2, end, end + 2)
        }
        // The way GitHub writes one that can't be taken for anything else.
        if rest.starts(with: ["$", "`"]), let end = next(["`", "$"], from: start + 2), end > start + 2 { return result(start + 2, end, end + 2) }
        guard rest.first == "$" else { return nil }
        let before = start > 0 ? text[start - 1] : nil
        if rest.starts(with: ["$", "$"]) {
            guard before != "$", let end = next(["$", "$"], from: start + 2), end > start + 2, !text[start + 2].isNewline, text[start + 2] != "$" else { return nil }
            let source = String(text[(start + 2)..<end])
            return isLikely(source.trimmingCharacters(in: .whitespaces), before: before, after: nil) ? result(start + 2, end, end + 2) : nil
        }
        guard let end = next(["$"], from: start + 1) else { return nil }
        return isLikely(String(text[(start + 1)..<end]), before: before, after: end + 1 < text.count ? text[end + 1] : nil) ? result(start + 1, end, end + 1) : nil
    }

    /// Whether some words would be read as having a formula in them.
    static func isAny(in text: [Character]) -> Bool { text.contains("$") && text.indices.contains { text[$0] == "$" && found(in: text, at: $0) != nil } }

    /// As plainly as will be read back as the same thing. What it is beside can stand in the way of dollar signs alone.
    static func markdown(_ source: String, before: Character?, after: Character?) -> String {
        let isPlain = !source.hasPrefix("`") && isLikely(source, before: before, after: after)
        return isPlain || source.contains("`") ? "$\(source)$" : "$`\(source)`$"
    }

    /// A table in Markdown is cut at every bar, so formulas in one have to do without.
    static func withoutBars(_ text: RichText) -> RichText {
        guard text.runs.contains(where: { $0.equations != nil && $0.text.contains("|") }) else { return text }
        return RichText(text.runs.map { run in
            var run = run
            if run.equations != nil { run.text = run.text.replacingOccurrences(of: "\\|", with: "\\Vert ").replacingOccurrences(of: "|", with: "\\vert ") }
            return run
        })
    }

    private static let longest = 2000

    /// Whether what's between two dollar signs is a formula. If in doubt it isn't: a price made into one is worse than a
    /// formula someone has to choose from the menu.
    public static func isLikely(_ source: String, before: Character?, after: Character?) -> Bool {
        guard let first = source.first, let last = source.last, !first.isWhitespace, !last.isWhitespace, source.count < longest, !source.contains(where: \.isNewline) else { return false }
        // US$5, and $5-$10.
        if let before, before.isLetter || before.isNumber || before == "$" || before == "\\" { return false }
        if let after, after.isLetter || after.isNumber || after == "$" { return false }
        // Ranges and lists of prices, and paths such as $HOME/$USER.
        if "+-–—*/,;:.<=&(~".contains(last), !source.hasSuffix("\\,"), !source.hasSuffix("\\;"), !source.hasSuffix("\\:") { return false }
        let equation = Equation(source), hasCommand = source.contains("\\")
        guard equation.content != nil || hasCommand else { return false }
        if hasCommand { return true }
        // Two words in a row, or a name such as $USER$.
        if source.firstMatch(of: /[A-Za-z]{2,}[,.]?\s+[A-Za-z]{2,}/) != nil || source.wholeMatch(of: /[A-Za-z_]{4,}/) != nil { return false }
        guard first.isNumber || first == "." || first == "-" && source.dropFirst().first?.isNumber == true else { return true }
        return source.contains { "^_=+<>{}".contains($0) } || source.wholeMatch(of: /-?\d+[A-Za-z]/) != nil
    }
}
