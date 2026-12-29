#if canImport(UIKit)
import FormeModel
import UIKit

/// The words and lines of a card, drawn the same on screen and on paper.
@MainActor
struct CardLook {
    static let padding: CGFloat = 12, corner: CGFloat = 10
    /// For the options, at the top right.
    static let button: CGFloat = 40

    let theme: BlockTheme
    let title: UIFont, small: UIFont

    init(_ theme: BlockTheme) {
        self.theme = theme
        func font(_ size: CGFloat, _ styles: Set<TextStyle>) -> UIFont {
            var theme = theme
            theme.size = (theme.size * size).rounded()
            return theme.font(.paragraph, styles)
        }
        title = font(0.94, [.bold])
        small = font(0.8, [])
    }

    private func words(_ text: String, _ font: UIFont, _ color: UIColor, cut: NSLineBreakMode) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = cut
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    /// How tall some words are, up to a number of lines.
    func height(_ text: String, _ font: UIFont, width: CGFloat, lines: Int) -> CGFloat {
        let size = words(text, font, .black, cut: .byWordWrapping).boundingRect(with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil)
        return min(size.height, font.lineHeight * CGFloat(lines) + 1).rounded(.up)
    }

    func draw(_ text: String, _ font: UIFont, _ color: UIColor, in rect: CGRect, cut: NSLineBreakMode = .byWordWrapping) {
        words(text, font, color, cut: cut).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }

    /// As a plain picture, because a tinted symbol comes out as a solid box in a PDF.
    func symbol(_ name: String, _ size: CGFloat, _ color: UIColor, centred rect: CGRect) {
        guard let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size))?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        let settings = UIGraphicsImageRendererFormat()
        settings.scale = 6
        settings.opaque = false
        UIGraphicsImageRenderer(size: image.size, format: settings).image { _ in image.draw(at: .zero) }
            .draw(at: CGPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2))
    }

    func frame(_ rect: CGRect) {
        UIColor.separator.setStroke()
        let path = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: Self.corner)
        path.lineWidth = 1
        path.stroke()
    }

    /// Fills a place with a picture, cutting off what doesn't fit.
    static func fill(_ rect: CGRect, with image: UIImage, corners: UIRectCorner = .allCorners, radius: CGFloat = corner) {
        guard let context = UIGraphicsGetCurrentContext(), image.size.width > 0, image.size.height > 0 else { return }
        context.saveGState()
        UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius)).addClip()
        let scale = max(rect.width / image.size.width, rect.height / image.size.height), size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }
}

/// The part of a card that opens it.
final class CardFace: UIControl {
    var paint: ((CGRect) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override var isHighlighted: Bool { didSet { tint(isHighlighted) } }

    private func tint(_ isOn: Bool) { backgroundColor = isOn ? .quaternarySystemFill : .clear }
    @objc private func hovered(_ hover: UIHoverGestureRecognizer) { tint(hover.state == .began || hover.state == .changed) }

    override func draw(_ rect: CGRect) { paint?(bounds) }

    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }
}

/// A block shown as a card. Pressing it opens what it's about, and the button in the corner has the block's options, which on a
/// phone would otherwise be hard to reach.
class CardView: UIView, EmbedOptions {
    private(set) weak var editor: BlockEditor?
    private(set) var block: Block
    let face = CardFace()
    let more = UIButton(type: .custom)

    init(_ block: Block, _ editor: BlockEditor) {
        (self.block, self.editor) = (block, editor)
        super.init(frame: .zero)
        layer.cornerRadius = CardLook.corner
        clipsToBounds = true
        layer.borderWidth = 1
        face.addAction(UIAction { [weak self] _ in self?.open() }, for: .touchUpInside)
        more.setImage(UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)), for: .normal)
        more.tintColor = editor.theme.quiet
        more.accessibilityLabel = "Options"
        more.isPointerInteractionEnabled = true
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.menu ?? []) }])
        addSubview(face)
        addSubview(more)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CardView, _) in view.matchAppearance() }
        matchAppearance()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    var theme: BlockTheme { editor?.theme ?? BlockTheme() }
    var look: CardLook { CardLook(theme) }

    private func matchAppearance() {
        layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
        face.setNeedsDisplay()
    }

    /// The same as beside the block, which acts on the block with the caret.
    private var menu: [UIMenuElement] {
        guard let text = enclosingText ?? editor?.view, let range = text.range(of: block.id) else { return [] }
        if editor?.text !== text { if editor?.text.isFirstResponder == true { _ = text.becomeFirstResponder() } else { text.takeFocus() } }
        text.select(.init(block.id, 1))
        return editor?.view.host?.options(block.id, range, in: text).children ?? options
    }

    func show(_ block: Block) {
        self.block = block
        refresh()
    }

    func refresh() {
        setNeedsLayout()
        face.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        more.frame = CGRect(x: bounds.width - CardLook.button, y: 0, width: CardLook.button, height: CardLook.button)
    }

    func open() {}
    var options: [UIMenuElement] { [] }

    func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIAction { UIAction(title: title, image: UIImage(systemName: symbol)) { _ in run() } }
}
#endif
