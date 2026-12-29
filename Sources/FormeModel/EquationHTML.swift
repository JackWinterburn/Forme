import Foundation

extension HTML {
    /// A formula in a web page. The source is what's wanted, which most that write MathML keep inside it, and KaTeX, MathJax
    /// and Pandoc each in a way of their own.
    struct Formula {
        /// Nil for one that says again what another has said, which is only passed over.
        var source: String?
        var isBlock = false
        var props: [String: JSONValue] = [:]
        /// What comes after it.
        var rest: Substring

        /// `rest` is what follows the opening tag. Nil if it isn't a formula, or doesn't say what its source was.
        init?(_ tag: Tag, _ rest: Substring) {
            let classes = Set((tag.attributes["class"] ?? "").split(separator: " ").map(String.init))
            if tag.name == "math" {
                guard let end = rest.range(of: "</math>", options: .caseInsensitive) else { return nil }
                let inside = rest[..<end.lowerBound]
                guard let source = Self.annotation(inside) ?? tag.attributes["alttext"], !source.isEmpty else { return nil }
                (self.source, self.rest, isBlock) = (Self.bare(source), rest[end.upperBound...], tag.attributes["display"] == "block")
            } else if classes.contains("katex-html") || classes.contains("mjx-chtml") {
                self.rest = Self.after(tag.name, rest).rest
            } else if classes.contains("math"), tag.name == "span" || tag.name == "div" {
                let (inside, after) = Self.after(tag.name, rest)
                guard !inside.contains("<") else { return nil }
                source = Self.bare(HTML.unescaped(String(inside)))
                (self.rest, isBlock) = (after, tag.name == "div" || classes.contains("display"))
            } else {
                return nil
            }
            if source?.allSatisfy(\.isWhitespace) == true { return nil }
            if isBlock, let css = tag.attributes["style"] {
                let (color, background) = CSSColor.read(css)
                if let color { props["color"] = .string(color.rawValue) }
                if let background { props["background"] = .string(background.rawValue) }
            }
        }

        private static func annotation(_ text: Substring) -> String? {
            guard let name = text.range(of: "application/x-tex", options: .caseInsensitive), let start = text[name.upperBound...].firstIndex(of: ">"),
                  let end = text[start...].range(of: "</annotation", options: .caseInsensitive) else { return nil }
            return HTML.unescaped(String(text[text.index(after: start)..<end.lowerBound]))
        }

        private static func bare(_ source: String) -> String {
            var text = source.trimmingCharacters(in: .whitespacesAndNewlines)
            for (open, close) in [("\\(", "\\)"), ("\\[", "\\]"), ("$$", "$$"), ("$", "$")] where text.hasPrefix(open) && text.hasSuffix(close) && text.count > open.count + close.count {
                text = String(text.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            // Wikipedia wraps all of its own in this.
            if text.hasPrefix("{\\displaystyle "), text.hasSuffix("}") { text = String(text.dropFirst(15).dropLast()).trimmingCharacters(in: .whitespaces) }
            return text
        }

        /// What's inside an element, minding others of the same name in it, and what's after.
        private static func after(_ name: String, _ text: Substring) -> (inside: Substring, rest: Substring) {
            var rest = text, open = 1
            while let start = rest.firstIndex(of: "<") {
                guard let (tag, after) = HTML.tag(rest[start...]) else { rest = rest[rest.index(after: start)...]; continue }
                if tag.name == name { open += tag.closes ? -1 : tag.closesItself ? 0 : 1 }
                if open == 0 { return (text[..<start], after) }
                rest = after
            }
            return (text, "")
        }
    }
}
