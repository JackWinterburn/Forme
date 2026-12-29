#if canImport(UIKit)
import FormeModel
import UIKit

/// Lies over the text without getting in its way: only what's in it takes touches.
final class BlockOverlay: UIView {
    var onLayout: (() -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// The dots beside a block. Not a button: on a Mac those are the system's own, which keep the mouse to themselves from
/// the moment it's pressed, so nothing could be dragged by one.
final class BlockHandle: UIView, UIPointerInteractionDelegate {
    var onPress: (() -> Void)?
    /// From the moment a finger or the mouse is down, until it's up or has become a drag.
    private(set) var isPressed = false

    init(_ color: UIColor) {
        super.init(frame: CGRect(x: 0, y: 0, width: 28, height: 32))
        let dots = UIImageView(image: UIImage(systemName: "circle.grid.2x2.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11)))
        dots.tintColor = color
        dots.contentMode = .center
        dots.frame = bounds
        dots.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(dots)
        addInteraction(UIPointerInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Block options"
        accessibilityHint = "Drag to move the block"
        accessibilityIdentifier = "blockHandle"
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func accessibilityActivate() -> Bool {
        onPress?()
        return true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { isPressed = true }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { isPressed = false }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { isPressed = false }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .highlight(UITargetedPreview(view: self)))
    }
}

/// The text, with the handle for moving blocks and the slash menu over it.
final class BlockEditorHost: UIView {
    let text: BlockTextView
    private let overlay = BlockOverlay()
    let handle: BlockHandle
    private let dropLine = UIView()
    private var visible: [(info: BlockInfo, fragment: BlockFragment, location: Int)] = []
    private var hovered: UUID?
    private var handled: UUID?
    /// Room kept for bars and the top of the screen. The bottom's own is added here, as it goes when the keyboard comes up.
    var insets = UIEdgeInsets.zero { didSet { if insets != oldValue { inset() } } }
    private weak var menu: PickMenu?
    private var menuAnchor = CGRect.zero
    private var drag: (range: NSRange, target: Int?, ghost: UIView, offset: CGFloat)?
    private var autoscroll: CADisplayLink?
    let rail: ContentsRail

    private func inset() {
        var all = insets
        all.bottom += safeAreaInsets.bottom
        guard text.contentInset != all else { return }
        text.contentInset = all
        text.verticalScrollIndicatorInsets = all
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        inset()
    }

    init(_ text: BlockTextView) {
        self.text = text
        handle = BlockHandle(text.theme.faint)
        rail = ContentsRail(text)
        super.init(frame: .zero)
        backgroundColor = text.theme.background
        text.removeFromSuperview()
        text.host = self
        for view in [text, overlay] as [UIView] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
        overlay.onLayout = { [weak self] in self?.placeMenu() }

        overlay.addSubview(rail)
        addGestureRecognizer(rail.outsideTap)

        handle.isHidden = true
        handle.onPress = { [weak self] in self?.openOptions() }
        overlay.addSubview(handle)
        handle.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openOptions)))
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.isUserInteractionEnabled = false
        overlay.insertSubview(menuButton, belowSubview: handle)

        dropLine.backgroundColor = text.theme.accent
        dropLine.layer.cornerRadius = 1.5
        dropLine.isHidden = true
        overlay.addSubview(dropLine)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(moved)))
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func restyle() {
        backgroundColor = text.theme.background
        dropLine.backgroundColor = text.theme.accent
        rail.restyle()
    }

    // MARK: Handle

    /// Opens the options. Kept apart from the handle, which has to tell a tap from a drag.
    private let menuButton = UIButton(type: .custom)

    func layoutOverlay(_ visible: [(info: BlockInfo, fragment: BlockFragment, location: Int)]) {
        self.visible = visible
        placeHandle()
        rail.follow(visible)
        if drag != nil { updateDrag() }
    }

    func scrolled() {
        placeMenu()
        placeHandle()
        rail.scrolled()
    }

    /// Beside the block under the pointer, or else the one with the caret.
    private func placeHandle() {
        // Pressing the mouse ends hovering, and the handle mustn't leave from under it.
        guard drag == nil, !handle.isPressed else { return }
        let id = hovered ?? (text.isFirstResponder ? text.info(at: text.selectedRange.location).id : nil)
        handled = id
        guard let block = visible.first(where: { $0.info.id == id }) else { return handle.isHidden = true }
        let frame = text.convert(text.frame(of: block.fragment), to: overlay)
        let line = block.info.kind.isText ? block.fragment.writtenLines.first?.typographicBounds.height ?? 24 : min(frame.height, 32)
        handle.isHidden = false
        let left = text.textContainerInset.left + CGFloat(block.info.indent) * BlockTheme.indentStep
        handle.center = CGPoint(x: max(left - 18, 16), y: frame.minY + line / 2)
        menuButton.frame = handle.frame
    }

    @objc private func moved(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed:
            let point = hover.location(in: overlay)
            if !handle.isHidden, handle.frame.insetBy(dx: -6, dy: -4).contains(point) { return }
            hovered = block(at: point)?.info.id
        default: hovered = nil
        }
        placeHandle()
    }

    private func block(at point: CGPoint) -> (info: BlockInfo, fragment: BlockFragment, location: Int)? {
        visible.min { abs(distance($0.fragment, point.y)) < abs(distance($1.fragment, point.y)) }.flatMap { abs(distance($0.fragment, point.y)) < 12 ? $0 : nil }
    }

    /// How far a point is above or below a block. Nothing within it.
    private func distance(_ fragment: BlockFragment, _ y: CGFloat) -> CGFloat {
        let frame = text.convert(text.frame(of: fragment), to: overlay)
        return y < frame.minY ? y - frame.minY : y > frame.maxY ? y - frame.maxY : 0
    }

    /// The blocks the handle acts on: all of those selected if it's beside one of them.
    private var handledRange: NSRange? {
        guard let handled, let range = text.range(of: handled) else { return nil }
        let selected = text.paragraphs(touching: text.editable(text.selectedRange))
        return text.family(of: text.selectedRange.length > 0 && NSIntersectionRange(range, selected).length > 0 ? selected : range)
    }

    @objc private func openOptions() {
        guard let handled, let range = text.range(of: handled) else { return }
        // Choosing something acts on the selection, so put it here first.
        if let whole = handledRange, NSIntersectionRange(whole, text.selectedRange).length == 0, !NSLocationInRange(text.selectedRange.location, range) {
            text.selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
        }
        menuButton.menu = options(handled, range)
        menuButton.performPrimaryAction()
    }

    func options(_ handled: UUID, _ range: NSRange) -> UIMenu {
        func action(_ command: BlockCommand, _ attributes: UIMenuElement.Attributes = []) -> UIAction {
            var on = false
            if case .turnInto(let kind) = command { on = text.editor?.state.kind == kind }
            return UIAction(title: command.title, image: command.image, attributes: attributes, state: on ? .on : .off) { [weak self] _ in
                self?.text.run(command)
            }
        }
        let info = text.info(at: range.location), isText = info.kind.isText
        let isToggle = info.kind == .toggle, isFolded = text.folded.contains(handled)
        let fold = isToggle || text.hasSection(info, at: range.location) ? [UIMenu(options: .displayInline, children: [
            UIAction(title: (isFolded ? "Unfold " : "Fold ") + (isToggle ? "toggle" : "section"), image: BlockCommand.fold.image) { [weak self] _ in self?.text.toggleFold(handled) },
        ])] : []
        let kinds = UIMenu(title: "Turn into", image: UIImage(systemName: "arrow.triangle.2.circlepath"), children: BlockCommand.kinds.map { action(.turnInto($0)) })
        let callout = info.kind == .callout ? [UIAction(title: "Icon and colour…", image: UIImage(systemName: "lightbulb")) { [weak self] _ in self?.text.chooseIcon(handled) }] : []
        let code: [UIMenuElement] = info.kind != .code ? [] : [text.languageMenu(handled, info.props["language"]?.string),
                                              UIAction(title: "Copy code", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in self?.text.copyCode(handled) }]
        let date = text.dateToChange(in: range).map { index in [UIAction(title: "Change date…", image: UIImage(systemName: "calendar")) { [weak self] _ in self?.text.chooseDate(at: index) }] } ?? []
        var own: [UIMenuElement] = isText ? [kinds] : []
        own.append(text.colorMenu())
        own += callout
        own += code
        own += date
        own += fold
        return UIMenu(children: own + text.appActions(handledRange ?? range) + [
            UIMenu(options: .displayInline, children: [action(.addBlock), action(.duplicate), action(.moveUp), action(.moveDown)]),
            UIMenu(options: .displayInline, children: [action(.delete, .destructive)]),
        ])
    }

    // MARK: Dragging

    @objc func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            guard let range = handledRange else { return }
            text.closeSlash()
            let ghost = snapshot(range)
            let y = pan.location(in: overlay).y
            overlay.addSubview(ghost)
            drag = (range, nil, ghost, ghost.frame.minY - y)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let link = CADisplayLink(target: self, selector: #selector(scrollWhileDragging))
            link.add(to: .main, forMode: .common)
            autoscroll = link
            updateDrag(pan.location(in: overlay).y)
        case .changed: updateDrag(pan.location(in: overlay).y)
        case .ended, .cancelled, .failed:
            autoscroll?.invalidate()
            autoscroll = nil
            guard let drag else { return }
            self.drag = nil
            dropLine.isHidden = true
            UIView.animate(withDuration: 0.15) { drag.ghost.alpha = 0 } completion: { _ in drag.ghost.removeFromSuperview() }
            if pan.state == .ended, let target = drag.target { text.drop(drag.range, at: target) }
            hovered = nil
            placeHandle()
        default: break
        }
    }

    private var dragY: CGFloat = 0

    private func updateDrag(_ y: CGFloat? = nil) {
        guard var drag, !visible.isEmpty else { return }
        if let y { dragY = y }
        drag.ghost.frame.origin.y = dragY + drag.offset
        handle.center.y = dragY
        // Between the two blocks nearest the finger.
        let after = visible.last { text.convert(text.frame(of: $0.fragment), to: overlay).midY < dragY }
        let line: CGFloat
        if let after {
            drag.target = NSMaxRange(text.unit(at: after.location))
            line = text.convert(text.frame(of: after.fragment), to: overlay).maxY + 4
        } else {
            drag.target = visible[0].location
            line = text.convert(text.frame(of: visible[0].fragment), to: overlay).minY - 6
        }
        // Dropping a block on itself does nothing, so don't offer to.
        let isHome = drag.target.map { $0 >= drag.range.location && $0 <= NSMaxRange(drag.range) } ?? true
        dropLine.isHidden = isHome
        dropLine.frame = CGRect(x: text.textContainerInset.left, y: line, width: text.textContainer.size.width, height: 3)
        self.drag = drag
    }

    @objc private func scrollWhileDragging() {
        let edge: CGFloat = 70, top = text.contentInset.top, bottom = bounds.height - text.contentInset.bottom
        let speed = dragY < top + edge ? (dragY - top - edge) / 6 : dragY > bottom - edge ? (dragY - bottom + edge) / 6 : 0
        guard speed != 0 else { return }
        let lowest = max(text.contentSize.height + text.adjustedContentInset.bottom - text.bounds.height, -text.adjustedContentInset.top)
        text.contentOffset.y = min(max(text.contentOffset.y + speed, -text.adjustedContentInset.top), lowest)
        updateDrag()
    }

    private func snapshot(_ range: NSRange) -> UIView {
        let frames = visible.filter { NSLocationInRange($0.location, range) }.map { text.convert(text.frame(of: $0.fragment), to: overlay) }
        var frame = frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }.insetBy(dx: 0, dy: -4)
        frame.origin.x = text.textContainerInset.left
        frame.size.width = text.textContainer.size.width
        frame.size.height = min(frame.height, 240)
        let picture = overlay.superview?.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) ?? UIView()
        picture.frame = frame
        picture.alpha = 0.75
        picture.layer.shadowOpacity = 0.2
        picture.layer.shadowRadius = 8
        picture.isUserInteractionEnabled = false
        return picture
    }

    // MARK: Slash menu

    func show(_ menu: PickMenu, beside caret: CGRect) {
        self.menu?.removeFromSuperview()
        self.menu = menu
        menuAnchor = caret
        overlay.addSubview(menu)
        placeMenu()
    }

    /// Below the caret if there's room, otherwise above.
    private func placeMenu() {
        guard let menu, menu.superview === overlay else { return }
        let caret = text.convert(menuAnchor, to: overlay)
        let top = text.contentInset.top + 8, bottom = bounds.height - text.contentInset.bottom - 8
        let below = bottom - caret.maxY - 6, above = caret.minY - 6 - top
        let goesBelow = below >= min(CGFloat(menu.items.count) * PickMenu.rowHeight + 12, 220) || below >= above
        menu.tallest = min(max(goesBelow ? below : above, 90), 380)
        let height = menu.fittingHeight
        let x = min(max(caret.minX - 12, 8), bounds.width - PickMenu.width - 8)
        menu.frame = CGRect(x: x, y: goesBelow ? caret.maxY + 6 : caret.minY - 6 - height, width: PickMenu.width, height: height)
    }
}
#endif
