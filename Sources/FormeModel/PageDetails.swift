import Foundation

/// What a web page says about itself, for a card that links to it. Everything in it is plain text, whatever the page put there.
public struct PageDetails: Hashable, Sendable {
    public var title = ""
    public var description = ""
    public var site = ""
    /// Where its picture is.
    public var picture: URL?

    public init() {}

    /// Reads the head of a page and goes no further. It makes do with a page that was cut short.
    public init(html: String, at url: URL) {
        var facts: [String: String] = [:], heading = ""
        var rest = Substring(html)
        scan: while let start = rest.firstIndex(of: "<") {
            rest = rest[start...]
            if rest.hasPrefix("<!--") {
                guard let end = rest.range(of: "-->") else { break }
                rest = rest[end.upperBound...]
                continue
            }
            guard let next = rest.dropFirst().first, next.isLetter || "/!?".contains(next) else { rest = rest.dropFirst(); continue }
            // If this one never ends then neither does any after it, and looking would take for ever.
            guard let (tag, after) = HTML.tag(rest) else { break }
            rest = after
            switch tag.name {
            case "body": break scan
            case "head" where tag.closes: break scan
            case "script", "style", "noscript", "template", "svg":
                guard !tag.closes, !tag.closesItself else { continue }
                guard let end = rest.range(of: "</\(tag.name)", options: .caseInsensitive) else { break scan }
                rest = rest[end.lowerBound...]
            case "title" where !tag.closes && heading.isEmpty:
                let end = rest.range(of: "</title", options: .caseInsensitive)?.lowerBound ?? rest.endIndex
                heading = HTML.unescaped(String(rest[..<end].prefix(2000)))
                rest = rest[end...]
            case "meta":
                guard let name = (tag.attributes["property"] ?? tag.attributes["name"])?.lowercased(), let content = tag.attributes["content"], !content.isEmpty, facts[name] == nil else { continue }
                facts[name] = content
            case "link": if tag.attributes["rel"]?.lowercased() == "image_src" { facts["image_src"] = tag.attributes["href"] }
            default: break
            }
        }
        func first(_ names: String...) -> String { names.lazy.compactMap { facts[$0] }.first ?? "" }
        let named = first("og:title", "twitter:title")
        title = Self.plain(named.isEmpty ? heading : named, 300)
        description = Self.plain(first("og:description", "description", "twitter:description"), 500)
        site = Self.plain(first("og:site_name", "application-name"), 100)
        let source = first("og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src", "image_src").trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty, let found = URL(string: source, relativeTo: url)?.absoluteURL, ["http", "https"].contains(found.scheme?.lowercased()) { picture = found }
    }

    /// On one line, without the characters that hide words or turn them round.
    static func plain(_ text: String, _ longest: Int) -> String {
        let shown = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: " "
            // Joins emoji and some scripts' letters.
            case .format: scalar.value == 0x200D || scalar.value == 0x200C ? scalar : " "
            default: scalar
            }
        }))
        let words = shown.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count > longest ? words.prefix(longest).trimmingCharacters(in: .whitespaces) + "…" : words
    }
}
