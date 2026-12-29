#if canImport(UIKit)
import FormeModel
import UIKit

extension BlockEditor {
    /// The document's font, size and width. Each part that changes is a step that can be undone.
    public var pageStyle: PageStyle {
        get { PageStyle(settings) }
        set {
            for (key, value) in newValue.changes(from: pageStyle) { set(key, to: value, name: ["font": "Font", "small": "Small Text", "wide": "Full Width"][key] ?? "Page Style") }
        }
    }

    /// How much is written in the whole document.
    public var wordCount: WordCount { WordCount(view.blocks) }

    /// How much is selected, in the text or in a table. Nil if nothing is.
    public var selectionWordCount: WordCount? {
        if let field = view.field {
            guard let field = field as? UITextView, field.selectedRange.length > 0 else { return nil }
            return WordCount([field.textStorage.mutableString.substring(with: field.selectedRange)])
        }
        let text = text, range = text.editable(text.selectedRange)
        guard text.isFirstResponder, range.length > 0 else { return nil }
        return WordCount(BlockText.blocks(in: text.textStorage.attributedSubstring(from: range)))
    }
}
#endif
