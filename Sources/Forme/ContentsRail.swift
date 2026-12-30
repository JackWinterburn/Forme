#if canImport(UIKit)
import FormeModel
import UIKit

/// The headings at the right-hand edge of the window: a faint dash for each, which open into a list to choose from. It's
/// there only when the list fits beside the words, so it never covers them.
final class ContentsRail: UIView, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
    /// From the edge of the window, to stay clear of the scroll bar.
    private static let margin: CGFloat = 16
    /// From the words.
    private static let gap: CGFloat = 14
    private static let narrowest: CGFloat = 160
    private static let widest: CGFloat = 280
    private static let spacing: CGFloat = 12
    private static let dash = CGSize(width: 20, height: 2)

    /// Everything that decides where it goes. Compared with every scroll, so nothing has to say when any of it changes.
    private struct Setting: Equatable {
        var isOn: Bool
        var revision: Int
        var size: CGSize
        var insets: UIEdgeInsets
        var column: ClosedRange<CGFloat>
        var textSize: UIContentSizeCategory
    }

    private weak var text: BlockTextView?
    private var setting: Setting?
    /// The headings with a dash. All of them, unless there are more than there's room for.
    private(set) var dashed: [Int] = []
    private var headings: [BlockHeading] = []
    /// The heading of the section being read.
    private(set) var current: Int?
    private(set) var isOpen = false
    /// Opened with a tap, so nothing else will say when it's finished with.
    private var staysOpen = false
    /// Chosen near the end of a document, where it can't come to the top. It's the one being read until the page is moved.
    private var chosen: (index: Int, offset: CGFloat)?
    private var closing: Task<Void, Never>?

    private let dashes = CAShapeLayer(), mark = CALayer()
    private var closedFrame = CGRect.zero, openFrame = CGRect.zero
    /// Between one dash and the next. Less when there are many.
    private var step = ContentsRail.spacing
    private let panel = UIView()
    private let list = UITableView(frame: .zero, style: .plain)
    /// For the view behind, as a tap anywhere else closes the list.
    let outsideTap = UITapGestureRecognizer()

    init(_ text: BlockTextView) {
        self.text = text
        super.init(frame: .zero)
        isHidden = true
        maximumContentSizeCategory = .accessibilityMedium
        layer.addSublayer(dashes)
        mark.cornerRadius = Self.dash.height / 2
        layer.addSublayer(mark)

        panel.isHidden = true
        panel.layer.cornerRadius = 16
        panel.layer.borderWidth = 1
        panel.clipsToBounds = true
        list.backgroundColor = .clear
        list.separatorStyle = .none
        list.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        list.contentInsetAdjustmentBehavior = .never
        list.register(Cell.self, forCellReuseIdentifier: "heading")
        (list.dataSource, list.delegate) = (self, self)
        list.accessibilityLabel = "Contents"
        panel.addSubview(list)
        addSubview(panel)
        layer.shadowOpacity = 0
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 16)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
        outsideTap.addTarget(self, action: #selector(tappedOutside))
        outsideTap.cancelsTouchesInView = false
        outsideTap.delegate = self

        isAccessibilityElement = true
        accessibilityLabel = "Contents"
        accessibilityHint = "Lists the headings in this document"
        accessibilityTraits = .button
        accessibilityIdentifier = "contentsRail"
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (rail: ContentsRail, _) in rail.colour() }
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func restyle() {
        setting = nil
        colour()
        list.reloadData()
    }

    private func colour() {
        guard let theme = text?.theme else { return }
        panel.backgroundColor = theme.card
        traitCollection.performAsCurrent {
            panel.layer.borderColor = theme.hairline.cgColor
            dashes.fillColor = theme.faint.cgColor
            mark.backgroundColor = theme.accent.cgColor
        }
    }

    // MARK: Placing

    /// With every scroll and every change. Unless something has changed, all it does is look for the section on screen.
    func follow(_ visible: [(info: BlockInfo, fragment: BlockFragment, location: Int)]) {
        guard let text, let editor = text.editor, let space = superview?.bounds.size else { return }
        let inset = text.textContainerInset, left = inset.left
        let now = Setting(isOn: editor.settings.floatingContents ?? editor.floatsContents, revision: text.format.outline.revision, size: space, insets: text.contentInset,
                          column: left...max(left, left + text.textContainer.size.width), textSize: traitCollection.preferredContentSizeCategory)
        if now != setting {
            setting = now
            arrange(now)
        }
        guard !isHidden, !visible.isEmpty else { return }
        let index = section(visible, in: text)
        if index != current { show(current: index) }
    }

    private func arrange(_ setting: Setting) {
        headings = text?.format.outline.headings ?? []
        let right = (superview?.safeAreaInsets.right ?? 0) + Self.margin
        let room = setting.size.width - setting.column.upperBound - Self.gap - right
        let top = setting.insets.top + 12, height = setting.size.height - setting.insets.bottom - 12 - top
        isHidden = !setting.isOn || headings.count < 2 || room < Self.narrowest || height < 120
        guard !isHidden else { return close(animated: false) }

        dashed = Self.thinned(headings, to: Int(height * 0.8 / 6))
        step = min(Self.spacing, height * 0.8 / CGFloat(dashed.count))
        let closed = CGSize(width: 44, height: max(step * CGFloat(dashed.count) + 16, 44))
        closedFrame = CGRect(x: setting.size.width - right + 8 - closed.width, y: (top + (height - closed.height) / 2).rounded(), width: closed.width, height: closed.height)
        let width = min(room, Self.widest), tallest = CGFloat(headings.count) * rowHeight + 12
        let open = CGSize(width: width, height: max(min(tallest, height), min(closed.height, height)))
        openFrame = CGRect(x: setting.size.width - right - width, y: (top + (height - open.height) / 2).rounded(), width: width, height: open.height)

        let path = UIBezierPath(), biggest = headings.topLevel
        for (row, index) in dashed.enumerated() { path.append(UIBezierPath(roundedRect: dashFrame(row, depth: headings[index].level - biggest), cornerRadius: Self.dash.height / 2)) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dashes.path = path.cgPath
        CATransaction.commit()
        list.rowHeight = rowHeight
        list.reloadData()
        place()
        show(current: current.flatMap { $0 < headings.count ? $0 : nil })
    }

    private func dashFrame(_ row: Int, depth: Int) -> CGRect {
        let width = [Self.dash.width, 14, 9, 6][min(depth, 3)], top = (closedFrame.height - step * CGFloat(dashed.count)) / 2
        return CGRect(x: closedFrame.width - 8 - width, y: top + (CGFloat(row) + 0.5) * step - Self.dash.height / 2, width: width, height: Self.dash.height)
    }

    /// The headings to give a dash when there isn't room for them all: without the smallest, and then every so many.
    static func thinned(_ headings: [BlockHeading], to most: Int) -> [Int] {
        let most = max(most, 1)
        var kept = Array(headings.indices)
        while kept.count > most, let smallest = kept.map({ headings[$0].level }).max(), kept.contains(where: { headings[$0].level < smallest }) {
            kept.removeAll { headings[$0].level == smallest }
        }
        let step = (kept.count + most - 1) / most
        return step > 1 ? stride(from: 0, to: kept.count, by: step).map { kept[$0] } : kept
    }

    private func place() {
        frame = isOpen ? openFrame : closedFrame
        panel.frame = CGRect(origin: .zero, size: openFrame.size)
        list.frame = panel.frame
        layer.shadowPath = isOpen ? UIBezierPath(roundedRect: bounds, cornerRadius: 16).cgPath : nil
        layer.shadowOpacity = !isOpen ? 0 : traitCollection.userInterfaceStyle == .dark ? 0.7 : 0.16
        dashes.isHidden = isOpen
        mark.isHidden = isOpen || current == nil
    }

    // MARK: The section on screen

    private func section(_ visible: [(info: BlockInfo, fragment: BlockFragment, location: Int)], in text: BlockTextView) -> Int? {
        let top = text.contentOffset.y + text.contentInset.top, height = text.bounds.height - text.contentInset.top - text.contentInset.bottom
        if let chosen, abs(chosen.offset - text.contentOffset.y) < 1 { return min(chosen.index, headings.count - 1) }
        chosen = nil
        // Just below the top. Towards the end of the document it moves down the page, or the last sections would never have their turn.
        let furthest = text.contentSize.height - height, start = min(60, height / 4)
        let end = furthest > 0 ? min(max(1 - (furthest - top) / min(height, furthest), 0), 1) : 0
        let line = top + start + end * (height - start) - text.textContainerInset.top
        guard let block = visible.last(where: { $0.fragment.layoutFragmentFrame.minY <= line }) ?? visible.first else { return nil }
        return text.format.outline.index(over: block.location)
    }

    private func show(current index: Int?) {
        let old = current
        current = index
        accessibilityValue = index.map { headings[$0].title }
        // The nearest above it, if it has no dash of its own.
        let row = index.flatMap { index in dashed.lastIndex { $0 <= index } }
        mark.isHidden = isOpen || row == nil
        if let row {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mark.frame = dashFrame(row, depth: headings[dashed[row]].level - headings.topLevel)
            CATransaction.commit()
        }
        guard isOpen, old != index else { return }
        for index in [old, index] { if let index, let cell = list.cellForRow(at: IndexPath(row: index, section: 0)) as? Cell { fill(cell, index) } }
    }

    // MARK: Opening

    func open(staying: Bool) {
        closing?.cancel()
        staysOpen = staying || (isOpen && staysOpen)
        guard !isOpen, !isHidden else { return }
        isOpen = true
        isAccessibilityElement = false
        place()
        list.reloadData()
        list.layoutIfNeeded()
        if let current, current < headings.count { list.scrollToRow(at: IndexPath(row: current, section: 0), at: .middle, animated: false) }
        panel.isHidden = false
        panel.alpha = 0
        UIView.animate(withDuration: 0.15, delay: 0, options: .allowUserInteraction) { self.panel.alpha = 1 }
        if staying { UIAccessibility.post(notification: .layoutChanged, argument: list) }
    }

    func close(animated: Bool = true) {
        closing?.cancel()
        guard isOpen else { return }
        (isOpen, staysOpen) = (false, false)
        isAccessibilityElement = true
        panel.isHidden = true
        place()
        show(current: current)
        guard animated else { return }
        for layer in [dashes, mark] {
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.duration) = (0, 0.15)
            layer.add(fade, forKey: "fade")
        }
    }

    /// The page moved. By hand, that means the list is finished with.
    func scrolled() { if isOpen, text?.isDragging == true { close() } }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed: open(staying: false)
        default:
            guard isOpen, !staysOpen else { return }
            closing?.cancel()
            // The pointer may only have slipped off.
            closing = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { self?.close() }
            }
        }
    }

    @objc private func tapped() { open(staying: true) }
    @objc private func tappedOutside() { close() }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === outsideTap { return isOpen && staysOpen && !bounds.contains(recognizer.location(in: self)) }
        return recognizer is UITapGestureRecognizer ? !isOpen : super.gestureRecognizerShouldBegin(recognizer)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { recognizer === outsideTap }

    override func accessibilityActivate() -> Bool {
        open(staying: true)
        return true
    }

    override func accessibilityPerformEscape() -> Bool {
        guard isOpen else { return false }
        close()
        UIAccessibility.post(notification: .layoutChanged, argument: self)
        return true
    }

    // MARK: The list

    private var font: UIFont { (text?.theme ?? BlockTheme()).interfaceFont(15, style: .subheadline, traits: traitCollection) }
    private var rowHeight: CGFloat { max((font.lineHeight + 14).rounded(.up), 44) }

    func tableView(_ list: UITableView, numberOfRowsInSection section: Int) -> Int { headings.count }

    func tableView(_ list: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = list.dequeueReusableCell(withIdentifier: "heading", for: path)
        if let cell = cell as? Cell { fill(cell, path.row) }
        return cell
    }

    private func fill(_ cell: Cell, _ index: Int) {
        guard let theme = text?.theme, headings.indices.contains(index) else { return }
        let heading = headings[index], isCurrent = index == current
        cell.title.text = heading.title
        cell.title.font = isCurrent ? theme.fonts?(.standard, true, font.pointSize, .semibold, false) ?? .systemFont(ofSize: font.pointSize, weight: .semibold) : font
        cell.title.textColor = isCurrent ? theme.accent : heading.level == headings.topLevel ? theme.text : theme.quiet
        cell.depth = heading.level - headings.topLevel
        cell.back.backgroundColor = theme.selected
        cell.accessibilityLabel = heading.title
        cell.accessibilityTraits = isCurrent ? [.button, .selected] : .button
    }

    func tableView(_ list: UITableView, didSelectRowAt path: IndexPath) {
        list.deselectRow(at: path, animated: false)
        choose(path.row)
    }

    func choose(_ index: Int) {
        guard let text, headings.indices.contains(index) else { return }
        if staysOpen { close() }
        text.reveal(headings[index].id)
        chosen = (index, text.contentOffset.y)
        show(current: index)
    }

    private final class Cell: UITableViewCell {
        let title = UILabel(), back = UIView()
        var depth = 0 { didSet { setNeedsLayout() } }
        private var isHovered = false { didSet { light() } }

        override init(style: CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            backgroundColor = .clear
            selectionStyle = .none
            back.layer.cornerRadius = 10
            back.isHidden = true
            contentView.addSubview(back)
            contentView.addSubview(title)
            isAccessibilityElement = true
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        override func prepareForReuse() {
            super.prepareForReuse()
            isHovered = false
        }

        override func setHighlighted(_ highlighted: Bool, animated: Bool) {
            super.setHighlighted(highlighted, animated: animated)
            light()
        }

        private func light() { back.isHidden = !isHighlighted && !isHovered }

        @objc private func hovered(_ hover: UIHoverGestureRecognizer) { isHovered = hover.state == .began || hover.state == .changed }

        override func layoutSubviews() {
            super.layoutSubviews()
            back.frame = contentView.bounds.insetBy(dx: 6, dy: 0)
            let left = 14 + min(CGFloat(depth) * 14, contentView.bounds.width / 3)
            title.frame = CGRect(x: left, y: 0, width: contentView.bounds.width - left - 14, height: contentView.bounds.height)
        }
    }
}
#endif
