#if canImport(UIKit)
import FormeModel
import UIKit

/// Commands, and choosing several cells for them: with Shift and a click or an arrow, by dragging a pointer across, or by
/// the corners that “Select cells” shows.
extension TableBlockView: UIGestureRecognizerDelegate {
    typealias Area = BlockTable.Area

    var chosenArea: Area? { chosen.map { table.grown($0.from.union($0.to)) } }
    /// As `chosenArea`, but nil when it's no more than the caret's own cell.
    var several: Area? { chosenArea.flatMap { $0 == table.area($0.rows.lowerBound, $0.columns.lowerBound) ? nil : $0 } }

    func situation(of cell: TableCell) -> TableState {
        let area = chosenArea ?? table.area(cell.row, cell.column)
        var state = TableState()
        (state.rows, state.columns) = (area.rows.count, area.columns.count)
        (state.hasHeader, state.hasHeaderColumn, state.fitsWidth) = (table.hasHeader, table.hasHeaderColumn, table.fitsWidth)
        state.hasWidth = table.widths[area.columns].contains { $0 != nil }
        (state.canMoveUp, state.canMoveDown) = (area.rows.lowerBound > 0, area.rows.upperBound < table.rows.count)
        (state.canMoveLeft, state.canMoveRight) = (area.columns.lowerBound > 0, area.columns.upperBound < table.columnCount)
        (state.isChoosing, state.canMerge) = (chosen != nil, several != nil)
        state.canUnmerge = table.merges.contains { $0.overlaps(area) }
        (state.color, state.background) = (table.color(area.rows.lowerBound, area.columns.lowerBound), table.background(area.rows.lowerBound, area.columns.lowerBound))
        return state
    }

    func run(_ command: TableCommand, in cell: TableCell) {
        let area = chosenArea ?? table.area(cell.row, cell.column)
        var row = area.rows.lowerBound, column = area.columns.lowerBound
        switch command {
        case .chooseCells: return chosen = (area, area)
        case .deleteRow where area.rows.count == table.rows.count, .deleteColumn where area.columns.count == table.columnCount:
            leave(up: false)
            editor?.view.delete(block.id)
            return
        default: break
        }
        func reach(_ part: TableCommand.Part) -> Area {
            switch part {
            case .cells: area
            case .rows: Area(rows: area.rows, columns: table.whole.columns)
            case .columns: Area(rows: table.whole.rows, columns: area.columns)
            }
        }
        let widths = layout.widths, scale = TableLayout.scale(theme)
        change(command.isColor ? "Colour" : command.title) { table in
            switch command {
            case .addRowAbove: table.insertRow(at: row)
            case .addRowBelow: row = area.rows.upperBound; table.insertRow(at: row)
            case .moveRowUp: row += table.moveRows(area.rows, up: true)
            case .moveRowDown: row += table.moveRows(area.rows, up: false)
            case .deleteRow: for row in area.rows.reversed() { table.removeRow(at: row) }
            case .addColumnBefore: table.insertColumn(at: column)
            case .addColumnAfter: column = area.columns.upperBound; table.insertColumn(at: column)
            case .moveColumnLeft: column += table.moveColumns(area.columns, left: true)
            case .moveColumnRight: column += table.moveColumns(area.columns, left: false)
            case .deleteColumn: for column in area.columns.reversed() { table.removeColumn(at: column) }
            case .automaticWidth: for column in area.columns { table.setWidth(nil, column: column) }
            case .wider: for column in area.columns { table.setWidth(Double(widths[column] / scale + 20), column: column) }
            case .narrower: for column in area.columns { table.setWidth(Double(widths[column] / scale - 20), column: column) }
            case .color(let color, let part): table.setColor(color, reach(part))
            case .background(let color, let part): table.setBackground(color, reach(part))
            case .merge: table.merge(area)
            case .unmerge: table.unmerge(area)
            case .header: table.hasHeader.toggle()
            case .headerColumn: table.hasHeaderColumn.toggle()
            case .fitWidth: table.fitsWidth.toggle()
            case .chooseCells: break
            }
        }
        // Colours can take some trying out, so the cells stay chosen.
        guard !command.isColor else { return }
        chosen = nil
        focus(min(row, table.rows.count - 1), min(column, table.columnCount - 1))
    }

    /// For every word in the cells chosen.
    func toggle(_ style: TextStyle) {
        guard let area = several else { return }
        let cells = area.rows.flatMap { row in area.columns.map { (row, $0) } }.filter { !table[$0.0, $0.1].isEmpty }
        let isOn = cells.allSatisfy { row, column in table[row, column].has(style, in: 0..<table[row, column].length) }
        change(BlockCommand.style(style).title) { table in
            for (row, column) in cells {
                table[row, column] = table[row, column].changing(0..<table[row, column].length) { run in
                    if isOn { run.styles.remove(style) } else { run.styles.insert(style) }
                }
            }
        }
    }

    // MARK: Choosing

    /// Takes in one more row or column, or lets one go.
    func extend(down: Int, along: Int, from cell: TableCell) {
        let from = chosen?.from ?? table.area(cell.row, cell.column), before = chosenArea ?? from
        var to = chosen?.to ?? from
        repeat {
            let row = (down > 0 ? to.rows.upperBound - 1 : to.rows.lowerBound) + down, column = (along > 0 ? to.columns.upperBound - 1 : to.columns.lowerBound) + along
            guard table.whole.contains(row, column) else { return }
            to = Area(row: row, column: column)
        } while table.grown(from.union(to)) == before
        chosen = table.grown(from.union(to)) == from ? nil : (from, to)
        scroll.scrollRectToVisible(layout.frame(to), animated: true)
    }

    private func choose(from: Area, to point: CGPoint) {
        let cell = layout.cell(at: point), to = Area(row: cell.row, column: cell.column)
        guard chosen?.from != from || chosen?.to != to else { return }
        chosen = (from, to)
        scroll.scrollRectToVisible(layout.frame(to), animated: true)
    }

    func showChosen() {
        guard let area = chosenArea, bounds.width > 0 else {
            if !frameOfChosen.isHidden { frameOfChosen.isHidden = true; editor?.view.updateState() }
            return
        }
        frameOfChosen.show(layout.frame(area), "\(area.rows.count) \(area.rows.count == 1 ? "row" : "rows"), \(area.columns.count) \(area.columns.count == 1 ? "column" : "columns")", theme)
        editor?.view.updateState()
    }

    /// The cell with the caret.
    var cellWithCaret: TableCell? { (editor?.view.field as? TableCell).flatMap { $0.isDescendant(of: self) ? $0 : nil } }

    func showFocus() { for edge in edges { edge.place(layout) } }

    func listenForChoosing() {
        let drag = UIPanGestureRecognizer(target: self, action: #selector(draggedAcross))
        drag.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        drag.allowedScrollTypesMask = []
        drag.cancelsTouchesInView = false
        drag.delegate = self
        addGestureRecognizer(drag)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(shiftClicked)))
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
    }

    /// With Shift down, a click in another cell is the table's and not the cell's, which would only move the caret there.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if event?.modifierFlags.contains(.shift) == true, let focused = cellWithCaret, hit is TableCell, hit !== focused { return self }
        return hit
    }

    @objc private func shiftClicked(_ tap: UITapGestureRecognizer) {
        guard let focused = cellWithCaret else { return }
        choose(from: chosen?.from ?? table.area(focused.row, focused.column), to: tap.location(in: scroll))
    }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        guard hover.state == .began || hover.state == .changed else { return }
        let isFirst = pointer == nil
        pointer = hover.location(in: scroll)
        if isFirst { showFocus() }
    }

    @objc private func draggedAcross(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .changed, let first = draggedFrom else { return }
        let start = table.area(first.row, first.column), point = pan.location(in: scroll)
        // Until it leaves the cell, it's selecting words.
        if chosen == nil {
            guard !layout.frame(start).contains(point) else { return }
            if cellWithCaret !== first { first.becomeFirstResponder() }
            for recognizer in first.gestureRecognizers ?? [] where recognizer.isEnabled { recognizer.isEnabled = false; recognizer.isEnabled = true }
            first.selectedRange = NSRange(location: NSMaxRange(first.selectedRange), length: 0)
        }
        choose(from: start, to: point)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (other.view as? UIScrollView)?.panGestureRecognizer !== other || other.view is TableCell
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        // From within a cell. Anywhere else, such as a column's edge, a drag is something else's.
        guard let pan = recognizer as? UIPanGestureRecognizer, pan.view === self else { return super.gestureRecognizerShouldBegin(recognizer) }
        let start = pan.location(in: self), moved = pan.translation(in: self)
        var view = hitTest(CGPoint(x: start.x - moved.x, y: start.y - moved.y), with: nil)
        while let above = view, !(above is TableCell), above !== self { view = above.superview }
        draggedFrom = view as? TableCell
        return draggedFrom != nil
    }

    // MARK: Options

    var options: [UIMenuElement] {
        let items: [(TableCommand, WritableKeyPath<BlockTable, Bool>)] = [(.header, \.hasHeader), (.headerColumn, \.hasHeaderColumn), (.fitWidth, \.fitsWidth)]
        return [UIMenu(options: .displayInline, children: items.map { command, key in
            UIAction(title: command.title, image: command.image(theme), state: table[keyPath: key] ? .on : .off) { [weak self] _ in self?.change(command.title) { $0[keyPath: key].toggle() } }
        })]
    }
}

private extension TableCommand {
    var isColor: Bool { switch self { case .color, .background: true; default: false } }
}

/// The frame around the cells chosen, with corners to drag.
final class ChosenCells: UIView {
    weak var table: TableBlockView?
    private let corners = [UIView(), UIView()]
    private var said = ""

    init() {
        super.init(frame: .zero)
        isHidden = true
        layer.borderWidth = 2
        layer.cornerRadius = 3
        for corner in corners {
            corner.frame.size = CGSize(width: 12, height: 12)
            corner.layer.cornerRadius = 6
            corner.layer.borderWidth = 1.5
            corner.layer.borderColor = UIColor.white.cgColor
            addSubview(corner)
        }
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
        corners[1].isAccessibilityElement = true
        corners[1].accessibilityLabel = "Selected cells"
        corners[1].accessibilityCustomActions = [("Add a row", 1, 0), ("Add a column", 0, 1), ("Take away a row", -1, 0), ("Take away a column", 0, -1)].map { name, down, along in
            UIAccessibilityCustomAction(name: name) { [weak self] _ in
                guard let table = self?.table, let focused = table.cellWithCaret else { return false }
                table.extend(down: down, along: along, from: focused)
                return true
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ frame: CGRect, _ words: String, _ theme: BlockTheme) {
        isHidden = false
        self.frame = frame
        backgroundColor = theme.accent.withAlphaComponent(0.12)
        layer.borderColor = theme.accent.resolvedColor(with: traitCollection).cgColor
        for corner in corners { corner.backgroundColor = theme.accent }
        // Within the frame, as its border is drawn over them and the table is cut off at its edges.
        corners[0].center = CGPoint(x: 8, y: 8)
        corners[1].center = CGPoint(x: bounds.width - 8, y: bounds.height - 8)
        corners[1].accessibilityValue = words
        if words != said, UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: "\(words) selected") }
        said = words
    }

    private func corner(at point: CGPoint) -> Int? {
        let far = corners.map { hypot($0.center.x - point.x, $0.center.y - point.y) }
        return min(far[0], far[1]) > 24 ? nil : far[1] <= far[0] ? 1 : 0
    }

    /// Only the corners take touches, so there's still a way to the words.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { !isHidden && corner(at: point) != nil }

    /// The corner that stays where it is.
    private var fixed: BlockTable.Area?

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let table, let area = table.chosenArea else { return }
        let point = pan.location(in: table.scroll)
        switch pan.state {
        case .began:
            let moved = pan.translation(in: self), start = pan.location(in: self)
            fixed = corner(at: CGPoint(x: start.x - moved.x, y: start.y - moved.y)) == 0
                ? .init(row: area.rows.upperBound - 1, column: area.columns.upperBound - 1) : .init(row: area.rows.lowerBound, column: area.columns.lowerBound)
        case .changed:
            guard let fixed else { return }
            let cell = table.layout.cell(at: point), to = BlockTable.Area(row: cell.row, column: cell.column)
            if table.chosen?.to != to || table.chosen?.from != fixed { table.chosen = (fixed, to) }
        default: fixed = nil
        }
    }
}

/// The right-hand edge of a column, for dragging. A pointer can take it anywhere along its length. For fingers there's a grip
/// beside the cell with the caret, so that swiping a wide table along never changes its columns.
final class ColumnEdge: UIView, UIPointerInteractionDelegate, UIGestureRecognizerDelegate {
    let column: Int
    private weak var table: TableBlockView?
    private let line = UIView(), grip = UIView()
    private var live: LiveChange?
    private var start: [CGFloat] = []

    init(_ table: TableBlockView, _ column: Int) {
        (self.table, self.column) = (table, column)
        super.init(frame: .zero)
        for part in [line, grip] {
            part.isUserInteractionEnabled = false
            part.isHidden = true
            addSubview(part)
        }
        grip.layer.cornerRadius = 2.5
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        pan.delegate = self
        addGestureRecognizer(pan)
        let twice = UITapGestureRecognizer(target: self, action: #selector(reset))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        addInteraction(UIPointerInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func place(_ layout: TableLayout) {
        guard let table, layout.widths.indices.contains(column) else { return }
        frame = CGRect(x: layout.lefts[column] + layout.widths[column] - 16, y: 0, width: 32, height: layout.size.height)
        // With the whole width taken up, there's nothing beyond the last column to give or take.
        isHidden = table.table.fitsWidth && column == layout.widths.count - 1
        for part in [line, grip] { part.backgroundColor = table.theme.accent }
        line.frame = CGRect(x: 15, y: 0, width: 2, height: bounds.height)
        guard let cell = table.cellWithCaret, table.pointer == nil, table.chosen == nil, table.table.area(cell.row, cell.column).columns.upperBound == column + 1 else { return grip.isHidden = true }
        grip.isHidden = false
        grip.bounds.size = CGSize(width: 5, height: 24)
        // The last column's is against the edge, where half of it would be cut off.
        grip.center = CGPoint(x: column == layout.widths.count - 1 ? 13 : 16, y: layout.frame(cell.row, cell.column).midY)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard bounds.contains(point), let table else { return false }
        if !grip.isHidden, abs(point.y - grip.center.y) < 22 { return true }
        guard abs(point.x - 16) <= 6, let pointer = table.pointer, hypot(pointer.x - point.x - frame.minX, pointer.y - point.y) < 12 else { return false }
        let row = table.layout.cell(at: CGPoint(x: 0, y: point.y)).row
        return !table.table.merges.contains { $0.rows.contains(row) && $0.columns.contains(column) && $0.columns.contains(column + 1) }
    }

    /// Up and down is still scrolling.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: self)
        return abs(speed.x) >= abs(speed.y)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { recognizer is UIPanGestureRecognizer && other.view is UIScrollView }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) { line.isHidden = !(hover.state == .began || hover.state == .changed || live != nil) }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        let style = UIPointerStyle(shape: .verticalBeam(length: 20))
        style.accessories = [.arrow(.left), .arrow(.right)]
        return style
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began: begin()
        case .changed: move(by: pan.translation(in: table).x)
        case .ended, .cancelled, .failed: end(keeping: pan.state == .ended)
        default: break
        }
    }

    func begin() {
        guard let table, let editor = table.editor else { return }
        live = LiveChange(editor, table.block.id, name: "Column Width")
        start = table.layout.widths
        line.isHidden = false
    }

    func move(by distance: CGFloat) {
        guard let table, let live else { return }
        let scale = TableLayout.scale(table.theme), start = start, column = column
        live.show { block in
            guard var now = block.table, start.indices.contains(column), now.columnCount == start.count else { return }
            var width = max(start[column] + distance, 40 * scale)
            if now.fitsWidth, column + 1 < start.count {
                // What this one gains, the next one gives. All are written, so they keep their shares when the words or the page change size.
                let both = start[column] + start[column + 1]
                width = min(width, both - min(40 * scale, both / 2))
                for (other, wide) in start.enumerated() { now.setWidth(Double(wide / scale), column: other) }
                now.setWidth(Double((both - width) / scale), column: column + 1)
            }
            now.setWidth(Double(width / scale), column: column)
            block.table = now
        }
    }

    func end(keeping: Bool) {
        live?.finish(keeping: keeping)
        live = nil
        line.isHidden = true
    }

    @objc func reset() {
        let column = column
        table?.change(TableCommand.automaticWidth.title) { $0.setWidth(nil, column: column) }
    }
}
#endif
