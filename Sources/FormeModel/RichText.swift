import Foundation

public struct TextStyle: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let bold = TextStyle(rawValue: "bold")
    public static let italic = TextStyle(rawValue: "italic")
    public static let underline = TextStyle(rawValue: "underline")
    public static let strikethrough = TextStyle(rawValue: "strikethrough")
    public static let highlight = TextStyle(rawValue: "highlight")
    public static let code = TextStyle(rawValue: "code")

    /// Outermost first, when styles have to be written one inside another.
    public static let all: [TextStyle] = [.highlight, .bold, .italic, .underline, .strikethrough, .code]
}

/// Words and how they look, as a list of runs that each look the same throughout.
public struct RichText: Hashable, Sendable, ExpressibleByStringLiteral {
    public struct Run: Hashable, Sendable {
        public var text: String
        public var styles: Set<TextStyle>
        public var link: String?

        public init(_ text: String, _ styles: Set<TextStyle> = [], link: String? = nil) {
            self.text = text
            self.styles = styles
            self.link = link
        }
    }

    /// Never empty, and never two alike side by side.
    public private(set) var runs: [Run] = []

    public init() {}
    public init(_ text: String) { append(Run(text)) }
    public init(stringLiteral value: String) { self.init(value) }
    public init(_ runs: [Run]) { runs.forEach { append($0) } }

    public var plain: String { runs.map(\.text).joined() }
    public var isEmpty: Bool { runs.isEmpty }

    public mutating func append(_ run: Run) {
        guard !run.text.isEmpty else { return }
        if let last = runs.last, last.styles == run.styles, last.link == run.link {
            runs[runs.count - 1].text += run.text
        } else {
            runs.append(run)
        }
    }

    public mutating func append(_ other: RichText) { other.runs.forEach { append($0) } }

    /// The text without white space at either end.
    public var trimmed: RichText {
        var runs = runs
        while let first = runs.first {
            let text = String(first.text.drop(while: \.isWhitespace))
            if !text.isEmpty { runs[0].text = text; break }
            runs.removeFirst()
        }
        while let last = runs.last {
            let kept = last.text.reversed().drop(while: \.isWhitespace)
            if !kept.isEmpty { runs[runs.count - 1].text = String(kept.reversed()); break }
            runs.removeLast()
        }
        return RichText(runs)
    }

    /// The text cut at every "\n".
    public var lines: [RichText] {
        var result = [RichText()]
        for run in runs {
            for (index, part) in run.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index > 0 { result.append(RichText()) }
                result[result.count - 1].append(Run(String(part), run.styles, link: run.link))
            }
        }
        return result
    }

    public static func joined(_ lines: [RichText]) -> RichText {
        var result = RichText()
        for (index, line) in lines.enumerated() {
            if index > 0 { result.append(Run("\n")) }
            result.append(line)
        }
        return result
    }
}

extension RichText: Codable {
    private struct Stored: Codable {
        var text: String
        var styles: [TextStyle]?
        var link: String?
    }

    /// Plain text is stored as a plain string, which is most text.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let text = try? value.decode(String.self) {
            self.init(text)
        } else {
            self.init(try value.decode([Stored].self).map { Run($0.text, Set($0.styles ?? []), link: $0.link) })
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if runs.allSatisfy({ $0.styles.isEmpty && $0.link == nil }) {
            try container.encode(plain)
        } else {
            try container.encode(runs.map { run in
                Stored(text: run.text, styles: run.styles.isEmpty ? nil : run.styles.sorted { $0.rawValue < $1.rawValue }, link: run.link)
            })
        }
    }
}

// MARK: - Cutting and styling

/// Offsets count UTF-16 units, as text views do.
extension RichText {
    public var length: Int { runs.reduce(0) { $0 + $1.text.utf16.count } }

    public func slice(_ range: Range<Int>) -> RichText {
        var result = RichText()
        var start = 0
        for run in runs {
            let text = run.text as NSString
            let from = max(range.lowerBound - start, 0), to = min(range.upperBound - start, text.length)
            if from < to { result.append(Run(text.substring(with: NSRange(location: from, length: to - from)), run.styles, link: run.link)) }
            start += text.length
        }
        return result
    }

    public func prefix(_ offset: Int) -> RichText { slice(0..<max(offset, 0)) }
    public func suffix(from offset: Int) -> RichText { slice(min(offset, length)..<length) }

    public func replacing(_ range: Range<Int>, with other: RichText) -> RichText {
        var result = prefix(range.lowerBound)
        result.append(other)
        result.append(suffix(from: range.upperBound))
        return result
    }

    public func changing(_ range: Range<Int>, _ change: (inout Run) -> Void) -> RichText {
        replacing(range, with: RichText(slice(range).runs.map { run in
            var run = run
            change(&run)
            return run
        }))
    }

    /// Whether every character in the range has the style.
    public func has(_ style: TextStyle, in range: Range<Int>) -> Bool {
        let part = slice(range).runs
        return !part.isEmpty && part.allSatisfy { $0.styles.contains(style) }
    }
}
