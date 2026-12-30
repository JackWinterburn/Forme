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

    init(_ theme: BlockTheme) {
        super.init(frame: CGRect(x: 0, y: 0, width: 28, height: 32))
        let dots = UIImageView(image: theme.image("circle.grid.2x2.fill", size: 15, UIImage.SymbolConfiguration(pointSize: 11)))
        dots.tintColor = theme.faint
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

    /// Room for a finger. It reaches into the margin rather than over the words.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -6, left: -12, bottom: -6, right: -4)).contains(point)
    }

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
    let overlay = BlockOverlay()
    let handle: BlockHandle
    let dropLine = UIView()
    var hovered: UUID?
    private var handled: UUID?
    /// Room kept for bars and the top of the screen. The bottom's own is added here, as it goes when the keyboard comes up.
    var insets = UIEdgeInsets.zero { didSet { if insets != oldValue { inset() } } }
    private weak var menu: PickMenu?
    private var menuAnchor = CGRect.zero
    /// The text the menu was opened in.
    private weak var menuText: BlockTextView?
    var drag: BlockDrag?
    var autoscroll: CADisplayLink?
    /// The tab a drag has stopped over, which opens after a moment.
    var hoveredTab: (part: String, work: DispatchWorkItem)?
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
        handle = BlockHandle(text.theme)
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

    func layoutOverlay() {
        placeHandle()
        rail.follow(text.onScreen)
        if drag != nil { updateDrag() }
    }

    /// The text and the parts of containers that are on screen.
    var texts: [BlockTextView] { [text] + text.partTexts.filter { $0.container?.isHidden == false } }

    /// Where a block is on screen, if it is.
    func shown(_ id: UUID) -> (text: BlockTextView, block: BlockFragment, info: BlockInfo)? {
        for text in texts { if let block = text.onScreen.first(where: { $0.info.id == id }) { return (text, block.fragment, block.info) } }
        return nil
    }

    func frame(of fragment: BlockFragment, in text: BlockTextView) -> CGRect { text.convert(text.frame(of: fragment), to: overlay) }

    func scrolled() {
        placeMenu()
        placeHandle()
        rail.scrolled()
    }

    /// Beside the block under the pointer, or else the one with the caret.
    func placeHandle() {
        // Pressing the mouse ends hovering, and the handle mustn't leave from under it.
        guard drag == nil, !handle.isPressed else { return }
        let writing = text.editor?.text ?? text
        let id = hovered ?? (writing.isFirstResponder ? writing.info(at: writing.selectedRange.location).id : nil)
        handled = id
        guard let id, let (text, block, info) = shown(id) else { return handle.isHidden = true }
        let frame = frame(of: block, in: text)
        let line = info.kind.isText ? block.writtenLines.first?.typographicBounds.height ?? 24 : min(frame.height, 32)
        handle.isHidden = false
        let left = text.convert(CGPoint(x: text.textContainerInset.left + CGFloat(info.indent) * BlockTheme.indentStep, y: 0), to: overlay).x
        handle.center = CGPoint(x: max(left - 18, 16), y: frame.minY + line / 2)
        menuButton.frame = handle.frame
    }

    @objc private func moved(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed:
            let point = hover.location(in: overlay)
            text.header.pointer(at: hover.location(in: text))
            if !handle.isHidden, handle.frame.insetBy(dx: -6, dy: -4).contains(point) { return }
            hovered = block(at: point)
        default:
            hovered = nil
            text.header.pointer(at: nil)
        }
        placeHandle()
    }

    private func block(at point: CGPoint) -> UUID? {
        guard let block = nearest(point.y, in: text) else { return nil }
        guard let parts = text.embedViews[block.info.id]?.view as? PartsView, !parts.isHidden else { return block.info.id }
        // The margin belongs to the first of them. Between two is where they're resized.
        let inner = parts.convert(point, from: overlay)
        let part = parts.shownTexts.first { $0.frame.insetBy(dx: 0, dy: -8).contains(CGPoint(x: max(inner.x, 0), y: inner.y)) }
        return part.flatMap { nearest(point.y, in: $0)?.info.id } ?? (parts.isEdge(inner) ? block.info.id : nil)
    }

    private func nearest(_ y: CGFloat, in text: BlockTextView) -> (info: BlockInfo, fragment: BlockFragment, location: Int)? {
        text.onScreen.map { ($0, abs(distance($0.fragment, y, in: text))) }.min { $0.1 < $1.1 }.flatMap { $0.1 < 12 ? $0.0 : nil }
    }

    /// How far a point is above or below a block. Nothing within it.
    private func distance(_ fragment: BlockFragment, _ y: CGFloat, in text: BlockTextView) -> CGFloat {
        let frame = frame(of: fragment, in: text)
        return y < frame.minY ? y - frame.minY : y > frame.maxY ? y - frame.maxY : 0
    }

    /// The blocks the handle acts on, and the text they're in: all of those selected if it's beside one of them.
    var handledBlocks: (text: BlockTextView, range: NSRange)? {
        guard let handled, let text = shown(handled)?.text, let range = text.range(of: handled) else { return nil }
        let selected = text.paragraphs(touching: text.editable(text.selectedRange))
        return (text, text.family(of: text.selectedRange.length > 0 && NSIntersectionRange(range, selected).length > 0 ? selected : range))
    }

    @objc private func openOptions() {
        guard let handled, let (text, whole) = handledBlocks, let range = text.range(of: handled) else { return }
        // Choosing something acts on the selection, so put it here first.
        if text.editor?.text !== text { if text.editor?.text.isFirstResponder == true { _ = text.becomeFirstResponder() } else { text.takeFocus() } }
        if NSIntersectionRange(whole, text.selectedRange).length == 0, !NSLocationInRange(text.selectedRange.location, range) {
            text.selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
        }
        menuButton.menu = options(handled, whole, in: text)
        menuButton.performPrimaryAction()
    }

    /// - Parameter whole: All the blocks they'd act on, in the text that has them.
    func options(_ handled: UUID, _ whole: NSRange, in text: BlockTextView) -> UIMenu {
        let range = text.range(of: handled) ?? whole
        func action(_ command: BlockCommand, _ attributes: UIMenuElement.Attributes = []) -> UIAction {
            var on = false
            if case .turnInto(let kind) = command { on = text.editor?.state.kind == kind }
            return UIAction(title: command.title, image: command.icon(in: text.theme), attributes: attributes, state: on ? .on : .off) { [weak text] _ in
                text?.run(command)
            }
        }
        let info = text.info(at: range.location), isText = info.kind.isText
        let isToggle = info.kind == .toggle, isFolded = text.folded.contains(handled)
        let fold = isToggle || text.hasSection(info, at: range.location) ? [UIMenu(options: .displayInline, children: [
            UIAction(title: (isFolded ? "Unfold " : "Fold ") + (isToggle ? "toggle" : "section"), image: BlockCommand.fold.icon(in: text.theme)) { [weak text] _ in text?.toggleFold(handled) },
        ])] : []
        let kinds = UIMenu(title: "Turn into", image: text.theme.image("arrow.triangle.2.circlepath"), children: BlockCommand.kinds.map { action(.turnInto($0)) })
        let own = (text.embedViews[handled]?.view as? EmbedOptions)?.options ?? []
        let callout = info.kind == .callout ? [UIAction(title: "Icon and colour…", image: text.theme.image("lightbulb")) { [weak text] _ in text?.chooseIcon(handled) }] : []
        let code: [UIMenuElement] = info.kind != .code ? [] : [text.languageMenu(handled, info.props["language"]?.string),
                                              UIAction(title: "Copy code", image: text.theme.image("doc.on.doc")) { [weak text] _ in text?.copyCode(handled) }]
        let date = text.dateToChange(in: range).map { index in [UIAction(title: "Change date…", image: text.theme.image("calendar")) { [weak text] _ in text?.chooseDate(at: index) }] } ?? []
        var children: [UIMenuElement] = isText ? [kinds] : []
        children.append(text.colorMenu())
        children += callout
        children += code
        children += date
        children += fold
        children += text.linkOptions(handled)
        children += own + text.appActions(whole)
        children.append(UIMenu(options: .displayInline, children: [action(.addBlock), action(.duplicate), action(.moveUp), action(.moveDown)]))
        children.append(UIMenu(options: .displayInline, children: columns(for: text, whole)))
        children.append(UIMenu(options: .displayInline, children: [action(.delete, .destructive)]))
        return UIMenu(children: children)
    }

    /// What there is about the container a block is in, in its options.
    private func columns(for text: BlockTextView, _ range: NSRange) -> [UIMenuElement] {
        func action(_ command: BlockCommand, _ attributes: UIMenuElement.Attributes = []) -> UIAction {
            UIAction(title: command.title, image: command.icon(in: text.theme), attributes: attributes) { [weak text] _ in text?.run(command) }
        }
        if let container = text.container, container.block.kind == .tabs, let part = container.part(of: text) {
            return [UIMenu(title: "Tabs", image: BlockCommand.tabs.icon(in: text.theme), children: text.tabMenu(container.block.id, part, inTab: true))]
        }
        if let container = text.container, container.block.kind == .synced {
            return [UIMenu(title: "Synced block", image: BlockCommand.synced.icon(in: text.theme), children: text.syncedMenu(container.block.id, inside: true))]
        }
        guard text.container?.block.kind == .columns else { return (text.canSync(range) ? [action(.sync)] : []) + (text.canPutBeside(range) ? [action(.putBeside)] : []) }
        return [UIMenu(title: "Columns", image: BlockCommand.columns(2).icon(in: text.theme), children: [[ColumnCommand.moveLeft, .moveRight, .moveOut], [.add, .even, .duplicate], [.takeApart, .delete]].map { group in
            UIMenu(options: .displayInline, children: group.map { action(.column($0), text.canRun($0) ? $0 == .delete ? .destructive : [] : .disabled) })
        })]
    }

    // MARK: Slash menu

    func show(_ menu: PickMenu, beside caret: CGRect, in text: BlockTextView) {
        self.menu?.removeFromSuperview()
        self.menu = menu
        (menuAnchor, menuText) = (caret, text)
        overlay.addSubview(menu)
        placeMenu()
    }

    /// Below the caret if there's room, otherwise above.
    private func placeMenu() {
        guard let menu, menu.superview === overlay else { return }
        let caret = (menuText ?? text).convert(menuAnchor, to: overlay)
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
