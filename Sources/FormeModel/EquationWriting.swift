import Foundation

// MARK: - Aloud

extension Equation {
    /// How to say it, or its source if it can't be read.
    public var spoken: String {
        guard let content else { return source }
        return content.spoken.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ").replacingOccurrences(of: " ,", with: ",").replacing(/,[, ]*,/, with: ",").replacing(/,$/, with: "")
    }
}

extension EquationNode {
    fileprivate var spoken: String {
        switch self {
        case .row(let nodes): return Self.spoken(nodes)
        case .symbol(let text, _, let font):
            let name = EquationSymbols.spoken(text)
            return switch font {
            case .bold, .boldItalic: "bold \(name)"
            default: text.count == 1 && text.first!.isUppercase && text.first!.isASCII ? "capital \(name)" : name
            }
        case .function(let name, _):
            return ["sin": "sine", "cos": "cosine", "tan": "tangent", "log": "log", "ln": "natural log", "lim": "limit", "max": "maximum", "min": "minimum", "exp": "exponential", "det": "determinant", "sup": "supremum", "inf": "infimum"][name] ?? name
        case .large(let sign, _): return "\(EquationSymbols.spoken(sign)) of"
        case .text(let text, _): return text
        case .space, .hidden: return ""
        case .scripts(let base, let below, let above): return Self.spoken(base, below, above)
        case .fraction(let top, let bottom, let hasLine):
            if !hasLine { return "\(top.spoken) choose \(bottom.spoken)" }
            return top.isShort && bottom.isShort ? "\(top.spoken) over \(bottom.spoken)" : "start fraction, \(top.spoken), over \(bottom.spoken), end fraction,"
        case .root(let content, let index):
            let name = switch index { case nil, .symbol("2", _, _): "square root"; case .symbol("3", _, _): "cube root"; case let index?: "root \(index.spoken)" }
            return "\(name) of \(content.spoken)" + (content.isShort ? "" : ", end root,")
        case .fenced(let left, let parts, let middles, let right):
            // A binomial says all there is to say.
            if parts.count == 1, case .fraction(_, _, hasLine: false) = parts[0] { return parts[0].spoken }
            if parts.count == 1, case .grid(_, let style, _) = parts[0], left != "|" || right != "|" { return style == .cases ? "cases: \(parts[0].spoken)" : parts[0].spoken }
            if left == "|", right == "|", middles.isEmpty, case .grid = parts[0] { return "determinant of \(parts[0].spoken)" }
            if left == "|", right == "|", middles.isEmpty { return "absolute value of \(parts[0].spoken), end absolute value," }
            var words = [left.isEmpty ? "" : EquationSymbols.spoken(left)]
            for (index, part) in parts.enumerated() {
                if index > 0 { words.append(EquationSymbols.spoken(middles[index - 1])) }
                words.append(part.spoken)
            }
            return (words + [right.isEmpty ? "" : EquationSymbols.spoken(right)]).joined(separator: " ")
        case .big(let text, _, _): return EquationSymbols.spoken(text)
        case .grid(let rows, let style, _):
            let cells = { (row: [EquationNode]) in row.map(\.spoken).filter { !$0.isEmpty }.joined(separator: style == .aligned ? " " : ", ") }
            switch style {
            case .table, .small: return "\(rows.count) by \(rows.map(\.count).max() ?? 0) matrix, " + rows.enumerated().map { "row \($0 + 1): \(cells($1))" }.joined(separator: "; ") + ", end matrix,"
            default: return rows.map(cells).joined(separator: "; ")
            }
        case .accent(let base, let mark, _): return "\(base.spoken) \(EquationSymbols.spoken(mark))"
        case .line(let base, let isAbove): return "\(base.spoken) \(isAbove ? "bar" : "underlined")"
        case .brace(let base, _): return base.spoken
        case .stacked(let base, let above, let below): return base.spoken + (above.map { " with \($0.spoken) above" } ?? "") + (below.map { " with \($0.spoken) below" } ?? "")
        case .arrow(let sign, let above, let below): return EquationSymbols.spoken(sign) + (above.map { " with \($0.spoken) above" } ?? "") + (below.map { " with \($0.spoken) below" } ?? "")
        case .styled(let node, _), .boxed(let node), .role(let node, _): return node.spoken
        }
    }

    private static func spoken(_ nodes: [EquationNode]) -> String {
        var words = ""
        var wasDigit = false
        for (index, node) in nodes.enumerated() {
            // Figures side by side are one number.
            if let digit = node.digit {
                words += (wasDigit ? "" : " ") + digit
                wasDigit = true
                continue
            }
            // As is one with a power, which belongs to its last figure.
            if wasDigit, case .scripts(let base, _, _) = node, base.digit != nil { words += node.spoken; wasDigit = false; continue }
            wasDigit = false
            // "−" at the start, or after another sign, is a minus of its own.
            if case .symbol("−", _, _) = node, index == 0 || nodes[index - 1].isSign { words += " negative"; continue }
            words += " " + node.spoken
        }
        return words
    }

    private static func spoken(_ base: EquationNode, _ below: EquationNode?, _ above: EquationNode?) -> String {
        if case .large(let sign, _) = base {
            return EquationSymbols.spoken(sign) + (below.map { above == nil ? " over \($0.spoken)" : " from \($0.spoken)" } ?? "") + (above.map { " to \($0.spoken)" } ?? "") + " of"
        }
        if case .function(_, limits: true) = base, let below { return "\(base.spoken) as \(below.spoken) of" }
        if case .brace = base { return base.spoken + ((below ?? above).map { ", labelled \($0.spoken)," } ?? "") }
        var words = base.spoken
        if let below { words += " sub \(below.spoken)" }
        switch above {
        case nil: break
        case .symbol("2", _, _): words += " squared"
        case .symbol("3", _, _): words += " cubed"
        case .symbol("′", _, _): words += " prime"
        case .symbol("∘", _, _): words += " degrees"
        case .symbol("∗", _, _): words += " star"
        case .symbol("⊤", _, _), .symbol("T", _, _): words += " transpose"
        case let above?:
            if case .row(let nodes) = above, nodes.allSatisfy({ $0 == .symbol("′", .ordinary, .upright) }) { words += nodes.count == 2 ? " double prime" : " triple prime" } else { words += " to the power \(above.spoken)" + (above.isShort ? "" : ", end power,") }
        }
        return words
    }

    private var isSign: Bool { if case .symbol(_, let role, _) = self { [.binary, .relation, .open, .punctuation].contains(role) } else { false } }

    /// Nothing that would leave a listener wondering where it ends.
    private var isShort: Bool {
        switch self {
        case .symbol, .text, .function: true
        case .row(let nodes): nodes.isEmpty || nodes.allSatisfy { $0.digit != nil } || (nodes.count == 2 && nodes.allSatisfy { if case .symbol = $0 { true } else { false } })
        case .role(let node, _), .styled(let node, _), .accent(let node, _, _): node.isShort
        default: false
        }
    }

    fileprivate var digit: String? {
        if case .symbol(let text, .ordinary, .automatic) = self, text.count == 1, let character = text.first, character.isASCII, character.isNumber || character == "." { text } else { nil }
    }
}

// MARK: - MathML

extension Equation {
    /// For a web page, with the source kept inside it. Nil if it can't be read.
    public func mathML(isBlock: Bool, style: String = "") -> String? {
        guard let content else { return nil }
        return "<math xmlns=\"http://www.w3.org/1998/Math/MathML\"\(isBlock ? " display=\"block\"" : "")\(style)><semantics><mrow>\(content.mathML)</mrow><annotation encoding=\"application/x-tex\">\(HTML.escaped(source))</annotation></semantics></math>"
    }
}

extension EquationNode {
    /// Always one element, as most of the others need their parts to be.
    private var element: String {
        if case .row = self { return "<mrow>\(mathML)</mrow>" }
        return mathML
    }

    fileprivate var mathML: String {
        func mo(_ text: String, _ attributes: String = "") -> String { "<mo\(attributes)>\(HTML.escaped(text))</mo>" }
        switch self {
        case .row(let nodes):
            var result = "", number = ""
            for node in nodes {
                if let digit = node.digit { number += digit; continue }
                if !number.isEmpty { result += "<mn>\(number)</mn>"; number = "" }
                result += node.mathML
            }
            return number.isEmpty ? result : result + "<mn>\(number)</mn>"
        case .symbol(let text, let role, let font):
            if let digit { return "<mn>\(digit)</mn>" }
            let styled = font.styled(text)
            switch role {
            case .ordinary:
                if text == "′" { return mo(text) }
                // One letter alone is slanted already, and so is spared the odder characters.
                if font == .automatic || font == .italic, styled != text { return "<mi>\(text)</mi>" }
                return "<mi\(styled == text && text.first?.isLetter == true ? " mathvariant=\"normal\"" : "")>\(HTML.escaped(styled))</mi>"
            case .open, .close: return mo(text, " stretchy=\"false\"")
            default: return mo(text)
            }
        case .function(let name, _): return "<mi\(name.count == 1 ? " mathvariant=\"normal\"" : "")>\(HTML.escaped(name))</mi>"
        case .large(let sign, _): return mo(sign)
        case .text(let text, let font): return "<mtext>\(HTML.escaped(font == .upright ? text : font.styled(text)).replacingOccurrences(of: " ", with: "\u{A0}"))</mtext>"
        case .space(let ems): return "<mspace width=\"\(String(format: "%.3g", ems))em\"/>"
        case .scripts(let base, let below, let above):
            let limits = switch base { case .large(_, let limits), .function(_, let limits): limits; case .brace: true; default: false }
            switch (below, above) {
            case (let below?, let above?): return limits ? "<munderover>\(base.element)\(below.element)\(above.element)</munderover>" : "<msubsup>\(base.element)\(below.element)\(above.element)</msubsup>"
            case (let below?, nil): return limits ? "<munder>\(base.element)\(below.element)</munder>" : "<msub>\(base.element)\(below.element)</msub>"
            case (nil, let above?): return limits ? "<mover>\(base.element)\(above.element)</mover>" : "<msup>\(base.element)\(above.element)</msup>"
            default: return base.element
            }
        case .fraction(let top, let bottom, let hasLine): return "<mfrac\(hasLine ? "" : " linethickness=\"0\"")>\(top.element)\(bottom.element)</mfrac>"
        case .root(let content, let index): return index.map { "<mroot>\(content.element)\($0.element)</mroot>" } ?? "<msqrt>\(content.mathML)</msqrt>"
        case .fenced(let left, let parts, let middles, let right):
            var result = left.isEmpty ? "" : mo(left, " fence=\"true\" stretchy=\"true\"")
            for (index, part) in parts.enumerated() {
                if index > 0 { result += mo(middles[index - 1], " fence=\"true\" stretchy=\"true\"") }
                result += part.mathML
            }
            return "<mrow>\(result)\(right.isEmpty ? "" : mo(right, " fence=\"true\" stretchy=\"true\""))</mrow>"
        case .big(let text, let size, _):
            let height = ["1.2em", "1.8em", "2.4em", "3em"][min(max(size, 1), 4) - 1]
            return mo(text, " stretchy=\"true\" minsize=\"\(height)\" maxsize=\"\(height)\"")
        case .grid(let rows, let style, let rules):
            let alignment = switch style {
            case .aligned: " columnalign=\"right left\" displaystyle=\"true\""
            case .cases: " columnalign=\"left\""
            case .table(let columns) where columns.contains { $0 != .center }: " columnalign=\"\(columns.map { $0 == .left ? "left" : $0 == .right ? "right" : "center" }.joined(separator: " "))\""
            default: ""
            }
            func lines(_ places: [Int], _ count: Int) -> String { (1..<max(count, 2)).map { places.contains($0) ? "solid" : "none" }.joined(separator: " ") }
            let ruled = (rules.columns.isEmpty ? "" : " columnlines=\"\(lines(rules.columns, rows.map(\.count).max() ?? 0))\"") + (rules.rows.isEmpty ? "" : " rowlines=\"\(lines(rules.rows, rows.count))\"")
            return "<mtable\(alignment)\(ruled)>" + rows.map { "<mtr>" + $0.map { "<mtd>\($0.mathML)</mtd>" }.joined() + "</mtr>" }.joined() + "</mtable>"
        case .accent(let base, let mark, let stretches):
            // The marks as characters of their own, which is what browsers place properly.
            let alone = ["\u{302}": "^", "\u{304}": "¯", "\u{20D7}": "→", "\u{307}": "˙", "\u{308}": "¨", "\u{20DB}": "⃛", "\u{303}": "~", "\u{30C}": "ˇ", "\u{306}": "˘", "\u{301}": "´", "\u{300}": "`", "\u{30A}": "˚", "\u{20D6}": "←"][mark] ?? mark
            return "<mover accent=\"true\">\(base.element)\(mo(alone, stretches ? "" : " stretchy=\"false\""))</mover>"
        case .line(let base, let isAbove): return isAbove ? "<mover accent=\"true\">\(base.element)\(mo("¯", " stretchy=\"true\""))</mover>" : "<munder accentunder=\"true\">\(base.element)\(mo("_", " stretchy=\"true\""))</munder>"
        case .brace(let base, let isAbove): return isAbove ? "<mover>\(base.element)\(mo("⏞"))</mover>" : "<munder>\(base.element)\(mo("⏟"))</munder>"
        case .stacked(let base, let above, let below): return Self.stacked(base.element, above, below)
        case .arrow(let sign, let above, let below): return Self.stacked(mo(sign, " stretchy=\"true\""), above, below)
        case .styled(let node, let isDisplay): return "<mstyle displaystyle=\"\(isDisplay)\">\(node.mathML)</mstyle>"
        case .boxed(let node): return "<mrow style=\"border:1px solid;padding:0.3em\">\(node.mathML)</mrow>"
        case .hidden(let node): return "<mphantom>\(node.mathML)</mphantom>"
        case .role(let node, _): return node.element
        }
    }

    private static func stacked(_ base: String, _ above: EquationNode?, _ below: EquationNode?) -> String {
        switch (below, above) {
        case (let below?, let above?): "<munderover>\(base)\(below.element)\(above.element)</munderover>"
        case (let below?, nil): "<munder>\(base)\(below.element)</munder>"
        case (nil, let above?): "<mover>\(base)\(above.element)</mover>"
        default: base
        }
    }
}
