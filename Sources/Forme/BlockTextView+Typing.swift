#if canImport(UIKit)
import FormeModel
import UIKit

/// What Return, Delete, Tab and Markdown do.
extension BlockTextView {
    /// False when the change has been made here instead.
    func shouldType(_ text: String, in range: NSRange) -> Bool {
        if isPicking, text == "\n" || text == "\t" {
            picking?.menu.pick()
            return false
        }
        if text == ":", let menu = picking?.menu as? EmojiMenu, menu.isNamed {
            menu.pickNamed()
            return false
        }
        let paragraph = paragraph(at: range.location), info = info(at: range.location)
        let crosses = range.length > 0 && string.substring(with: range).contains("\n")

        // The system is still composing a word, as when writing Japanese.
        if markedTextRange != nil, !crosses, !text.contains("\n") { return true }
        if text == "\n" { returnPressed(range); return false }
        if text.contains("\n") { insert(plain: text); return false }
        if crosses {
            let (styles, link) = stylesAtCaret
            join(range, inserting: RichText([.init(text, styles, link: link)]))
            return false
        }
        if !info.kind.isText { typeBeside(text, range); return false }
        if text == "\t" { run(.indent); return false }
        if info.kind == .code { return typeCode(text, range) }
        if range.length == 0 {
            if text == " ", startMarkdown(range.location, paragraph, info) { return false }
            if text == "-" || text == "`" || text == "$", finishLine(text, range.location, paragraph) { return false }
            if insertTyped(text, range.location, paragraph) { return false }
            if text == "$", closeEquation(range.location, paragraph) { return false }
            if text.count == 1, closeMarkdown(text, range.location, paragraph) { return false }
            // An address has a letter before its @, and a time or a sentence something before its colon.
            let before = range.location > paragraph.location ? string.substring(with: NSRange(location: range.location - 1, length: 1)) : " "
            if ["/", "@", ":"].contains(text), isSpace(range.location - 1) || before == " " || (text != "/" && "([{\"“‘'".contains(before)) { triggerTyped = (range.location, text) }
        }
        return true
    }

    /// The last character of something that stands for one of the app's own inserts.
    private func insertTyped(_ text: String, _ caret: Int, _ paragraph: NSRange) -> Bool {
        let before = string.substring(with: NSRange(location: paragraph.location, length: caret - paragraph.location))
        guard let editor, let insert = editor.inserts.first(where: { insert in insert.typed.map { $0.hasSuffix(text) && (before + text).hasSuffix($0) } ?? false }),
              let typed = insert.typed.map({ ($0 as NSString).length - (text as NSString).length }) else { return false }
        let offset = caret - paragraph.location
        if typed > 0 {
            edit(paragraph) { blocks in
                blocks[0].text = blocks[0].text.replacing((offset - typed)..<offset, with: RichText())
                return Selection(blocks[0].id, offset - typed)
            }
        }
        insert.action(editor)
        return true
    }

    private func isSpace(_ location: Int) -> Bool {
        guard location >= 0, let scalar = Unicode.Scalar(string.character(at: location)) else { return location < 0 }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    // MARK: Deleting

    /// Deletes a range that takes in the end of a block, and joins what is left on either side.
    func join(_ range: NSRange, inserting new: RichText) {
        // The end of a folded toggle's words is the end of all that's in it, unless only its start is being joined to what's above.
        let range = range.length > 1 && string.substring(with: range).contains("\n") ? takingFolded(range) : range
        let whole = paragraphs(touching: NSRange(location: range.location, length: range.length + 1))
        let start = range.location - whole.location, tail = NSMaxRange(range) - paragraph(at: NSMaxRange(range)).location
        edit(whole) { blocks in
            guard var first = blocks.first, let last = blocks.last else { return nil }
            // An embed can't take in words, so it stays a block of its own.
            if !first.kind.isText || !last.kind.isText {
                var kept: [Block] = []
                if first.kind.isText { first.text = first.text.prefix(start); kept.append(first) } else if start > 0 { kept.append(first) }
                if !new.isEmpty { if kept.last?.kind.isText == true { kept[kept.count - 1].text.append(new) } else { kept.append(Block(.paragraph, new)) } }
                if blocks.count > 1 {
                    if last.kind.isText { var last = last; last.text = last.text.suffix(from: tail); kept.append(last) } else if tail == 0 { kept.append(last) }
                }
                blocks = kept.isEmpty ? [Block()] : kept
                let index = min(1, blocks.count - 1)
                return first.kind.isText || start > 0 ? Selection(blocks[0].id, start + new.length) : Selection(blocks[index].id, 0)
            }
            // With nothing left of the first block, the last keeps what it is.
            var result = start == 0 && new.isEmpty && tail < last.text.length ? last : first
            result.text = first.text.prefix(start)
            result.text.append(new)
            let caret = result.text.length
            result.text.append(last.text.suffix(from: tail))
            blocks = [result]
            return Selection(result.id, caret)
        }
    }

    private func removeEmbed(_ range: NSRange) {
        edit(range) { blocks in
            blocks = [Block()]
            return Selection(blocks[0].id, 0)
        }
    }

    override func deleteBackward() {
        takeFocus()
        let range = editable(selectedRange), paragraph = paragraph(at: range.location)
        let info = info(at: range.location)
        if range.length == 0, markedTextRange == nil, let date = date(endingAt: range.location) {
            // Part of a date isn't one, so it goes as a whole.
            let offset = date.location - paragraph.location
            return edit(date) { blocks in
                blocks[0].text = blocks[0].text.replacing(offset..<(offset + date.length), with: RichText())
                return Selection(blocks[0].id, offset)
            }
        }
        loosenDates(cutBy: range)
        if range.length > 0 {
            if string.substring(with: range).contains("\n") { return join(range, inserting: RichText()) }
            return info.kind.isText ? super.deleteBackward() : removeEmbed(range)
        }
        guard range.location == paragraph.location || !info.kind.isText, markedTextRange == nil else {
            return info.kind.isText && markedTextRange == nil && deleteEquation(before: range.location) ? () : super.deleteBackward()
        }
        // Just after an image, delete selects it, so nothing big goes by accident.
        if range.location > paragraph.location { return selectedRange = NSRange(location: paragraph.location, length: 1) }
        if info.kind.isText, info.indent > 0 { return run(.outdent) }
        if info.kind.isText, info.kind != .paragraph { return run(.turnInto(.paragraph)) }
        guard paragraph.location > 0 else { return deleteEmptyPart() }
        let before = self.info(at: paragraph.location - 1)
        if before.kind.isContainer {
            // Into the last of its words, not over the lot of them.
            if info.kind.isText, paragraph.length == 1 {
                edit(NSUnionRange(self.paragraph(at: paragraph.location - 1), paragraph)) { $0.removeLast(); return Selection($0[0].id, 1) }
            }
            DispatchQueue.main.async { [weak self] in (self?.embedViews[before.id]?.view as? PartsView)?.focus(atEnd: true) }
            return
        }
        if !before.kind.isText {
            // Here too the first press only selects it.
            if info.kind.isText, paragraph.length == 1 {
                edit(NSUnionRange(self.paragraph(at: paragraph.location - 1), paragraph)) { $0.removeLast(); return Selection($0[0].id, 1) }
            }
            selectedRange = NSRange(location: self.paragraph(at: paragraph.location - 1).location, length: 1)
            return
        }
        join(NSRange(location: paragraph.location - 1, length: 1), inserting: RichText())
    }

    // MARK: Return

    private func returnPressed(_ range: NSRange) {
        if range.length > 0 { join(range, inserting: RichText()) }
        let caret = editable(selectedRange).location, paragraph = paragraph(at: caret), offset = caret - paragraph.location
        if nameLanguage(caret) || returnInToggle(caret) { return }
        edit(paragraph) { blocks in
            var block = blocks[0]
            guard block.kind.isText else {
                let new = Block()
                blocks = offset == 0 ? [new, block] : [block, new]
                return Selection(new.id, 0)
            }
            if block.text.isEmpty, block.kind != .paragraph || block.indent > 0 || !block.colorProps.isEmpty {
                // An empty item steps out of its list.
                if block.indent > 0 { block.indent -= 1 } else { block.kind = .paragraph; block.props = [:] }
                blocks = [block]
                return Selection(block.id, 0)
            }
            if block.kind.holdsLines {
                let words = block.text.plain as NSString
                if offset == words.length, words.hasSuffix("\n") {
                    // A second Return in a row leaves the box.
                    block.text = block.text.prefix(offset - 1)
                    let new = Block(indent: block.indent)
                    blocks = [block, new]
                    return Selection(new.id, 0)
                }
                block.text = block.text.replacing(offset..<offset, with: "\n")
                blocks = [block]
                return Selection(block.id, offset + 1)
            }
            var next = Block(block.kind, block.text.suffix(from: offset), indent: block.indent, props: block.colorProps)
            if offset == 0, !block.text.isEmpty {
                // Return before the words pushes them down, and they stay the block they were.
                next = Block(block.kind.isHeading ? .paragraph : block.kind, indent: block.indent, props: block.colorProps)
                blocks = [next, block]
                return Selection(block.id, 0)
            }
            if block.kind.isHeading, next.text.isEmpty { next = Block(id: next.id, indent: block.indent) }
            block.text = block.text.prefix(offset)
            blocks = [block, next]
            return Selection(next.id, 0)
        }
    }

    @objc func breakLine() {
        let range = editable(selectedRange)
        guard info(at: range.location).kind.isText, !string.substring(with: range).contains("\n") else { return }
        let offset = range.location - paragraph(at: range.location).location
        edit(range) { blocks in
            blocks[0].text = blocks[0].text.replacing(offset..<(offset + range.length), with: "\n")
            return Selection(blocks[0].id, offset + 1)
        }
    }

    private func typeBeside(_ text: String, _ range: NSRange) {
        let isBefore = range.length == 0 && range.location == paragraph(at: range.location).location
        edit(range) { blocks in
            let new = Block(.paragraph, RichText(text))
            blocks = range.length > 0 ? [new] : isBefore ? [new] + blocks : blocks + [new]
            return Selection(new.id, new.text.length)
        }
    }

    /// Code is kept as typed, so the keyboard's nicer quotes and dashes go back to plain ones.
    private func typeCode(_ text: String, _ range: NSRange) -> Bool {
        let plain = ["“": "\"", "”": "\"", "‘": "'", "’": "'", "—": "--", "–": "--", "…": "..."][text] ?? text
        guard plain != text else { return true }
        let offset = range.location - paragraph(at: range.location).location
        edit(range) { blocks in
            blocks[0].text = blocks[0].text.replacing(offset..<(offset + range.length), with: RichText(plain))
            return Selection(blocks[0].id, offset + (plain as NSString).length)
        }
        return false
    }

    // MARK: Markdown

    /// A mark and a space at the start of a block say what it is.
    private func startMarkdown(_ caret: Int, _ paragraph: NSRange, _ info: BlockInfo) -> Bool {
        let typed = string.substring(with: NSRange(location: paragraph.location, length: caret - paragraph.location))
        var props: [String: JSONValue] = [:]
        let kind: BlockKind
        switch typed {
        case "#": kind = .heading1
        case "##": kind = .heading2
        case "###": kind = .heading3
        case "####": kind = .heading4
        case "-", "*", "+", "•": kind = .bullet
        case "[]", "[ ]": kind = .todo
        case "[x]", "[X]": (kind, props) = (.todo, ["done": .bool(true)])
        case ">": kind = .quote
        case ">>": kind = .toggle
        case _ where typed.wholeMatch(of: /\d{1,3}[.)]/) != nil: kind = .numbered
        default: return false
        }
        guard kind != info.kind, info.kind == .paragraph || info.kind.isList || info.kind == .toggle else { return false }
        edit(paragraph) { blocks in
            blocks[0].kind = kind
            blocks[0].props = props.merging(blocks[0].colorProps) { $1 }
            blocks[0].text = blocks[0].text.suffix(from: (typed as NSString).length)
            return Selection(blocks[0].id, 0)
        }
        return true
    }

    /// Three dashes make a divider and three backticks make code, as soon as the third is typed.
    private func finishLine(_ character: String, _ caret: Int, _ paragraph: NSRange) -> Bool {
        let typed = string.substring(with: NSRange(location: paragraph.location, length: paragraph.length - 1))
        guard caret == NSMaxRange(paragraph) - 1 else { return false }
        // The keyboard turns two dashes into one long one.
        if character == "-", ["--", "—", "–"].contains(typed) {
            let least = leastIndent(at: caret)
            edit(paragraph) { blocks in
                let next = Block(indent: blocks[0].indent)
                blocks = [Block(id: blocks[0].id, .divider, indent: least), next]
                return Selection(next.id, 0)
            }
            return true
        }
        if character == "$", typed == "$" {
            startEquation(paragraph)
            return true
        }
        if character == "`", typed == "``" {
            edit(paragraph) { blocks in
                blocks[0].kind = .code
                blocks[0].text = RichText()
                return Selection(blocks[0].id, 0)
            }
            fenced = self.info(at: selectedRange.location).id
            return true
        }
        return false
    }

    /// Whether a mark is one of a formula's own, finished or still being typed. `\hat{x}_i + \hat{y}_j` has nothing in italics.
    private func isInEquation(_ location: Int, _ line: NSString, _ offset: Int) -> Bool {
        if (textStorage.attribute(.styles, at: location, effectiveRange: nil) as? Set<TextStyle>)?.contains(.equation) == true { return true }
        let open = line.range(of: "$", options: .backwards, range: NSRange(location: 0, length: offset)).location
        guard open != NSNotFound, (textStorage.attribute(.styles, at: location - offset + open, effectiveRange: nil) as? Set<TextStyle>)?.contains(.equation) != true else { return false }
        return line.substring(from: open).contains { "\\^{}".contains($0) }
    }

    private static let closers: [(mark: String, style: TextStyle)] = [
        ("**", .bold), ("__", .bold), ("~~", .strikethrough), ("==", .highlight), ("`", .code), ("*", .italic), ("_", .italic),
    ]

    /// The last mark around some words styles them and disappears.
    private func closeMarkdown(_ character: String, _ caret: Int, _ paragraph: NSRange) -> Bool {
        guard Self.closers.contains(where: { $0.mark.hasSuffix(character) }) else { return false }
        let line = string.substring(with: NSRange(location: paragraph.location, length: caret - paragraph.location)) as NSString
        for (mark, style) in Self.closers where mark.hasSuffix(character) {
            let size = (mark as NSString).length
            guard size == 1 || line.hasSuffix(String(mark.dropLast())) else { continue }
            let end = line.length - (size - 1)
            guard end > 0 else { continue }
            let open = line.range(of: mark, options: .backwards, range: NSRange(location: 0, length: end))
            guard open.location != NSNotFound, NSMaxRange(open) < end else { continue }
            let words = line.substring(with: NSRange(location: NSMaxRange(open), length: end - NSMaxRange(open)))
            let before = open.location > 0 ? line.substring(with: NSRange(location: open.location - 1, length: 1)) : " "
            guard words.first?.isWhitespace == false, words.last?.isWhitespace == false, !words.contains(BlockText.lineBreak),
                  before != String(mark.first!), !words.hasPrefix(String(mark.first!)), !words.hasSuffix(String(mark.first!)),
                  before.first.map({ !$0.isLetter && !$0.isNumber }) ?? true, !isInEquation(paragraph.location + open.location, line, open.location) else { continue }
            edit(paragraph) { blocks in
                let styled = blocks[0].text.slice(NSMaxRange(open)..<end).changing(0..<(end - NSMaxRange(open))) { $0.styles.put(style) }
                blocks[0].text = blocks[0].text.replacing(open.location..<line.length, with: styled)
                return Selection(blocks[0].id, open.location + styled.length)
            }
            choose([])
            return true
        }
        return false
    }
}
#endif
