#if canImport(UIKit)
import PDFKit
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct PageStyleEditorTests {
    private func theme(_ change: (inout PageStyle) -> Void) -> BlockTheme {
        var style = PageStyle(), document = BlockDocument()
        change(&style)
        document.set(style, by: "test")
        return BlockTheme().applying(document.settings)
    }

    private func font(_ typist: Typist, _ block: Int) -> UIFont? {
        typist.view.range(of: typist.view.blocks[block].id).flatMap { typist.view.textStorage.attribute(.font, at: $0.location, effectiveRange: nil) as? UIFont }
    }

    private func isSerif(_ font: UIFont?) -> Bool { font?.familyName.contains("Serif") == true || font?.familyName.contains("New York") == true }
    private func isMono(_ font: UIFont?) -> Bool { font?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true }

    // MARK: Fonts

    @Test func fontsKeepTheirWeightAndSlant() {
        let serif = theme { $0.font = .serif }, mono = theme { $0.font = .mono }
        for kind in BlockCommand.kinds where kind != .code {
            #expect(isSerif(serif.font(kind)) && !isMono(serif.font(kind)), "\(serif.font(kind))")
            #expect(isMono(mono.font(kind)))
        }
        for theme in [serif, mono] {
            #expect(isMono(theme.font(.code)) && isMono(theme.font(.paragraph, [.code])) && !isSerif(theme.font(.paragraph, [.code])))
            let both = theme.font(.paragraph, [.bold, .italic]).fontDescriptor.symbolicTraits
            #expect(both.contains(.traitBold) && both.contains(.traitItalic))
            #expect(!theme.font(.paragraph).fontDescriptor.symbolicTraits.contains(.traitBold))
        }
        #expect(isSerif(serif.font(.paragraph, [.italic])) && isSerif(serif.font(.heading1, [.bold])) && isSerif(serif.digits(serif.font(.numbered))))
    }

    @Test func fontsFollowTheSystemsTextSize() {
        var theme = theme { $0.font = .serif }
        let now = theme.font(.paragraph).pointSize
        theme.followsTextSize = false
        #expect(theme.font(.paragraph).pointSize == 17)
        #expect(abs(now - UIFontMetrics(forTextStyle: .body).scaledValue(for: 17)) < 1)
    }

    @Test func smallIsAStepBelowTheChosenSize() {
        var settings = DocumentSettings()
        settings.set("small", to: .bool(true), by: "test")
        for (chosen, small) in [(20, 17), (17, 15), (15, 13)] as [(CGFloat, CGFloat)] {
            var theme = BlockTheme()
            theme.size = chosen
            #expect(theme.applying(settings).size == small && theme.applying(DocumentSettings()).size == chosen)
        }
    }

    // MARK: In the editor

    @Test func everythingTakesTheFontAndUndoBringsItBack() throws {
        let typist = Typist([Block(.heading1, "Title"), Block(.paragraph, "Words"), .table(BlockTable([["cell"]])), Block(.code, "let a"), Block(.paragraph)]), editor = typist.editor
        #expect(typist.view.becomeFirstResponder())
        typist.caret(4, 0)
        editor.pageStyle.font = .serif
        typist.view.layoutIfNeeded()
        #expect(isSerif(font(typist, 0)) && isSerif(font(typist, 1)) && isMono(font(typist, 3)) && isSerif(typist.view.hint.font))
        let table = try #require(typist.view.embedViews[typist.view.blocks[2].id]?.view as? TableBlockView)
        #expect(isSerif(table.cells[0][0].textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont))
        typist.type("more")
        #expect(isSerif(font(typist, 4)))
        editor.undoManager.undo()
        editor.undoManager.undo()
        #expect(editor.pageStyle == PageStyle() && !isSerif(font(typist, 1)) && editor.document.settings["font"] == nil)
        editor.undoManager.redo()
        #expect(isSerif(font(typist, 1)))
        typist.check()
    }

    @Test func fullWidthUsesTheWholeWidth() {
        let typist = Typist([Block(.paragraph, "Words")]), host = typist.view.superview
        for width in [1200, 834, 375] as [CGFloat] {
            host?.frame.size.width = width
            host?.layoutIfNeeded()
            typist.editor.pageStyle.isWide = false
            typist.view.layoutIfNeeded()
            #expect(typist.view.textContainer.size.width <= 720)
            typist.editor.pageStyle.isWide = true
            typist.view.layoutIfNeeded()
            #expect(typist.view.textContainer.size.width == width - (width < 600 ? 54 : 112))
        }
    }

    @Test func theCaretStaysInItsCell() {
        let table = Block.table(BlockTable([["one", "two"]])), typist = Typist([table, Block(.paragraph)])
        typist.view.layoutIfNeeded()
        let view = typist.view.embedViews[table.id]?.view as? TableBlockView
        #expect(view?.focus(0, 1) == true)
        (typist.view.field as? TableCell)?.selectedRange = NSRange(location: 1, length: 2)
        typist.editor.pageStyle.font = .mono
        let cell = typist.view.field as? TableCell
        #expect(cell?.column == 1 && cell?.selectedRange == NSRange(location: 1, length: 2) && cell?.isFirstResponder == true)
        #expect(typist.editor.selectionWordCount?.characters == 2)
    }

    @Test(arguments: [\PageStyle.isSmall, \.isWide]) func thePageStaysWhereItIs(_ change: WritableKeyPath<PageStyle, Bool>) throws {
        let typist = Typist((0..<200).map { Block(.paragraph, RichText("Paragraph \($0) " + String(repeating: "with some words ", count: 20))) }), view = typist.view
        view.superview?.frame.size.width = 1194
        let ids = view.blocks.map(\.id)
        typist.editor.reveal(ids[120])
        view.layoutIfNeeded()
        let top = try #require(view.topBlock)
        #expect(top.id == ids[120])
        typist.editor.pageStyle[keyPath: change] = true
        view.layoutIfNeeded()
        let now = try #require(view.topBlock)
        #expect(now.id == top.id && abs(now.distance - top.distance) < 2)
        typist.editor.reveal(ids[60])
        view.layoutIfNeeded()
        #expect(view.topBlock?.id == ids[60], "the outline still finds its way")
        let frames = view.visibleBlocks().map(\.fragment.layoutFragmentFrame)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { abs($0.maxY - $1.minY) < 1 }, "without gaps")
    }

    // MARK: On paper

    @Test func paperTakesTheFontButNotTheWidth() {
        let blocks = [Block(.heading4, "Title"), Block(.paragraph, RichText(String(repeating: "Some words to fill a line ", count: 30)))]
        func pdf(_ change: (inout PageStyle) -> Void) -> PDFDocument? {
            var style = PageStyle(), document = BlockDocument(blocks)
            change(&style)
            document.set(style, by: "test")
            return PDFDocument(data: BlockRenderer(document, width: 475) { _ in nil }.pdf(title: "Test"))
        }
        func bounds(_ pdf: PDFDocument?) -> CGRect? { pdf?.findString("Some").first.flatMap { first in first.pages.first.map { first.bounds(for: $0) } } }
        let plain = pdf { _ in }, wide = pdf { $0.isWide = true }, serif = pdf { $0.font = .serif }, small = pdf { $0.isSmall = true }
        #expect(plain?.page(at: 0)?.string == wide?.page(at: 0)?.string && bounds(plain) == bounds(wide))
        #expect(bounds(serif) != nil && bounds(serif)?.width != bounds(plain)?.width)
        #expect((bounds(small)?.height ?? 0) < (bounds(plain)?.height ?? 0))
    }

    // MARK: Heading 4

    @Test func headingFourIsTypedChosenAndFolded() {
        let typist = Typist()
        typist.type("#### Small print")
        #expect(typist.view.blocks[0].kind == .heading4 && typist.view.blocks[0].text.plain == "Small print")
        typist.type("\nwords")
        #expect(typist.view.blocks[1].kind == .paragraph && typist.editor.headings.map(\.level) == [4])
        typist.editor.folded = [typist.view.blocks[0].id]
        #expect(typist.view.foldedAway == [typist.view.blocks[1].id])
        typist.editor.folded = []
        typist.type("\n/h4\n")
        #expect(typist.view.blocks[2].kind == .heading4)
        let theme = BlockTheme(), title = theme.font(.heading4), body = theme.font(.paragraph)
        #expect(title.pointSize == body.pointSize && title.fontName != body.fontName && title.pointSize < theme.font(.heading3).pointSize)
        typist.check()
    }

    @Test func theFormatMenuListsKindsWithoutAShortcut() {
        let items = BlockMenu.make().children.compactMap { $0 as? UIMenu }.flatMap(\.children).compactMap { $0 as? UICommand }
        let kinds = items.compactMap(BlockCommand.of).filter { if case .turnInto = $0 { true } else { false } }
        #expect(kinds == BlockCommand.kinds.map { .turnInto($0) })
        #expect((items.first { $0.title == "Heading 4" } as? UIKeyCommand) == nil)
        let typist = Typist([Block(.paragraph, "Words")])
        if let item = items.first(where: { $0.title == "Heading 4" }) { typist.view.runShortcut(item) }
        #expect(typist.view.blocks[0].kind == .heading4)
    }

    // MARK: Counting

    @Test func countsTheSelectionIfThereIsOne() {
        let typist = Typist([Block(.paragraph, "One two three"), .table(BlockTable([["four five"]])), Block(.paragraph, "six seven")])
        #expect(typist.view.becomeFirstResponder())
        #expect(typist.editor.wordCount.words == 7 && typist.editor.selectionWordCount == nil)
        let revision = typist.editor.revision
        typist.caret(0, 4, to: (2, 3))
        #expect(typist.editor.revision > revision)
        #expect(typist.editor.selectionWordCount?.words == 5)
        _ = typist.view.resignFirstResponder()
        #expect(typist.editor.selectionWordCount == nil, "it can't be seen any more")
    }
}
#endif
