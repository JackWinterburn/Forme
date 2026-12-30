#if canImport(UIKit)
import FormeModel
import UIKit

/// One cell of a table.
final class TableCell: WordField {
    let row: Int, column: Int
    private(set) weak var table: TableBlockView?
    /// Which end of the words selected moves with Shift and an arrow.
    private var movesStart = false
    private var lastRange = NSRange()

    init(_ table: TableBlockView, _ row: Int, _ column: Int) {
        (self.table, self.row, self.column) = (table, row, column)
        super.init(table.editor, inset: TableLayout.padding)
        accessibilityIdentifier = "cell \(row),\(column)"
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override var isHeader: Bool { table?.table.isHeader(row, column) == true }
    override var tone: BlockColor? { table?.table.color(row, column) }
    override var home: UUID? { table?.block.id }
    private var area: BlockTable.Area { table?.table.area(row, column) ?? .init(row: row, column: column) }

    override var accessibilityLabel: String? {
        get {
            let area = area, size = area.isSingle ? "" : ", \(area.rows.count) by \(area.columns.count) cells merged"
            return "Row \(row + 1), column \(column + 1)\(size)\(isHeader ? ", header" : "")"
        }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            [TableCommand.wider, .narrower, .automaticWidth].map { command in
                UIAccessibilityCustomAction(name: command.title) { [weak self] _ in self?.run(.table(command)) ?? false }
            }
        }
        set {}
    }

    override func typed() { table?.typed(in: self) }
    override func put(_ text: RichText, name: String) { table?.change(name) { $0[row, column] = text } }

    var situation: TableState? { table?.situation(of: self) }

    override func run(_ command: BlockCommand) -> Bool {
        switch command {
        case .table(let command): table?.run(command, in: self)
        case .style(let style) where table?.several != nil: table?.toggle(style)
        default: return super.run(command)
        }
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        table?.chosen = nil
        table?.showFocus()
        return true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        table?.showFocus()
        return true
    }

    // MARK: Words

    override func insertText(_ text: String) {
        table?.chosen = nil
        super.insertText(text)
    }

    override func deleteBackward() {
        if let table, let area = table.several { table.change("Delete") { $0.clear(area) } } else { super.deleteBackward() }
    }

    override func textViewDidChangeSelection(_ textView: UITextView) {
        super.textViewDidChangeSelection(textView)
        if selectedRange.location != lastRange.location, NSMaxRange(selectedRange) == NSMaxRange(lastRange) { movesStart = true }
        if NSMaxRange(selectedRange) != NSMaxRange(lastRange) { movesStart = false }
        lastRange = selectedRange
    }

    override func copy(_ sender: Any?) {
        if let table, let area = table.several { view?.copy(blocks: [.table(table.table.part(area))]) } else { super.copy(sender) }
    }

    override func cut(_ sender: Any?) {
        guard let table, let area = table.several else { return super.cut(sender) }
        copy(sender)
        table.change("Cut") { $0.clear(area) }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if table?.several != nil, action == #selector(copy(_:)) || action == #selector(cut(_:)) { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func take(_ blocks: [Block], or text: String?) {
        guard let table else { return }
        // Cells from here or a spreadsheet go into cells.
        if blocks.count == 1, let pasted = blocks[0].table { return table.change("Paste") { $0.fill(pasted, row: row, column: column) } }
        if let text, text.contains("\t") {
            var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            return table.change("Paste") { $0.fill(lines.map { $0.components(separatedBy: "\t").map { RichText($0) } }, row: row, column: column) }
        }
        super.take(blocks, or: text)
    }

    override var menu: [UIMenuElement] {
        guard let situation else { return [] }
        let theme = table?.theme ?? self.theme
        let children = TableCommand.elements(TableCommand.menu(situation), theme) { [weak self] command in _ = self?.run(.table(command)) }
        return [UIMenu(title: "Table", image: theme.image("tablecells"), children: children)]
    }

    // MARK: Keyboard

    override var keyCommands: [UIKeyCommand]? {
        guard markedTextRange == nil else { return super.keyCommands }
        // Past the edge of the words, Shift and an arrow go on to choose cells.
        let isChoosing = table?.chosen != nil, isNone = selectedRange.length == 0
        let back = isChoosing || (selectedRange.location == 0 && (isNone || movesStart))
        let on = isChoosing || (NSMaxRange(selectedRange) == textStorage.length && (isNone || !movesStart))
        let arrows = [(UIKeyCommand.inputUpArrow, back, #selector(chooseUp)), (UIKeyCommand.inputLeftArrow, back, #selector(chooseLeft)),
                      (UIKeyCommand.inputDownArrow, on, #selector(chooseDown)), (UIKeyCommand.inputRightArrow, on, #selector(chooseRight))]
        return (super.keyCommands ?? []) + arrows.filter { $0.1 }.map { input, _, action in
            let command = UIKeyCommand(input: input, modifierFlags: .shift, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func chooseUp() { table?.extend(down: -1, along: 0, from: self) }
    @objc private func chooseDown() { table?.extend(down: 1, along: 0, from: self) }
    @objc private func chooseLeft() { table?.extend(down: 0, along: -1, from: self) }
    @objc private func chooseRight() { table?.extend(down: 0, along: 1, from: self) }

    override var goesOnRight: Bool { table.map { area.rows.upperBound < $0.table.rows.count || area.columns.upperBound < $0.table.columnCount } ?? false }

    override func returnPressed() { table?.goDown(from: self) }
    override func goOn() { table?.step(1, from: self) }
    override func goBack() { table?.step(-1, from: self) }
    override func escape() { if table?.chosen != nil { table?.chosen = nil } else { table?.leave(up: false) } }
    override func goUp() { if row == 0 { table?.leave(up: true) } else { table?.focus(row - 1, column) } }
    override func goDown() {
        let next = area.rows.upperBound
        if next == table?.table.rows.count { table?.leave(up: false) } else { table?.focus(next, column) }
    }
}
#endif
