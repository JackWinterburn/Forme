#if canImport(UIKit)
import FormeModel
import UIKit

struct TableEmbed: BlockEmbed {
    var isInteractive: Bool { true }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { TableLayout.of(BlockTable(block), width: width, theme).size.height }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { TableBlockView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? TableBlockView)?.show(block) }
    func focus(_ view: UIView) -> Bool { (view as? TableBlockView)?.focus(0, 0) ?? false }
    func cuts(_ block: Block, width: CGFloat, theme: BlockTheme) -> [CGFloat] { Array(TableLayout.of(BlockTable(block), width: width, theme).tops.dropFirst()) }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let table = BlockTable(block), layout = TableLayout.of(table, width: rect.width, theme)
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        // Paper can't be scrolled sideways.
        let scale = min(1, rect.width / layout.size.width)
        context.scaleBy(x: scale, y: scale)
        layout.drawGrid(hasHeader: table.hasHeader, theme)
        for (row, cells) in table.rows.enumerated() {
            for (column, cell) in cells.enumerated() {
                TableLayout.text(cell, isHeader: table.hasHeader && row == 0, theme)
                    .draw(with: layout.frame(row, column).inset(by: TableLayout.padding), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
        }
        context.restoreGState()
    }
}

/// How wide the columns and how tall the rows of a table are.
@MainActor
struct TableLayout {
    static let padding = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    /// Narrower than this and words would be cut up. Tables that need more room than there is scroll sideways.
    private static let narrowest: CGFloat = 120

    let lefts: [CGFloat], widths: [CGFloat], tops: [CGFloat], heights: [CGFloat]
    var size: CGSize { CGSize(width: lefts.last! + widths.last!, height: tops.last! + heights.last!) }

    private struct Key: Hashable {
        var table: BlockTable
        var width: CGFloat
        var font: UIFont
    }
    /// Asked for with every scroll, and slow to work out.
    private static var known: [Key: TableLayout] = [:]

    static func of(_ table: BlockTable, width: CGFloat, _ theme: BlockTheme) -> TableLayout {
        let key = Key(table: table, width: width, font: theme.font(.paragraph))
        if let layout = known[key] { return layout }
        if known.count > 60 { known = [:] }
        let layout = TableLayout(table, width: max(width, 1), theme)
        known[key] = layout
        return layout
    }

    private init(_ table: BlockTable, width: CGFloat, _ theme: BlockTheme) {
        let texts = table.rows.enumerated().map { row, cells in cells.map { Self.text($0, isHeader: table.hasHeader && row == 0, theme) } }
        let sides = Self.padding.left + Self.padding.right, count = CGFloat(table.columnCount)
        let natural = (0..<table.columnCount).map { column in
            min(max((texts.map { $0[column].size().width }.max() ?? 0).rounded(.up) + sides + 4, 56), 320)
        }
        let total = natural.reduce(0, +)
        var widths = natural
        if natural.allSatisfy({ $0 <= width / count }) {
            // Even columns stay put while words are typed into them.
            widths = natural.map { _ in width / count }
        } else if total <= width {
            widths = natural.map { $0 + (width - total) / count }
        } else {
            let spare = natural.map { max($0 - Self.narrowest, 0) }, room = spare.reduce(0, +)
            let share = room > 0 ? min((total - width) / room, 1) : 0
            widths = zip(natural, spare).map { $0 - $1 * share }
        }
        self.widths = widths
        lefts = widths.reduce(into: [CGFloat(0)]) { $0.append($0.last! + $1) }.dropLast()
        let line = theme.font(.paragraph).lineHeight
        heights = texts.map { cells in
            let tallest = zip(cells, widths).map { text, width in
                text.boundingRect(with: CGSize(width: width - sides, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
            }.max() ?? 0
            return max(tallest, line).rounded(.up) + Self.padding.top + Self.padding.bottom + 1
        }
        tops = heights.reduce(into: [CGFloat(0)]) { $0.append($0.last! + $1) }.dropLast()
    }

    func frame(_ row: Int, _ column: Int) -> CGRect { CGRect(x: lefts[column], y: tops[row], width: widths[column], height: heights[row]) }

    func drawGrid(hasHeader: Bool, _ theme: BlockTheme) {
        let border = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8)
        if hasHeader {
            UIGraphicsGetCurrentContext()?.saveGState()
            border.addClip()
            theme.fill.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: size.width, height: heights[0])).fill()
            UIGraphicsGetCurrentContext()?.restoreGState()
        }
        for top in tops.dropFirst() { border.move(to: CGPoint(x: 0, y: top)); border.addLine(to: CGPoint(x: size.width, y: top)) }
        for left in lefts.dropFirst() { border.move(to: CGPoint(x: left, y: 0)); border.addLine(to: CGPoint(x: left, y: size.height)) }
        UIColor.separator.setStroke()
        border.lineWidth = 1
        border.stroke()
    }

    /// A cell's words, with the same attributes as the document's.
    static func text(_ text: RichText, isHeader: Bool, _ theme: BlockTheme) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in text.runs {
            result.append(NSAttributedString(string: run.text.replacingOccurrences(of: "\n", with: BlockText.lineBreak),
                                             attributes: attributes(run.styles, link: run.link, isHeader: isHeader, theme)))
        }
        return result
    }

    static func attributes(_ styles: Set<TextStyle>, link: String?, isHeader: Bool, _ theme: BlockTheme) -> [NSAttributedString.Key: Any] {
        var look = BlockText.look(.paragraph, isHeader ? styles.union([.bold]) : styles, link: link != nil, theme)
        if !styles.isEmpty { look[.styles] = styles }
        if let link { look[.target] = link }
        return look
    }
}

/// Somewhere other than the document's own text that has the caret.
@MainActor
protocol BlockField: UIView {
    /// False for anything it leaves to the document.
    func run(_ command: BlockCommand) -> Bool
    func insertLink(_ address: String, title: String)
    var styles: Set<TextStyle> { get }
    var isLink: Bool { get }
    /// The colours all of the selected words have.
    var color: BlockColor? { get }
    var background: BlockColor? { get }
}

final class TableBlockView: UIView {
    private(set) weak var editor: BlockEditor?
    private(set) var block: Block
    private(set) var table: BlockTable
    private let scroll = UIScrollView()
    private let grid = Grid()
    private(set) var cells: [[TableCell]] = []

    init(_ block: Block, _ editor: BlockEditor) {
        self.editor = editor
        self.block = block
        table = BlockTable(block)
        super.init(frame: .zero)
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(scroll)
        grid.backgroundColor = .clear
        grid.contentMode = .redraw
        scroll.addSubview(grid)
        accessibilityIdentifier = "table"
        show(block)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    var theme: BlockTheme { editor?.theme ?? BlockTheme() }

    func show(_ block: Block) {
        self.block = block
        table = BlockTable(block)
        while cells.count > table.rows.count { cells.removeLast().forEach { $0.removeFromSuperview() } }
        while cells.count < table.rows.count { cells.append([]) }
        for row in cells.indices {
            while cells[row].count > table.columnCount { cells[row].removeLast().removeFromSuperview() }
            while cells[row].count < table.columnCount {
                let cell = TableCell(self, row, cells[row].count)
                scroll.addSubview(cell)
                cells[row].append(cell)
            }
            for (cell, text) in zip(cells[row], table.rows[row]) { cell.show(text) }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let layout = TableLayout.of(table, width: bounds.width, theme)
        scroll.frame = bounds
        scroll.contentSize = layout.size
        (grid.layout, grid.hasHeader, grid.theme) = (layout, table.hasHeader, theme)
        grid.frame = CGRect(origin: .zero, size: layout.size)
        grid.setNeedsDisplay()
        for row in cells { for cell in row { cell.frame = layout.frame(cell.row, cell.column) } }
    }

    private final class Grid: UIView {
        var layout: TableLayout?
        var hasHeader = false
        var theme = BlockTheme()
        override func draw(_ rect: CGRect) { layout?.drawGrid(hasHeader: hasHeader, theme) }
    }

    // MARK: Moving about

    @discardableResult
    func focus(_ row: Int, _ column: Int, atEnd: Bool = true) -> Bool {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return false }
        let cell = cells[row][column]
        guard cell.becomeFirstResponder() else { return false }
        cell.selectedRange = NSRange(location: atEnd ? cell.textStorage.length : 0, length: 0)
        cell.keepInSight()
        return true
    }

    /// The next cell along, making a new row after the last.
    func step(_ step: Int, from cell: TableCell) {
        let index = cell.row * table.columnCount + cell.column + step
        guard index >= 0 else { return leave(up: true) }
        if index >= table.rows.count * table.columnCount { addRow(at: table.rows.count) }
        focus(index / table.columnCount, index % table.columnCount)
    }

    func goDown(from cell: TableCell) {
        if cell.row + 1 == table.rows.count { addRow(at: table.rows.count) }
        focus(cell.row + 1, cell.column)
    }

    private func addRow(at index: Int) {
        change("Add Row") { $0.insertRow(at: index) }
    }

    /// Back to the words above or below.
    func leave(up: Bool) { text?.leave(block.id, up: up) }

    /// The text it's in, which may be a column's.
    var text: BlockTextView? { superview as? BlockTextView ?? editor?.view }

    // MARK: Changing

    func typed(in cell: TableCell) {
        let text = cell.content
        guard table[cell.row, cell.column] != text else { return }
        table[cell.row, cell.column] = text
        let table = table
        editor?.change(block.id, name: "Typing", joining: "\(cell.row),\(cell.column)") { $0.table = table }
    }

    func change(_ name: String, _ change: (inout BlockTable) -> Void) {
        var table = table
        change(&table)
        editor?.change(block.id, name: name) { $0.table = table }
        // Shown now, not at the next layout, so a new cell is there to put the caret in.
        if let block = editor?.block(block.id) { show(block) }
        text?.layoutIfNeeded()
        layoutIfNeeded()
    }

    func run(_ command: TableCommand, in cell: TableCell) {
        var (row, column) = (cell.row, cell.column)
        let isLast = command == .deleteRow ? table.rows.count == 1 : command == .deleteColumn ? table.columnCount == 1 : false
        if isLast {
            leave(up: false)
            text?.delete(block.id)
            return
        }
        change(command.title) { table in
            switch command {
            case .addRowAbove: table.insertRow(at: row)
            case .addRowBelow: table.insertRow(at: row + 1); row += 1
            case .addColumnBefore: table.insertColumn(at: column)
            case .addColumnAfter: table.insertColumn(at: column + 1); column += 1
            case .header: table.hasHeader.toggle()
            case .deleteRow: table.removeRow(at: row); row = min(row, table.rows.count - 1)
            case .deleteColumn: table.removeColumn(at: column); column = min(column, table.columnCount - 1)
            }
        }
        focus(row, column)
    }
}

/// One cell. A text view of its own, unlike the rest of a document, because a selection never has to leave it.
final class TableCell: UITextView, UITextViewDelegate, BlockField {
    let row: Int, column: Int
    private(set) weak var table: TableBlockView?
    private let words = NSTextStorage()
    private var isShowing = false
    /// Styles chosen for the next words typed, until the caret goes elsewhere.
    private var chosen: (location: Int, styles: Set<TextStyle>)?

    init(_ table: TableBlockView, _ row: Int, _ column: Int) {
        (self.table, self.row, self.column) = (table, row, column)
        let manager = NSLayoutManager(), container = NSTextContainer()
        words.addLayoutManager(manager)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        delegate = self
        backgroundColor = .clear
        tintColor = table.theme.accent
        isScrollEnabled = false
        textContainerInset = TableLayout.padding
        textDragInteraction?.isEnabled = false
        inputAssistantItem.trailingBarButtonGroups = []
        accessibilityLabel = "Row \(row + 1), column \(column + 1)"
        accessibilityIdentifier = "cell \(row),\(column)"
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override var undoManager: UndoManager? { table?.editor?.undoManager }
    private var view: BlockTextView? { table?.text }
    private var theme: BlockTheme { table?.theme ?? BlockTheme() }
    private var isHeader: Bool { row == 0 && table?.table.hasHeader == true }

    // MARK: Words

    var content: RichText { BlockText.richText(textStorage, in: NSRange(location: 0, length: textStorage.length)) }

    private var shownAsHeader = false

    func show(_ text: RichText) {
        guard markedTextRange == nil, content != text || shownAsHeader != isHeader || textStorage.length == 0 else { return }
        shownAsHeader = isHeader
        let caret = selectedRange
        isShowing = true
        textStorage.setAttributedString(TableLayout.text(text, isHeader: isHeader, theme))
        isShowing = false
        let end = textStorage.length
        selectedRange = NSRange(location: min(caret.location, end), length: min(caret.length, end - min(caret.location, end)))
        updateTyping()
    }

    private var stylesAtCaret: (styles: Set<TextStyle>, link: String?) {
        if selectedRange.length == 0, let chosen, chosen.location == selectedRange.location { return (chosen.styles, nil) }
        guard textStorage.length > 0 else { return ([], nil) }
        let index = selectedRange.length > 0 ? selectedRange.location : selectedRange.location - 1
        guard index >= 0 else { return ([], nil) }
        let attributes = textStorage.attributes(at: min(index, textStorage.length - 1), effectiveRange: nil), link = attributes[.target] as? String
        let goesOn = selectedRange.location < textStorage.length && textStorage.attribute(.target, at: selectedRange.location, effectiveRange: nil) as? String == link
        return (attributes[.styles] as? Set<TextStyle> ?? [], goesOn ? link : nil)
    }

    private func updateTyping() {
        guard markedTextRange == nil else { return }
        if let chosen, chosen.location != selectedRange.location || selectedRange.length > 0 { self.chosen = nil }
        let (styles, link) = stylesAtCaret
        typingAttributes = TableLayout.attributes(styles, link: link, isHeader: isHeader, theme)
    }

    private var selected: Range<Int> { selectedRange.location..<NSMaxRange(selectedRange) }

    /// Swaps some words for others as one step, and leaves the caret after them.
    private func replace(_ range: Range<Int>, with new: RichText, name: String, selecting: Bool = false) {
        guard let table else { return }
        let text = content.replacing(range, with: new)
        table.change(name) { $0[row, column] = text }
        selectedRange = NSRange(location: selecting ? range.lowerBound : range.lowerBound + new.length, length: selecting ? new.length : 0)
        view?.updateState()
        keepInSight()
    }

    override func insertText(_ text: String) {
        if text == "\n" || text == "\t" {
            // Once the keyboard is done with this key, or it carries on with what it knew about this cell.
            DispatchQueue.main.async { [self] in if text == "\n" { table?.goDown(from: self) } else { table?.step(1, from: self) } }
            return
        }
        if typingAttributes[.font] == nil || chosen != nil || textStorage.length == 0 { updateTyping() }
        super.insertText(text)
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !isShowing, markedTextRange == nil else { return }
        table?.typed(in: self)
        keepInSight()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isShowing else { return }
        updateTyping()
        view?.updateState()
    }

    // MARK: Focus

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        view?.field = self
        view?.takeFocus()
        if let id = table?.block.id { view?.select(.init(id, 1)) }
        view?.refresh()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        if view?.field === self { view?.field = nil }
        view?.refresh()
        return true
    }

    func keepInSight() {
        superview.flatMap { $0 as? UIScrollView }?.scrollRectToVisible(frame, animated: false)
        guard let view = view?.root, let start = selectedTextRange?.end else { return }
        let caret = caretRect(for: start)
        if caret.minY.isFinite { view.scrollRectToVisible(convert(caret.insetBy(dx: 0, dy: -12), to: view), animated: false) }
    }

    // MARK: Commands

    var styles: Set<TextStyle> {
        guard selectedRange.length > 0 else { return stylesAtCaret.styles }
        let part = content.slice(selected)
        return Set(TextStyle.all.filter { part.has($0, in: 0..<part.length) })
    }

    var color: BlockColor? { shared(\.color) }
    var background: BlockColor? { shared(\.background) }

    private func shared(_ color: (Set<TextStyle>) -> BlockColor?) -> BlockColor? {
        guard selectedRange.length > 0 else { return color(stylesAtCaret.styles) }
        let all = Set(content.slice(selected).runs.map { color($0.styles) })
        return all.count == 1 ? all.first ?? nil : nil
    }

    /// Changes the styles of the words selected, or of the next ones typed.
    private func restyle(_ name: String, _ change: (inout Set<TextStyle>) -> Void) {
        if selectedRange.length == 0 {
            var styles = styles
            change(&styles)
            chosen = (selectedRange.location, styles)
            updateTyping()
            view?.updateState()
        } else {
            replace(selected, with: content.slice(selected).changing(0..<selectedRange.length) { change(&$0.styles) }, name: name, selecting: true)
        }
    }

    var isLink: Bool { selectedRange.length > 0 && content.slice(selected).runs.allSatisfy { $0.link != nil } }

    func run(_ command: BlockCommand) -> Bool {
        switch command {
        case .style(let style):
            let isOn = styles.contains(style)
            restyle(command.title) { if isOn { $0.remove(style) } else { $0.put(style) } }
        case .color(let choice):
            ColorChoice.lastUsed = choice
            let isOn = (choice.isBackground ? background : color) == choice.color
            restyle("Colour") { $0.put(isOn ? choice.cleared : choice) }
        case .lastColor: return run(.color(ColorChoice.lastUsed ?? .usualFirst))
        case .link:
            var range = selected
            if range.isEmpty, range.lowerBound < textStorage.length, textStorage.attribute(.target, at: range.lowerBound, effectiveRange: nil) != nil {
                var whole = NSRange()
                textStorage.attribute(.target, at: range.lowerBound, longestEffectiveRange: &whole, in: NSRange(location: 0, length: textStorage.length))
                range = whole.location..<NSMaxRange(whole)
            }
            let words = content.slice(range)
            view?.askForLink(now: words.runs.first?.link) { [weak self] link in
                guard let link else { self?.replace(range, with: words.changing(0..<words.length) { $0.link = nil }, name: "Remove Link"); return }
                self?.replace(range, with: words.isEmpty ? RichText([.init(link, link: link)]) : words.changing(0..<words.length) { $0.link = link }, name: "Link")
            }
        case .table(let command): table?.run(command, in: self)
        // These mean nothing in a cell, and the table itself shouldn't move about instead.
        case .indent, .outdent, .toggleDone: break
        default: return false
        }
        return true
    }

    func insertLink(_ address: String, title: String) {
        let words = content.slice(selected)
        replace(selected, with: words.isEmpty ? RichText([.init(title, link: address)]) : words.changing(0..<words.length) { $0.link = address }, name: "Link")
    }

    // MARK: Clipboard

    override func copy(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        view?.copy(blocks: [Block(.paragraph, content.slice(selected))])
    }

    override func cut(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        copy(sender)
        replace(selected, with: RichText(), name: "Cut")
    }

    override func paste(_ sender: Any?) {
        if let view { take(view.pastedBlocks() ?? [], or: UIPasteboard.general.string) }
    }

    func take(_ blocks: [Block], or text: String?) {
        guard let table else { return }
        // Cells from here or a spreadsheet go into cells.
        if blocks.count == 1, let pasted = blocks[0].table { return table.change("Paste") { $0.fill(pasted.rows, row: row, column: column) } }
        if let text, text.contains("\t") {
            var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            return table.change("Paste") { $0.fill(lines.map { $0.components(separatedBy: "\t").map { RichText($0) } }, row: row, column: column) }
        }
        let words = blocks.flatMap(\.texts).filter { !$0.isEmpty }
        if !words.isEmpty { return replace(selected, with: .joined(words), name: "Paste") }
        if let text { replace(selected, with: RichText(text), name: "Paste") }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // The document answers for these.
        if [#selector(toggleBoldface), #selector(toggleItalics), #selector(toggleUnderline)].contains(action) { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let actions = TableCommand.allCases.map { command in
            UIAction(title: command.title, image: UIImage(systemName: command.symbol), attributes: command == .deleteRow || command == .deleteColumn ? .destructive : [],
                     state: command == .header && table?.table.hasHeader == true ? .on : .off) { [weak self] _ in _ = self?.run(.table(command)) }
        }
        return UIMenu(children: suggestedActions + [UIMenu(title: "Table", image: UIImage(systemName: "tablecells"), children: actions)])
    }

    // MARK: Keyboard

    override var keyCommands: [UIKeyCommand]? {
        func key(_ input: String, _ modifiers: UIKeyModifierFlags = [], _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        var commands = [key("\t", [], #selector(goOn)), key("\t", .shift, #selector(goBack)), key("\r", .shift, #selector(breakLine)),
                        key(UIKeyCommand.inputEscape, [], #selector(leaveTable))]
        // Arrows leave the cell only from its edges.
        guard markedTextRange == nil, selectedRange.length == 0, let caret = selectedTextRange.map({ caretRect(for: $0.start) }) else { return commands }
        let first = caretRect(for: beginningOfDocument), last = caretRect(for: endOfDocument)
        if caret.midY <= first.maxY { commands.append(key(UIKeyCommand.inputUpArrow, [], #selector(goUp))) }
        if caret.midY >= last.minY { commands.append(key(UIKeyCommand.inputDownArrow, [], #selector(goDown))) }
        if selectedRange.location == 0 { commands.append(key(UIKeyCommand.inputLeftArrow, [], #selector(goBack))) }
        if selectedRange.location == textStorage.length, !isLastCell { commands.append(key(UIKeyCommand.inputRightArrow, [], #selector(goOn))) }
        return commands
    }

    private var isLastCell: Bool { row + 1 == table?.table.rows.count && column + 1 == table?.table.columnCount }

    @objc private func goOn() { table?.step(1, from: self) }
    @objc private func goBack() { table?.step(-1, from: self) }
    @objc private func leaveTable() { table?.leave(up: false) }
    @objc private func breakLine() { replace(selected, with: "\n", name: "Typing") }
    @objc private func goUp() { if row == 0 { table?.leave(up: true) } else { table?.focus(row - 1, column) } }
    @objc private func goDown() { if row + 1 == table?.table.rows.count { table?.leave(up: false) } else { table?.focus(row + 1, column) } }
}
#endif
