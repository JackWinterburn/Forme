#if canImport(UIKit)
import Testing
import UIKit
@testable import Forme

@MainActor @Suite(.serialized)
struct SettingsEditorTests {
    @Test func settingsCanBeUndoneAndSaved() {
        let typist = Typist([Block(.paragraph, "One")]), editor = typist.editor
        var changes = 0
        editor.onChange = { changes += 1 }
        editor.set("font", to: .string("serif"), name: "Font")
        #expect(editor.document.settings["font"] == .string("serif") && changes == 1)
        editor.undoManager.undo()
        #expect(editor.settings["font"] == nil && editor.document.settings["font"] == nil)
        editor.undoManager.redo()
        #expect(editor.document.settings["font"] == .string("serif"))
    }

    @Test func aNewThemeKeepsTheCaretAndTheHistory() {
        let typist = Typist([Block(.paragraph, "One"), Block(.divider), Block(.paragraph, "Two")]), editor = typist.editor
        typist.caret(2, 3)
        typist.type("!")
        var theme = editor.baseTheme
        theme.size = 30
        editor.baseTheme = theme
        #expect(typist.page == ["One", "---~", "Two!|"])
        #expect((typist.view.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont).map { $0.pointSize >= 30 } == true)
        editor.undoManager.undo()
        #expect(typist.view.blocks[2].text.plain == "Two")
        typist.check()
    }

    @Test func settingsArriveFromAnotherDevice() {
        let typist = Typist([Block(.paragraph, "One")]), editor = typist.editor
        var other = editor.document
        other.set("wide", to: .bool(true), by: "other")
        editor.merge(other)
        #expect(editor.settings["wide"] == .bool(true))
    }
}
#endif
