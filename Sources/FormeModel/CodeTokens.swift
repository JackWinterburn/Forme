/// A piece of code that has a colour of its own. Whatever isn't in one is just code.
public struct CodeToken: Hashable, Sendable {
    public enum Kind: Hashable, Sendable, CaseIterable { case comment, string, number, keyword, type }
    public var kind: Kind
    /// In UTF-16 units, as text views count.
    public var range: Range<Int>
}

extension CodeLanguage {
    /// Finds what to colour, in one pass from start to end. It knows words and marks but not grammar, so it's quick enough to do
    /// with every key, and half-written code does no harm.
    public func tokens(in code: String) -> [CodeToken] {
        var scanner = CodeScanner(Array(code.utf16))
        scanner.scan(self)
        return scanner.tokens
    }
}

// MARK: - What each language is made of

/// Words, by a number worked out from their letters. A set of strings would mean making a string of every word in the code.
private struct Words {
    private var known: Set<UInt64> = []

    init(_ list: String) { for word in list.split(separator: " ") { known.insert(Self.number(Array(word.utf16)[...])) } }

    static func number(_ word: ArraySlice<UInt16>, ignoringCase: Bool = false) -> UInt64 {
        var result: UInt64 = 0xCBF2_9CE4_8422_2325
        for unit in word { result = (result ^ UInt64(ignoringCase && unit >= 65 && unit <= 90 ? unit + 32 : unit)) &* 0x100_0000_01B3 }
        return result
    }

    func contains(_ number: UInt64) -> Bool { known.contains(number) }
}

private struct Quote {
    var open: [UInt16], close: [UInt16], escapes: Bool, isLong: Bool

    /// `isLong` for those that can go on over several lines.
    init(_ open: String, _ close: String? = nil, escapes: Bool = true, isLong: Bool = false) {
        (self.open, self.close, self.escapes, self.isLong) = (Array(open.utf16), Array((close ?? open).utf16), escapes, isLong)
    }
}

private struct Grammar {
    var lineComments: [[UInt16]] = []
    /// A # in the middle of a word isn't a comment.
    var commentsFollowSpace = false
    var blockComment: (open: [UInt16], close: [UInt16])?
    var nestsComments = false
    var quotes: [Quote] = []
    var keywords = Words(""), types = Words("")
    var ignoresCase = false
    /// Names that start with a capital are types.
    var hasNamedTypes = false
    /// Marks that are part of the name after them, with what that makes it.
    var prefixes: [UInt16: CodeToken.Kind] = [:]
    /// Text before a colon is a name.
    var hasKeys = false
    var isRust = false

    static let c = ["//"].map { Array($0.utf16) }, slashStar = (Array("/*".utf16), Array("*/".utf16)), hash = [Array("#".utf16)]

    static let all: [CodeLanguage: Grammar] = {
        let java = "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new package private protected public record return sealed short static strictfp super switch synchronized this throw throws transient try var void volatile while yield true false null"
        let c = "auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while NULL true false"
        let cTypes = "bool char double float int long short signed unsigned void size_t ssize_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t FILE wchar_t"
        let script = "as async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield true false null undefined NaN Infinity"
        var all: [CodeLanguage: Grammar] = [:]
        all[.swift] = Grammar(
            lineComments: Self.c, blockComment: slashStar, nestsComments: true,
            quotes: [Quote("#\"\"\"", "\"\"\"#", escapes: false, isLong: true), Quote("\"\"\"", isLong: true), Quote("#\"", "\"#", escapes: false), Quote("\"")],
            keywords: Words("actor any as associatedtype async await borrowing break case catch class consuming continue convenience defer deinit didSet do dynamic else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let macro mutating nil nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return self Self sending set some static struct subscript super switch throw throws true try typealias unowned var weak where while willSet yield"),
            hasNamedTypes: true, prefixes: [64: .type, 35: .keyword])
        all[.python] = Grammar(
            lineComments: hash,
            quotes: ["", "f", "r", "b", "u", "F", "R", "B", "rb", "br", "fr", "rf"].flatMap { [Quote($0 + "\"\"\"", "\"\"\"", isLong: true), Quote($0 + "'''", "'''", isLong: true), Quote($0 + "\"", "\""), Quote($0 + "'", "'")] },
            keywords: Words("and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return True try while with yield self cls"),
            types: Words("bool bytes bytearray complex dict float frozenset int list object set str tuple type"), hasNamedTypes: true, prefixes: [64: .type])
        all[.javascript] = Grammar(lineComments: Self.c, blockComment: slashStar, quotes: [Quote("`", isLong: true), Quote("\""), Quote("'")], keywords: Words(script), hasNamedTypes: true, prefixes: [64: .type])
        all[.typescript] = Grammar(
            lineComments: Self.c, blockComment: slashStar, quotes: [Quote("`", isLong: true), Quote("\""), Quote("'")],
            keywords: Words(script + " abstract declare enum implements infer interface is keyof module namespace override private protected public readonly satisfies type asserts"),
            types: Words("any bigint boolean never number object string symbol unknown"), hasNamedTypes: true, prefixes: [64: .type])
        all[.json] = Grammar(lineComments: Self.c, blockComment: slashStar, quotes: [Quote("\"")], keywords: Words("true false null"), hasKeys: true)
        all[.bash] = Grammar(
            lineComments: hash, commentsFollowSpace: true, quotes: [Quote("\"", isLong: true), Quote("'", escapes: false, isLong: true)],
            keywords: Words("if then else elif fi for while until do done case esac in function select time return exit break continue local export readonly declare typeset unset shift source alias set eval exec trap echo printf read cd test true false sudo"),
            prefixes: [36: .type])
        all[.sql] = Grammar(
            lineComments: ["--"].map { Array($0.utf16) }, blockComment: slashStar, quotes: [Quote("'", escapes: false, isLong: true), Quote("\"", escapes: false)],
            keywords: Words("add all alter and any as asc auto_increment begin between by cascade case check column commit constraint create cross database default delete desc distinct drop else end except exists explain false foreign from full grant group having if in index inner insert intersect into is join key left like limit natural not null offset on or order outer over partition primary references replace returning right rollback select set table temporary then transaction trigger true truncate union unique update using values view when where window with"),
            types: Words("bigint binary bit blob boolean bool char character date datetime decimal double enum float int integer interval json jsonb numeric nvarchar precision real serial smallint text time timestamp timestamptz tinyint uuid varchar varying"), ignoresCase: true)
        all[.c] = Grammar(lineComments: Self.c, blockComment: slashStar, quotes: [Quote("\""), Quote("'")], keywords: Words(c), types: Words(cTypes), prefixes: [35: .keyword])
        all[.cpp] = Grammar(
            lineComments: Self.c, blockComment: slashStar, quotes: [Quote("R\"(", ")\"", escapes: false, isLong: true), Quote("\""), Quote("'")],
            keywords: Words(c + " alignas alignof catch class co_await co_return co_yield concept consteval constexpr constinit const_cast decltype delete dynamic_cast explicit export final friend mutable namespace new noexcept nullptr operator override private protected public reinterpret_cast requires static_assert static_cast template this throw try typeid typename using virtual"),
            types: Words(cTypes + " string string_view vector map set unordered_map unordered_set pair tuple optional variant array unique_ptr shared_ptr weak_ptr function"), hasNamedTypes: true, prefixes: [35: .keyword])
        all[.java] = Grammar(lineComments: Self.c, blockComment: slashStar, quotes: [Quote("\"\"\"", isLong: true), Quote("\""), Quote("'")], keywords: Words(java), hasNamedTypes: true, prefixes: [64: .type])
        all[.kotlin] = Grammar(
            lineComments: Self.c, blockComment: slashStar, nestsComments: true, quotes: [Quote("\"\"\"", escapes: false, isLong: true), Quote("\""), Quote("'")],
            keywords: Words("abstract actual annotation as break by catch class companion const constructor continue crossinline data do else enum expect external false final finally for fun get if import in infix init inline inner interface internal is lateinit noinline null object open operator out override package private protected public reified return sealed set super suspend tailrec this throw true try typealias val var vararg when where while"),
            hasNamedTypes: true, prefixes: [64: .type])
        all[.go] = Grammar(
            lineComments: Self.c, blockComment: slashStar, quotes: [Quote("`", escapes: false, isLong: true), Quote("\""), Quote("'")],
            keywords: Words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil iota append cap clear close copy delete len make max min new panic print println recover"),
            types: Words("any bool byte comparable complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr"))
        all[.rust] = Grammar(
            lineComments: Self.c, blockComment: slashStar, nestsComments: true,
            quotes: [Quote("r##\"", "\"##", escapes: false, isLong: true), Quote("r#\"", "\"#", escapes: false, isLong: true), Quote("r\"", "\"", escapes: false, isLong: true), Quote("b\"", "\"", isLong: true), Quote("\"", isLong: true)],
            keywords: Words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type union unsafe use where while"),
            types: Words("bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize"), hasNamedTypes: true, isRust: true)
        all[.ruby] = Grammar(
            lineComments: hash, blockComment: (Array("=begin".utf16), Array("=end".utf16)), quotes: [Quote("\"", isLong: true), Quote("'", isLong: true), Quote("`")],
            keywords: Words("alias and attr_accessor attr_reader attr_writer begin break case class def defined? do else elsif end ensure extend false for if in include module next nil not or private protected public puts raise redo require require_relative rescue retry return self super then true undef unless until when while yield"),
            hasNamedTypes: true, prefixes: [64: .type, 36: .type, 58: .string])
        all[.yaml] = Grammar(
            lineComments: hash, commentsFollowSpace: true, quotes: [Quote("\"", isLong: true), Quote("'", escapes: false, isLong: true)],
            keywords: Words("true false null yes no on off True False Null Yes No On Off"), prefixes: [38: .type, 42: .type, 33: .type], hasKeys: true)
        return all
    }()
}

// MARK: - Reading

private struct CodeScanner {
    let text: [UInt16]
    private(set) var tokens: [CodeToken] = []
    private var index = 0

    init(_ text: [UInt16]) { self.text = text }

    mutating func scan(_ language: CodeLanguage) {
        switch language {
        case .html, .xml: markup(isHTML: language == .html)
        case .css: css(to: text.count)
        default: if let grammar = Grammar.all[language] { code(grammar, to: text.count, isYAML: language == .yaml) }
        }
    }

    // MARK: Letters

    private static func isBreak(_ unit: UInt16) -> Bool { unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029 }
    private static func isSpace(_ unit: UInt16) -> Bool { unit == 32 || unit == 9 || unit == 0xA0 || isBreak(unit) }
    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }
    private static func isLower(_ unit: UInt16) -> Bool { unit >= 97 && unit <= 122 }
    private static func isUpper(_ unit: UInt16) -> Bool { unit >= 65 && unit <= 90 }
    /// Letters of other alphabets count.
    private static func startsName(_ unit: UInt16) -> Bool { isLower(unit) || isUpper(unit) || unit == 95 || (unit > 0xBF && !isBreak(unit) && !(0x2000...0x206F ~= unit)) }
    private static func isInName(_ unit: UInt16) -> Bool { startsName(unit) || isDigit(unit) }

    private func at(_ place: Int) -> UInt16 { place >= 0 && place < text.count ? text[place] : 0 }

    private func has(_ mark: [UInt16], at place: Int) -> Bool {
        guard place + mark.count <= text.count else { return false }
        for (offset, unit) in mark.enumerated() where text[place + offset] != unit { return false }
        return true
    }

    private mutating func add(_ kind: CodeToken.Kind, from start: Int) { if index > start { tokens.append(CodeToken(kind: kind, range: start..<index)) } }

    private mutating func skip(to end: Int, while test: (UInt16) -> Bool) { while index < end, test(text[index]) { index += 1 } }

    /// On to the end of a mark, or as far as there is.
    private mutating func pass(_ mark: [UInt16], before end: Int) {
        while index < end { if has(mark, at: index) { index += mark.count; return }; index += 1 }
    }

    private mutating func quoted(_ quote: Quote, to end: Int) {
        index += quote.open.count
        while index < end {
            if quote.escapes, text[index] == 92 { index = min(index + 2, end); continue }
            if has(quote.close, at: index) { index += quote.close.count; return }
            // One that isn't finished yet mustn't take the rest with it.
            if !quote.isLong, Self.isBreak(text[index]) { return }
            index += 1
        }
    }

    private mutating func number(to end: Int) {
        let isHex = text[index] == 48 && (at(index + 1) | 32) == 120
        while index < end {
            let unit = text[index]
            if Self.isInName(unit) { index += 1 }
            else if unit == 46, Self.isDigit(at(index + 1)) { index += 1 }
            else if unit == 43 || unit == 45, !isHex, (at(index - 1) | 32) == 101, Self.isDigit(at(index + 1)) { index += 1 }
            else { return }
        }
    }

    // MARK: Most languages

    private mutating func code(_ grammar: Grammar, to end: Int, isYAML: Bool = false) {
        next: while index < end {
            let unit = text[index], start = index
            if Self.isSpace(unit) { index += 1; continue }

            if let comment = grammar.blockComment, has(comment.open, at: index) {
                index += comment.open.count
                var depth = 1
                while index < end, depth > 0 {
                    if has(comment.close, at: index) { depth -= 1; index += comment.close.count }
                    else if grammar.nestsComments, has(comment.open, at: index) { depth += 1; index += comment.open.count }
                    else { index += 1 }
                }
                add(.comment, from: start)
                continue
            }
            if grammar.lineComments.contains(where: { has($0, at: index) }), !grammar.commentsFollowSpace || index == 0 || Self.isSpace(text[index - 1]) {
                skip(to: end) { !Self.isBreak($0) }
                add(.comment, from: start)
                continue
            }
            if isYAML, key(to: end) { continue }
            if grammar.isRust, unit == 39 {
                // 'a' is a letter and 'a on its own is a lifetime.
                if at(index + 1) == 92 || at(index + 2) == 39 {
                    quoted(Quote("'"), to: end)
                    add(.string, from: start)
                } else {
                    index += 1
                    skip(to: end, while: Self.isInName)
                    add(.type, from: start)
                }
                continue
            }
            for quote in grammar.quotes where quote.open[0] == unit && has(quote.open, at: index) {
                quoted(quote, to: end)
                var after = index
                while after < end, Self.isSpace(text[after]) { after += 1 }
                add(grammar.hasKeys && !isYAML && at(after) == 58 ? .type : .string, from: start)
                continue next
            }
            if Self.isDigit(unit) || (unit == 46 && Self.isDigit(at(index + 1)) && at(index - 1) != 46 && !Self.isInName(at(index - 1))) {
                index += 1
                number(to: end)
                add(.number, from: start)
                continue
            }
            if let kind = grammar.prefixes[unit] {
                index += 1
                if unit == 36, at(index) == 123 { pass([125], before: end) }
                // ::name isn't a symbol, and nor is what comes after the colon in a ? b : c.
                else if unit != 58 || at(start - 1) != 58, Self.startsName(at(index)) || (unit == 36 && Self.isDigit(at(index))) || (unit == 64 && at(index) == 64) { skip(to: end) { Self.isInName($0) || $0 == 64 } }
                else { skip(to: end) { $0 == unit }; continue }
                add(kind, from: start)
                continue
            }
            guard Self.startsName(unit) else { index += 1; continue }
            var hasLower = false, hasLine = false
            skip(to: end) { unit in
                if Self.isLower(unit) || unit > 0xBF { hasLower = true } else if unit == 95 { hasLine = true }
                return Self.isInName(unit)
            }
            // What follows a full stop is the name of something, whatever it says.
            let isMember = at(start - 1) == 46 && at(start - 2) != 46, word = Words.number(text[start..<index], ignoringCase: grammar.ignoresCase)
            if !isMember, grammar.keywords.contains(word) { add(.keyword, from: start) }
            else if !isMember, grammar.types.contains(word) { add(.type, from: start) }
            else if grammar.hasNamedTypes, Self.isUpper(unit), hasLower || !hasLine { add(.type, from: start) }
        }
    }

    /// The name at the start of a line of YAML, up to its colon.
    private mutating func key(to end: Int) -> Bool {
        var before = index - 1
        while before >= 0, text[before] == 32 || text[before] == 45 { before -= 1 }
        guard before < 0 || Self.isBreak(text[before]) || text[before] == 123 || text[before] == 44, text[index] != 45 else { return false }
        var place = index
        if text[index] == 34 || text[index] == 39 {
            place += 1
            while place < end, text[place] != text[index], !Self.isBreak(text[place]) { place += 1 }
            place += 1
        } else {
            while place < end, !Self.isBreak(text[place]), text[place] != 35, !(text[place] == 58 && (place + 1 >= end || Self.isSpace(text[place + 1]))) { place += 1 }
        }
        guard place < end, text[place] == 58, place > index else { return false }
        let start = index
        index = place
        add(.type, from: start)
        return true
    }

    // MARK: HTML and XML

    private mutating func markup(isHTML: Bool) {
        while index < text.count {
            guard text[index] == 60 else { index += 1; continue }
            let start = index
            if has(Array("<!--".utf16), at: index) {
                pass(Array("-->".utf16), before: text.count)
                add(.comment, from: start)
                continue
            }
            if has(Array("<![CDATA[".utf16), at: index) {
                pass(Array("]]>".utf16), before: text.count)
                add(.string, from: start)
                continue
            }
            index += 1
            if [47, 33, 63].contains(at(index)) { index += 1 }
            guard Self.startsName(at(index)) else { continue }
            let name = index
            skip(to: text.count) { Self.isInName($0) || $0 == 45 || $0 == 58 || $0 == 46 }
            let word = String(decoding: text[name..<index], as: UTF16.self).lowercased(), closes = at(start + 1) == 47
            tokens.append(CodeToken(kind: .keyword, range: name..<index))
            attributes()
            guard isHTML, !closes, word == "script" || word == "style" else { continue }
            let stop = Array("</".utf16) + Array(word.utf16)
            var end = index
            while end < text.count, !has(stop, at: end) { end += 1 }
            if word == "style" { css(to: end) } else { code(Grammar.all[.javascript]!, to: end) }
            index = end
        }
    }

    private mutating func attributes() {
        while index < text.count, text[index] != 62, text[index] != 60 {
            let start = index, unit = text[index]
            if unit == 34 || unit == 39 {
                quoted(Quote(unit == 34 ? "\"" : "'", escapes: false, isLong: true), to: text.count)
                add(.string, from: start)
            } else if Self.startsName(unit) {
                skip(to: text.count) { Self.isInName($0) || $0 == 45 || $0 == 58 || $0 == 46 }
                add(at(start - 1) == 61 ? .string : .type, from: start)
            } else {
                index += 1
            }
        }
        if at(index) == 62 { index += 1 }
    }

    // MARK: CSS

    private mutating func css(to end: Int) {
        /// Whether what's being read is a rule's name, or something set in one and its value.
        enum Part { case start, selector, name, value }
        var part = Part.start
        while index < end {
            let unit = text[index], start = index
            if Self.isSpace(unit) { index += 1; continue }
            if has(Grammar.slashStar.0, at: index) {
                index += 2
                pass(Grammar.slashStar.1, before: end)
                add(.comment, from: start)
                continue
            }
            if unit == 34 || unit == 39 {
                quoted(Quote(unit == 34 ? "\"" : "'"), to: end)
                add(.string, from: start)
                continue
            }
            if unit == 123 || unit == 125 || unit == 59 { index += 1; part = .start; continue }
            if unit == 58, part == .name { index += 1; part = .value; continue }
            if part == .start {
                // What ends it says what it is: a brace after a selector, a semicolon after a value.
                var ahead = index
                while ahead < end, text[ahead] != 123, text[ahead] != 125, text[ahead] != 59 { ahead += 1 }
                part = ahead < end && text[ahead] == 123 ? .selector : .name
            }
            if unit == 64 {
                index += 1
                skip(to: end) { Self.isInName($0) || $0 == 45 }
                add(.keyword, from: start)
                part = .value
                continue
            }
            if part == .value, unit == 35 {
                index += 1
                skip(to: end, while: Self.isInName)
                add(.number, from: start)
                continue
            }
            if Self.isDigit(unit) || (unit == 46 && Self.isDigit(at(index + 1))) {
                index += 1
                number(to: end)
                if at(index) == 37 { index += 1 }
                add(.number, from: start)
                continue
            }
            guard Self.startsName(unit) || unit == 45 || (part == .selector && (unit == 46 || unit == 35)) else { index += 1; continue }
            index += 1
            skip(to: end) { Self.isInName($0) || $0 == 45 }
            if part == .selector { add(.keyword, from: start) } else if part == .name { add(.type, from: start) }
        }
    }
}
