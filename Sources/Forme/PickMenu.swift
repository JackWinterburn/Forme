#if canImport(UIKit)
import FormeModel
import UIKit

/// A list that opens at the caret and narrows as you type: the slash menu, dates and emoji. What's in it is up to each.
class PickMenu: UIView {
    static let rowHeight: CGFloat = 44
    static let width: CGFloat = 260

    struct Item {
        var title: String
        /// On the right: what to type for it, or what it comes to.
        var detail: String?
        var isTyped = false
        var image: UIImage?
        /// Instead of a picture.
        var emoji: String?
    }

    /// What was typed to open it, which is taken away again with the rest. Empty when a button did.
    let trigger: String
    let theme: BlockTheme
    private(set) var items: [Item] = []
    private(set) var chosen = 0
    private let card = UIView()
    private let scroll = UIScrollView()
    private var rows: [Row] = []
    /// The height there is room for.
    var tallest: CGFloat = 320 { didSet { setNeedsLayout() } }

    var wasTyped: Bool { !trigger.isEmpty }
    /// It can be waiting for enough to be typed, with nothing to show and no say in what the keys do.
    var isOffering: Bool { !items.isEmpty }
    var fittingHeight: CGFloat { min(CGFloat(items.count) * Self.rowHeight + 12, tallest) }

    init(trigger: String, theme: BlockTheme, name: String) {
        (self.trigger, self.theme) = (trigger, theme)
        super.init(frame: .zero)
        card.backgroundColor = theme.card
        card.layer.cornerRadius = 16
        card.layer.borderWidth = 1
        card.clipsToBounds = true
        card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(card)
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        card.addSubview(scroll)
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 16)
        accessibilityIdentifier = name
        isHidden = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (menu: PickMenu, _) in menu.colour() }
        colour()
    }

    /// Layers don't follow light and dark by themselves.
    private func colour() {
        traitCollection.performAsCurrent { card.layer.borderColor = theme.hairline.cgColor }
        layer.shadowOpacity = traitCollection.userInterfaceStyle == .dark ? 0.7 : 0.16
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Narrows to what's been typed since it opened. False to close, when that can't be meant for it.
    func filter(_ typed: String) -> Bool { false }
    /// Someone chose one.
    func picked(_ index: Int) {}

    final func offer(_ items: [Item]) {
        self.items = items
        chosen = 0
        isHidden = items.isEmpty
        rows.forEach { $0.removeFromSuperview() }
        rows = items.enumerated().map { index, item in
            let row = Row(item, theme)
            row.addAction(UIAction { [weak self] _ in self?.picked(index) }, for: .touchUpInside)
            row.onHover = { [weak self] in
                self?.chosen = index
                self?.highlight()
            }
            scroll.addSubview(row)
            return row
        }
        scroll.contentOffset.y = -scroll.contentInset.top
        highlight()
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    final func step(_ step: Int) {
        guard isOffering else { return }
        chosen = (chosen + step + items.count) % items.count
        highlight()
        scroll.scrollRectToVisible(rows[chosen].frame, animated: false)
    }

    final func pick() { if isOffering { picked(chosen) } }

    private func highlight() { for (index, row) in rows.enumerated() { row.isChosen = index == chosen } }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 16).cgPath
        for (index, row) in rows.enumerated() { row.frame = CGRect(x: 6, y: CGFloat(index) * Self.rowHeight, width: bounds.width - 12, height: Self.rowHeight) }
        scroll.contentSize = CGSize(width: bounds.width, height: CGFloat(rows.count) * Self.rowHeight)
    }

    private final class Row: UIControl {
        var onHover: (() -> Void)?
        var isChosen = false { didSet { backgroundColor = isChosen ? chosenFill : .clear } }
        private let chosenFill: UIColor
        private let icon = UIImageView(), emoji = UILabel(), title = UILabel(), detail = UILabel()

        init(_ item: Item, _ theme: BlockTheme) {
            chosenFill = theme.selected
            super.init(frame: .zero)
            layer.cornerRadius = 10
            icon.image = item.image
            icon.tintColor = theme.quiet
            icon.contentMode = .center
            emoji.text = item.emoji
            emoji.font = .systemFont(ofSize: 20)
            emoji.textAlignment = .center
            title.text = item.title
            title.font = theme.interfaceFont(15)
            title.textColor = theme.text
            detail.text = item.detail
            detail.font = theme.interfaceFont(12, isMono: item.isTyped)
            detail.textColor = item.isTyped ? theme.faint : theme.quiet
            detail.textAlignment = .right
            detail.adjustsFontSizeToFitWidth = true
            detail.minimumScaleFactor = 0.8
            [icon, emoji, title, detail].forEach(addSubview)
            isAccessibilityElement = true
            accessibilityLabel = item.title
            if !item.isTyped { accessibilityValue = item.detail }
            accessibilityTraits = .button
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        @objc private func hovered(_ hover: UIHoverGestureRecognizer) { if hover.state == .began { onHover?() } }

        override func layoutSubviews() {
            super.layoutSubviews()
            icon.frame = CGRect(x: 6, y: 0, width: 28, height: bounds.height)
            emoji.frame = icon.frame
            let room = bounds.width - 54, wanted = min(title.intrinsicContentSize.width.rounded(.up), room), right = detail.text == nil ? 0 : min(detail.intrinsicContentSize.width.rounded(.up), max(room - wanted - 8, 50))
            detail.frame = CGRect(x: bounds.width - 10 - right, y: 0, width: right, height: bounds.height)
            title.frame = CGRect(x: 44, y: 0, width: right > 0 ? room - right - 8 : room, height: bounds.height)
        }
    }
}

/// Dates to put in, by what they're called.
final class DateMenu: PickMenu {
    enum Choice { case date(DateStamp), calendar }
    private let reader = DateReader()
    private(set) var shown: [Choice] = []
    private let onPick: (Choice) -> Void

    init(trigger: String, theme: BlockTheme, onPick: @escaping (Choice) -> Void) {
        self.onPick = onPick
        super.init(trigger: trigger, theme: theme, name: "dateMenu")
        _ = filter("")
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// It stays while nothing matches, as "2027-" is on its way to being a date.
    override func filter(_ typed: String) -> Bool {
        guard !typed.hasPrefix(" "), typed.count < 24 else { return false }
        let found = reader.suggestions(for: typed)
        shown = found.map { .date($0.stamp) }
        var items = found.map { Item(title: $0.title, detail: $0.detail, image: theme.image($0.stamp.minutes == nil ? "calendar" : "clock")) }
        if typed.isEmpty {
            shown.append(.calendar)
            items.append(Item(title: "Pick a date…", image: theme.image("calendar.badge.plus")))
        }
        offer(items)
        return true
    }

    override func picked(_ index: Int) { onPick(shown[index]) }
}

/// Emoji by name.
final class EmojiMenu: PickMenu {
    private(set) var shown: [EmojiMatch] = []
    private var typed = ""
    private let onPick: (EmojiMatch) -> Void

    init(trigger: String, theme: BlockTheme, onPick: @escaping (EmojiMatch) -> Void) {
        self.onPick = onPick
        super.init(trigger: trigger, theme: theme, name: "emojiMenu")
        _ = filter("")
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// After a colon it takes two letters, and a space or a mark means that the colon was only a colon.
    override func filter(_ typed: String) -> Bool {
        if wasTyped, !typed.allSatisfy({ $0.isLetter || $0.isNumber || "_-+".contains($0) }) { return false }
        guard typed.count < 24, wasTyped || !typed.hasPrefix(" ") else { return false }
        self.typed = typed
        let isEnough = !wasTyped || typed.count { $0.isLetter } > 1
        let found = isEnough ? EmojiSearch.matches(typed) : []
        // A search opened on purpose closes when there's nothing to find.
        if !wasTyped, found.isEmpty { return false }
        if found != shown {
            shown = found
            offer(found.map { Item(title: $0.name, emoji: $0.emoji) })
        }
        return true
    }

    /// The name is complete, and a colon after it is as good as Return.
    var isNamed: Bool { wasTyped && typed.count > 1 && EmojiSearch.named(typed) != nil }

    func pickNamed() { if let match = EmojiSearch.named(typed) { onPick(match) } }
    override func picked(_ index: Int) { onPick(shown[index]) }
}
#endif
