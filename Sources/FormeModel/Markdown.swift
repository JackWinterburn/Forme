import Foundation

/// Blocks to and from Markdown, for pasting, export and other apps.
public enum Markdown {
    // MARK: Writing

    /// `image` gives the address to write for the source of an image or an attached file. A file without one is only named.
    public static func write(_ blocks: [Block], image: (String) -> String = { $0 }) -> String {
        var whole = ""
        var previous: Block?
        var numbers: [Int: Int] = [:]
        /// How far in the toggle is that what follows belongs to.
        var toggle: Int?
        func inToggle(_ text: String, _ indent: Int) -> String { text.components(separatedBy: "\n").map { $0.isEmpty ? "" : String(repeating: "    ", count: indent) + $0 }.joined(separator: "\n") }
        for block in BlockTree.nest(blocks.writingOutContents().blocks) {
            if let indent = toggle, block.indent <= indent { toggle = nil }
            if block.kind.isContainer {
                // One part after another, each with lists of its own.
                let parts = (block.kind == .tabs ? [block.writtenOut] : block.parts.map { block.contents(of: $0.id) }).map { write($0, image: image) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
                guard !parts.isEmpty else { continue }
                whole += (previous == nil ? "" : "\n\n") + (toggle == nil ? parts : inToggle(parts, block.indent))
                (previous, numbers) = (Block(), [:])
                continue
            }
            numbers = numbers.filter { $0.key < block.indent || ($0.key == block.indent && block.kind == .numbered) }
            if let previous { whole += previous.kind.isItem && block.kind.isItem ? "\n" : "\n\n" }
            let pad = block.kind.isItem ? String(repeating: "    ", count: block.indent) : ""
            var result = ""
            let text = inline(block.text)
            func lines(_ prefix: String) -> String { text.components(separatedBy: "\n").map { prefix + $0 }.joined(separator: "\n") }
            let hung = text.replacingOccurrences(of: "\n", with: "\\\n" + pad + "    ")
            switch block.kind {
            case .heading1: result += "# " + text.replacingOccurrences(of: "\n", with: " ")
            case .heading2: result += "## " + text.replacingOccurrences(of: "\n", with: " ")
            case .heading3: result += "### " + text.replacingOccurrences(of: "\n", with: " ")
            case .heading4: result += "#### " + text.replacingOccurrences(of: "\n", with: " ")
            case .bullet: result += pad + "- " + hung
            case .toggle:
                result += pad + "- " + hung
                if toggle == nil { toggle = block.indent }
            case .todo: result += pad + (block.isDone ? "- [x] " : "- [ ] ") + hung
            case .numbered:
                numbers[block.indent, default: 0] += 1
                result += pad + "\(numbers[block.indent]!). " + hung
            case .quote: result += lines("> ")
            case .callout: result += "> [!NOTE]\n" + lines("> ")
            case .code:
                let code = block.text.plain
                let fence = code.contains("```") ? "````" : "```"
                result += fence + (block.language ?? "") + "\n" + code + "\n" + fence
            case .divider: result += "---"
            case .equation: result += "$$\n" + block.text.plain.split(whereSeparator: \.isNewline).joined(separator: "\n") + "\n$$"
            case .image: result += "![\(block.text.plain)](\(image(block.source ?? ""))\(title(block.caption)))"
            case .table: result += table(BlockTable(block))
            case .bookmark:
                let about = block.bookmark?.description ?? ""
                result += inline(block.link(to: linkable(block.bookmark?.address ?? ""))) + (about.isEmpty ? "" : "\\\n" + escaped(about))
            case .file: result += inline(block.link(to: linkable(image(block.source ?? ""))))
            default: result += startsLikeMarkup(text) ? "\\" + text.replacingOccurrences(of: "\n", with: "\\\n") : text.replacingOccurrences(of: "\n", with: "\\\n")
            }
            // Anything else in a toggle has to line up with its words, or it isn't part of it.
            if toggle != nil, !block.kind.isItem { result = inToggle(result, block.indent) }
            whole += result
            previous = block
        }
        return whole
    }

    /// An address without what would end a link early.
    private static func linkable(_ address: String) -> String {
        [(" ", "%20"), ("(", "%28"), (")", "%29"), ("<", "%3C"), (">", "%3E")].reduce(address) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// A caption goes where Markdown has an image's title, so it comes back as one.
    private static func title(_ caption: RichText?) -> String {
        guard let caption, !caption.isEmpty else { return "" }
        return " \"\(inline(caption).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    /// The first row has to be the header, whether or not it looks like one.
    private static func table(_ table: BlockTable) -> String {
        func row(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        var lines = table.rows.map { row($0.map { inline(InlineEquation.withoutBars($0)).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>") }) }
        lines.insert(row(Array(repeating: "---", count: table.columnCount)), at: 1)
        return lines.joined(separator: "\n")
    }

    /// The cells of a line, cut at each bar that isn't escaped or inside code.
    private static func cells(_ line: String) -> [String] {
        var cells = [""], inCode = false, escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                // Only the bar's own escape belongs to the table. The rest are the words'.
                cells[cells.count - 1] += character == "|" ? "|" : "\\" + String(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|", !inCode {
                cells.append("")
            } else {
                if character == "`" { inCode.toggle() }
                cells[cells.count - 1].append(character)
            }
        }
        if escaped { cells[cells.count - 1] += "\\" }
        if cells.count > 1, cells[0].allSatisfy(\.isWhitespace) { cells.removeFirst() }
        if cells.count > 1, cells[cells.count - 1].allSatisfy(\.isWhitespace) { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Plain words that would be read back as a heading or a list.
    private static func startsLikeMarkup(_ text: String) -> Bool {
        text.firstMatch(of: /^(#{1,6} |[-+] |>|---$|\$\$)/) != nil
    }

    private static func delimiters(_ style: TextStyle) -> (String, String) {
        switch style {
        case .bold: ("**", "**")
        case .italic: ("*", "*")
        case .strikethrough: ("~~", "~~")
        case .highlight: ("==", "==")
        case .underline: ("<u>", "</u>")
        default: ("", "")
        }
    }

    /// Each line is written on its own, because styles can't cross a line break in Markdown.
    /// It has no colours, so they're left out.
    static func inline(_ text: RichText) -> String { text.withoutColors.lines.map(line).joined(separator: "\n") }

    private static func line(_ text: RichText) -> String {
        var result = ""
        var open: [TextStyle] = []
        var link: String?
        let hasFormulas = text.runs.contains { $0.equations != nil }, escapesDollars = hasFormulas || InlineEquation.isAny(in: Array(text.plain))
        func close(until keep: (TextStyle) -> Bool) {
            while let index = open.firstIndex(where: { !keep($0) }), index < open.count { result += delimiters(open.removeLast()).1 }
        }
        for (index, run) in text.runs.enumerated() {
            // Markers have to touch the words, so spaces at the edges go outside them.
            let body = run.text
            let lead = String(body.prefix(while: \.isWhitespace))
            let words = String(body.dropFirst(lead.count).reversed().drop(while: \.isWhitespace).reversed())
            let tail = String(body.dropFirst(lead.count + words.count))
            guard !words.isEmpty else {
                close { run.styles.contains($0) }
                result += body
                continue
            }
            close { run.styles.contains($0) && link == run.link }
            if link != run.link {
                if let link { result += "](\(link))" }
                link = nil
            }
            result += lead
            if link == nil, let target = run.link {
                result += "["
                link = target
            }
            for style in TextStyle.all where style != .code && run.styles.contains(style) && !open.contains(style) {
                result += delimiters(style).0
                open.append(style)
            }
            if let sources = run.equations {
                let next = index + 1 < text.runs.count ? text.runs[index + 1].text.first : nil
                for (place, source) in sources.enumerated() { result += InlineEquation.markdown(source, before: result.last, after: place + 1 < sources.count ? "$" : next) }
            } else if run.styles.contains(.code) {
                let fence = words.contains("`") ? "``" : "`"
                result += fence + words + fence
            } else {
                result += escapesDollars ? escaped(words).replacingOccurrences(of: "$", with: "\\$") : escaped(words)
            }
            // The next run opens what it needs again.
            if !tail.isEmpty {
                close { _ in false }
                if let target = link { result += "](\(target))"; link = nil }
                result += tail
            }
        }
        close { _ in false }
        if let link { result += "](\(link))" }
        return result
    }

    private static func escaped(_ text: String) -> String {
        var result = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            let next = characters.indices.contains(index + 1) ? characters[index + 1] : nil
            switch character {
            case "\\", "*", "`", "[", "]": result += "\\"
            case "_" where index == 0 || next == nil || !characters[index - 1].isLetterOrNumber || !next!.isLetterOrNumber: result += "\\"
            case "~" where next == "~", "=" where next == "=", "<" where next?.isLetter == true || next == "/": result += "\\"
            default: break
            }
            result.append(character)
        }
        return result
    }

    // MARK: Reading

    public static func read(_ markdown: String) -> [Block] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var index = 0
        /// How far each level of the list so far was indented, because people use two spaces, four or a tab.
        var levels: [Int] = []
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            defer { index += 1 }
            guard !trimmed.isEmpty else { continue }

            if let fence = trimmed.prefixMatch(of: /(`{3,}|~{3,})[^`]*$/) {
                let marker = String(fence.1), indent = line.prefix(while: \.isWhitespace).count
                var code: [String] = []
                index += 1
                while index < lines.count, !(lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(marker)) {
                    // Within a list, it's as far in as the list.
                    code.append(String(lines[index].dropFirst(min(indent, lines[index].prefix(while: \.isWhitespace).count))))
                    index += 1
                }
                var block = Block(.code, RichText(code.joined(separator: "\n")))
                block.language = String(trimmed.dropFirst(marker.count))
                blocks.append(block)
                levels = []
                continue
            }
            if let source = equation(trimmed, lines, &index) {
                blocks.append(.equation(source))
                levels = []
                continue
            }
            if trimmed.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil {
                blocks.append(Block(.divider))
                levels = []
                continue
            }
            if let heading = trimmed.wholeMatch(of: /(#{1,6})\s+(.*?)(\s+#+)?/) {
                let kind = [BlockKind.heading1, .heading2, .heading3, .heading4][min(heading.1.count, 4) - 1]
                blocks.append(Block(kind, parse(String(heading.2))))
                levels = []
                continue
            }
            if trimmed.hasPrefix(">") {
                var quoted: [String] = []
                while index < lines.count {
                    let line = lines[index].trimmingCharacters(in: .whitespaces)
                    guard line.hasPrefix(">") else { break }
                    quoted.append(String(line.dropFirst().drop { $0 == " " }))
                    index += 1
                }
                index -= 1
                let isCallout = quoted.first?.wholeMatch(of: /\[!\w+\].*/) != nil
                if isCallout { quoted.removeFirst() }
                blocks.append(Block(isCallout ? .callout : .quote, .joined(quoted.map(parse))))
                levels = []
                continue
            }
            if let image = trimmed.wholeMatch(of: /!\[([^\]]*)\]\((\S+?)(?:\s+"((?:[^"\\]|\\.)*)")?\)/) {
                var block = Block(.image, RichText(String(image.1)), props: ["source": .string(String(image.2))])
                if let title = image.3, !title.isEmpty { block.caption = parse(String(title)) }
                blocks.append(block)
                levels = []
                continue
            }
            if trimmed.contains("|"), index + 1 < lines.count, lines[index + 1].contains("-"),
               lines[index + 1].wholeMatch(of: /\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*/) != nil, cells(lines[index + 1]).count == cells(trimmed).count {
                var rows = [cells(trimmed)]
                index += 2
                while index < lines.count, lines[index].contains("|") {
                    rows.append(Array(cells(lines[index]).prefix(rows[0].count)))
                    index += 1
                }
                index -= 1
                let breaks = try! Regex("<br ?/?>").ignoresCase()
                blocks.append(.table(BlockTable(rows.map { $0.map { .joined($0.split(separator: breaks, omittingEmptySubsequences: false).map { parse(String($0)) }) } })))
                levels = []
                continue
            }
            if let (kind, done, rest) = listItem(trimmed) {
                let width = line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                while let last = levels.last, last > width { levels.removeLast() }
                if levels.last != width { levels.append(width) }
                var block = Block(kind, indent: min(levels.count - 1, Block.maxIndent))
                if done { block.isDone = true }
                block.text = continued(rest, lines, &index)
                blocks.append(block)
                continue
            }
            levels = []
            blocks.append(Block(.paragraph, continued(trimmed, lines, &index)))
        }
        return blocks
    }

    /// A formula on lines of its own, between $$ and $$ or \[ and \]. Without the second it's only words.
    private static func equation(_ first: String, _ lines: [String], _ index: inout Int) -> String? {
        if first.hasPrefix("$$") {
            let rest = first.dropFirst(2)
            if rest.first == "$" { return nil }
            if let end = rest.range(of: "$$") {
                let source = rest[..<end.lowerBound].trimmingCharacters(in: .whitespaces)
                return end.upperBound == rest.endIndex && !source.isEmpty ? source : nil
            }
        } else if first != "\\[" { return nil }
        let close = first.hasPrefix("$$") ? "$$" : "\\]"
        var parts = [String(first.dropFirst(2))]
        for next in lines.indices.dropFirst(index + 1).prefix(400) {
            let line = lines[next].trimmingCharacters(in: .whitespaces)
            // A blank line inside \[ means it was a bracket that had been escaped.
            if line.isEmpty, close != "$$" { return nil }
            guard line.hasSuffix(close) else { parts.append(line); continue }
            parts.append(String(line.dropLast(2)))
            let source = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
            guard !source.contains("$$") else { return nil }
            index = next
            return source
        }
        return nil
    }

    /// A backslash at the end of a line carries the block on to the next.
    private static func continued(_ first: String, _ lines: [String], _ index: inout Int) -> RichText {
        var parts: [RichText] = []
        var line = first
        while line.hasSuffix("\\"), !line.hasSuffix("\\\\"), index + 1 < lines.count {
            parts.append(parse(String(line.dropLast())))
            index += 1
            line = lines[index].trimmingCharacters(in: .whitespaces)
        }
        parts.append(parse(line))
        return .joined(parts)
    }

    private static func listItem(_ line: String) -> (kind: BlockKind, done: Bool, text: String)? {
        if let match = line.wholeMatch(of: /(?:[-*+]\s+)?\[([ xX]?)\](?:\s+(.*))?/) { return (.todo, match.1.lowercased() == "x", String(match.2 ?? "")) }
        if let match = line.wholeMatch(of: /[-*+•](?:\s+(.*))?/) { return (.bullet, false, String(match.1 ?? "")) }
        if let match = line.wholeMatch(of: /\d{1,3}[.)]\s+(.*)/) { return (.numbered, false, String(match.1)) }
        return nil
    }

    /// Styles and links within a line.
    public static func parse(_ text: String) -> RichText {
        var result = RichText()
        parse(Array(text), [], nil, into: &result)
        return result
    }

    private static let markers: [(open: [Character], close: [Character], style: TextStyle)] = [
        (["*", "*"], ["*", "*"], .bold), (["_", "_"], ["_", "_"], .bold), (["~", "~"], ["~", "~"], .strikethrough),
        (["=", "="], ["=", "="], .highlight), (Array("<u>"), Array("</u>"), .underline), (["*"], ["*"], .italic), (["_"], ["_"], .italic),
    ]

    private static func parse(_ text: [Character], _ styles: Set<TextStyle>, _ link: String?, into result: inout RichText) {
        var plain = ""
        func flush() {
            result.append(.init(plain, styles, link: link))
            plain = ""
        }
        var index = 0
        scan: while index < text.count {
            let character = text[index]
            if character == "$" || character == "\\", !styles.contains(.equation), let formula = InlineEquation.found(in: text, at: index) {
                flush()
                result.append(.equation(formula.source, styles, link: link))
                index = formula.end
                continue
            }
            if character == "\\", index + 1 < text.count, text[index + 1].isASCII, text[index + 1].isPunctuation || text[index + 1].isSymbol {
                plain.append(text[index + 1])
                index += 2
                continue
            }
            if character == "`" {
                let count = text[index...].prefix { $0 == "`" }.count
                let fence = [Character](repeating: "`", count: count)
                if let end = find(fence, in: text, from: index + count), end > index + count {
                    flush()
                    result.append(.init(String(text[(index + count)..<end]), styles.union([.code]), link: link))
                    index = end + count
                    continue
                }
            }
            if character == "[", link == nil, let middle = find(["]", "("], in: text, from: index + 1, skipsEscapes: true),
               let end = text[middle...].firstIndex(of: ")"), end > middle + 2 {
                flush()
                let target = String(text[(middle + 2)..<end]).split(separator: " ").first.map(String.init) ?? ""
                parse(Array(text[(index + 1)..<middle]), styles, target, into: &result)
                index = end + 1
                continue
            }
            for marker in markers where text[index...].starts(with: marker.open) && !styles.contains(marker.style) {
                let start = index + marker.open.count
                guard start < text.count, !text[start].isWhitespace else { continue }
                if marker.open[0] == "_", index > 0, text[index - 1].isLetterOrNumber { continue }
                guard let end = closing(marker.close, in: text, from: start) else { continue }
                flush()
                parse(Array(text[start..<end]), styles.union([marker.style]), link, into: &result)
                index = end + marker.close.count
                continue scan
            }
            plain.append(character)
            index += 1
        }
        flush()
    }

    private static func find(_ needle: [Character], in text: [Character], from start: Int, skipsEscapes: Bool = false) -> Int? {
        var index = start
        while index + needle.count <= text.count {
            if skipsEscapes, text[index] == "\\" { index += 2; continue }
            if text[index...].starts(with: needle) { return index }
            index += 1
        }
        return nil
    }

    /// Where a style ends: right after a word, and not in the middle of a longer marker.
    private static func closing(_ marker: [Character], in text: [Character], from start: Int) -> Int? {
        var index = start
        while index + marker.count <= text.count {
            if text[index] == "$" || text[index] == "\\", let formula = InlineEquation.found(in: text, at: index) { index = formula.end; continue }
            if text[index] == "\\" { index += 2; continue }
            if text[index] == "`", let end = find(["`"], in: text, from: index + 1) { index = end + 1; continue }
            guard text[index...].starts(with: marker) else { index += 1; continue }
            let after = index + marker.count
            if marker.count == 1, after < text.count, text[after] == marker[0] {
                // A pair inside a single, such as the bold in *a **b** c*.
                index += text[index...].prefix { $0 == marker[0] }.count
                continue
            }
            if marker.count == 2, after < text.count, text[after] == marker[0] { index += 1; continue }
            let wordGoesOn = marker[0] == "_" && after < text.count && text[after].isLetterOrNumber
            if index > start, !text[index - 1].isWhitespace, !wordGoesOn { return index }
            index += marker.count
        }
        return nil
    }
}

private extension BlockKind {
    var isItem: Bool { isList || self == .toggle }
}

private extension Character {
    var isLetterOrNumber: Bool { isLetter || isNumber }
}
