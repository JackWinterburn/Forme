#if canImport(UIKit)
import UIKit

/// The list of blocks that opens at the caret and narrows as you type.
final class SlashMenu: UIView {
    static let rowHeight: CGFloat = 40
    static let width: CGFloat = 260

    /// Opened by typing "/", so there's a slash to take away again.
    let wasTyped: Bool
    private let onPick: (BlockCommand) -> Void
    private let theme: BlockTheme
    private let everything: [BlockCommand]
    private(set) var shown: [BlockCommand]
    private var chosen = 0
    private let scroll = UIScrollView()
    private var rows: [Row] = []
    /// The height there is room for.
    var tallest: CGFloat = 320 { didSet { setNeedsLayout() } }

    var fittingHeight: CGFloat { min(CGFloat(shown.count) * Self.rowHeight + 12, tallest) }

    init(wasTyped: Bool, theme: BlockTheme, canAddImages: Bool, isPart: Bool = false, inserts: [BlockInsert], onPick: @escaping (BlockCommand) -> Void) {
        self.wasTyped = wasTyped
        self.theme = theme
        self.onPick = onPick
        everything = BlockCommand.insertable.filter { ($0 != .addImage || canAddImages) && !(isPart && $0.makesContainer) } + inserts.map(BlockCommand.insert)
        shown = everything
        super.init(frame: .zero)
        let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        backdrop.layer.cornerRadius = 12
        backdrop.clipsToBounds = true
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(backdrop)
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        backdrop.contentView.addSubview(scroll)
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 5)
        accessibilityIdentifier = "slashMenu"
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// False when nothing matches, and the slash was meant as a slash.
    func filter(_ typed: String) -> Bool {
        let typed = typed.lowercased()
        let next = typed.isEmpty ? everything : everything.filter { command in
            command.title.lowercased().contains(typed) || command.aliases.contains { $0.hasPrefix(typed) }
        }
        let shown = Self.colors(typed, among: next)
        guard !shown.isEmpty, !typed.hasPrefix(" ") else { return false }
        if shown != self.shown {
            self.shown = shown
            chosen = 0
            rebuild()
            (superview as? BlockOverlay)?.setNeedsLayout()
        }
        return true
    }

    /// Adds the colours that are being typed. They come first unless what's typed is the start of something else's name, as
    /// "red" isn't, though it's in "Numbered".
    private static func colors(_ typed: String, among others: [BlockCommand]) -> [BlockCommand] {
        let colors = typed.count < 2 ? [] : BlockCommand.colors.filter { command in
            guard case .blockColor(let choice) = command else { return false }
            let names = [choice.title.lowercased(), choice.title.lowercased().replacing("grey", with: "gray").replacing("colour", with: "color")]
            let groups = choice.isBackground ? ["background"] : ["colour", "color"]
            return names.contains { $0.hasPrefix(typed) } || (typed.count > 3 && groups.contains { $0.hasPrefix(typed) })
        }
        let isNamed = others.contains { command in command.title.lowercased().split(separator: " ").contains { $0.hasPrefix(typed) } || command.aliases.contains { $0.hasPrefix(typed) } }
        return isNamed ? others + colors : colors + others
    }

    func step(_ step: Int) {
        chosen = (chosen + step + shown.count) % shown.count
        highlight()
        scroll.scrollRectToVisible(rows[chosen].frame, animated: false)
    }

    func pick() { onPick(shown[chosen]) }

    private func rebuild() {
        rows.forEach { $0.removeFromSuperview() }
        rows = shown.enumerated().map { index, command in
            let row = Row(command, theme)
            row.addAction(UIAction { [weak self] _ in self?.onPick(command) }, for: .touchUpInside)
            row.onHover = { [weak self] in
                self?.chosen = index
                self?.highlight()
            }
            scroll.addSubview(row)
            return row
        }
        highlight()
        setNeedsLayout()
    }

    private func highlight() { for (index, row) in rows.enumerated() { row.isChosen = index == chosen } }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        for (index, row) in rows.enumerated() { row.frame = CGRect(x: 6, y: CGFloat(index) * Self.rowHeight, width: bounds.width - 12, height: Self.rowHeight) }
        scroll.contentSize = CGSize(width: bounds.width, height: CGFloat(rows.count) * Self.rowHeight)
    }

    private final class Row: UIControl {
        var onHover: (() -> Void)?
        var isChosen = false { didSet { backgroundColor = isChosen ? .tertiarySystemFill : .clear } }
        private let icon = UIImageView(), title = UILabel(), key = UILabel()

        init(_ command: BlockCommand, _ theme: BlockTheme) {
            super.init(frame: .zero)
            layer.cornerRadius = 8
            icon.image = command.image
            icon.tintColor = theme.quiet
            icon.contentMode = .center
            title.text = command.title
            title.font = .systemFont(ofSize: 15)
            key.text = command.typed
            key.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            key.textColor = theme.faint
            key.textAlignment = .right
            [icon, title, key].forEach(addSubview)
            isAccessibilityElement = true
            accessibilityLabel = command.title
            accessibilityTraits = .button
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        @objc private func hovered(_ hover: UIHoverGestureRecognizer) { if hover.state == .began { onHover?() } }

        override func layoutSubviews() {
            super.layoutSubviews()
            icon.frame = CGRect(x: 6, y: 0, width: 28, height: bounds.height)
            title.frame = CGRect(x: 44, y: 0, width: bounds.width - 100, height: bounds.height)
            key.frame = CGRect(x: bounds.width - 60, y: 0, width: 50, height: bounds.height)
        }
    }
}
#endif
