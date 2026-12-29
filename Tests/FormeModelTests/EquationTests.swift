import Foundation
import Testing
@testable import FormeModel

@Suite struct EquationTests {
    static let good = [
        #"x = \frac{-b \pm \sqrt{b^2-4ac}}{2a}"#, #"\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}"#, #"\int_{-\infty}^\infty e^{-x^2}\,dx"#, #"\prod\limits_{i=1}^n a_i"#,
        #"\lim_{x \to 0} \frac{\sin x}{x}"#, #"\left( \frac{a}{b} \right)^2"#, #"\bigl( \Bigl[ \biggl\{ x \biggr\} \Bigr] \bigr)"#, #"\left. \frac{df}{dx} \right|_{x=0}"#,
        #"\begin{pmatrix} a & b \\ c & d \end{pmatrix}"#, #"\begin{cases} 1 & \text{if } x > 0 \\ 0 & \text{otherwise} \end{cases}"#, #"\begin{aligned} a &= b \\ &= c \end{aligned}"#,
        #"\hat{x} \bar x \vec{v} \dot q \ddot q \tilde n \overline{AB} \underline{x} \widehat{abc}"#, #"\mathbb{R} \mathbf{x} \mathrm{d} \mathcal{L} \mathfrak{g} \mathsf{A} \mathtt{x}"#,
        #"\alpha\beta\gamma\Gamma\varepsilon"#, #"a \le b \neq c \approx d \in \mathbb{Z} \subseteq E"#, #"A \to B \Rightarrow C \iff D \xrightarrow{f} E"#, #"\sqrt[3]{x}"#, #"f'(x) + f''(x)"#, "x_1^2",
        #"\binom{n}{k}"#, #"\overbrace{a+b}^{n}"#, #"a \quad b \, c \; d \! e"#, #"\begin{array}{|c|c|} \hline a & b \\ \hline \end{array}"#, ##"50\% \$5 \{a\} \#1"##, "x^2 % a comment", "f’(x) − 1",
    ]

    @Test(arguments: good) func reads(_ source: String) {
        let equation = Equation(source)
        #expect(equation.content != nil && equation.problem == nil, "\(String(describing: equation.problem))")
        #expect(!equation.spoken.isEmpty && !equation.spoken.contains("\\"))
        #expect(equation.mathML(isBlock: true)?.hasPrefix("<math") == true)
    }

    @Test func saysWhatItCannotRead() {
        #expect(Equation(#"x + \foo"#).problem == .unknown(#"\foo"#))
        #expect(Equation(#"\begin{tikzpicture} \end{tikzpicture}"#).problem == .unknownEnvironment("tikzpicture"))
        for source in [#"\frac{a}"#, "{a", "a}", "x^", "x^a^b", #"\left( a"#, #"a \right)"#, #"\begin{matrix} a"#, #"\end{matrix}"#, "a & b }", #"\"#, #"\sqrt[3"#, "_"] {
            let equation = Equation(source)
            #expect(equation.content == nil && equation.problem?.message.isEmpty == false, "\(source)")
        }
        #expect(Equation("").isEmpty && Equation("  \n ").isEmpty && Equation("").problem == nil)
    }

    @Test(.timeLimit(.minutes(1))) func neverHangsOrCrashes() {
        for piece in ["{", #"\frac{"#, #"\sqrt{"#, "x^{", #"\left("#, #"\begin{matrix}"#, "[", #"\hat"#, "'", "^", #"\sqrt["#, #"\not"#, #"\text{"#, #"\begin{"#, "&", #"\\"#, #"\limits"#, #"\hline"#] {
            for count in [1, 19, 21, 1000, 100_000] { _ = Equation(String(repeating: piece, count: count)).spoken }
        }
        #expect(Equation(String(repeating: "{", count: 200) + "x" + String(repeating: "}", count: 200)).problem == .tooDeep)
        #expect(Equation(String(repeating: "x", count: 9000)).problem == .tooLong)
        let pieces = ["{", "}", "[", "]", "^", "_", "&", "\\", #"\\"#, #"\frac"#, #"\sqrt"#, #"\left"#, #"\right"#, "(", ")", "|", #"\begin{cases}"#, #"\end{cases}"#, #"\begin{array}"#, "{c|c}", #"\hline"#, "x", "1", " ", "'", #"\text"#, #"\sum"#, #"\limits"#, "é", "👩‍👩‍👧", "$", "%", "\n", #"\mathbb"#, #"\hat"#, #"\not"#, "\u{0301}", #"\overset"#, #"\big"#, #"\middle"#]
        var random = SystemRandomNumberGenerator()
        for _ in 0..<4000 {
            let source = (0..<Int.random(in: 1...24, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            let equation = Equation(source)
            #expect((equation.content == nil) == (equation.problem != nil) || equation.isEmpty, "\(source)")
            _ = (equation.spoken, equation.mathML(isBlock: false), InlineEquation.pieces(in: InlineEquation.wrapped(source)))
            _ = (Markdown.read(source), Markdown.read("$" + source + "$"), HTML.read("<math>" + source))
        }
    }

    @Test func isSpokenAsWords() {
        #expect(Equation(#"\frac{1}{2}"#).spoken == "1 over 2")
        #expect(Equation("x^2 + 1 = 0").spoken == "x squared plus 1 equals 0")
        #expect(Equation(#"\sqrt{x}"#).spoken.hasPrefix("square root of x"))
        #expect(Equation(#"3.14 \times 10^2"#).spoken == "3.14 times 10 squared")
        #expect(Equation(#"\begin{vmatrix} a & b \\ c & d \end{vmatrix}"#).spoken.contains("determinant"))
        #expect(!Equation(#"\sqrt{\sqrt{x}}"#).spoken.contains(",,"))
    }

    // MARK: Money

    @Test func pricesAreNotMaths() {
        for line in ["$5 and $10", "It costs $5.", "$5-$10", "$5, $10 and $15", "US$5 or A$7", "from $1,000 to $2,000", "$HOME/$USER", "$USER$", "$$$", "$ 5 $", "a $5 b$ c", "$5/$6", "$5 + $6", "$5=$6", "$5 (or $6)", "between $20 and $30, or $40", "paid $5 for x and $6 for y", "$5M and $6M", "$100$", "Up to $5k–$10k", "$a and $b", "$PATH:$HOME"] {
            let blocks = Markdown.read(line)
            #expect(blocks == [Block(id: blocks[0].id, .paragraph, RichText(line))] , "\(line)")
            #expect(blocks[0].text.runs.allSatisfy { $0.equations == nil }, "\(line)")
            #expect(blocks[0].text.plain == line, "\(line)")
        }
    }

    // MARK: Markdown

    private func trip(_ blocks: [Block]) -> [Block] { Markdown.read(Markdown.write(blocks)) }
    private func content(_ blocks: [Block]) -> [String] { blocks.map { "\($0.kind.rawValue) " + $0.text.runs.map { "\($0.styles.map(\.rawValue).sorted())\($0.text)" }.joined(separator: "|") } }

    @Test func readsMarkdown() {
        #expect(content(Markdown.read("Where $x^2$ is")) == [#"paragraph []Where |["equation"]$x^2$|[] is"#])
        #expect(content(Markdown.read(#"Where \(x\) is"#)) == [#"paragraph []Where |["equation"]$x$|[] is"#])
        #expect(content(Markdown.read("$$\nx^2\n$$")) == ["equation []x^2"])
        #expect(content(Markdown.read("$$ x^2 $$")) == ["equation []x^2"])
        #expect(content(Markdown.read("\\[\nx^2\n\\]")) == ["equation []x^2"])
        #expect(content(Markdown.read("a\n\n$$\na\n\nb\n$$\n\nb")).count == 3)
        #expect(content(Markdown.read("**bold $x_1$**")) == [#"paragraph ["bold"]bold |["bold", "equation"]$x_1$"#])
        #expect(Markdown.read("`$x$`")[0].text.runs[0].styles == [.code])
        #expect(Markdown.read("$$\nnever closed").map(\.text.plain).joined().contains("never closed"))
    }

    @Test func goesThroughMarkdownAndHTML() {
        let formulas = Self.good + [#"\foo{x}"#, "a|b", "a*b*c", "x_1 y_2", "5", "a", "a ", #"\frac{a}{b}\\ c &= d"#, "<b> & \"c\"", "a `b"]
        for source in formulas {
            let block = Block.equation(source), line = Block(.paragraph, RichText([.init("Cost $5, "), .equation(source), .init(" and $6 "), .equation(source, [.bold]), .equation("y")]))
            for (name, back) in [("Markdown", trip([block, line])), ("HTML", HTML.read(HTML.write([block, line])))] {
                #expect(content(back) == content([Block.equation(source.trimmingCharacters(in: .whitespacesAndNewlines)), line]), "\(name): \(source)\n\(name == "HTML" ? HTML.write([block, line]) : Markdown.write([block, line]))")
            }
        }
    }

    @Test func wordsThatLookLikeMathsStayWords() {
        for words in ["$x^2$", "a $x$ b", "$$", "$$x$$", #"\(x\)"#, "$`x`$"] {
            let block = Block(.paragraph, RichText(words))
            #expect(content(trip([block])) == content([block]), "\(words): \(Markdown.write([block]))")
        }
    }

    @Test func staysInItsTableCell() {
        let table = BlockTable([[RichText([.equation("|x|")]), RichText("b")]])
        let back = trip([.table(table)])
        #expect(back.count == 1 && back[0].table?.columnCount == 2)
        #expect(back[0].table?.rows[0][0].runs.first?.equations == [#"\vert x\vert"#])
    }

    // MARK: HTML

    @Test func writesMathML() {
        let html = HTML.write([.equation(#"\frac{a}{b}"#), Block(.paragraph, RichText([.equation("x<y")])), .equation(#"\foo<"#)])
        #expect(html.contains("<mfrac>") && html.contains("display=\"block\"") && html.contains("x&lt;y") && html.contains(#"\foo&lt;"#))
        #expect(!html.contains("<foo"))
    }

    // MARK: Kept

    @Test func olderDocumentsAreAsTheyWere() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let block = Block(.paragraph, RichText("Costs $5"))
        #expect(!String(decoding: try encoder.encode(BlockDocument([block])), as: UTF8.self).contains("equation"))
        let formula = Block(.paragraph, RichText([.init("a "), .equation("x^2")]))
        #expect(try JSONDecoder().decode(Block.self, from: encoder.encode(formula)) == formula)
        #expect(formula.text.plain == "a $x^2$" && Block.equation("x^2").texts.map(\.plain) == ["x^2"])
    }

    @Test func aFormulaCutInHalfIsWords() {
        for text in ["$x", "x$", "$", "$$", "$x$y", "$x\\$", "a"] { #expect(InlineEquation.pieces(in: text) == nil, "\(text)") }
        #expect(InlineEquation.pieces(in: "$x$$y$")?.map(\.source) == ["x", "y"])
        #expect(InlineEquation.wrapped("a$b") == "$a\\$b$" && InlineEquation.wrapped("$x$") == "$x$" && InlineEquation.wrapped("a\nb") == "$a b$")
    }

    @Test func arentCountedAsWords() {
        #expect(WordCount([Block(.paragraph, RichText([.init("One two "), .equation("a + b")])), .equation("a b c d")]).words == 2)
    }

    // MARK: Beside toggles, dates and code

    @Test func stayInTheirToggle() {
        var red = Block.equation("a\n+ b")
        (red.color, red.indent) = (.red, 1)
        let blocks = [Block(.toggle, RichText([.init("Sum "), .equation("x^2")])), red, Block(.toggle, "In", indent: 1), Block(.equation, "c", indent: 2), Block(.paragraph, RichText([.equation("d")]), indent: 1), .equation("e")]
        func shape(_ blocks: [Block]) -> [String] { blocks.map { "\($0.indent) \($0.kind.rawValue) \($0.text.plain)" } }
        let html = HTML.read(HTML.write(blocks))
        #expect(shape(html) == shape(blocks) && html[1].color == .red && html[0].text == blocks[0].text)
        let markdown = Markdown.write(blocks)
        #expect(markdown == "- Sum $x^2$\n\n    $$\n    a\n    + b\n    $$\n\n    - In\n\n        $$\n        c\n        $$\n\n    $d$\n\n$$\ne\n$$")
        #expect(Markdown.read(markdown).map(\.kind) == [.bullet, .equation, .bullet, .equation, .paragraph, .equation], "Markdown has no toggles to read")
        #expect(Markdown.read(markdown).filter { $0.kind == .equation }.map(\.text.plain) == ["a\n+ b", "c", "e"])
        #expect(shape(HTML.read("<details><math display=\"block\"><annotation encoding=\"application/x-tex\">x</annotation></math></details>")) == ["0 toggle ", "1 equation x"])
        #expect(HTML.read("<details><summary><math display=\"block\" alttext=\"x\"></math></summary></details>").map(\.kind) == [.toggle])
    }

    @Test func besideADate() {
        let stamp = DateStamp("2027-01-05")!, text = RichText([.equation("x"), .init("5 January 2027", [.date(stamp)]), .equation("y^2"), .init(" $5")])
        #expect(HTML.read(HTML.write([Block(.paragraph, text)])).map(\.text) == [text])
        let back = Markdown.parse(Markdown.inline(text))
        #expect(back.plain == text.plain && back.runs.compactMap(\.equations) == [["x"], ["y^2"]])
        #expect(HTML.read("<p><time datetime=\"2027-01-05\"><math alttext=\"x\"></math></time></p>").first?.text.runs.first?.styles == [.equation])
    }

    @Test func dollarsInCodeAreCode() {
        let code = "echo $x$ $HOME\n$$\na\n$$"
        var block = Block(.code, RichText(code))
        block.language = "bash"
        for back in [Markdown.read(Markdown.write([block])), HTML.read(HTML.write([block]))] { #expect(back.count == 1 && back[0].text == RichText(code) && back[0].language == "bash") }
        #expect(HTML.read("<pre><code><span class=\"math\">a</span> $x$</code></pre>").map(\.text) == [RichText("a $x$")])
        let inline = RichText([.init("$x$", [.code]), .init(" is "), .equation("x")])
        #expect(Markdown.parse(Markdown.inline(inline)) == inline)
    }
}
