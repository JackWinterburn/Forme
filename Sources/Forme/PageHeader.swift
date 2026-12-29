#if canImport(UIKit)
import FormeModel
import UIKit

extension BlockEditor {
    /// The emoji above the document, or nil. Can be undone.
    public var icon: String? {
        get { settings.icon }
        set { set(DocumentSettings.iconKey, to: newValue.map(JSONValue.string), name: "Icon") }
    }

    /// The band across the top of the document, or nil. Can be undone.
    public var cover: PageCover? {
        get { settings.cover }
        set { set(DocumentSettings.coverKey, to: newValue?.value, name: "Cover") }
    }

    /// Opens the choice of emoji at the top of the document.
    public func chooseIcon() { view.header.chooseIcon() }
    public func chooseCover() { view.header.chooseCover() }
}

/// How much room the icon and the cover take, measured down from where the document starts.
struct HeaderLayout: Equatable {
    static let iconSize: CGFloat = 64
    /// The bottom of the cover.
    var cover: CGFloat = 0
    /// The top of the icon.
    var icon: CGFloat?
    /// Where the words start.
    var words: CGFloat = 20
    /// The app's own view.
    var extra: ClosedRange<CGFloat>?

    init(hasIcon: Bool = false, hasCover: Bool = false, isSmall: Bool = false) {
        if hasCover {
            cover = isSmall ? 84 : 120
            words = cover + 32
        }
        if hasIcon {
            icon = hasCover ? cover - Self.iconSize / 2 : 4
            words = (icon ?? 0) + Self.iconSize + 12
        }
    }

    mutating func makeRoom(for height: CGFloat) {
        guard height > 0 else { return }
        extra = words...(words + height)
        words += height + 16
    }
}

/// The cover and icon above the words, or quiet buttons to add them. It's part of what scrolls, so it goes away with the page.
final class PageHeader: UIView, UIGestureRecognizerDelegate {
    private weak var text: BlockTextView?
    private(set) var layout = HeaderLayout()
    let cover = CoverView()
    let icon = UIButton(type: .custom)
    let addIcon = HeaderButton("Add icon", "face.smiling"), addCover = HeaderButton("Add cover", "photo.on.rectangle")
    /// The pointer is up here.
    private var isNear = false

    init(_ text: BlockTextView) {
        self.text = text
        super.init(frame: .zero)
        // Behind the scroll bar.
        layer.zPosition = -1
        for view in [cover.beyond, cover, icon, addIcon, addCover] { addSubview(view) }
        icon.titleLabel?.font = .systemFont(ofSize: 52)
        icon.isPointerInteractionEnabled = true
        icon.accessibilityLabel = "Page icon"
        icon.accessibilityHint = "Changes or removes the icon"
        icon.accessibilityIdentifier = "pageIcon"
        for button in [icon, addIcon] { button.addAction(UIAction { [weak self] _ in self?.chooseIcon() }, for: .touchUpInside) }
        addCover.addAction(UIAction { [weak self] _ in self?.chooseCover() }, for: .touchUpInside)
        cover.onTap = { [weak self] in self?.chooseCover() }
        cover.onMove = { [weak self] position in
            guard let editor = self?.text?.editor, case .picture(let source, _)? = editor.cover else { return }
            editor.set(DocumentSettings.coverKey, to: PageCover.picture(source, position: position).value, name: "Reposition Cover")
        }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Only what's in it takes touches.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        subviews.contains { !$0.isHidden && $0.alpha > 0 && $0.isUserInteractionEnabled && $0.point(inside: convert(point, to: $0), with: event) }
    }

    /// Whether a point in the text is on something here.
    func takes(_ point: CGPoint) -> Bool { !isHidden && self.point(inside: convert(point, from: text), with: nil) }
    /// Whether dragging here moves the cover's picture, and not the page.
    func drags(_ point: CGPoint) -> Bool { cover.isMoving && cover.bounds.contains(cover.convert(point, from: text)) }

    // MARK: Showing

    /// Works out the room needed for a width.
    func measure(_ width: CGFloat) -> HeaderLayout {
        let settings = text?.editor?.settings, isShort = (text?.window?.bounds.height ?? .infinity) < 500
        layout = HeaderLayout(hasIcon: settings?.icon != nil, hasCover: settings?.cover != nil, isSmall: width < 600 || isShort)
        if let extra = text?.editor?.headerView, let column = text?.columnWidth(in: width) { layout.makeRoom(for: extra.height(column)) }
        return layout
    }

    /// Goes with every scroll, so it changes only what's different.
    func place() {
        guard let text, let editor = text.editor, text.bounds.width > 0 else { return }
        let above = text.adjustedContentInset.top, settings = editor.settings
        let place = CGRect(x: 0, y: -above, width: text.bounds.width, height: above + layout.words)
        if frame != place { frame = place }
        // Lets the cover carry on past the side, where the page is as tall as the window and nothing could show above or below it.
        let clips = text.window.map { text.bounds.height < $0.bounds.height } ?? true
        if text.clipsToBounds != clips { text.clipsToBounds = clips }

        cover.isHidden = settings.cover == nil
        cover.beyond.isHidden = cover.isHidden
        // Pulled down further than the top, it grows to fill the gap.
        let stretch = max(-text.contentOffset.y - above, 0)
        let band = CGRect(x: 0, y: -stretch, width: place.width, height: above + layout.cover + stretch)
        if !cover.isHidden {
            if cover.frame != band {
                cover.frame = band
                cover.beyond.frame = band.offsetBy(dx: band.width, dy: 0)
            }
            cover.covered = above + stretch
            cover.show(settings.cover, url: settings.cover?.source.flatMap(editor.image), theme: editor.theme)
        } else {
            cover.show(nil, url: nil, theme: editor.theme)
        }

        let left = text.textContainerInset.left
        icon.isHidden = settings.icon == nil
        if let top = layout.icon {
            // An emoji has some room of its own at the side.
            icon.frame = CGRect(x: left - 4, y: above + top, width: HeaderLayout.iconSize, height: HeaderLayout.iconSize)
            if icon.title(for: .normal) != settings.icon { icon.setTitle(settings.icon, for: .normal) }
            icon.accessibilityValue = settings.icon
        }

        if let extra = editor.headerView?.view {
            if extra.superview !== self { addSubview(extra) }
            extra.isHidden = layout.extra == nil
            if let place = layout.extra {
                let frame = CGRect(x: left, y: above + place.lowerBound, width: text.textContainer.size.width, height: place.upperBound - place.lowerBound)
                if extra.frame != frame { extra.frame = frame }
            }
        }

        let isBlank = text.string.length <= 1 && text.info(at: 0).kind == .paragraph
        let offers = editor.offersHeader && (isNear || isBlank)
        var x = left - HeaderButton.padding
        for (button, isMissing) in [(addIcon, settings.icon == nil), (addCover, settings.cover == nil)] {
            button.isHidden = !offers || !isMissing
            guard !button.isHidden else { continue }
            button.dress(editor.theme)
            button.tintColor = editor.theme.quiet
            button.sizeToFit()
            // In the gap above the words, or beside the icon if that's where there's room.
            let y = layout.icon.map { $0 + HeaderLayout.iconSize - HeaderButton.height } ?? (layout.extra?.lowerBound ?? layout.words) - HeaderButton.height - 3
            button.frame = CGRect(x: layout.icon == nil ? x : left + HeaderLayout.iconSize + 4, y: above + y, width: button.bounds.width, height: HeaderButton.height)
            x = button.frame.maxX
        }
    }

    /// Follows the pointer, or nil when there's none.
    func pointer(at point: CGPoint?) {
        let near = point.map { $0.y < layout.words + 30 } ?? false
        guard near != isNear else { return }
        isNear = near
        place()
    }

    // MARK: Choosing

    func chooseIcon() {
        guard let text, let editor = text.editor else { return }
        text.scrollToTop()
        let from = icon.isHidden ? addIcon.isHidden ? words : addIcon.frame : icon.frame
        text.popover(IconPicker(editor: editor), from: convert(from, to: text))
    }

    func chooseCover() {
        guard let text, let editor = text.editor else { return }
        cover.isMoving = false
        text.scrollToTop()
        let above = text.adjustedContentInset.top
        let from = cover.isHidden ? addCover.isHidden ? words : addCover.frame : CGRect(x: cover.bounds.midX - 1, y: above + 8, width: 2, height: max(layout.cover - 16, 2))
        text.popover(CoverPicker(editor: editor), from: convert(from, to: text))
    }

    /// Where the words start, for want of anything better to point to.
    private var words: CGRect { CGRect(x: text?.textContainerInset.left ?? 0, y: (text?.adjustedContentInset.top ?? 0) + layout.words - 20, width: 60, height: 20) }

    func moveCover() {
        text?.scrollToTop()
        text?.editor?.endEditing()
        cover.isMoving = true
        UIAccessibility.post(notification: .layoutChanged, argument: cover)
    }
}

extension BlockTextView {
    /// The icon or the cover came or went. Whatever is being read stays where it is, unless that's the very top.
    func headerChanged() {
        let before = textContainerInset.top, isTop = contentOffset.y <= 1 - adjustedContentInset.top
        fitColumn(afresh: true)
        let moved = textContainerInset.top - before
        if moved != 0 { contentOffset.y = isTop ? -adjustedContentInset.top : contentOffset.y + moved }
        header.place()
        setNeedsLayout()
    }

    func scrollToTop() {
        layoutIfNeeded()
        setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: false)
        layoutIfNeeded()
        header.place()
    }
}

/// One of the quiet buttons for adding an icon or a cover.
final class HeaderButton: UIButton {
    static let height: CGFloat = 28, padding: CGFloat = 8

    private var symbol = ""
    private var isDressed = false

    convenience init(_ title: String, _ symbol: String) {
        self.init(type: .system)
        self.symbol = symbol
        var look = UIButton.Configuration.plain()
        look.title = title
        look.image = UIImage(systemName: symbol)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 12)
        look.imagePadding = 5
        look.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Self.padding, bottom: 0, trailing: Self.padding)
        look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { words in
            var words = words
            words.font = .systemFont(ofSize: 13)
            return words
        }
        configuration = look
        isPointerInteractionEnabled = true
        isHidden = true
        accessibilityIdentifier = title
    }

    /// Takes on the app's typeface and drawings, once there's a theme to ask.
    func dress(_ theme: BlockTheme) {
        guard !isDressed else { return }
        isDressed = true
        configuration?.image = theme.image(symbol, size: 14, UIImage.SymbolConfiguration(pointSize: 12))
        let font = theme.interfaceFont(13)
        configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { words in
            var words = words
            words.font = font
            return words
        }
    }

    /// Taller to a finger than it looks. Not much further down, where the words are.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.inset(by: UIEdgeInsets(top: -13, left: 0, bottom: -3, right: 0)).contains(point) }
}
#endif
