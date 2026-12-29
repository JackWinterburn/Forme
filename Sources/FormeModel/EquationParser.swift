import Foundation

/// Reads LaTeX into an `EquationNode`. It stops at the first thing it doesn't know, and at a set depth, so nothing typed or
/// pasted can hang it or run it out of stack.
struct EquationParser {
    typealias Problem = Equation.Problem

    static let longest = 8000
    static let deepest = 20

    private enum Token: Equatable {
        /// Without its backslash.
        case command(String)
        case character(Character)
    }

    private let tokens: [(token: Token, start: Int)]
    private let source: [Character]
    private var index = 0
    private var depth = 0
    private var font = EquationNode.Font.automatic

    static func read(_ source: String) throws(Problem) -> EquationNode {
        guard source.utf8.count <= longest else { throw .tooLong }
        var parser = EquationParser(source)
        let (rows, rules) = try parser.rows { $0 == nil }
        guard rules.isEmpty else { throw .unexpected("\\hline") }
        // Working on several lines, without saying so.
        return rows.count == 1 && rows[0].count == 1 ? rows[0][0] : .grid(rows, .aligned, .init())
    }

    private init(_ source: String) {
        let source = Array(source)
        var tokens: [(Token, Int)] = [], index = 0
        while index < source.count {
            let start = index, character = source[index]
            index += 1
            if character == "\\", index < source.count {
                if source[index].isASCII, source[index].isLetter {
                    while index < source.count, source[index].isASCII, source[index].isLetter { index += 1 }
                    tokens.append((.command(String(source[(start + 1)..<index])), start))
                } else {
                    tokens.append((.command(source[index].isWhitespace ? " " : String(source[index])), start))
                    index += 1
                }
            } else {
                tokens.append((.character(character), start))
            }
        }
        (self.source, self.tokens) = (source, tokens)
    }

    // MARK: Tokens

    private mutating func skipSpaces() { while index < tokens.count, case .character(let character) = tokens[index].token, character.isWhitespace { index += 1 } }

    private mutating func peek() -> Token? {
        skipSpaces()
        return index < tokens.count ? tokens[index].token : nil
    }

    private mutating func next() -> Token? {
        guard let token = peek() else { return nil }
        index += 1
        return token
    }

    private mutating func take(_ token: Token) -> Bool {
        guard peek() == token else { return false }
        index += 1
        return true
    }

    private mutating func deeper<T>(_ body: (inout Self) throws(Problem) -> T) throws(Problem) -> T {
        depth += 1
        guard depth <= Self.deepest else { throw .tooDeep }
        let result = try body(&self)
        depth -= 1
        return result
    }

    private static func name(_ token: Token) -> String {
        switch token {
        case .command(let name): "\\" + name
        case .character(let character): String(character)
        }
    }

    // MARK: Rows

    /// Cells and lines, up to something that ends them all, which is left there.
    private mutating func rows(until ends: (Token?) -> Bool) throws(Problem) -> (cells: [[EquationNode]], rules: [Int]) {
        var rows: [[EquationNode]] = [[]], rules: [Int] = []
        while take(.command("hline")) { rules.append(0) }
        while true {
            rows[rows.count - 1].append(try row { ends($0) || $0 == .character("&") || $0 == .command("\\") || $0 == .command("cr") })
            let token = peek()
            if ends(token) { break }
            index += 1
            guard token != .character("&") else { continue }
            // How much further down the next line goes, which is left as it is.
            if index < tokens.count, tokens[index].token == .character("["), let end = tokens[index...].firstIndex(where: { $0.token == .character("]") }), end - index < 12,
               String(source[(tokens[index].start + 1)..<tokens[end].start]).firstMatch(of: /^\s*-?[\d.]+\s*[a-z]{2}\s*$/) != nil { index = end + 1 }
            while take(.command("hline")) { rules.append(rows.count) }
            rows.append([])
        }
        // A \\ at the very end doesn't start another line.
        if rows.count > 1, rows[rows.count - 1] == [.nothing] { rows.removeLast() }
        return (rows, rules)
    }

    private mutating func row(until ends: (Token?) -> Bool) throws(Problem) -> EquationNode {
        let font = font
        defer { self.font = font }
        var nodes: [EquationNode] = []
        while true {
            let token = peek()
            if ends(token) { break }
            guard let token else { throw .missing("}") }
            switch token {
            case .command("over"), .command("atop"), .command("choose"):
                index += 1
                let top = Self.joined(nodes), bottom = try deeper { parser throws(Problem) in try parser.row(until: ends) }
                let fraction = EquationNode.fraction(top, bottom, hasLine: token == .command("over"))
                return token == .command("choose") ? .fenced("(", [fraction], middles: [], ")") : fraction
            case .command("displaystyle"), .command("textstyle"), .command("scriptstyle"):
                index += 1
                let rest = try deeper { parser throws(Problem) in try parser.row(until: ends) }
                nodes.append(.styled(rest, isDisplay: token == .command("displaystyle")))
            case .command(let name) where name.count <= 4 && EquationSymbols.fonts[name] != nil && !["bm"].contains(name) && !name.hasPrefix("B"):
                // The old way, for the rest of the group.
                index += 1
                self.font = EquationSymbols.fonts[name]!
            default:
                if let node = try item() { nodes.append(node) }
            }
        }
        return Self.joined(nodes)
    }

    private static func joined(_ nodes: [EquationNode]) -> EquationNode { nodes.count == 1 ? nodes[0] : .row(nodes) }

    /// One thing with whatever is above and below it. Nil for something that only says how, such as \limits on its own.
    private mutating func item() throws(Problem) -> EquationNode? {
        var base: EquationNode
        switch peek() {
        case .character("^"), .character("_"), .character("'"), .character("’"): base = .nothing
        default: base = try atom()
        }
        var above: EquationNode?, below: EquationNode?, primes = 0
        scripts: while true {
            switch peek() {
            case .command("limits"), .command("nolimits"):
                let limits = next() == .command("limits")
                switch base {
                case .large(let character, _): base = .large(character, limits: limits)
                case .function(let name, _): base = .function(name, limits: limits)
                default: throw .unexpected(limits ? "\\limits" : "\\nolimits")
                }
            case .character("'"), .character("’"):
                guard above == nil else { throw .unexpected("’ after a ^") }
                index += 1
                primes += 1
            case .character("^"):
                guard above == nil else { throw .unexpected("second ^") }
                index += 1
                above = try argument(of: "^")
            case .character("_"):
                guard below == nil else { throw .unexpected("second _") }
                index += 1
                below = try argument(of: "_")
            default: break scripts
            }
        }
        if primes > 0 {
            let marks = (0..<primes).map { _ in EquationNode.symbol("′", .ordinary, .upright) }
            above = Self.joined(marks + (above.map { [$0] } ?? []))
        }
        return above == nil && below == nil ? base : .scripts(base, below: below, above: above)
    }

    // MARK: Pieces

    /// What a command or a script applies to: a group in braces, or the next thing alone.
    private mutating func argument(of name: String) throws(Problem) -> EquationNode {
        try deeper { parser throws(Problem) in
            switch parser.peek() {
            case nil, .character("}"), .character("&"), .character("^"), .character("_"), .command("\\"), .command("right"), .command("end"): throw .incomplete(name)
            case .character("{"): return try parser.group()
            default: return try parser.atom()
            }
        }
    }

    private mutating func group() throws(Problem) -> EquationNode {
        index += 1
        let content = try row { $0 == .character("}") || $0 == nil }
        guard take(.character("}")) else { throw .missing("}") }
        return content
    }

    private mutating func optional() throws(Problem) -> EquationNode? {
        guard take(.character("[")) else { return nil }
        let content = try deeper { parser throws(Problem) in try parser.row { $0 == .character("]") || $0 == nil } }
        guard take(.character("]")) else { throw .missing("]") }
        return content
    }

    /// The characters between braces, as they are.
    private mutating func words(of name: String) throws(Problem) -> String {
        guard take(.character("{")) else { throw .incomplete(name) }
        var open = 1, text = ""
        while index < tokens.count {
            let token = tokens[index].token
            index += 1
            switch token {
            case .character("{"): open += 1
            case .character("}"):
                open -= 1
                if open == 0 { return text }
            case .character("~"): text += " "
            case .character(let character): text.append(character.isWhitespace ? " " : character)
            case .command(let name) where ["$", "%", "&", "#", "_", "{", "}", " "].contains(name): text += name
            case .command(let name): throw .unknown("\\\(name) inside words")
            }
        }
        throw .missing("}")
    }

    private mutating func delimiter(of name: String) throws(Problem) -> String {
        guard let token = next() else { throw .incomplete(name) }
        guard let delimiter = EquationSymbols.delimiter(Self.name(token)) else { throw .unexpected("\(Self.name(token)) after \(name)") }
        return delimiter
    }

    private mutating func atom() throws(Problem) -> EquationNode {
        guard let token = next() else { throw .incomplete("This") }
        switch token {
        case .character("{"):
            index -= 1
            // Braces make one thing of what's in them.
            return try deeper { parser throws(Problem) in .role(try parser.group(), .ordinary) }
        case .character(let character): return try symbol(character)
        case .command(let name): return try command(name)
        }
    }

    private func symbol(_ character: Character) throws(Problem) -> EquationNode {
        let text = String(character)
        switch character {
        case "}", "&", "#", "$", "\\": throw .unexpected(text)
        case "~": return .space(0.25)
        case "+": return .symbol(text, .binary, font)
        case "-", "−": return .symbol("−", .binary, font)
        case "*", "∗": return .symbol("∗", .binary, font)
        case "=", "<", ">", ":": return .symbol(text, .relation, font)
        case "(", "[": return .symbol(text, .open, font)
        case ")", "]", "!", "?": return .symbol(text, .close, font)
        case ",", ";": return .symbol(text, .punctuation, font)
        default:
            if let role = Self.roles[text] { return .symbol(text, role, font) }
            // Whatever isn't maths is words, such as Chinese or an emoji.
            return character.unicodeScalars.count == 1 && (character.isASCII || character.isLetter || character.isNumber || character.isSymbol || character.isPunctuation) ? .symbol(text, .ordinary, font) : .text(text, .upright)
        }
    }

    /// What characters typed or pasted as themselves are.
    private static let roles = EquationSymbols.roles

    private mutating func command(_ name: String) throws(Problem) -> EquationNode {
        let full = "\\" + name
        if let symbol = EquationSymbols.all[name] { return .symbol(symbol.character, symbol.role, font) }
        if let large = EquationSymbols.large[name] { return .large(large.character, limits: large.limits) }
        if let function = EquationSymbols.functions[name] { return .function(function.name, limits: function.limits) }
        if let space = EquationSymbols.spaces[name] { return .space(space) }
        if let accent = EquationSymbols.accents[name] { return .accent(try argument(of: full), accent.character, stretches: accent.stretches) }
        if let chosen = EquationSymbols.fonts[name] {
            let before = font
            font = chosen
            defer { font = before }
            return .role(try argument(of: full), .ordinary)
        }
        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let fraction = EquationNode.fraction(try argument(of: full), try argument(of: full), hasLine: true)
            return name == "frac" ? fraction : .styled(fraction, isDisplay: name != "tfrac")
        case "binom", "dbinom", "tbinom":
            let binomial = EquationNode.fenced("(", [.fraction(try argument(of: full), try argument(of: full), hasLine: false)], middles: [], ")")
            return name == "binom" ? binomial : .styled(binomial, isDisplay: name == "dbinom")
        case "sqrt":
            let index = try optional()
            return .root(try argument(of: full), index: index)
        case "overline": return .line(try argument(of: full), isAbove: true)
        case "underline": return .line(try argument(of: full), isAbove: false)
        case "overbrace": return .brace(try argument(of: full), isAbove: true)
        case "underbrace": return .brace(try argument(of: full), isAbove: false)
        case "overset", "stackrel":
            let above = try argument(of: full), base = try argument(of: full)
            return .role(.stacked(base, above: above, below: nil), name == "stackrel" ? .relation : Self.role(of: base))
        case "underset":
            let below = try argument(of: full), base = try argument(of: full)
            return .role(.stacked(base, above: nil, below: below), Self.role(of: base))
        case "xrightarrow", "xleftarrow", "xRightarrow", "xLeftarrow", "xleftrightarrow":
            let below = try optional(), above = try argument(of: full)
            return .arrow(["xrightarrow": "→", "xleftarrow": "←", "xRightarrow": "⇒", "xLeftarrow": "⇐"][name] ?? "↔", above: above, below: below)
        case "text", "textrm", "textnormal", "mbox", "textup": return .text(try words(of: full), .upright)
        case "textbf": return .text(try words(of: full), .bold)
        case "textit", "emph": return .text(try words(of: full), .italic)
        case "texttt": return .text(try words(of: full), .mono)
        case "textsf": return .text(try words(of: full), .sans)
        case "operatorname":
            let limits = take(.character("*"))
            return .function(try words(of: full).trimmingCharacters(in: .whitespaces), limits: limits)
        case "bmod": return .role(.text("mod", .upright), .binary)
        case "mod": return .row([.space(0.6), .text("mod", .upright), .space(0.3)])
        case "pmod": return .row([.space(0.6), .symbol("(", .open, .upright), .text("mod", .upright), .space(0.3), try argument(of: full), .symbol(")", .close, .upright)])
        case "not":
            guard case .symbol(let character, let role, let font) = try argument(of: full) else { throw .incomplete(full) }
            let negated = ["=": "≠", "∈": "∉", "<": "≮", ">": "≯", "≤": "≰", "≥": "≱", "⊂": "⊄", "⊃": "⊅", "⊆": "⊈", "⊇": "⊉", "∼": "≁", "≈": "≉", "≡": "≢", "≅": "≇", "∃": "∄", "∣": "∤", "∥": "∦", "→": "↛", "⇒": "⇏"]
            guard let other = negated[character] else { throw .unknown("\\not before \(character)") }
            return .symbol(other, role, font)
        case "mathop": return .role(try argument(of: full), .large)
        case "mathbin": return .role(try argument(of: full), .binary)
        case "mathrel": return .role(try argument(of: full), .relation)
        case "mathord": return .role(try argument(of: full), .ordinary)
        case "mathopen": return .role(try argument(of: full), .open)
        case "mathclose": return .role(try argument(of: full), .close)
        case "mathinner": return .role(try argument(of: full), .inner)
        case "boxed", "fbox": return .boxed(try argument(of: full))
        case "phantom": return .hidden(try argument(of: full))
        case "big", "bigl", "bigr", "bigm", "Big", "Bigl", "Bigr", "Bigm", "bigg", "biggl", "biggr", "biggm", "Bigg", "Biggl", "Biggr", "Biggm":
            let size = name.hasPrefix("bigg") ? 3 : name.hasPrefix("Bigg") ? 4 : name.hasPrefix("big") ? 1 : 2
            let role: EquationNode.Role = switch name.last { case "l": .open; case "r": .close; case "m": .relation; default: .ordinary }
            return .big(try delimiter(of: full), size, role)
        case "left": return try deeper { parser throws(Problem) in try parser.fenced() }
        case "right": throw .unexpected("\\right without a \\left")
        case "middle": throw .unexpected("\\middle without a \\left")
        case "begin": return try deeper { parser throws(Problem) in try parser.environment() }
        case "end": throw .unexpected("\\end without a \\begin")
        case "substack":
            guard take(.character("{")) else { throw .incomplete(full) }
            let (rows, rules) = try deeper { parser throws(Problem) in try parser.rows { $0 == .character("}") || $0 == nil } }
            guard take(.character("}")) else { throw .missing("}") }
            guard rules.isEmpty else { throw .unexpected("\\hline") }
            return .grid(rows, .stacked, .init())
        case "\\", "cr": throw .unexpected("line break")
        case "limits", "nolimits": throw .unexpected(full)
        // These say nothing about how it looks here.
        case "nonumber", "notag": return .nothing
        case "tag", "label": _ = take(.character("*")); throw .unknown(full)
        default: throw .unknown(full)
        }
    }

    private static func role(of node: EquationNode) -> EquationNode.Role {
        switch node {
        case .symbol(_, let role, _), .role(_, let role): role
        case .large, .function: .large
        default: .ordinary
        }
    }

    private mutating func fenced() throws(Problem) -> EquationNode {
        let left = try delimiter(of: "\\left")
        var parts: [EquationNode] = [], middles: [String] = []
        while true {
            parts.append(try row { $0 == .command("right") || $0 == .command("middle") || $0 == nil || $0 == .character("}") || $0 == .character("&") || $0 == .command("end") || $0 == .command("\\") })
            if take(.command("middle")) { middles.append(try delimiter(of: "\\middle")); continue }
            guard take(.command("right")) else { throw .missing("\\right") }
            return .fenced(left, parts, middles: middles, try delimiter(of: "\\right"))
        }
    }

    private mutating func environment() throws(Problem) -> EquationNode {
        let written = try words(of: "\\begin")
        let name = written.hasSuffix("*") ? String(written.dropLast()) : written
        let fences = ["pmatrix": ("(", ")"), "bmatrix": ("[", "]"), "Bmatrix": ("{", "}"), "vmatrix": ("|", "|"), "Vmatrix": ("‖", "‖"), "cases": ("{", ""), "dcases": ("{", ""), "rcases": ("", "}")]
        let style: EquationNode.GridStyle
        var lines = EquationNode.Rules()
        switch name {
        case "matrix", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix": style = .table([])
        case "smallmatrix": style = .small
        case "cases", "dcases", "rcases": style = .cases
        case "aligned", "align", "split", "eqnarray", "alignat", "alignedat":
            if name.hasPrefix("aligned") || name == "align" || name == "split" || name == "eqnarray" { style = .aligned } else { throw .unknownEnvironment(written) }
        case "gathered", "gather", "equation", "multline": style = .table([.center])
        case "array":
            let columns = try words(of: "\\begin{array}").filter { !$0.isWhitespace }
            guard !columns.isEmpty, columns.count <= 60, columns.allSatisfy({ "lcr|".contains($0) }) else { throw .unknown("\\begin{array}{\(columns)}") }
            var count = 0
            for column in columns { if column == "|" { lines.columns.append(count) } else { count += 1 } }
            style = .table(columns.compactMap { $0 == "l" ? .left : $0 == "c" ? .center : $0 == "r" ? .right : nil })
        default: throw .unknownEnvironment(written)
        }
        let (rows, rules) = try rows { $0 == .command("end") || $0 == nil || $0 == .character("}") }
        guard take(.command("end")) else { throw .missing("\\end{\(written)}") }
        let end = try words(of: "\\end")
        guard end == written else { throw .unexpected("\\end{\(end)}") }
        lines.rows = rules
        let grid = EquationNode.grid(name == "dcases" ? rows.map { $0.map { .styled($0, isDisplay: true) } } : rows, style, lines)
        return fences[name].map { .fenced($0.0, [grid], middles: [], $0.1) } ?? grid
    }
}
