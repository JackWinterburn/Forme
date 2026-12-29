#if canImport(UIKit)
import CoreText
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct EquationTests {
    private func runs(_ typist: Typist, _ block: Int = 0) -> [String] { typist.view.blocks[block].text.runs.map { ($0.equations != nil ? "=" : "") + $0.text } }

    private func finish(_ typist: Typist, _ source: String?) throws {
        let editor = try #require(typist.view.equationEditor)
        editor.loadViewIfNeeded()
        if let source { editor.field.text = source; editor.finish() } else { editor.cancel() }
        #expect(typist.view.equationEditor == nil)
    }

    // MARK: Font and layout

    @Test func theSystemHasAMathsFont() {
        #expect(MathFont.standard.hasTable)
        #expect(CTFontCopyPostScriptName(MathFont.standard.sized(20)) as String == "STIXTwoMath-Regular")
    }

    @Test func laysOutWithoutAMathsFontToo() throws {
        let source = #"\sqrt{\frac{\sum_{i=1}^n x_i^2}{\left(\begin{matrix} a & b \\ c & d \end{matrix}\right)}} + \hat{x}"#, content = try #require(Equation(source).content)
        for name in ["STIXTwoMath-Regular", "TimesNewRomanPSMT"] {
            let box = EquationLayout.box(content, size: 20, isDisplay: true, font: MathFont(CTFontCreateWithName(name as CFString, 20, nil)))
            #expect(box.width > 60 && box.width < 400 && box.ascent > 20 && box.descent > 10, "\(name)")
        }
    }

    // MARK: Blocks

    @Test func dollarsOnAnEmptyLineStartAnEquation() throws {
        let typist = Typist([Block(.paragraph, "One"), Block()])
        typist.caret(1, 0)
        typist.type("$$")
        try finish(typist, #"\frac{a}{b}"#)
        #expect(typist.view.blocks.contains { $0.kind == .equation && $0.text.plain == #"\frac{a}{b}"# })
        #expect(typist.view.blocks[0].text.plain == "One")
        typist.check()
        typist.editor.run(.undo)
        #expect(!typist.view.blocks.contains { $0.kind == .equation })
        typist.editor.run(.redo)
        #expect(typist.view.blocks.contains { $0.kind == .equation })
    }

    @Test func leftEmptyItAddsNothing() throws {
        for source in [nil, "", "  "] as [String?] {
            let typist = Typist([Block(.paragraph, "One")])
            typist.caret(0, 3)
            typist.editor.run(.turnInto(.equation))
            try finish(typist, source)
            #expect(typist.view.blocks.map(\.text.plain) == ["One"])
        }
    }

    @Test func editsAndColoursABlock() throws {
        let typist = Typist([Block(.paragraph, "One"), .equation("x"), Block()])
        let id = typist.view.blocks[1].id
        #expect(typist.view.focus(embed: id))
        #expect(typist.view.equationEditor?.source == "x")
        try finish(typist, nil)
        #expect(typist.view.block(id)?.text.plain == "x")
        typist.view.editEquation(id)
        try finish(typist, "x+1")
        #expect(typist.view.block(id)?.text.plain == "x+1")
        typist.editor.run(.undo)
        #expect(typist.view.block(id)?.text.plain == "x")
        typist.caret(1, 0)
        typist.editor.run(.blockColor(.text(.red)))
        #expect(typist.view.block(id)?.color == .red && typist.editor.state.blockColor == .red)
        typist.editor.run(.duplicate)
        #expect(typist.view.blocks.filter { $0.kind == .equation && $0.text.plain == "x" }.count == 2)
        typist.view.editEquation(id)
        try finish(typist, "")
        #expect(typist.view.blocks.filter { $0.kind == .equation }.count == 1)
        typist.check()
    }

    @Test func aWideOneScrollsAndPrintsToFit() throws {
        let wide = Block.equation((1...40).map { "x_{\($0)}" }.joined(separator: " + "))
        let typist = Typist([wide, Block(.paragraph, "After")])
        typist.view.layoutIfNeeded()
        let view = try #require(typist.view.embedViews[wide.id]?.view as? EquationBlockView)
        view.layoutIfNeeded()
        #expect(view.equation.isScrollable)
        #expect(view.accessibilityLabel?.hasPrefix("Equation: x sub 1 plus x sub 2") == true)
        #expect(view.options.count == 1)
        let height = EquationEmbed().height(wide, width: 300, theme: typist.view.theme)
        #expect(height > 40 && height < 80)
        let data = BlockRenderer(BlockDocument([wide]), width: 300) { _ in nil }.pdf(title: "Wide")
        #expect(PDFDocument(data: data)?.pageCount == 1)
    }

    @Test func pastesMarkdown() {
        let typist = Typist([Block()])
        typist.view.insert(markdown: "Where $x^2$ is $5 or $6:\n\n$$\n\\frac{a}{b}\n$$")
        #expect(typist.view.blocks.first?.text.runs.compactMap(\.equations) == [["x^2"]])
        #expect(typist.view.blocks.contains { $0.kind == .equation && $0.text.plain == #"\frac{a}{b}"# })
        typist.check()
    }

    @Test func workInColumns() throws {
        var columns = Block.columns(2)
        let equation = Block.equation("x"), words = Block()
        columns.setContents([words, equation], of: columns.parts[0].id)
        let typist = Typist(BlockTree.flatten([columns, Block()]))
        typist.window.makeKeyAndVisible()
        for _ in 0..<3 { typist.view.setNeedsLayout(); typist.view.host?.layoutIfNeeded(); typist.view.layoutIfNeeded(); typist.view.partTexts.forEach { $0.container?.layoutIfNeeded(); $0.layoutIfNeeded() } }
        let part = try #require(typist.editor.text(holding: equation.id))
        #expect(part.isPart && part.becomeFirstResponder())
        part.select(.init(words.id, 0))
        for character in "a $y_1$".map(String.init) where part.textView(part, shouldChangeTextIn: part.selectedRange, replacementText: character) { part.insertText(character) }
        #expect(typist.editor.block(words.id)?.text.runs.compactMap(\.equations) == [["y_1"]])
        #expect(typist.editor.document.blocks.contains { $0.text.plain == "a $y_1$" })
        part.layoutIfNeeded()
        let view = try #require(part.embedViews[equation.id]?.view as? EquationBlockView)
        view.edit()
        let editor = try #require(part.equationEditor)
        editor.loadViewIfNeeded()
        editor.field.text = "z"
        editor.finish()
        #expect(typist.editor.block(equation.id)?.text.plain == "z")
        #expect(WordCount(typist.view.blocks).words == 1)
        typist.editor.run(.undo)
        #expect(typist.editor.block(equation.id)?.text.plain == "x")
    }

    // MARK: Within a line

    @Test func typingDollarsMakesAFormula() {
        let typist = Typist([Block()])
        typist.type("So $x^2$ is")
        #expect(runs(typist) == ["So ", "=$x^2$", " is"])
        typist.editor.run(.undo)
        typist.check()
        while typist.editor.state.canUndo { typist.editor.run(.undo) }
        #expect(typist.view.blocks[0].text.isEmpty)
        while typist.editor.state.canRedo { typist.editor.run(.redo) }
        #expect(runs(typist) == ["So ", "=$x^2$", " is"])
        typist.check()
    }

    @Test func leavesPricesAlone() {
        for words in ["It is $5 and $10 now", "$5-$10 each", "from $5 to $6", "US$5$", "$HOME/$USER"] {
            let typist = Typist([Block()])
            typist.type(words)
            #expect(runs(typist) == [words])
        }
    }

    @Test func marksInAFormulaStyleNothing() {
        let typist = Typist([Block()])
        typist.type(#"$\hat{x}_i + \hat{y}_j$ and $a_1$ *b*"#)
        #expect(runs(typist) == [#"=$\hat{x}_i + \hat{y}_j$"#, " and ", "=$a_1$", " ", "b"])
        #expect(typist.view.blocks[0].text.runs.last?.styles == [.italic])
    }

    private func sample() -> Typist {
        let typist = Typist([Block(.paragraph, RichText([.init("ab "), .equation(#"\frac{a}{b}"#), .init(" cd")]))])
        _ = typist.view.becomeFirstResponder()
        typist.view.layoutIfNeeded()
        return typist
    }

    @Test func theCaretGoesPastInOneStep() throws {
        let typist = sample(), view = typist.view, whole = NSRange(location: 3, length: 13)
        let before = try #require(view.position(from: view.beginningOfDocument, offset: 3)), after = try #require(view.position(from: view.beginningOfDocument, offset: 16))
        #expect(view.position(from: before, in: .right, offset: 1).map { view.offset(from: view.beginningOfDocument, to: $0) } == 16)
        #expect(view.position(from: after, in: .left, offset: 1).map { view.offset(from: view.beginningOfDocument, to: $0) } == 3)
        for inside in 4..<16 {
            view.selectedRange = NSRange(location: 0, length: 0)
            view.selectedRange = NSRange(location: inside, length: 0)
            #expect([3, 16].contains(view.selectedRange.location))
            view.selectedRange = NSRange(location: 0, length: inside)
            #expect(view.selectedRange == NSRange(location: 0, length: 16))
            view.selectedRange = NSRange(location: inside, length: 18 - inside)
            #expect(view.selectedRange == NSRange(location: 3, length: 15))
        }
        #expect(view.aroundEquations(NSRange(location: 1, length: 14), from: NSRange(location: 1, length: 15)) == NSRange(location: 1, length: 2))
        #expect(view.equation(at: 3)?.range == whole && view.equation(at: 16)?.range == whole && view.equation(at: 2) == nil)
        // What's drawn is a picture's place, and the text is as it was.
        #expect(view.string.substring(with: whole) == #"$\frac{a}{b}$"#)
        let width = view.caretRect(for: after).minX - view.caretRect(for: before).minX
        #expect(width > 5 && width < 25)
    }

    @Test func aTallOneMakesRoom() throws {
        let source = #"\frac{\frac{a}{b}}{\frac{c}{d}}"#, looks: [(Set<TextStyle>, String?)] = [([], nil), ([.bold], nil), ([.color(.red)], nil), ([.highlight], nil), ([.underline, .strikethrough], nil), ([], "https://apple.com")]
        let small = RichText.Run.equation("x")
        for (styles, link) in looks {
            let tall = RichText.Run.equation(source, styles, link: link)
            for (name, runs) in [("among words", [.init("ab "), tall, .init(" cd")]), ("first", [tall, .init(" cd")]), ("last", [.init("ab "), tall]), ("alone", [tall]), ("before another", [tall, small]), ("after another", [small, tall]), ("bold after", [tall, .init("cd", [.bold])])] as [(String, [RichText.Run])] {
                let typist = Typist([Block(.paragraph, RichText(runs))]), manager = try #require(typist.view.textLayoutManager)
                manager.ensureLayout(for: manager.documentRange)
                let line = try #require(manager.textLayoutFragment(for: manager.documentRange.location)?.textLineFragments.first), box = try #require(EquationSetting.of(source, with: typist.view.theme.font(.paragraph), isDisplay: false).box)
                #expect(line.typographicBounds.height > box.height - 1, "\(name) \(styles) \(link ?? "")")
            }
        }
    }

    @Test func deletesWhole() {
        let typist = sample()
        typist.caret(0, 16)
        typist.delete()
        #expect(typist.page == ["ab | cd"])
        typist.editor.run(.undo)
        #expect(runs(typist) == ["ab ", #"=$\frac{a}{b}$"#, " cd"])
        // As deleting back to the start of a word would.
        #expect(!typist.view.textView(typist.view, shouldChangeTextIn: NSRange(location: 10, length: 6), replacementText: ""))
        #expect(typist.page == ["ab | cd"])
        typist.check()
    }

    @Test func whatIsLeftOfOneCutInHalfIsWords() {
        let typist = sample()
        typist.view.textStorage.replaceCharacters(in: NSRange(location: 8, length: 8), with: "")
        typist.view.textViewDidChange(typist.view)
        #expect(typist.view.blocks[0].text.runs.allSatisfy { !$0.styles.contains(.equation) })
        typist.check()
    }

    @Test func typingBesideOneIsWords() {
        for (place, expected) in [(3, ["ab x", #"=$\frac{a}{b}$"#, " cd"]), (16, ["ab ", #"=$\frac{a}{b}$"#, "x cd"])] {
            let typist = sample()
            typist.caret(0, place)
            typist.type("x")
            #expect(runs(typist) == expected)
        }
    }

    @Test func returnBesideOneSplits() {
        let typist = sample()
        typist.caret(0, 16)
        typist.type("\n")
        #expect(runs(typist) == ["ab ", #"=$\frac{a}{b}$"#] && runs(typist, 1) == [" cd"])
        typist.delete()
        #expect(runs(typist) == ["ab ", #"=$\frac{a}{b}$"#, " cd"])
        typist.check()
    }

    @Test func makesOneFromTheSelection() throws {
        let typist = Typist([Block(.paragraph, "so x^2 is")])
        typist.caret(0, 3, to: (0, 6))
        typist.editor.run(.inlineEquation)
        #expect(typist.view.equationEditor == nil && runs(typist) == ["so ", "=$x^2$", " is"])
        // Again, and it's changed.
        typist.editor.run(.inlineEquation)
        #expect(typist.view.equationEditor?.source == "x^2")
        try finish(typist, "y")
        #expect(runs(typist) == ["so ", "=$y$", " is"])
        typist.editor.run(.inlineEquation)
        try finish(typist, "")
        #expect(runs(typist) == ["so  is"])
        typist.caret(0, 3)
        typist.editor.run(.inlineEquation)
        try finish(typist, nil)
        #expect(runs(typist) == ["so  is"])
        typist.check()
    }

    @Test func wordsThatCannotBeReadAreAskedAbout() throws {
        let typist = Typist([Block(.paragraph, #"so \foo is"#)])
        typist.caret(0, 3, to: (0, 7))
        typist.editor.run(.inlineEquation)
        #expect(typist.view.equationEditor?.source == #"\foo"#)
        try finish(typist, nil)
        #expect(runs(typist) == [#"so \foo is"#])
    }

    @Test func copiesAsItself() throws {
        let typist = sample()
        typist.caret(0, 0, to: (0, 16))
        let blocks = typist.view.selectedBlocks
        #expect(blocks[0].text.plain == #"ab $\frac{a}{b}$"#)
        typist.caret(0, 19)
        typist.view.insert(try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(blocks)))
        #expect(typist.view.blocks[0].text.runs.filter { $0.equations != nil }.count == 2)
        typist.check()
    }

    @Test func stylesGoOnTop() {
        let typist = sample()
        typist.caret(0, 0, to: (0, 19))
        typist.editor.run(.style(.bold))
        typist.editor.run(.color(.text(.blue)))
        #expect(typist.view.blocks[0].text.runs.compactMap(\.equations) == [[#"\frac{a}{b}"#]])
        #expect(typist.view.blocks[0].text.runs.allSatisfy { $0.styles.contains(.bold) && $0.styles.color == .blue })
        typist.editor.run(.turnInto(.heading1))
        typist.editor.run(.turnInto(.code))
        #expect(typist.page[0].contains(#"$\frac{a}{b}$"#))
        typist.check()
    }

    @Test func isReadOut() {
        let typist = sample()
        #expect(typist.view.spokenText == "ab a over b cd\n")
    }

    @Test func tableCellsKeepTheSource() {
        let typist = Typist([.table(BlockTable([[RichText([.equation("x")]), RichText()]]))])
        typist.view.layoutIfNeeded()
        #expect(typist.view.blocks[0].table?.rows[0][0].runs.first?.equations == ["x"])
    }

    @Test func survivesAnything() {
        var random = SystemRandomNumberGenerator()
        let typist = Typist([Block(.paragraph, RichText([.init("a "), .equation("x^2"), .equation(#"\foo"#), .init(" b")])), .equation("y"), Block(.bullet, RichText([.equation(#"\sqrt{2}"#)]))])
        for step in 0..<250 {
            let end = typist.view.string.length, from = Int.random(in: 0..<end, using: &random), to = Bool.random(using: &random) ? from : Int.random(in: 0..<end, using: &random)
            typist.view.selectedRange = NSRange(location: min(from, to), length: abs(from - to))
            switch Int.random(in: 0..<9, using: &random) {
            case 0: typist.delete()
            case 1: typist.type("\n")
            case 2: typist.type("$a_1$ ")
            case 3: typist.type("x")
            case 4: typist.editor.run(.undo)
            case 5: typist.editor.run(.redo)
            case 6: typist.editor.run(.style(.bold))
            case 7: typist.view.insert([Block(.paragraph, RichText([.equation("z")]))])
            default: typist.editor.run([.moveUp, .moveDown, .duplicate, .indent].randomElement(using: &random)!)
            }
            if typist.view.equationEditor != nil { typist.view.equationEditor?.cancel() }
            typist.view.layoutIfNeeded()
            typist.check("step \(step)")
            for run in typist.view.blocks.flatMap(\.text.runs) where run.styles.contains(.equation) { #expect(run.equations != nil, "step \(step): \(run.text)") }
        }
    }

    // MARK: Beside dates, emoji, code and toggles

    @Test func typedBesideTheOtherMarks() {
        let today = DateStamp(.now).words()
        for (typed, expected) in [
            ("@tod\n $x$", [today, " ", "=$x$"]), ("$x$ @tod\n", ["=$x$", " ", today]), ("$x$ :rocket: $y$", ["=$x$", " 🚀 ", "=$y$"]),
            ("$a :be$ c", ["=$a :be$", " c"]), ("@$x$ b", ["@", "=$x$", " b"]), ("$x$: b", ["=$x$", ": b"]), (":$x$", [":", "=$x$"]), ("me@$5 and $6", ["me@$5 and $6"]),
        ] {
            let typist = Typist([Block()])
            typist.type(typed)
            #expect(runs(typist) == expected && !typist.view.isPicking, "\(typed): \(runs(typist))")
            typist.check()
            while typist.editor.state.canUndo { typist.editor.run(.undo) }
            #expect(typist.view.blocks[0].text.isEmpty, "\(typed)")
        }
    }

    /// `$x^2$5 January 2027$y$ z`, with the date from 5 to 19.
    private func dated() -> Typist {
        let stamp = DateStamp("2027-01-05")!
        return Typist([Block(.paragraph, RichText([.equation("x^2"), .init("5 January 2027", [.date(stamp)]), .equation("y"), .init(" z")]))])
    }

    private func dates(_ typist: Typist) -> Int { typist.view.blocks[0].text.runs.filter { $0.styles.date != nil }.count }

    @Test func deletedBesideADate() {
        let typist = dated(), whole = runs(typist)
        typist.caret(0, 22)
        typist.delete()
        #expect(runs(typist) == ["=$x^2$", "5 January 2027", " z"] && dates(typist) == 1)
        typist.delete()
        #expect(runs(typist) == ["=$x^2$", " z"])
        typist.delete()
        #expect(runs(typist) == [" z"])
        for _ in 0..<3 { typist.editor.run(.undo) }
        #expect(runs(typist) == whole && dates(typist) == 1)
        // From the middle of the date to the middle of the formula after it.
        typist.view.selectedRange = NSRange(location: 7, length: 13)
        #expect(typist.view.selectedRange == NSRange(location: 7, length: 15))
        typist.delete()
        #expect(runs(typist) == ["=$x^2$", "5 z"] && dates(typist) == 0, "\(runs(typist))")
        typist.editor.run(.undo)
        #expect(runs(typist) == whole && dates(typist) == 1)
        typist.check()
    }

    @Test func typedAndCopiedBesideADate() {
        let typist = dated(), whole = typist.view.blocks[0].text
        for place in [5, 19] {
            typist.caret(0, place)
            typist.type("q")
            #expect(dates(typist) == 1 && typist.view.blocks[0].text.runs.compactMap(\.equations).count == 2 && typist.view.blocks[0].text.runs.contains { $0.text == "q" && $0.styles.isEmpty }, "\(place)")
            typist.editor.run(.undo)
        }
        #expect(typist.view.blocks[0].text == whole)
        typist.caret(0, 0, to: (0, 22))
        let copied = typist.view.selectedBlocks
        #expect(HTML.read(HTML.write(copied)).map(\.text) == copied.map(\.text))
        typist.caret(0, 24)
        typist.view.insert(copied)
        #expect(dates(typist) == 2 && typist.view.blocks[0].text.runs.compactMap(\.equations).count == 4)
        typist.check()
    }

    @Test func madeOfPartOfADate() {
        let typist = dated()
        typist.caret(0, 5, to: (0, 6))
        typist.editor.run(.inlineEquation)
        #expect(typist.view.blocks[0].text.runs.first?.equations == ["x^2", "5"] && dates(typist) == 0, "\(runs(typist))")
        #expect(typist.view.blocks[0].text.runs.allSatisfy { $0.styles.date == nil })
        typist.editor.run(.undo)
        #expect(dates(typist) == 1)
        typist.check()
    }

    @Test func dollarsInCodeStayDollars() {
        let typist = Typist()
        typist.type("```bash\necho $x$ $HOME\n$$")
        #expect(typist.page == ["` echo $x$ $HOME\n$$|"] && typist.view.blocks[0].language == "bash" && typist.view.equationEditor == nil)
        #expect(typist.view.blocks[0].text.runs.count == 1)
        typist.view.layoutIfNeeded()
        let fragment = typist.view.visibleBlocks()[0].fragment
        #expect(fragment.writtenLines.allSatisfy { $0.attributedString.string.contains("$") })
        // A formula in what becomes code is its source, a character at a time.
        let turned = dated()
        turned.caret(0, 0)
        turned.editor.run(.turnInto(.code))
        turned.view.selectedRange = NSRange(location: 2, length: 0)
        #expect(turned.view.selectedRange.location == 2, "\(turned.view.selectedRange)")
        turned.type("$")
        #expect(turned.page[0].hasPrefix("` $x$|^2$"), "\(turned.page)")
        turned.check()
    }

    @Test func foldAwayInAToggle() throws {
        let typist = Typist([Block(.toggle, RichText([.equation("x")])), Block(indent: 1), Block(.paragraph, "after")]), view = typist.view
        typist.caret(1, 0)
        typist.type("$$")
        try finish(typist, "y^2")
        let index = try #require(view.blocks.firstIndex { $0.kind == .equation }), id = view.blocks[index].id
        #expect(index == 1 && view.blocks[1].indent == 1 && view.blocks.last?.text.plain == "after")
        view.layoutIfNeeded()
        #expect(view.embedViews[id]?.view.isHidden == false)
        view.toggleFold(view.blocks[0].id)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        #expect(view.foldedAway.contains(id) && view.embedViews[id].map(\.view.isHidden) ?? true)
        #expect(runs(typist) == ["=$x$"])
        view.toggleFold(view.blocks[0].id)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        #expect(view.foldedAway.isEmpty && view.embedViews[id]?.view.isHidden == false)
        view.editEquation(id)
        try finish(typist, "")
        #expect(view.blocks[1].kind == .paragraph && view.blocks[1].indent == 1)
        typist.check()
    }

    // MARK: Writing one

    @Test func theEditorHelps() {
        let editor = EquationEditor("", theme: BlockTheme()) { _ in }
        editor.loadViewIfNeeded()
        editor.field.put(#"\frac{|}{}"#)
        editor.field.insertText("a")
        editor.field.nextPlace()
        editor.field.insertText("b")
        #expect(editor.source == #"\frac{a}{b}"#)
        editor.field.selectedRange = NSRange(location: 0, length: 11)
        editor.field.put(#"\sqrt{|}"#)
        #expect(editor.source == #"\sqrt{\frac{a}{b}}"#)
        editor.field.text = #"\foo"#
        editor.textViewDidChange(editor.field)
        #expect(editor.message.text?.contains(#"\foo"#) == true)
    }

    @Test func theSlashMenuHasBoth() {
        for typed in ["equation", "maths", "latex"] {
            let typist = Typist([Block()])
            typist.type("/" + typed)
            #expect(typist.view.slash != nil, "\(typed)")
        }
        #expect(BlockCommand.insertable.contains(.turnInto(.equation)) && BlockCommand.insertable.contains(.inlineEquation))
    }

    // MARK: Paper

    @Test func printsAsShapes() throws {
        let document = BlockDocument([Block(.paragraph, RichText([.init("Where "), .equation(#"\frac{a}{b}"#)])), .equation(#"\sum_{i=1}^n i"#)])
        let data = BlockRenderer(document, width: 480) { _ in nil }.pdf(title: "Maths")
        #expect(PDFDocument(data: data)?.string?.contains("Where") == true)
        #expect(String(decoding: data, as: UTF8.self).contains("STIXTwoMath"))
        #expect(!String(decoding: data, as: UTF8.self).contains("/Subtype /Image"))
    }
}
#endif
