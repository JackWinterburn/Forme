#if canImport(UIKit)
import Testing
import UIKit
@testable import Forme

/// Typing near the end of a document with tall things in it, where the text system has only guessed at the heights above.
@MainActor @Suite(.serialized)
struct LongTypingTests {
    private func pause(_ milliseconds: Int = 40) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    private func long() -> [Block] {
        var blocks: [Block] = [Block(.contents)]
        for n in 1...8 {
            blocks += [Block(.heading1, RichText("Section \(n)")), Block(.paragraph, RichText(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 6)))]
            blocks.append(.equation("\\frac{1}{\(n)}"))
            var file = AttachedFile("missing-\(n).pdf", name: "Paper \(n).pdf", bytes: 10); file.isInline = true; file.size = .init(width: 612, height: 792)
            blocks.append(.file(file))
        }
        return blocks
    }

    /// Each file is one letter to the text system, which would take the whole page to be shorter than the screen.
    @Test func aPageOfTallThingsIsMeasured() async throws {
        let typist = Typist(long().filter { $0.kind != .paragraph }), view = typist.view
        typist.window.makeKeyAndVisible()
        try await pause()
        let last = try #require(view.blocks.last?.id), range = try #require(view.range(of: last))
        #expect(view.contentSize.height > 6000)
        view.scrollRangeToVisible(range)
        try await pause()
        #expect(view.embedViews[last]?.view.isHidden == false)
        for width in [600.0, 1100, 834] {
            view.host?.frame.size.width = width
            view.host?.layoutIfNeeded()
            try await pause()
            let end = try #require(view.textLayoutManager).usageBoundsForTextContainer.maxY + view.textContainerInset.top + view.textContainerInset.bottom
            #expect(abs(view.contentSize.height - end) < 2, "at \(width)")
        }
    }

    @Test func theSlashMenuPutsNamesFirst() {
        let menu = SlashMenu(wasTyped: true, theme: BlockTheme(), canAddImages: true, inserts: []) { _ in }
        #expect(menu.filter("col"))
        #expect(menu.shown.prefix(3) == [.columns(2), .columns(3), .columns(4)])
        #expect(menu.shown.contains(.turnInto(.toggle)))
    }

    @Test(arguments: [BlockKind.columns, .tabs, .synced]) func typingInAContainerStaysPut(_ kind: BlockKind) async throws {
        let typist = Typist(long() + [Block(.paragraph, "Last")])
        let view = typist.view, editor = typist.editor
        typist.window.makeKeyAndVisible()
        try await pause()
        view.contentInset.bottom = 370
        _ = view.becomeFirstResponder()
        view.selectedRange = NSRange(location: view.string.length - 1, length: 0)
        view.scrollRangeToVisible(view.selectedRange)
        try await pause()
        switch kind {
        case .columns: view.insertColumns(2)
        case .tabs: view.insertTabs()
        default: view.insertSynced()
        }
        try await pause()
        let before = view.contentOffset.y
        #expect(before > 2000)
        var written: CGFloat?
        for character in "Typed in it" {
            let text = editor.text
            #expect(text.isPart)
            if text.textView(text, shouldChangeTextIn: text.selectedRange, replacementText: String(character)) { text.insertText(String(character)) }
            try await pause(15)
            let id = try #require(view.container(of: text.info(at: 0).id)), parts = try #require(view.embedViews[id]?.view)
            #expect(!parts.isHidden, "“\(character)” hid it")
            #expect(abs(view.contentOffset.y - before) < 3, "“\(character)” scrolled from \(before) to \(view.contentOffset.y)")
            #expect(text.isFirstResponder)
            let caret = try text.caretRect(for: #require(text.selectedTextRange).end).minX
            #expect(caret > (written ?? 0), "the caret comes after “\(character)”")
            written = caret
        }
        #expect(editor.text.selectedRange.location == 11)
    }
}
#endif
