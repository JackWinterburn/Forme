import Foundation
import FormeModel
import Testing

struct CodeTokenTests {
    /// The pieces of some code that are coloured, each with the first letter of what it is.
    private func read(_ code: String, _ language: CodeLanguage) -> [String] {
        let units = Array(code.utf16)
        return language.tokens(in: code).map { token in "\(String(describing: token.kind).first!) " + String(decoding: units[token.range], as: UTF16.self) }
    }

    @Test func swift() {
        #expect(read("let x: Int = 42 // the answer", .swift) == ["k let", "t Int", "n 42", "c // the answer"])
        #expect(read("@MainActor func go() async { \"a \\\" b\" }", .swift) == ["t @MainActor", "k func", "k async", "s \"a \\\" b\""])
        #expect(read("/* a /* b */ c */ self.default 0xFF_FF 1...5 .5 1e-9", .swift) == ["c /* a /* b */ c */", "k self", "n 0xFF_FF", "n 1", "n 5", "n .5", "n 1e-9"])
        #expect(read("\"\"\"\nmany \"lines\"\n\"\"\" #\"raw \" here\"# #if", .swift) == ["s \"\"\"\nmany \"lines\"\n\"\"\"", "s #\"raw \" here\"#", "k #if"])
    }

    @Test func others() {
        #expect(read("def f(x): # hm\n  return f\"{x}\" + '''a\nb''' if None", .python) == ["k def", "c # hm", "k return", "s f\"{x}\"", "s '''a\nb'''", "k if", "k None"])
        #expect(read("const a = `x\n${y}`; // z", .javascript) == ["k const", "s `x\n${y}`", "c // z"])
        #expect(read("type A = string | null", .typescript) == ["k type", "t A", "t string", "k null"])
        #expect(read("{\"name\": \"a: b\", \"n\" : -1.5e3, \"ok\": true}", .json) == ["t \"name\"", "s \"a: b\"", "t \"n\"", "n 1.5e3", "t \"ok\"", "k true"])
        #expect(read("if [ $# -gt 0 ]; then echo \"$HOME\" # say\nfi ${x} a#b", .bash) == ["k if", "n 0", "k then", "k echo", "s \"$HOME\"", "c # say", "k fi", "t ${x}"])
        #expect(read("SELECT id, 'it''s' FROM t WHERE n > 3 -- no", .sql) == ["k SELECT", "s 'it'", "s 's'", "k FROM", "k WHERE", "n 3", "c -- no"])
        #expect(read("#include <a.h>\nint main() { return 'a'; }", .c) == ["k #include", "t int", "k return", "s 'a'"])
        #expect(read("@Override public String x() { return null; }", .java) == ["t @Override", "k public", "t String", "k return", "k null"])
        #expect(read("fun f(): Int = \"\"\"a\nb\"\"\".length", .kotlin) == ["k fun", "t Int", "s \"\"\"a\nb\"\"\""])
        #expect(read("func f(x int) string { return `a\nb` }", .go) == ["k func", "t int", "t string", "k return", "s `a\nb`"])
        #expect(read("fn f<'a>(x: &'a str) -> char { 'x' }", .rust) == ["k fn", "t 'a", "t 'a", "t str", "t char", "s 'x'"])
        #expect(read("def x; @a = :b; A::B; end", .ruby) == ["k def", "t @a", "s :b", "t A", "t B", "k end"])
        #expect(read("# top\nname: \"a\" # b\nlist:\n  - key: 3\n    url: http://a.b/#c\n  - true", .yaml) == ["c # top", "t name", "s \"a\"", "c # b", "t list", "t key", "n 3", "t url", "k true"])
    }

    @Test func pagesAndStyles() {
        #expect(read("<!-- a --><a href=\"b\" hidden>if 3</a>", .html) == ["c <!-- a -->", "k a", "t href", "s \"b\"", "t hidden", "k a"])
        #expect(read("<script>let a = 1</script><style>p{color:#fff}</style>", .html) == ["k script", "k let", "n 1", "k script", "k style", "k p", "t color", "n #fff", "k style"])
        #expect(read("a.b, #c { margin: 1.5em 0; /* x */ background: url(\"d\") }\n@media (x) { p { top: 5% } }", .css)
            == ["k a", "k .b", "k #c", "t margin", "n 1.5em", "n 0", "c /* x */", "t background", "s \"d\"", "k @media", "k p", "t top", "n 5%"])
        #expect(read("<a:b x='1'/>", .xml) == ["k a:b", "t x", "s '1'"])
    }

    /// Code is half-written most of the time.
    @Test func anythingCanBeRead() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["\"", "'", "/*", "*/", "//", "#", "<", ">", "</", "<script>", "{", "}", ":", ";", "\\", "\n", "\u{2028}", "é", "🙂", "0x", "1.", "$", "${", "@", "`", "\"\"\"", "let", " ", "-", "='", "<!--", "=begin", "r#\""]
        for language in CodeLanguage.allCases {
            for _ in 0..<150 {
                let code = (0..<Int.random(in: 0..<14, using: &random)).map { _ in pieces.randomElement()! }.joined()
                var end = 0
                for token in language.tokens(in: code) {
                    #expect(token.range.lowerBound >= end && token.range.upperBound <= code.utf16.count && !token.range.isEmpty, "\(language) \(code)")
                    end = token.range.upperBound
                }
            }
            #expect(language.tokens(in: "").isEmpty)
        }
        #expect(read("a = \"open\nlet b", .swift) == ["s \"open", "k let"], "one that isn't finished stops with its line")
        #expect(read("let a // b\u{2028}let c", .swift) == ["k let", "c // b", "k let"], "lines within a block end this way")
    }

    @Test func longCodeIsQuick() {
        let code = (0..<500).map { "    let value\($0) = compute(\"text \($0)\", with: \($0)) // note" }.joined(separator: "\n")
        let clock = ContinuousClock()
        let time = (0..<5).map { _ in clock.measure { _ = CodeLanguage.swift.tokens(in: code) } }.min()!
        #expect(CodeLanguage.swift.tokens(in: code).count == 2000)
        #expect(time < .milliseconds(60), "\(time), and this is without the optimiser")
    }
}

struct CodeLanguageTests {
    @Test func namesAreUnderstood() {
        var block = Block(.code)
        #expect(block.language == nil && block.props.isEmpty)
        for (typed, kept) in [("Swift", "swift"), ("js", "javascript"), ("c++", "cpp"), ("swift title=\"x\"", "swift"), ("haskell", "haskell"), ("text", nil), ("", nil), ("sh", "bash")] {
            block.language = typed
            #expect(block.language == kept, "\(typed)")
        }
        block.language = nil
        #expect(block.props.isEmpty, "plain text is stored as it was before there were languages")
    }

    @Test func theLanguageSurvives() {
        var block = Block(.code, "let a = 1\n\n  b")
        block.language = "swift"
        #expect(Markdown.write([block]) == "```swift\nlet a = 1\n\n  b\n```")
        #expect(HTML.write([block]) == "<pre><code class=\"language-swift\">let a = 1\n\n  b</code></pre>")
        for read in [Markdown.read(Markdown.write([block])), HTML.read(HTML.write([block]))] {
            #expect(read.count == 1 && read[0].kind == .code && read[0].text == block.text && read[0].language == "swift")
        }
        #expect(Markdown.read("~~~ts\nx\n~~~")[0].language == "typescript" && Markdown.read("```\nx\n```")[0].props.isEmpty)
        #expect(HTML.read("<pre class=\"lang-py\"><code>x</code></pre><p class=\"language-x\">y</p>").map(\.language) == ["python", nil])
        #expect(Markdown.write([Block(.code, "x")]) == "```\nx\n```" && HTML.write([Block(.code, "x")]) == "<pre><code>x</code></pre>")
    }
}

struct ToggleTests {
    private let blocks = [Block(.toggle, "One"), Block(.paragraph, "a\nb", indent: 1), Block(.toggle, "Two", indent: 1), Block(.code, "x\n y", indent: 2), Block(.bullet, "c", indent: 1), Block(.bullet, "d", indent: 2), Block(.paragraph, "after")]
    private func shape(_ blocks: [Block]) -> [String] { blocks.map { "\($0.indent) \($0.kind.rawValue) \($0.text.plain)" } }

    @Test func markdownNestsWhatsInside() {
        #expect(Markdown.write(blocks) == "- One\n\n    a\\\n    b\n\n    - Two\n\n        ```\n        x\n         y\n        ```\n\n    - c\n        - d\n\nafter")
        #expect(Markdown.read("- a\n    ```\n    x\n      y\n    ```").last?.text == "x\n  y")
        #expect(Markdown.write([Block(.bullet, "a"), Block(.paragraph, "b", indent: 1)]) == "- a\n\nb", "as it was")
    }

    @Test func htmlReadsBack() {
        let html = HTML.write(blocks)
        #expect(html.hasPrefix("<details open><summary>One</summary><p>a<br>b</p><details open><summary>Two</summary><pre>") && html.hasSuffix("<ul><li>c</li><ul><li>d</li></ul></ul></details><p>after</p>"))
        #expect(shape(HTML.read(html)) == shape(blocks))
        let inList = [Block(.bullet, "a"), Block(.toggle, "b", indent: 1), Block(.divider, indent: 2), Block(.numbered, "c", indent: 2), Block(.bullet, "d"), Block(.toggle, ""), .table(BlockTable([["x", "y"]]))]
        #expect(shape(HTML.read(HTML.write(inList))) == shape(inList))
        var red = Block(.toggle, "t")
        red.color = .red
        #expect(HTML.read(HTML.write([red]))[0].color == .red)
    }

    @Test func detailsFromElsewhere() {
        #expect(shape(HTML.read("<details>\n <summary><h2>Big</h2></summary>\n <p>in</p>\n</details><p>out</p>")) == ["0 toggle Big", "1 paragraph in", "0 paragraph out"])
        #expect(shape(HTML.read("<details><p>in</p></details>")) == ["0 toggle ", "1 paragraph in"])
        #expect(shape(HTML.read("<summary>loose</summary>")) == ["0 toggle loose"])
        #expect(shape(HTML.read("<details><summary>a</summary><table><tr><td>x</td><td>y</td></tr></table></details>")) == ["0 toggle a", "1 table "])
    }
}

struct DateTests {
    /// Tuesday 29 December 2026, 14:05.
    private let now = DateStamp("2026-12-29T14:05")!.date(in: .gmt)
    private func reader(_ locale: String = "en_GB") -> DateReader { DateReader(now: now, locale: Locale(identifier: locale), zone: .gmt) }
    private func read(_ typed: String, _ locale: String = "en_GB") -> [String] { reader(locale).suggestions(for: typed).map(\.stamp.stored) }

    @Test func stampsAreStrict() {
        for text in ["2027-01-05", "2027-01-05T09:03", "2028-02-29"] { #expect(DateStamp(text)?.stored == text) }
        for text in ["2027-02-29", "2027-13-01", "2027-1-5", "2027-01-05T24:00", "2027-01-05T12:00:00Z", "", "today"] { #expect(DateStamp(text) == nil, "\(text)") }
        #expect(DateStamp("2027-01-05")!.words(Locale(identifier: "en_GB")) == "5 January 2027" && DateStamp("2027-01-05")!.words(Locale(identifier: "en_US")) == "January 5, 2027")
        #expect(DateStamp("2027-01-05T09:03")!.words(Locale(identifier: "en_GB")).contains("09:03") || DateStamp("2027-01-05T09:03")!.words(Locale(identifier: "en_GB")).contains("9:03"))
        let stamp = DateStamp("2027-01-05")!
        for zone in ["Pacific/Auckland", "America/Los_Angeles"].compactMap({ TimeZone(identifier: $0) }) { #expect(DateStamp(stamp.date(in: zone), in: zone) == stamp) }
    }

    @Test func wordsMeanDates() {
        #expect(reader().suggestions(for: "").map(\.title) == ["Today", "Tomorrow", "Yesterday", "Now"])
        #expect(read("") == ["2026-12-29", "2026-12-30", "2026-12-28", "2026-12-29T14:05"])
        #expect(read("Tod") == ["2026-12-29"] && read("tomorrow") == ["2026-12-30"])
        #expect(read("friday") == ["2027-01-01"] && read("next fri") == ["2027-01-08"] && read("last friday") == ["2026-12-25"])
        #expect(read("tuesday") == ["2027-01-05"] && read("last tuesday") == ["2026-12-22"] && read("next tuesday") == ["2027-01-05"])
        #expect(read("next monday") == ["2027-01-04"] && read("last monday") == ["2026-12-28"])
        #expect(read("vendredi", "fr_FR") == ["2027-01-01"])
    }

    @Test func datesInFull() {
        #expect(read("2027-01-05") == ["2027-01-05"] && read("2027-01") == ["2027-01-01"] && read("2027-02-30").isEmpty)
        for typed in ["3 March", "3rd march", "march 3", "3 mar", "3rd of March", "March 3rd"] { #expect(read(typed) == ["2027-03-03", "2026-03-03"], "\(typed)") }
        #expect(read("3 March 2030") == ["2030-03-03"] && read("march 3, 2030") == ["2030-03-03"] && read("3 march 31") == ["2031-03-03"])
        #expect(read("3 ma") == ["2027-03-03", "2027-05-03"] && read("30 december") == ["2026-12-30", "2025-12-30"])
        #expect(read("3") == ["2027-01-03"] && read("30") == ["2026-12-30"] && read("29 feb") == ["2028-02-29", "2024-02-29"])
        #expect(read("5/1") == ["2027-01-05", "2026-01-05"] && read("5/1", "en_US") == ["2027-05-01", "2026-05-01"] && read("25/12/26", "en_US") == ["2026-12-25"])
        #expect(read("3 märz", "de_DE") == ["2027-03-03", "2026-03-03"] && read("3 marz", "de_DE").count == 2)
        let first = reader().suggestions(for: "3 march")[0]
        #expect(first.title == "3 March 2027" && first.detail == "Wednesday")
    }

    @Test func otherWordsDont() {
        for typed in ["jack", "3 pigs", "42", "example.com", "5pm", "todayish", "99/99", "/", "march 3 x"] { #expect(read(typed).isEmpty, "\(typed)") }
    }

    @Test func aDateIsAStyle() throws {
        let stamp = DateStamp("2027-01-05")!, text = RichText([.init("on "), .init("5 January 2027", [.date(stamp), .bold]), .init(" at")])
        #expect(text.runs[1].styles.date == stamp && text.runs[1].styles.withoutDate == [.bold])
        #expect(try JSONDecoder().decode(RichText.self, from: JSONEncoder().encode(text)) == text)
        let html = HTML.write([Block(.paragraph, text)])
        #expect(html.contains("<time datetime=\"2027-01-05\"><strong>5 January 2027</strong></time>") && HTML.read(html)[0].text == text)
        #expect(HTML.read("<time datetime=\"2027-01-05T10:00:00Z\">soon</time>")[0].text == "soon")
        #expect(Markdown.write([Block(.paragraph, text)]) == "on **5 January 2027** at")
        var styles: Set<FormeModel.TextStyle> = [.date(stamp), .bold]
        styles.put(.date(DateStamp("2027-01-06")!))
        #expect(styles == [.bold, .date(DateStamp("2027-01-06")!)])
    }
}

/// Toggles with columns in them, and the other way round.
struct ToggleTreeTests {
    private func columns(_ left: [Block], _ right: [Block], indent: Int = 0) -> Block {
        var columns = Block.columns(2)
        columns.indent = indent
        columns.setContents(left, of: columns.parts[0].id)
        columns.setContents(right, of: columns.parts[1].id)
        return columns
    }

    private func block(_ words: String, _ indent: Int = 0, _ kind: BlockKind = .paragraph) -> Block { Block(kind, RichText(words), indent: indent) }
    private func shape(_ blocks: [Block]) -> [String] { blocks.map { "\($0.indent) " + ($0.kind.isContainer ? $0.contents.map { "\($0.indent)\($0.text.plain)" }.joined(separator: "|") : $0.text.plain) } }

    @Test func whatMovesInBecomesPartOfIt() {
        let tree = [block("T", 0, .toggle), block("a", 1), block("b", 1), columns([block("c")], [block("d"), block("e", 1)])]
        let d = tree[3].contents[1].id, e = tree[3].contents[2].id
        #expect(shape(BlockTree.move([d, e], to: .after(tree[1].id), in: tree)) == ["0 T", "1 a", "1 d", "2 e", "1 b", "0 c"])
        #expect(shape(BlockTree.move([d, e], to: .after(tree[0].id), in: tree)) == ["0 T", "1 d", "2 e", "1 a", "1 b", "0 c"])
        #expect(shape(BlockTree.move([d], to: .before(tree[0].id), in: tree)).prefix(2) == ["0 d", "0 T"])
        #expect(shape(BlockTree.move([e], to: .rightOf(tree[1].id), in: tree)) == ["0 T", "1 0a|0e", "1 b", "0 0c|0d"])
        // Lists are as they were.
        let list = [block("l", 0, .bullet), block("m", 1, .bullet), block("n", 1, .bullet), block("x")]
        #expect(shape(BlockTree.move([list[3].id], to: .after(list[1].id), in: list)) == ["0 l", "1 m", "0 x", "1 n"])
    }

    @Test func columnsTakenApartStayInIt() {
        var tree = [block("T", 0, .toggle), columns([block("a")], [block("b"), block("c", 1)], indent: 1), block("d", 1)]
        #expect(shape(BlockTree.dissolve(tree)) == ["0 T", "1 a", "1 b", "2 c", "1 d"])
        BlockTree.takeApart(tree[1].id, in: &tree)
        #expect(shape(tree) == ["0 T", "1 a", "1 b", "2 c", "1 d"])
    }

    @Test func writtenOutAndReadBack() {
        let tree = [block("T", 0, .toggle), columns([block("a"), block("x", 0, .bullet)], [block("t", 0, .toggle), block("b", 1)], indent: 1), block("c", 1), block("end")]
        #expect(Markdown.write(tree) == "- T\n\n    a\n\n    - x\n\n    - t\n\n        b\n\n    c\n\nend")
        let html = HTML.write(tree)
        #expect(html.components(separatedBy: "<details").count == 3 && html.components(separatedBy: "</details>").count == 3)
        #expect(html.hasSuffix("<p>c</p></details><p>end</p>"), "\(html)")
        #expect(shape(HTML.read(html)) == ["0 T", "1 a", "1 x", "1 t", "2 b", "1 c", "0 end"])
        let table = HTML.read("<details><summary>T</summary><table><tr><td>1</td><td>2</td></tr></table></details><p>end</p>")
        #expect(table.map(\.kind) == [.toggle, .table, .paragraph] && table.map(\.indent) == [0, 1, 0])
    }
}

struct EmojiTests {
    @Test func theBestComeFirst() {
        #expect(EmojiSearch.matches("fire").first?.emoji == "🔥" && EmojiSearch.matches("thumbs").map(\.emoji) == ["👍", "👎"])
        #expect(EmojiSearch.matches("tada").first?.emoji == "🎉" && EmojiSearch.matches("THUMBS_UP").first?.emoji == "👍")
        #expect(EmojiSearch.matches("heart").first?.emoji == "❤️" && EmojiSearch.matches("heart").count > 8)
        #expect(EmojiSearch.matches("zzzz").isEmpty && EmojiSearch.matches("").first?.emoji == "😀" && EmojiSearch.matches("a", limit: 5).count == 5)
        #expect(EmojiSearch.named("thumbs_up")?.emoji == "👍" && EmojiSearch.named("rocket")?.emoji == "🚀" && EmojiSearch.named("rock") == nil)
    }

    @Test func theListIsSound() {
        let all = EmojiSearch.matches("", limit: 1000)
        #expect(all.count > 330 && Set(all.map(\.emoji)).count == all.count && Set(all.map(\.name)).count == all.count)
        for match in all { #expect(match.emoji.count == 1 && match.emoji.unicodeScalars.contains { $0.value > 127 } && match.name.isEmpty == false, "\(match)") }
    }
}
