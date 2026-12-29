#if canImport(UIKit)
import FormeModel
import UIKit

struct TableEmbed: BlockEmbed {
    var isInteractive: Bool { true }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { TableLayout.of(BlockTable(block), width: width, theme).size.height }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { TableBlockView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? TableBlockView)?.show(block) }
    func focus(_ view: UIView) -> Bool { (view as? TableBlockView)?.focus(0, 0) ?? false }
    func cuts(_ block: Block, width: CGFloat, theme: BlockTheme) -> [CGFloat] { TableLayout.of(BlockTable(block), width: width, theme).cuts }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let table = BlockTable(block), layout = TableLayout.of(table, width: rect.width, theme)
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        // Paper can't be scrolled sideways.
        let scale = min(1, rect.width / layout.size.width)
        context.scaleBy(x: scale, y: scale)
        layout.drawGrid(theme)
        for (row, cells) in table.rows.enumerated() {
            for (column, cell) in cells.enumerated() where !cell.isEmpty {
                TableLayout.text(cell, isHeader: table.isHeader(row, column), theme.toned(table.color(row, column)))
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

    let table: BlockTable
    let lefts: [CGFloat], widths: [CGFloat], tops: [CGFloat], heights: [CGFloat]
    var size: CGSize { CGSize(width: lefts.last! + widths.last!, height: tops.last! + heights.last!) }
    /// Between rows, but not through a joined cell.
    var cuts: [CGFloat] { tops.indices.dropFirst().filter { row in !table.merges.contains { $0.rows.lowerBound < row && row < $0.rows.upperBound } }.map { tops[$0] } }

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
        self.table = table
        let texts = table.rows.enumerated().map { row, cells in cells.enumerated().map { Self.text($1, isHeader: table.isHeader(row, $0), theme) } }
        let sides = Self.padding.left + Self.padding.right, wide = Set(table.merges.filter { $0.columns.count > 1 }.map { [$0.rows.lowerBound, $0.columns.lowerBound] })
        let natural = (0..<table.columnCount).map { column in
            min(max((texts.enumerated().map { wide.contains([$0, column]) ? 0 : $1[column].size().width }.max() ?? 0).rounded(.up) + sides + 4, 56), 320)
        }
        var widths = Self.automatic(natural, width: width)
        if table.widths.contains(where: { $0 != nil }) {
            let scale = Self.scale(theme), given = table.widths.map { $0.map { CGFloat($0) * scale } }, open = given.indices.filter { given[$0] == nil }
            let taken = given.compactMap(\.self).reduce(0, +), needed = open.map { natural[$0] }
            // The rest share what's left. Fitted, the given widths are only shares, and make way for the others' words.
            let room = table.fitsWidth ? max(width - taken, min(needed.reduce(0, +), width * CGFloat(open.count) / CGFloat(given.count))) : width - taken
            let share = table.fitsWidth ? (width - room) / taken : 1
            for (column, width) in given.enumerated() { if let width { widths[column] = width * share } }
            for (column, width) in zip(open, Self.automatic(needed, width: room)) { widths[column] = width }
        }
        if table.fitsWidth {
            let total = widths.reduce(0, +)
            widths = widths.map { $0 * width / total }
        }
        let lefts = widths.reduce(into: [CGFloat(0)]) { $0.append($0.last! + $1) }.dropLast().map(\.self)
        let line = theme.font(.paragraph).lineHeight, frame = Self.padding.top + Self.padding.bottom + 1
        func height(_ row: Int, _ column: Int, _ width: CGFloat) -> CGFloat {
            texts[row][column].boundingRect(with: CGSize(width: max(width - sides, 1), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        }
        let joined = Set(table.merges.map { [$0.rows.lowerBound, $0.columns.lowerBound] })
        var heights = texts.indices.map { row in
            max(widths.indices.map { joined.contains([row, $0]) ? 0 : height(row, $0, widths[$0]) }.max() ?? 0, line).rounded(.up) + frame
        }
        // Whatever a joined cell needs beyond its rows goes to the last of them.
        for area in table.merges {
            let needed = height(area.rows.lowerBound, area.columns.lowerBound, widths[area.columns].reduce(0, +)).rounded(.up) + frame
            heights[area.rows.upperBound - 1] += max(needed - heights[area.rows].reduce(0, +), 0)
        }
        (self.widths, self.lefts, self.heights) = (widths, lefts, heights)
        tops = heights.reduce(into: [CGFloat(0)]) { $0.append($0.last! + $1) }.dropLast()
    }

    /// How wide columns are when nobody has said, from what their words need and the room there is.
    private static func automatic(_ natural: [CGFloat], width: CGFloat) -> [CGFloat] {
        let total = natural.reduce(0, +), count = CGFloat(natural.count)
        // Even columns stay put while words are typed into them.
        if natural.allSatisfy({ $0 <= width / count }) { return natural.map { _ in width / count } }
        if total <= width { return natural.map { $0 + (width - total) / count } }
        let spare = natural.map { max($0 - narrowest, 0) }, room = spare.reduce(0, +)
        let share = room > 0 ? min((total - width) / room, 1) : 0
        return zip(natural, spare).map { $0 - $1 * share }
    }

    /// How much bigger words are here than those a column's width was written for.
    static func scale(_ theme: BlockTheme) -> CGFloat { theme.font(.paragraph).pointSize / CGFloat(BlockTable.textSize) }

    func frame(_ area: BlockTable.Area) -> CGRect {
        let last = (area.rows.upperBound - 1, area.columns.upperBound - 1)
        return CGRect(x: lefts[area.columns.lowerBound], y: tops[area.rows.lowerBound], width: lefts[last.1] + widths[last.1] - lefts[area.columns.lowerBound],
                      height: tops[last.0] + heights[last.0] - tops[area.rows.lowerBound])
    }

    /// Around the cell, with any it's joined to.
    func frame(_ row: Int, _ column: Int) -> CGRect { frame(table.area(row, column)) }

    /// The cell nearest a point.
    func cell(at point: CGPoint) -> (row: Int, column: Int) { (tops.lastIndex { $0 <= point.y } ?? 0, lefts.lastIndex { $0 <= point.x } ?? 0) }

    func drawGrid(_ theme: BlockTheme) {
        let context = UIGraphicsGetCurrentContext()
        let border = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8)
        context?.saveGState()
        border.addClip()
        for row in tops.indices {
            for column in lefts.indices where !table.isCovered(row, column) {
                let frame = frame(row, column)
                if let color = table.background(row, column).map({ theme.background($0) }) ?? (table.isHeader(row, column) ? theme.fill : nil) {
                    color.setFill()
                    UIBezierPath(rect: frame).fill()
                }
                if row > 0 { border.move(to: frame.origin); border.addLine(to: CGPoint(x: frame.maxX, y: frame.minY)) }
                if column > 0 { border.move(to: frame.origin); border.addLine(to: CGPoint(x: frame.minX, y: frame.maxY)) }
            }
        }
        context?.restoreGState()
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

final class TableBlockView: UIView, EmbedOptions {
    private(set) weak var editor: BlockEditor?
    private(set) var block: Block
    private(set) var table: BlockTable
    let scroll = UIScrollView()
    private let grid = Grid()
    private(set) var cells: [[TableCell]] = []
    private(set) var edges: [ColumnEdge] = []
    /// Several cells chosen at once, while the caret waits in the first.
    var chosen: (from: BlockTable.Area, to: BlockTable.Area)? { didSet { showChosen() } }
    let frameOfChosen = ChosenCells()
    /// Where a mouse or trackpad last was, in the table's own coordinates. Nil until there's been one.
    var pointer: CGPoint?
    /// The cell that a pointer’s drag began in.
    weak var draggedFrom: TableCell?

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
        frameOfChosen.table = self
        scroll.addSubview(frameOfChosen)
        listenForChoosing()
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
            for (cell, text) in zip(cells[row], table.rows[row]) {
                cell.isHidden = table.isCovered(cell.row, cell.column)
                cell.show(text)
            }
        }
        while edges.count > table.columnCount { edges.removeLast().removeFromSuperview() }
        while edges.count < table.columnCount {
            let edge = ColumnEdge(self, edges.count)
            scroll.addSubview(edge)
            edges.append(edge)
        }
        scroll.bringSubviewToFront(frameOfChosen)
        if editor?.view.field is TableCell { editor?.view.updateState() }
        if let to = chosen?.to, !table.whole.contains(to.rows.upperBound - 1, to.columns.upperBound - 1) { chosen = nil }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let layout = layout
        scroll.frame = bounds
        scroll.contentSize = layout.size
        (grid.layout, grid.theme) = (layout, theme)
        grid.frame = CGRect(origin: .zero, size: layout.size)
        grid.setNeedsDisplay()
        for row in cells { for cell in row where !cell.isHidden { cell.frame = layout.frame(cell.row, cell.column) } }
        for edge in edges { edge.place(layout) }
        showChosen()
    }

    var layout: TableLayout { TableLayout.of(table, width: max(bounds.width, 1), theme) }

    private final class Grid: UIView {
        var layout: TableLayout?
        var theme = BlockTheme()
        override func draw(_ rect: CGRect) { layout?.drawGrid(theme) }
    }

    // MARK: Moving about

    @discardableResult
    func focus(_ row: Int, _ column: Int, atEnd: Bool = true) -> Bool {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return false }
        let area = table.area(row, column), cell = cells[area.rows.lowerBound][area.columns.lowerBound]
        guard cell.becomeFirstResponder() else { return false }
        cell.selectedRange = NSRange(location: atEnd ? cell.textStorage.length : 0, length: 0)
        cell.keepInSight()
        return true
    }

    /// The next cell along, making a new row after the last.
    func step(_ step: Int, from cell: TableCell) {
        var index = cell.row * table.columnCount + cell.column + step
        while index > 0, index < table.rows.count * table.columnCount, table.isCovered(index / table.columnCount, index % table.columnCount) { index += step }
        guard index >= 0 else { return leave(up: true) }
        if index >= table.rows.count * table.columnCount { addRow(at: table.rows.count) }
        focus(index / table.columnCount, index % table.columnCount)
    }

    func goDown(from cell: TableCell) {
        let next = table.area(cell.row, cell.column).rows.upperBound
        if next == table.rows.count { addRow(at: next) }
        focus(next, cell.column)
    }

    private func addRow(at index: Int) {
        change("Add Row") { $0.insertRow(at: index) }
    }

    /// Back to the words above or below.
    func leave(up: Bool) { text?.leave(block.id, up: up) }

    /// The text it's in, which may be a column's.
    var text: BlockTextView? { enclosingText ?? editor?.view }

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
}

/// Words outside the document's own text, such as a table's cell or an image's caption. A text view of its own, unlike the rest
/// of a document, because a selection never has to leave it. What it belongs to says where the words are kept and where the
/// keys that leave it go.
class WordField: UITextView, UITextViewDelegate, BlockField {
    private(set) weak var editor: BlockEditor?
    private let words = NSTextStorage()
    private var isShowing = false
    /// Styles chosen for the next words typed, until the caret goes elsewhere.
    private var chosen: (location: Int, styles: Set<TextStyle>)?

    init(_ editor: BlockEditor?, inset: UIEdgeInsets) {
        self.editor = editor
        let manager = NSLayoutManager(), container = NSTextContainer()
        words.addLayoutManager(manager)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        delegate = self
        backgroundColor = .clear
        tintColor = editor?.theme.accent
        isScrollEnabled = false
        textContainerInset = inset
        textDragInteraction?.isEnabled = false
        inputAssistantItem.trailingBarButtonGroups = []
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override var undoManager: UndoManager? { editor?.view.history }
    var view: BlockTextView? { enclosingText ?? editor?.view }

    // MARK: What it belongs to

    var theme: BlockTheme { (editor?.theme ?? BlockTheme()).toned(tone) }
    var isHeader: Bool { false }
    /// The colour of words that haven't one of their own.
    var tone: BlockColor? { nil }
    var alignment: NSTextAlignment { .natural }
    /// The block the words are in.
    var home: UUID? { nil }
    /// Keeps words that were typed.
    func typed() {}
    /// Keeps words changed by a command, as a step of its own.
    func put(_ text: RichText, name: String) {}
    func returnPressed() {}
    @objc func goOn() {}
    @objc func goBack() {}
    @objc func goUp() {}
    @objc func goDown() {}
    @objc func escape() {}
    /// What it adds to the menu for selected words.
    var menu: [UIMenuElement] { [] }
    /// Whether the right arrow at the end goes anywhere.
    var goesOnRight: Bool { false }

    // MARK: Words

    var content: RichText { BlockText.richText(textStorage, in: NSRange(location: 0, length: textStorage.length)) }

    private var shownAs: (isHeader: Bool, tone: BlockColor?, alignment: NSTextAlignment)?

    func show(_ text: RichText) {
        guard markedTextRange == nil, content != text || shownAs?.isHeader != isHeader || shownAs?.tone != tone || shownAs?.alignment != alignment || textStorage.length == 0 else { return }
        shownAs = (isHeader, tone, alignment)
        let caret = selectedRange
        isShowing = true
        textStorage.setAttributedString(TableLayout.text(text, isHeader: isHeader, theme))
        if let paragraph { textStorage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: textStorage.length)) }
        isShowing = false
        let end = textStorage.length
        selectedRange = NSRange(location: min(caret.location, end), length: min(caret.length, end - min(caret.location, end)))
        updateTyping()
    }

    private var paragraph: NSParagraphStyle? {
        guard alignment != .natural else { return nil }
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        return style
    }

    private var stylesAtCaret: (styles: Set<TextStyle>, link: String?) {
        if selectedRange.length == 0, let chosen, chosen.location == selectedRange.location { return (chosen.styles, nil) }
        guard textStorage.length > 0 else { return ([], nil) }
        let index = selectedRange.length > 0 ? selectedRange.location : selectedRange.location - 1
        guard index >= 0 else { return ([], nil) }
        let attributes = textStorage.attributes(at: min(index, textStorage.length - 1), effectiveRange: nil), link = attributes[.target] as? String
        let goesOn = selectedRange.location < textStorage.length && textStorage.attribute(.target, at: selectedRange.location, effectiveRange: nil) as? String == link
        var styles = attributes[.styles] as? Set<TextStyle> ?? []
        // A formula ends where its source does.
        if selectedRange.location == textStorage.length || (textStorage.attribute(.styles, at: selectedRange.location, effectiveRange: nil) as? Set<TextStyle>)?.contains(.equation) != true { styles.remove(.equation) }
        return (styles, goesOn ? link : nil)
    }

    private func updateTyping() {
        guard markedTextRange == nil else { return }
        if let chosen, chosen.location != selectedRange.location || selectedRange.length > 0 { self.chosen = nil }
        let (styles, link) = stylesAtCaret
        typingAttributes = TableLayout.attributes(styles, link: link, isHeader: isHeader, theme)
        if let paragraph { typingAttributes[.paragraphStyle] = paragraph }
    }

    var selected: Range<Int> { selectedRange.location..<NSMaxRange(selectedRange) }

    /// Swaps some words for others as one step, and leaves the caret after them.
    func replace(_ range: Range<Int>, with new: RichText, name: String, selecting: Bool = false) {
        put(content.replacing(range, with: new), name: name)
        selectedRange = NSRange(location: selecting ? range.lowerBound : range.lowerBound + new.length, length: selecting ? new.length : 0)
        view?.updateState()
        keepInSight()
    }

    override func insertText(_ text: String) {
        if text == "\n" || text == "\t" {
            // Once the keyboard is done with this key, or it carries on with what it knew about this cell.
            DispatchQueue.main.async { [self] in if text == "\n" { returnPressed() } else { goOn() } }
            return
        }
        if typingAttributes[.font] == nil || chosen != nil || textStorage.length == 0 { updateTyping() }
        super.insertText(text)
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !isShowing, markedTextRange == nil else { return }
        typed()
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
        if let home { view?.select(.init(home, 1)) }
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
        if caret.minY.isFinite { view.show(convert(caret.insetBy(dx: 0, dy: -12), to: view)) }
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
        // These mean nothing here, and the block itself shouldn't move about instead.
        case .indent, .outdent, .toggleDone, .inlineEquation: break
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
        menu.isEmpty ? nil : UIMenu(children: suggestedActions + menu)
    }

    // MARK: Keyboard

    override var keyCommands: [UIKeyCommand]? {
        func key(_ input: String, _ modifiers: UIKeyModifierFlags = [], _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        var commands = [key("\t", [], #selector(goOn)), key("\t", .shift, #selector(goBack)), key("\r", .shift, #selector(breakLine)),
                        key(UIKeyCommand.inputEscape, [], #selector(escape))]
        // Arrows leave the words only from their edges.
        guard markedTextRange == nil, selectedRange.length == 0, let caret = selectedTextRange.map({ caretRect(for: $0.start) }) else { return commands }
        let first = caretRect(for: beginningOfDocument), last = caretRect(for: endOfDocument)
        if caret.midY <= first.maxY { commands.append(key(UIKeyCommand.inputUpArrow, [], #selector(goUp))) }
        if caret.midY >= last.minY { commands.append(key(UIKeyCommand.inputDownArrow, [], #selector(goDown))) }
        if selectedRange.location == 0 { commands.append(key(UIKeyCommand.inputLeftArrow, [], #selector(goBack))) }
        if selectedRange.location == textStorage.length, goesOnRight { commands.append(key(UIKeyCommand.inputRightArrow, [], #selector(goOn))) }
        return commands
    }

    @objc func breakLine() { replace(selected, with: "\n", name: "Typing") }
}
#endif
