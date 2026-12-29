#if canImport(UIKit)
#if targetEnvironment(macCatalyst)
import AppKit
#endif
import FormeModel
import UIKit

/// Blocks side by side, or one above the other where there's no room.
struct ColumnsEmbed: PartsEmbed {
    /// Holds the handle of the column to its right, and is what's dragged to resize them.
    static let gap: CGFloat = 44
    private static let printedGap: CGFloat = 24
    /// Between stacked columns. The same as between two paragraphs.
    private static let stackedGap: CGFloat = 12
    /// With less room than this they're stacked.
    static let narrowest: CGFloat = 560

    func layout(_ block: Block, width: CGFloat, format: BlockText) -> PartsLayout {
        let parts = block.parts.map(\.id), contents = parts.map(block.contents)
        var layout = PartsLayout(isStacked: width < Self.narrowest && !format.isPrinting)
        if layout.isStacked {
            for (part, blocks) in zip(parts, contents) {
                if layout.height > 0 { layout.height += Self.stackedGap }
                let height = format.height(of: blocks, width: width)
                layout.frames.append(.init(part: part, frame: CGRect(x: 0, y: layout.height, width: width, height: height)))
                layout.height += height
            }
            return layout
        }
        let gap = format.isPrinting ? Self.printedGap : Self.gap, room = max(width - gap * CGFloat(parts.count - 1), 1)
        var x: CGFloat = 0
        for (part, share) in zip(parts, block.columnWidths) {
            layout.frames.append(.init(part: part, frame: CGRect(x: x.rounded(), y: 0, width: max((room * share).rounded(.down), 1), height: 0)))
            x += room * share + gap
        }
        layout.height = zip(layout.frames, contents).map { format.height(of: $1, width: $0.frame.width) }.max() ?? 0
        // All as tall as the tallest, so a tap below a short one lands in it.
        for index in layout.frames.indices { layout.frames[index].frame.size.height = layout.height }
        return layout
    }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { ColumnsView(block, editor, self) }
}

final class ColumnsView: PartsView {
    private var grips: [ColumnGrip] = []

    override func name(of index: Int, among count: Int) -> String { "Column \(index + 1) of \(count)" }

    override func arranged() {
        let count = arrangement.isStacked ? 0 : max(arrangement.frames.count - 1, 0)
        while grips.count > count { grips.removeLast().removeFromSuperview() }
        while grips.count < count {
            let grip = ColumnGrip(self, grips.count)
            grips.append(grip)
            addSubview(grip)
        }
        let share = block.columnWidths
        for (index, grip) in grips.enumerated() {
            let left = arrangement.frames[index].frame.maxX, right = arrangement.frames[index + 1].frame.minX
            grip.frame = CGRect(x: left, y: -8, width: right - left, height: bounds.height + 16)
            grip.accessibilityLabel = "Width of columns \(index + 1) and \(index + 2)"
            if share.indices.contains(index + 1) { grip.accessibilityValue = "\(Int((share[index] * 100).rounded()))% and \(Int((share[index + 1] * 100).rounded()))%" }
        }
    }

    override func caretChanged() { for grip in grips { grip.show() } }

    // MARK: Resizing

    private var before: [Double] = []

    /// The widths with some room moved over a gap, in points. Close to equal is equal.
    func widths(_ before: [Double], moving points: CGFloat, over gap: Int) -> [Double] {
        guard before.indices.contains(gap + 1) else { return before }
        let room = max(bounds.width - ColumnsEmbed.gap * CGFloat(before.count - 1), 1), both = before[gap] + before[gap + 1]
        let least = min(72 / room, both / 2)
        var left = min(max(before[gap] + points / room, least), both - least)
        if let equal = [both / 2, 1 / Double(before.count)].first(where: { abs($0 - left) * room < 9 }) { left = equal }
        var result = before
        (result[gap], result[gap + 1]) = (left, both - left)
        return result
    }

    fileprivate func resize(_ gap: Int, by points: CGFloat, _ state: UIGestureRecognizer.State) {
        if state == .began { before = block.columnWidths }
        guard let editor, before.count == block.parts.count else { return }
        let new = widths(before, moving: points, over: gap), old = before
        switch state {
        case .began, .changed: editor.change(block.id, undoable: false) { $0.columnWidths = new }
        case .ended, .cancelled, .failed:
            // However long it took, it's one step.
            editor.change(block.id, undoable: false) { $0.columnWidths = old }
            if state == .ended { editor.change(block.id, name: "Resize columns") { $0.columnWidths = new } }
        default: break
        }
    }

    fileprivate func step(_ gap: Int, by points: CGFloat) {
        let new = widths(block.columnWidths, moving: points, over: gap)
        editor?.change(block.id, name: "Resize columns") { $0.columnWidths = new }
    }
}

/// The gap between two columns.
private final class ColumnGrip: UIView, UIGestureRecognizerDelegate, UIPointerInteractionDelegate {
    private weak var columns: ColumnsView?
    private let index: Int
    private let line = UIView()
    private var isHovered = false { didSet { show() } }
    private var isDragged = false { didSet { show() } }

    init(_ columns: ColumnsView, _ index: Int) {
        (self.columns, self.index) = (columns, index)
        super.init(frame: .zero)
        line.layer.cornerRadius = 1
        line.isUserInteractionEnabled = false
        addSubview(line)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        pan.delegate = self
        addGestureRecognizer(pan)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        addInteraction(UIPointerInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityIdentifier = "columnGap"
        show()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Faint while writing in the columns, because a finger has no pointer to find it with. Otherwise out of the way.
    func show() {
        line.backgroundColor = isDragged ? columns?.editor?.theme.accent : .separator
        line.alpha = isDragged || isHovered ? 1 : columns?.hasCaret == true ? 0.45 : 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        line.frame = CGRect(x: bounds.midX - 0.5, y: 10, width: isDragged ? 2 : 1, height: max(bounds.height - 20, 0))
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        isDragged = pan.state == .began || pan.state == .changed
        setNeedsLayout()
        columns?.resize(index, by: pan.translation(in: window).x, pan.state)
    }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        let isOver = hover.state == .began || hover.state == .changed
        #if targetEnvironment(macCatalyst)
        if isOver { NSCursor.resizeLeftRight.set() } else if isHovered { NSCursor.arrow.set() }
        #endif
        if isOver != isHovered { isHovered = isOver }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        #if targetEnvironment(macCatalyst)
        return nil
        #else
        let style = UIPointerStyle(shape: .verticalBeam(length: 28), constrainedAxes: [])
        style.accessories = [.arrow(.left), .arrow(.right)]
        return style
        #endif
    }

    /// Up and down is scrolling.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: self)
        return abs(speed.x) > abs(speed.y)
    }

    override func accessibilityIncrement() { columns?.step(index, by: 36) }
    override func accessibilityDecrement() { columns?.step(index, by: -36) }
}
#endif
