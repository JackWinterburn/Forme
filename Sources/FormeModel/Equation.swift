import Foundation

/// A formula written in LaTeX, and what it says.
///
/// Reading it never fails outright: if any of it isn't understood, `problem` says what, and `content` is nil so that nothing
/// wrong is ever shown in its place.
public struct Equation: Hashable, Sendable {
    public let source: String
    public let content: EquationNode?
    public let problem: Problem?

    public init(_ source: String) {
        self.source = source
        do throws(Problem) {
            content = try EquationParser.read(source)
            problem = nil
        } catch {
            content = nil
            problem = error
        }
    }

    public var isEmpty: Bool { source.allSatisfy(\.isWhitespace) }

    public enum Problem: Error, Hashable, Sendable {
        /// A command that isn't one of those it knows.
        case unknown(String)
        /// An environment, as in \begin{…}, that isn't.
        case unknownEnvironment(String)
        /// Something that should be there and isn't, such as a closing brace.
        case missing(String)
        /// Something that has no business where it is.
        case unexpected(String)
        /// Something that needs more after it, such as \frac with only one half.
        case incomplete(String)
        case tooDeep, tooLong

        /// For whoever is writing it.
        public var message: String {
            switch self {
            case .unknown(let name): "\(name) isn’t something this can show"
            case .unknownEnvironment(let name): "\\begin{\(name)} isn’t something this can show"
            case .missing(let what): "There’s a \(what) missing"
            case .unexpected(let what): "There’s a \(what) that doesn’t belong"
            case .incomplete(let name): "\(name) needs something after it"
            case .tooDeep: "This has too many things inside one another"
            case .tooLong: "This is too long to show"
            }
        }
    }
}

/// A formula taken apart.
public indirect enum EquationNode: Hashable, Sendable {
    /// What something is to those beside it, which decides the space between them.
    public enum Role: Hashable, Sendable { case ordinary, large, binary, relation, open, close, punctuation, inner }

    public enum Font: Hashable, Sendable {
        /// Letters slant and figures don't, as is usual.
        case automatic
        case upright, italic, bold, boldItalic, blackboard, script, fraktur, sans, mono
    }

    public enum Alignment: Hashable, Sendable { case left, center, right }

    public enum GridStyle: Hashable, Sendable {
        /// Columns side by side, as in a matrix or an array.
        case table([Alignment])
        /// Pairs of columns that meet, as at the equals signs of some working.
        case aligned
        /// Choices and when each holds.
        case cases
        /// Small enough to go in a line of words.
        case small
        /// What goes under a large sign, on several lines.
        case stacked
    }

    /// Lines drawn in a grid: how many columns or rows come before each.
    public struct Rules: Hashable, Sendable {
        public var columns: [Int] = []
        public var rows: [Int] = []
    }

    case row([EquationNode])
    case symbol(String, Role, Font)
    /// Upright letters that are one name, such as sin. `limits` puts what's below it beneath and not beside.
    case function(String, limits: Bool)
    /// A sum, an integral and the like.
    case large(String, limits: Bool)
    case text(String, Font)
    /// In ems.
    case space(Double)
    case scripts(EquationNode, below: EquationNode?, above: EquationNode?)
    /// Without a line it's the inside of a binomial.
    case fraction(EquationNode, EquationNode, hasLine: Bool)
    case root(EquationNode, index: EquationNode?)
    /// Brackets as tall as what's in them, which is cut at each \middle. Empty for none.
    case fenced(String, [EquationNode], middles: [String], String)
    /// A bracket of a set size, from 1 to 4.
    case big(String, Int, Role)
    case grid([[EquationNode]], GridStyle, Rules)
    case accent(EquationNode, String, stretches: Bool)
    case line(EquationNode, isAbove: Bool)
    /// A brace that stretches above or below.
    case brace(EquationNode, isAbove: Bool)
    /// Something small above or below something else.
    case stacked(EquationNode, above: EquationNode?, below: EquationNode?)
    /// An arrow long enough for what's on it.
    case arrow(String, above: EquationNode?, below: EquationNode?)
    /// Set as on a line of its own, or as within a line.
    case styled(EquationNode, isDisplay: Bool)
    case boxed(EquationNode)
    /// Takes up room and can't be seen.
    case hidden(EquationNode)
    /// Counts as something else to those beside it.
    case role(EquationNode, Role)

    public static let nothing = EquationNode.row([])
}

extension EquationNode.Font {
    /// The character with this look. Unicode has a set of letters for each.
    public func styled(_ text: String) -> String { text.unicodeScalars.reduce(into: "") { $0.unicodeScalars.append(styled($1)) } }

    private func styled(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        let value = scalar.value
        func set(_ start: UInt32, _ offset: UInt32) -> Unicode.Scalar { Unicode.Scalar(start + offset) ?? scalar }
        switch scalar {
        case "A"..."Z", "a"..."z":
            let offset = value >= 97 ? value - 97 + 26 : value - 65
            if let special = Self.elsewhere[self]?[scalar] { return special }
            switch self {
            case .automatic, .italic: return set(0x1D434, offset)
            case .upright: return scalar
            case .bold: return set(0x1D400, offset)
            case .boldItalic: return set(0x1D468, offset)
            case .blackboard: return set(0x1D538, offset)
            case .script: return set(0x1D49C, offset)
            case .fraktur: return set(0x1D504, offset)
            case .sans: return set(0x1D5A0, offset)
            case .mono: return set(0x1D670, offset)
            }
        case "0"..."9":
            switch self {
            case .bold, .boldItalic: return set(0x1D7CE, value - 48)
            case .blackboard: return set(0x1D7D8, value - 48)
            case .sans: return set(0x1D7E2, value - 48)
            case .mono: return set(0x1D7F6, value - 48)
            default: return scalar
            }
        case "Α"..."Ω":
            switch self {
            case .bold: return set(0x1D6A8, value - 0x391)
            case .italic: return set(0x1D6E2, value - 0x391)
            case .boldItalic: return set(0x1D71C, value - 0x391)
            default: return scalar
            }
        case "α"..."ω", "∂", "ϵ", "ϑ", "ϰ", "ϕ", "ϱ", "ϖ":
            let offset = Self.lateGreek[scalar] ?? value - 0x3B1
            switch self {
            case .bold: return set(0x1D6C2, offset)
            // Upright, a partial derivative is the usual one.
            case .automatic where scalar == "∂": return scalar
            case .automatic, .italic: return set(0x1D6FC, offset)
            case .boldItalic: return set(0x1D736, offset)
            default: return scalar
            }
        case "ı": return self == .upright ? scalar : "\u{1D6A4}"
        case "ȷ": return self == .upright ? scalar : "\u{1D6A5}"
        default: return scalar
        }
    }

    private static let lateGreek: [Unicode.Scalar: UInt32] = ["∂": 25, "ϵ": 26, "ϑ": 27, "ϰ": 28, "ϕ": 29, "ϱ": 30, "ϖ": 31]

    /// Letters that were in Unicode before the rest of their set, and stayed where they were.
    private static let elsewhere: [Self: [Unicode.Scalar: Unicode.Scalar]] = [
        .automatic: ["h": "ℎ"], .italic: ["h": "ℎ"],
        .blackboard: ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"],
        .script: ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"],
        .fraktur: ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"],
    ]
}
