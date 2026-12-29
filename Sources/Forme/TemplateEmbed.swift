#if canImport(UIKit)
import FormeModel
import UIKit

extension BlockTextView {
    /// Puts in a new template button, and opens it to be changed.
    func insertTemplate() {
        let button = Block.template("New to-do", [Block(.todo)])
        insert([button])
        // Once the menu that chose this has gone.
        DispatchQueue.main.async { [weak self] in self?.editor?.editTemplate(button.id) }
    }

    /// Adds a copy of what a template button holds. A template button among those is only copied, so however they're put
    /// together, one press adds no more than what's written in it.
    func press(template id: UUID) {
        guard let button = block(id), let range = range(of: id) else { return }
        let new = fitting(button.templateBlocks).map { block in
            var block = block.renewed()
            block.indent = min(block.indent + button.indent, Block.maxIndent)
            return block
        }
        guard let first = new.first else { editor?.editTemplate(id); return }
        // An empty line is there to be written in, so the caret goes straight to it.
        let blank = new.first { $0.kind.isText && $0.text.isEmpty }, target = blank ?? new.first(where: \.kind.isText)
        edit(range, name: "Use Template") { blocks in
            blocks = button.addsAbove ? new + blocks : blocks + new
            return target.map { Selection($0.id, .max) } ?? Selection(first.id, 0)
        }
        if blank != nil, !isFirstResponder { _ = becomeFirstResponder() }
        UIAccessibility.post(notification: .announcement, argument: "Added \(new.count == 1 ? "1 block" : "\(new.count) blocks")")
    }
}

/// A button that adds a copy of the blocks it holds.
struct TemplateEmbed: BlockEmbed {
    static let padding = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 14)
    private static let edge: CGFloat = 4

    var isInteractive: Bool { true }

    static func title(_ block: Block) -> String { block.text.isEmpty ? "Untitled button" : block.text.plain }

    static func height(_ theme: BlockTheme) -> CGFloat { max(theme.font(.paragraph).lineHeight.rounded(.up) + padding.top + padding.bottom, 38) }

    static func words(_ block: Block, _ theme: BlockTheme) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: title(block), attributes: [.font: theme.font(.paragraph), .foregroundColor: block.color.map(theme.color) ?? theme.text, .paragraphStyle: style])
    }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { Self.height(theme) + Self.edge * 2 }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { TemplateView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? TemplateView)?.show(block) }

    static func pill(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGRect {
        let words = words(block, theme).size().width.rounded(.up) + 1
        return CGRect(x: 0, y: edge, width: min(padding.left + symbolWidth(theme) + words + padding.right, width), height: height(theme))
    }

    static func symbolWidth(_ theme: BlockTheme) -> CGFloat { (theme.font(.paragraph).pointSize * 1.45).rounded() }

    static func symbol(_ theme: BlockTheme) -> UIImage? {
        let size = theme.font(.paragraph).pointSize
        return theme.image("plus", size: size * 1.1, UIImage.SymbolConfiguration(pointSize: size * 0.85, weight: .medium))
    }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        let pill = Self.pill(block, width: rect.width, theme: theme).offsetBy(dx: rect.minX, dy: rect.minY)
        theme.fill.setFill()
        UIBezierPath(roundedRect: pill, cornerRadius: 8).fill()
        let words = Self.words(block, theme), left = pill.minX + Self.padding.left
        if let symbol = Self.symbol(theme)?.withTintColor(theme.quiet, renderingMode: .alwaysOriginal) {
            symbol.draw(at: CGPoint(x: left, y: pill.midY - symbol.size.height / 2))
        }
        let line = words.size().height
        words.draw(with: CGRect(x: left + Self.symbolWidth(theme), y: pill.midY - line / 2, width: pill.maxX - Self.padding.right - left - Self.symbolWidth(theme) + 1, height: line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }
}

final class TemplateView: UIView, EmbedOptions {
    private weak var editor: BlockEditor?
    private var block: Block
    let button = Pill()
    let edit = UIButton(type: .system)

    init(_ block: Block, _ editor: BlockEditor) {
        (self.block, self.editor) = (block, editor)
        super.init(frame: .zero)
        button.addAction(UIAction { [weak self] _ in
            // The text it's in, wherever that is.
            if let self { (self.superview as? BlockTextView ?? self.editor?.view)?.press(template: self.block.id) }
        }, for: .touchUpInside)
        edit.setImage(editor.theme.image("slider.horizontal.3", size: 17, UIImage.SymbolConfiguration(pointSize: 14)), for: .normal)
        edit.accessibilityLabel = "Edit template button"
        edit.accessibilityIdentifier = "editTemplate"
        edit.isPointerInteractionEnabled = true
        edit.addAction(UIAction { [weak self] _ in self?.change() }, for: .touchUpInside)
        addSubview(button)
        addSubview(edit)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: TemplateView, _) in view.show(view.block) }
        show(block)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    var options: [UIMenuElement] { [UIAction(title: "Edit template button", image: editor?.theme.image("slider.horizontal.3")) { [weak self] _ in self?.change() }] }

    private func change() { editor?.editTemplate(block.id) }

    func show(_ block: Block) {
        self.block = block
        guard let theme = editor?.theme else { return }
        button.show(TemplateEmbed.words(block, theme), theme)
        button.accessibilityLabel = TemplateEmbed.title(block)
        button.accessibilityHint = "Adds a copy of its blocks \(block.addsAbove ? "above" : "below")"
        edit.tintColor = theme.faint
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let theme = editor?.theme else { return }
        button.frame = TemplateEmbed.pill(block, width: max(bounds.width - 44, 1), theme: theme)
        edit.frame = CGRect(x: button.frame.maxX, y: 0, width: 44, height: bounds.height)
    }

    /// Beside them is the document's, for putting the caret here.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { button.frame.contains(point) || edit.frame.contains(point) }

    /// Drawn like the printed one, from the same measurements.
    final class Pill: UIControl, UIPointerInteractionDelegate {
        private let symbol = UIImageView(), label = UILabel()
        private var fill = UIColor.tertiarySystemFill, theme = BlockTheme()
        override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

        init() {
            super.init(frame: .zero)
            layer.cornerRadius = 8
            for view in [symbol, label] {
                view.isUserInteractionEnabled = false
                addSubview(view)
            }
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityIdentifier = "templateButton"
            addInteraction(UIPointerInteraction(delegate: self))
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        func show(_ words: NSAttributedString, _ theme: BlockTheme) {
            self.theme = theme
            backgroundColor = theme.fill
            symbol.image = TemplateEmbed.symbol(theme)
            symbol.tintColor = theme.quiet
            symbol.contentMode = .left
            label.attributedText = words
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let left = TemplateEmbed.padding.left, wide = TemplateEmbed.symbolWidth(theme)
            symbol.frame = CGRect(x: left, y: 0, width: wide, height: bounds.height)
            label.frame = CGRect(x: left + wide, y: 0, width: max(bounds.width - left - wide - TemplateEmbed.padding.right + 1, 0), height: bounds.height)
        }

        override func accessibilityActivate() -> Bool {
            sendActions(for: .touchUpInside)
            return true
        }

        func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { UIPointerStyle(effect: .highlight(UITargetedPreview(view: self))) }
    }
}
#endif
