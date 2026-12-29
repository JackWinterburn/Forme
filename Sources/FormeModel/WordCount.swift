import Foundation

/// How much has been written. It reads every word, so ask when someone wants to know and not as they type.
public struct WordCount: Hashable, Sendable {
    public private(set) var words: Int
    /// As people see them, spaces included.
    public private(set) var characters = 0

    public init(_ texts: [String]) {
        var words = 0
        for text in texts {
            characters += text.count
            var end: String.Index?
            // The system knows where words end in languages that don't put spaces between them.
            text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
                // “Well-known” is one word.
                let isJoined = end.map { ["-", "\u{2010}", "\u{2011}"].contains(text[$0..<range.lowerBound]) } ?? false
                if !isJoined { words += 1 }
                end = range.upperBound
            }
        }
        self.words = words
    }

    /// Everything written in some blocks, tables and descriptions of images included. What a template button would add isn't
    /// there yet.
    public init(_ blocks: [Block]) { self.init(blocks.flatMap { $0.kind == .template ? [$0.text] : $0.texts }.map(\.plain)) }

    /// Roughly how long it takes to read, at an ordinary pace.
    public var minutes: Int { words == 0 ? 0 : max(Int((Double(words) / 230).rounded()), 1) }
}
