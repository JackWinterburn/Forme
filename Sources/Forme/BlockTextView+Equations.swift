#if canImport(UIKit)
import FormeModel
import UIKit

/// Formulas, within a line and on their own. Within a line each is a run of the text that's shown as something else; see
/// `InlineEquations`.
extension BlockTextView {
    @objc(textContentStorage:textParagraphWithRange:)
    func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        storage.textStorage.flatMap { InlineEquations.paragraph($0, range) }
    }

    // MARK: Finding

    /// The formula with a place inside it, or at either end.
    func equation(at location: Int) -> (range: NSRange, source: String)? {
        // Between two, it's the one before.
        InlineEquations.places(in: textStorage, paragraph(at: location)).first { $0.range.location <= location && location <= NSMaxRange($0.range) }
    }

    /// A selection with nothing cut in half. The system goes over a formula in one step, but not one that's shown as its
    /// source, nor when it's searching or deleting by the word.
    func aroundEquations(_ range: NSRange, from old: NSRange) -> NSRange {
        func inside(_ location: Int) -> NSRange? { equation(at: location).flatMap { $0.range.location < location && location < NSMaxRange($0.range) ? $0.range : nil } }
        let end = NSMaxRange(range)
        guard range.length > 0 else {
            // Out on the side it was heading for.
            return inside(end).map { NSRange(location: old.location >= NSMaxRange($0) ? $0.location : NSMaxRange($0), length: 0) } ?? range
        }
        let from = inside(range.location).map { old.location <= $0.location && old.length > 0 && old.location != range.location && NSMaxRange(old) == end ? NSMaxRange($0) : $0.location } ?? range.location
        let to = inside(end).map { NSMaxRange(old) >= NSMaxRange($0) && old.length > 0 && old.location == range.location ? $0.location : NSMaxRange($0) } ?? end
        return NSRange(location: from, length: max(to - from, 0))
    }

    /// The formula under a point.
    func equation(at point: CGPoint) -> (range: NSRange, source: String)? {
        guard let position = closestPosition(to: point), let found = equation(at: offset(from: beginningOfDocument, to: position)),
              let start = self.position(from: beginningOfDocument, offset: found.range.location), let end = self.position(from: start, offset: found.range.length), let range = textRange(from: start, to: end) else { return nil }
        return selectionRects(for: range).contains { !$0.rect.isEmpty && $0.rect.insetBy(dx: -3, dy: -3).contains(point) } ? found : nil
    }

    @objc func equationTapped(_ tap: UITapGestureRecognizer) { if let found = equation(at: tap.location(in: self)) { editEquation(found) } }

    // MARK: Typing

    /// The second dollar sign around a formula, unless they're only prices.
    func closeEquation(_ caret: Int, _ paragraph: NSRange) -> Bool {
        let line = string.substring(with: NSRange(location: paragraph.location, length: caret - paragraph.location)) as NSString
        let open = line.range(of: "$", options: .backwards).location
        guard open != NSNotFound, open + 1 < line.length else { return false }
        // Another formula's, or part of some code.
        for place in [open, line.length - 1] {
            let styles = textStorage.attribute(.styles, at: paragraph.location + place, effectiveRange: nil) as? Set<TextStyle> ?? []
            if styles.contains(.equation) || styles.contains(.code) { return false }
        }
        let source = line.substring(from: open + 1)
        func character(_ range: NSRange) -> Character? { string.substring(with: string.rangeOfComposedCharacterSequences(for: range)).first }
        let before = open > 0 ? character(NSRange(location: paragraph.location + open - 1, length: 1)) : nil, after = caret < NSMaxRange(paragraph) - 1 ? character(NSRange(location: caret, length: 1)) : nil
        guard !source.contains(BlockText.lineBreak), InlineEquation.isLikely(source, before: before, after: after) else { return false }
        put(source, over: NSRange(location: paragraph.location + open, length: caret - paragraph.location - open), name: nil)
        return true
    }

    /// Two dollar signs alone on a line: a formula of its own, written straight away.
    func startEquation(_ paragraph: NSRange) {
        edit(paragraph) { blocks in
            blocks[0].text = RichText()
            return Selection(blocks[0].id, 0)
        }
        addEquation()
    }

    // MARK: Changing

    /// Puts a formula in place of some words, all in one block, and leaves the caret after it. With no formula they're only
    /// taken away.
    private func put(_ source: String, over range: NSRange, name: String? = "Equation") {
        let start = range.location - paragraph(at: range.location).location, isEmpty = Equation(InlineEquation.tidied(source)).isEmpty
        history.group(name) {
            loosenDates(cutBy: range)
            edit(NSRange(location: range.location, length: 0), name: name) { blocks in
                let old = blocks[0].text.slice(start..<(start + range.length)).runs.first
                let styles = (old?.styles ?? stylesAtCaret.styles).subtracting([.equation, .code]).withoutDate, new = isEmpty ? RichText() : RichText([.equation(source, styles, link: old?.link)])
                blocks[0].text = blocks[0].text.replacing(start..<(start + range.length), with: new)
                return Selection(blocks[0].id, start + new.length)
            }
        }
    }

    /// Makes a formula of the words selected, changes the one that's there, or asks for a new one.
    func insertInlineEquation() {
        let range = editable(selectedRange), info = info(at: range.location)
        if !info.kind.isText { if info.kind == .equation { editEquation(info.id) }; return }
        guard info.kind != .code, !string.substring(with: range).contains("\n") else { return }
        if let found = equation(at: range.location), range.length == 0 || found.range == range { return editEquation(found) }
        // Formulas already among them give up their dollar signs.
        let words = BlockText.richText(textStorage, in: range).runs.map { $0.equations?.joined(separator: " ") ?? $0.text }.joined()
        if range.length > 0, !Equation(words).isEmpty, Equation(InlineEquation.tidied(words)).content != nil { return put(words, over: range) }
        editInline(words, range)
    }

    private func editEquation(_ found: (range: NSRange, source: String)) { editInline(found.source, found.range) }

    private func editInline(_ source: String, _ range: NSRange) {
        let place = Selection(self.place(at: range.location), self.place(at: NSMaxRange(range)))
        askForEquation(source, at: range) { [weak self] new in
            guard let self, let new else { return }
            // Something may have arrived from another device meanwhile. What it was on has to be there still.
            guard let start = self.location(of: place.start), let end = self.location(of: place.end), end - start == range.length, self.paragraph(at: start) == self.paragraph(at: end) else { return }
            if InlineEquation.tidied(new) != source { put(new, over: NSRange(location: start, length: range.length)) }
            else { selectedRange = NSRange(location: end, length: 0) }
        }
    }

    /// Asks for a formula and puts it on a line of its own at the caret, starting from any words selected.
    func addEquation() {
        let range = editable(selectedRange), words = string.substring(with: range), place = selection
        askForEquation(words.contains("\n") || words.contains(BlockText.object) ? "" : words, at: range) { [weak self] source in
            guard let self, let source, !Equation(source).isEmpty else { return }
            select(place)
            insert([.equation(source.trimmingCharacters(in: .whitespacesAndNewlines))])
        }
    }

    /// Changes one that's on a line of its own. With nothing left of it, it's an empty line.
    func editEquation(_ id: UUID) {
        guard let block = block(id), let range = range(of: id) else { return }
        askForEquation(block.text.plain, at: NSRange(location: range.location, length: 1)) { [weak self] source in
            guard let self, let source, let range = self.range(of: id) else { return }
            guard Equation(source).isEmpty else { return change(id, name: "Equation", joining: nil) { $0.text = RichText(source.trimmingCharacters(in: .whitespacesAndNewlines)) } }
            edit(range, name: "Equation") { blocks in
                blocks = [Block(indent: blocks[0].indent)]
                return Selection(blocks[0].id, 0)
            }
        }
    }

    private func askForEquation(_ source: String, at range: NSRange, then done: @escaping (String?) -> Void) {
        guard equationEditor == nil else { return }
        closeSlash()
        let wasWriting = isFirstResponder
        let editor = EquationEditor(source, theme: theme) { [weak self] source in
            self?.equationEditor = nil
            // Before the change, so the page scrolls to where the caret ends up.
            if wasWriting { _ = self?.becomeFirstResponder() }
            done(source)
        }
        equationEditor = editor
        // Not while the keyboard is still busy with the key that chose this, or it goes on typing here.
        DispatchQueue.main.async { [weak self, weak editor] in
            guard let self, let editor, editor === equationEditor, let presenter else { return }
            layoutIfNeeded()
            let block = info(at: range.location), start = position(from: beginningOfDocument, offset: range.location) ?? beginningOfDocument
            let rects = position(from: start, offset: range.length).flatMap { self.textRange(from: start, to: $0) }.map { self.selectionRects(for: $0).map(\.rect).filter { !$0.isEmpty } } ?? []
            let rect = embedViews[block.id].map(\.view.frame) ?? rects.first ?? caretRect(for: start)
            editor.open(from: presenter, over: self, at: rect)
        }
    }

    /// Deleting by the word or the line, or a correction, that takes in part of a formula takes the whole of it. False if
    /// there's none in the way.
    func replaceEquations(_ range: NSRange, with text: String) -> Bool {
        guard range.length > 0, markedTextRange == nil, case let whole = aroundEquations(editable(range), from: NSRange()), whole != editable(range), !string.substring(with: whole).contains("\n") else { return false }
        remove(whole, putting: text)
        return true
    }

    private func remove(_ range: NSRange, putting text: String = "") {
        let start = range.location - paragraph(at: range.location).location
        edit(range) { blocks in
            blocks[0].text = blocks[0].text.replacing(start..<(start + range.length), with: RichText(text))
            return Selection(blocks[0].id, start + (text as NSString).length)
        }
    }

    /// Delete just after a formula takes it all away.
    func deleteEquation(before caret: Int) -> Bool {
        guard let found = equation(at: caret), NSMaxRange(found.range) == caret || NSLocationInRange(caret, found.range) && caret > found.range.location else { return false }
        remove(found.range)
        return true
    }

    /// Something the system did by itself, such as deleting back to the start of a word, can leave part of a formula behind.
    /// That's only words.
    func mendEquations() {
        var cut: [(NSRange, Set<TextStyle>)] = []
        textStorage.enumerateAttribute(.styles, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let styles = value as? Set<TextStyle>, styles.contains(.equation), InlineEquation.pieces(in: string.substring(with: range)) == nil else { return }
            cut.append((range, styles.subtracting([.equation])))
        }
        guard !cut.isEmpty else { return }
        history.group(joiningTyping: true) {
            rewrite {
                for (range, styles) in cut { if styles.isEmpty { textStorage.removeAttribute(.styles, range: range) } else { textStorage.addAttribute(.styles, value: styles, range: range) } }
                format.style(textStorage, in: NSRange(location: 0, length: textStorage.length))
            }
        }
    }

    // MARK: VoiceOver

    /// Read out as formulas and not as LaTeX. While writing, the words have to be as they are, or the caret's place among
    /// them would be wrong.
    override var accessibilityValue: String? {
        get { isFirstResponder ? super.accessibilityValue : spokenText ?? super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }

    /// Nil if there are no formulas in it.
    var spokenText: String? {
        let places = InlineEquations.places(in: textStorage, NSRange(location: 0, length: textStorage.length))
        guard !places.isEmpty else { return nil }
        let text = NSMutableString(string: string)
        for (range, source) in places.reversed() { text.replaceCharacters(in: range, with: Equation(source).spoken) }
        return text as String
    }
}
#endif
