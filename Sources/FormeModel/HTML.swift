import Foundation

/// Blocks to and from HTML, which is what browsers and word processors put on the clipboard.
///
/// Reading is a small, forgiving parser rather than WebKit's: it runs anywhere, takes no time to start and never fetches
/// anything from the network.
public enum HTML {
    // MARK: Writing

    /// `image` gives the address to write for the source of an image or an attached file, or nil to leave the picture out and only
    /// name the file, as when it's one only this app has.
    public static func write(_ blocks: [Block], image: (String) -> String? = { isSafe($0) ? $0 : nil }) -> String {
        let (blocks, anchors) = blocks.writingOutContents()
        return write(blocks, anchors, image)
    }

    private static func write(_ blocks: [Block], _ anchors: [UUID: String], _ image: (String) -> String?) -> String {
        var result = ""
        var open: [String] = []
        /// The toggles being written: how far in they are, and the lists around them. What's in one is counted from there.
        var toggles: [(indent: Int, lists: [String])] = []
        for var block in BlockTree.nest(blocks) {
            while let last = toggles.last, block.indent <= last.indent {
                while let tag = open.popLast() { result += "</\(tag)>" }
                result += "</details>"
                open = toggles.removeLast().lists
            }
            let indent = block.indent
            if let last = toggles.last { block.indent -= last.indent + 1 }
            if block.kind == .toggle {
                while open.count > block.indent { result += "</\(open.removeLast())>" }
                result += "<details open><summary\(style(block))>\(inline(block.text))</summary>"
                toggles.append((indent, open))
                open = []
                continue
            }
            if block.kind.isList {
                let tag = block.kind == .numbered ? "ol" : "ul"
                while open.count > block.indent + 1 { result += "</\(open.removeLast())>" }
                if open.count == block.indent + 1, open.last != tag { result += "</\(open.removeLast())>" }
                while open.count < block.indent + 1 {
                    result += "<\(tag)>"
                    open.append(tag)
                }
                let box = block.kind == .todo ? "<input type=\"checkbox\"\(block.isDone ? " checked" : "")> " : ""
                result += "<li\(style(block))>\(box)\(inline(block.text))</li>"
                continue
            }
            while let tag = open.popLast() { result += "</\(tag)>" }
            let text = inline(block.text), style = style(block), start = result.endIndex
            // Into the tag about to be written, whatever its level.
            defer { if let anchor = anchors[block.id], let end = result[start...].firstIndex(of: ">") { result.insert(contentsOf: " id=\"\(escaped(anchor))\"", at: end) } }
            switch block.kind {
            case .heading1: result += "<h1\(style)>\(text)</h1>"
            case .heading2: result += "<h2\(style)>\(text)</h2>"
            case .heading3: result += "<h3\(style)>\(text)</h3>"
            case .heading4: result += "<h4\(style)>\(text)</h4>"
            case .quote: result += "<blockquote\(style)>\(text)</blockquote>"
            case .callout: result += "<aside\(block.icon.stored.map { " data-icon=\"\(escaped($0))\"" } ?? "")\(style)>\(text)</aside>"
            case .code: result += "<pre\(style)><code\(block.language.map { " class=\"language-\(escaped($0))\"" } ?? "")>\(escaped(block.text.plain))</code></pre>"
            case .divider: result += "<hr>"
            case .equation: result += Equation(block.text.plain).mathML(isBlock: true, style: style) ?? "<div class=\"math\"\(style)>\(escaped(block.text.plain))</div>"
            case .image: result += figure(block, source: block.source.flatMap(image), inline: inline)
            case .table: result += table(BlockTable(block), inline: inline)
            case .bookmark: result += "<p\(style)>\(inline(block.link(to: block.bookmark?.url?.absoluteString ?? "")))</p>"
            case .file: result += "<p\(style)>\(inline(block.link(to: block.source.flatMap(image) ?? "")))</p>"
            case .columns:
                result += "<div style=\"display:flex;gap:24px\">" + zip(block.parts, block.columnWidths).map { part, width in
                    "<div style=\"flex:\((width * 100).rounded() / 100) 1 0;min-width:0\">\(write(block.contents(of: part.id), anchors, image))</div>"
                }.joined() + "</div>"
            case _ where block.kind.isContainer: result += block.parts.map { write(block.contents(of: $0.id), anchors, image) }.joined()
            default: result += "<p\(style)>\(text)</p>"
            }
        }
        while let tag = open.popLast() { result += "</\(tag)>" }
        for toggle in toggles.reversed() { result += "</details>" + toggle.lists.reversed().map { "</\($0)>" }.joined() }
        return result
    }

    private static let tags: [(TextStyle, String)] = [(.highlight, "mark"), (.bold, "strong"), (.italic, "em"), (.underline, "u"), (.strikethrough, "s"), (.code, "code")]

    private static func style(_ block: Block) -> String { CSSColor.write([.text(block.color), .background(block.background)]) }

    private static func inline(_ text: RichText) -> String {
        text.runs.map { run in
            var html = run.equations?.map { Equation($0).mathML(isBlock: false) ?? "<span class=\"math\">\(escaped($0))</span>" }.joined() ?? escaped(run.text).replacingOccurrences(of: "\n", with: "<br>")
            for (style, tag) in tags.reversed() where run.styles.contains(style) { html = "<\(tag)>\(html)</\(tag)>" }
            let style = CSSColor.write([.text(run.styles.color), .background(run.styles.background)])
            if let date = run.styles.date { html = "<time datetime=\"\(date.stored)\">\(html)</time>" }
            if !style.isEmpty { html = "<span\(style)>\(html)</span>" }
            if let link = run.link { html = "<a href=\"\(escaped(link))\">\(html)</a>" }
            return html
        }.joined()
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: Reading

    public static func read(_ html: String) -> [Block] {
        var reader = Reader()
        reader.read(html)
        return reader.blocks
    }

    private struct Element {
        var name: String
        var styles: Set<TextStyle> = []
        /// Google Docs wraps everything in a bold tag that says it isn't bold.
        var removes: Set<TextStyle> = []
        var link: String?
        /// The colours of a whole block, and a callout's icon.
        var props: [String: JSONValue] = [:]
        /// For a toggle, how far in it is, once it has been read.
        var toggle: Int?
    }

    private struct Reader {
        var blocks: [Block] = []
        private var stack: [Element] = []
        private var text = RichText()
        /// The kind of the block being read, if something said.
        private var kind: BlockKind?
        private var done = false
        private var pendingSpace = false
        /// The table being read. One inside another is just part of the cell it's in.
        private var table: TableReader?

        private static let blockTags: Set<String> = [
            "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote", "aside", "pre", "hr", "table", "tr", "section",
            "article", "header", "footer", "main", "nav", "figure", "figcaption", "body", "dl", "dt", "dd", "details", "summary",
        ]
        /// Those whose colours are the block's, and not only the words'.
        private static let colored: Set<String> = ["p", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "aside", "pre", "summary"]
        private static let voidTags: Set<String> = ["br", "hr", "img", "input", "meta", "link", "col", "wbr", "source", "area", "base", "embed"]
        private static let skipped: Set<String> = ["script", "style", "head", "title", "svg", "noscript", "template"]

        private func isInside(_ names: String...) -> Bool { stack.contains { names.contains($0.name) } }
        /// Within the toggle being read, if there is one.
        private var listDepth: Int { listDepth(at: stack.count) }
        private func listDepth(at index: Int) -> Int { stack[..<index].reversed().prefix { $0.name != "details" }.filter { $0.name == "ul" || $0.name == "ol" }.count }
        /// How far in the contents of the toggle being read are.
        private var base: Int { stack.last { $0.toggle != nil }?.toggle.map { $0 + 1 } ?? 0 }

        mutating func read(_ html: String) {
            var rest = Substring(html)
            while !rest.isEmpty {
                guard rest.first == "<" else {
                    let end = rest.firstIndex(of: "<") ?? rest.endIndex
                    add(HTML.unescaped(String(rest[..<end])))
                    rest = rest[end...]
                    continue
                }
                if rest.hasPrefix("<!--") {
                    rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""
                    continue
                }
                guard let (tag, after) = HTML.tag(rest) else {
                    add("<")
                    rest = rest.dropFirst()
                    continue
                }
                rest = after
                if tag.closes {
                    close(tag.name)
                } else if Self.skipped.contains(tag.name), !tag.closesItself {
                    rest = rest.range(of: "</\(tag.name)", options: .caseInsensitive).map { rest[$0.lowerBound...] } ?? ""
                } else if !tag.closesItself, !isInside("pre"), let formula = Formula(tag, rest) {
                    rest = formula.rest
                    add(formula)
                } else {
                    open(tag)
                }
            }
            finish()
            endTable()
        }

        private mutating func add(_ formula: Formula) {
            guard let source = formula.source else { return }
            guard formula.isBlock, column == nil, !isInside("summary") else {
                if pendingSpace, !text.isEmpty { text.append(.init(" ")) }
                pendingSpace = false
                return text.append(.equation(source, styles.withoutDate))
            }
            finish()
            startToggle()
            blocks.append(Block(.equation, RichText(source), indent: base, props: formula.props))
        }

        /// Those of everything it's inside.
        private var styles: Set<TextStyle> {
            var styles: Set<TextStyle> = []
            for element in stack {
                styles.subtract(element.removes)
                element.styles.forEach { styles.put($0) }
            }
            return styles
        }

        private mutating func open(_ tag: Tag) {
            let name = tag.name
            switch name {
            case "br":
                if isInside("pre") || !text.isEmpty { text.append(.init("\n")) }
                pendingSpace = false
                return
            case "hr":
                finish()
                startToggle()
                blocks.append(Block(.divider, indent: base))
                return
            case "input":
                if tag.attributes["type"]?.lowercased() == "checkbox" {
                    kind = .todo
                    done = tag.attributes["checked"] != nil
                }
                return
            case "table":
                finish()
                if table == nil { table = TableReader(depth: stack.count, attributes: tag.attributes) }
            case "tr" where isOwnTable:
                finish()
                table?.startRow()
            case "td" where isOwnTable, "th" where isOwnTable:
                finish()
                column = table?.startCell(name, tag.attributes)
            default: break
            }
            guard !Self.voidTags.contains(name) else { return }
            // Within a list item, quote or code, a paragraph is a new line only if there's already something there.
            if Self.blockTags.contains(name) { finish() }
            var element = Element(name: name)
            switch name {
            case "b", "strong": element.styles = [.bold]
            case "i", "em", "cite": element.styles = [.italic]
            case "u", "ins": element.styles = [.underline]
            case "s", "strike", "del": element.styles = [.strikethrough]
            case "mark": element.styles = [.highlight]
            case "code", "kbd", "samp", "tt": if !isInside("pre") { element.styles = [.code] }
            case "a": element.link = tag.attributes["href"].flatMap { HTML.isSafe($0) ? $0 : nil }
            case "h1": kind = .heading1
            case "h2": kind = .heading2
            case "h3": kind = .heading3
            case "h4", "h5", "h6": kind = .heading4
            case "pre": kind = .code
            case "blockquote": kind = .quote
            case "aside": kind = .callout
            case "summary": kind = .toggle
            case "time": if let date = tag.attributes["datetime"].flatMap(DateStamp.init) { element.styles = [.date(date)] }
            case "li":
                kind = stack.last { $0.name == "ul" || $0.name == "ol" }?.name == "ol" ? .numbered : .bullet
                switch tag.attributes["aria-checked"] ?? tag.attributes["data-checked"] {
                case "true": (kind, done) = (.todo, true)
                case "false": kind = .todo
                default: break
                }
            default: break
            }
            if name == "code" || name == "pre", let language = Self.language(tag) {
                // It's the block's, and that's what `pre` is.
                if name == "pre" { element.props["language"] = language } else if let index = stack.lastIndex(where: { $0.name == "pre" }) { stack[index].props["language"] = language }
            }
            if name == "aside", let icon = tag.attributes["data-icon"] { element.props["icon"] = .string(icon) }
            if let css = tag.attributes["style"]?.lowercased().replacingOccurrences(of: " ", with: "") {
                let (color, background) = CSSColor.read(css)
                if Self.colored.contains(name) {
                    if let color { element.props["color"] = .string(color.rawValue) }
                    if let background { element.props["background"] = .string(background.rawValue) }
                } else if !Self.blockTags.contains(name), name != "td", name != "th" {
                    // A cell's colours are the cell's, and not its words'.
                    if let color { element.styles.put(.color(color)) }
                    if let background { element.styles.put(.background(background)) }
                }
                if css.contains("font-weight:bold") || css.firstMatch(of: /font-weight:[6-9]00/) != nil { element.styles.insert(.bold) }
                if css.contains("font-weight:normal") || css.contains("font-weight:400") { element.removes.insert(.bold); element.styles.remove(.bold) }
                if css.contains("font-style:italic") { element.styles.insert(.italic) }
                if css.firstMatch(of: /text-decoration[a-z-]*:[^;]*underline/) != nil, name != "a", !isInside("a") { element.styles.insert(.underline) }
                if css.firstMatch(of: /text-decoration[a-z-]*:[^;]*line-through/) != nil { element.styles.insert(.strikethrough) }
            }
            stack.append(element)
        }

        private mutating func close(_ name: String) {
            guard let index = stack.lastIndex(where: { $0.name == name }) else { return }
            if Self.blockTags.contains(name) || name == "td" || name == "th" { finish() }
            if name == "summary" || name == "details" { startToggle() }
            stack.removeSubrange(index...)
            if name == "td" || name == "th", isOwnTable { column = nil }
            if name == "table", let table, stack.count <= table.depth { endTable() }
        }

        /// The language in a class such as `language-swift`.
        private static func language(_ tag: Tag) -> JSONValue? {
            guard let name = tag.attributes["class"]?.split(separator: " ").lazy.compactMap({ $0.wholeMatch(of: /lang(?:uage)?-(.+)/)?.1 }).first else { return nil }
            var block = Block(.code)
            block.language = String(name)
            return block.props["language"]
        }

        /// Adds the toggle that `details` stands for, if nothing in it has yet. It needn't have a summary, and that can be empty.
        private mutating func startToggle(_ words: RichText = RichText()) {
            guard column == nil, let index = stack.lastIndex(where: { $0.name == "details" }) else { return }
            if stack[index].toggle != nil {
                guard !words.isEmpty, let last = blocks.lastIndex(where: { $0.kind == .toggle }) else { return }
                return blocks[last].text = .joined([blocks[last].text, words])
            }
            var block = Block(.toggle, words, indent: min(base + listDepth(at: index), Block.maxIndent))
            for element in stack { block.props.merge(element.props.filter { $0.key != "icon" && $0.key != "language" }) { $1 } }
            stack[index].toggle = block.indent
            blocks.append(block)
        }

        /// Where the cell being read goes, or nil between cells.
        private var column: Int?
        private var isOwnTable: Bool { stack.filter { $0.name == "table" }.count == 1 }

        private mutating func endTable() {
            guard let table else { return }
            (self.table, column) = (nil, nil)
            let new = table.blocks
            guard !new.isEmpty else { return }
            startToggle()
            blocks += new.map { block in
                var block = block
                block.indent = base
                return block
            }
        }

        private mutating func add(_ string: String) {
            let link = stack.last { $0.link != nil }?.link, styles = styles
            if isInside("pre") {
                text.append(.init(string))
                return
            }
            // White space in HTML only separates words.
            var body = ""
            for character in string {
                if character.isWhitespace, character != "\u{A0}" {
                    pendingSpace = true
                } else {
                    if pendingSpace {
                        if !body.isEmpty {
                            body.append(" ")
                        } else if let last = text.runs.last, last.text.last != "\n" {
                            // A space between two looks takes neither, or underlines and links would trail off.
                            text.append(.init(" ", styles.intersection(last.styles), link: link == last.link ? link : nil))
                        }
                    }
                    pendingSpace = false
                    body.append(character == "\u{A0}" ? " " : character)
                }
            }
            text.append(.init(body, styles, link: link))
        }

        /// Ends the block being read.
        private mutating func finish() {
            defer {
                text = RichText()
                pendingSpace = false
            }
            var body = text
            if isInside("pre") {
                let plain = body.plain
                body = RichText(plain.hasSuffix("\n") ? String(plain.dropLast()) : plain)
            } else {
                body = body.trimmed
            }
            guard !body.isEmpty else { return }
            if let column, let table, let row = table.rows.last, row.indices.contains(column) {
                self.table?.add(body, column: column)
                (kind, done) = (nil, false)
                return
            }
            // Whatever a summary says it is, it's the toggle's words.
            if isInside("summary"), isInside("details") {
                startToggle(body)
                (kind, done) = (nil, false)
                return
            }
            startToggle()
            let fallback: BlockKind = isInside("pre") ? .code : isInside("blockquote") ? .quote : isInside("aside") ? .callout : .paragraph
            let kind = kind ?? fallback
            // Paragraphs of one quote belong together.
            if self.kind == nil, kind.holdsLines, blocks.last?.kind == kind {
                blocks[blocks.count - 1].text = .joined([blocks[blocks.count - 1].text, body])
            } else {
                var block = Block(kind, body, indent: min(base + (kind.isList ? max(listDepth - 1, 0) : 0), Block.maxIndent))
                for element in stack { block.props.merge(element.props) { $1 } }
                if kind != .callout { block.props["icon"] = nil }
                if kind != .code { block.props["language"] = nil }
                if done, kind == .todo { block.isDone = true }
                blocks.append(block)
            }
            self.kind = nil
            done = false
        }
    }

    // MARK: Pieces

    struct Tag {
        var name: String
        var closes: Bool
        var closesItself: Bool
        var attributes: [String: String]
    }

    static func tag(_ text: Substring) -> (Tag, Substring)? {
        var rest = text.dropFirst()
        let closes = rest.first == "/"
        if closes { rest = rest.dropFirst() }
        guard let first = rest.first, first.isLetter || first == "!" || first == "?" else { return nil }
        let name = rest.prefix { !$0.isWhitespace && $0 != ">" && $0 != "/" }
        rest = rest.dropFirst(name.count)
        var attributes: [String: String] = [:]
        var closesItself = false
        while let character = rest.first, character != ">" {
            if character.isWhitespace || character == "/" {
                closesItself = character == "/"
                rest = rest.dropFirst()
                continue
            }
            closesItself = false
            let key = rest.prefix { !$0.isWhitespace && $0 != "=" && $0 != ">" && $0 != "/" }
            guard !key.isEmpty else { rest = rest.dropFirst(); continue }
            rest = rest.dropFirst(key.count)
            var value = ""
            let ahead = rest.drop(while: \.isWhitespace)
            if ahead.first == "=" {
                rest = ahead.dropFirst().drop(while: \.isWhitespace)
                if let quote = rest.first, quote == "\"" || quote == "'" {
                    rest = rest.dropFirst()
                    let end = rest.firstIndex(of: quote) ?? rest.endIndex
                    value = String(rest[..<end])
                    rest = end < rest.endIndex ? rest[rest.index(after: end)...] : ""
                } else {
                    let raw = rest.prefix { !$0.isWhitespace && $0 != ">" }
                    value = String(raw)
                    rest = rest.dropFirst(raw.count)
                }
            }
            attributes[key.lowercased()] = unescaped(value)
        }
        guard !rest.isEmpty else { return nil }
        return (Tag(name: name.lowercased(), closes: closes, closesItself: closesItself, attributes: attributes), rest.dropFirst())
    }

    /// Only links that open something, so nothing pasted can carry a script.
    @usableFromInline static func isSafe(_ link: String) -> Bool {
        guard let scheme = URL(string: link)?.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto", "tel"].contains(scheme)
    }

    private static let entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "ndash": "–", "mdash": "—", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "copy": "©", "reg": "®", "trade": "™",
        "euro": "€", "pound": "£", "deg": "°", "times": "×", "divide": "÷", "frac12": "½", "eacute": "é", "egrave": "è", "agrave": "à",
        "ccedil": "ç", "uuml": "ü", "ouml": "ö", "auml": "ä", "ntilde": "ñ", "larr": "←", "rarr": "→", "zwnj": "\u{200C}", "shy": "\u{AD}",
    ]

    static func unescaped(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                result.append("&")
                rest = rest.dropFirst()
                continue
            }
            let name = String(rest[rest.index(after: rest.startIndex)..<end])
            let code = name.hasPrefix("#x") || name.hasPrefix("#X") ? UInt32(name.dropFirst(2), radix: 16) : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
            if let value = entities[name] ?? code.flatMap(Unicode.Scalar.init).map({ String(Character($0)) }) {
                result += value
                rest = rest[rest.index(after: end)...]
            } else {
                result.append("&")
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }
}
