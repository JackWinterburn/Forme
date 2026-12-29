#if canImport(UIKit)
import FormeModel
import UIKit

/// A formula on a line of its own. One wider than the column scrolls sideways on screen, so that it stays big enough to read
/// on a phone, and is made to fit on paper.
struct EquationEmbed: BlockEmbed {
    var isInteractive: Bool { true }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { EquationPicture(block.text.plain, theme.toned(block.color)).size(width: width).height.rounded(.up) }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { EquationBlockView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? EquationBlockView)?.show(block) }

    func focus(_ view: UIView) -> Bool {
        (view as? EquationBlockView)?.edit()
        return true
    }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        guard !Equation(block.text.plain).isEmpty else { return }
        EquationPicture(block.text.plain, theme.toned(block.color)).draw(in: rect, fits: true)
    }
}

/// A formula on its own, or its source and what's wrong with it, or what to do if there's nothing there.
@MainActor
struct EquationPicture {
    private static let padding: CGFloat = 8, shortest: CGFloat = 44
    let setting: EquationSetting
    private let theme: BlockTheme

    init(_ source: String, _ theme: BlockTheme) {
        self.theme = theme
        let font = theme.font(.paragraph)
        setting = .of(source, with: font.withSize(font.pointSize * 1.08), isDisplay: true)
    }

    private var message: NSAttributedString? {
        let font = theme.font(.paragraph), small = font.withSize(font.pointSize * 0.8)
        if setting.equation.isEmpty { return NSAttributedString(string: "Add an equation", attributes: [.font: font, .foregroundColor: theme.quiet]) }
        guard let problem = setting.equation.problem else { return nil }
        let text = NSMutableAttributedString(string: setting.equation.source, attributes: EquationSetting.plain(setting.equation.source, with: font, color: theme.text))
        text.append(NSAttributedString(string: "\n" + problem.message, attributes: [.font: small, .foregroundColor: theme.quiet]))
        return text
    }

    /// Wider than what it's given if the formula is.
    func size(width: CGFloat) -> CGSize {
        if let message {
            let bounds = message.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return CGSize(width: width, height: max(bounds.height + Self.padding * 2, Self.shortest))
        }
        guard let box = setting.box else { return CGSize(width: width, height: Self.shortest) }
        return CGSize(width: max(box.width + 4, width), height: max(box.height + Self.padding * 2, Self.shortest))
    }

    func draw(in rect: CGRect, fits: Bool = false) {
        if let message {
            let size = size(width: rect.width), bounds = message.boundingRect(with: CGSize(width: rect.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return message.draw(with: CGRect(x: rect.minX, y: rect.minY + (size.height - bounds.height) / 2, width: rect.width, height: bounds.height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        guard let box = setting.box, let context = UIGraphicsGetCurrentContext() else { return }
        let scale = fits && box.width > rect.width ? rect.width / box.width : 1
        let point = CGPoint(x: rect.midX - box.width * scale / 2, y: rect.midY + (box.ascent - box.descent) * scale / 2)
        box.draw(at: point, scale: scale, color: theme.text.cgColor, in: context)
    }
}

/// Shows a formula, and scrolls it sideways if it's too wide.
final class EquationView: UIView {
    private final class Canvas: UIView {
        var picture: EquationPicture?
        override func draw(_ rect: CGRect) { picture?.draw(in: bounds) }
    }

    private let scroll = UIScrollView(), canvas = Canvas()
    private(set) var picture: EquationPicture?

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(scroll)
        canvas.backgroundColor = .clear
        canvas.contentMode = .redraw
        scroll.addSubview(canvas)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: EquationView, _) in view.canvas.setNeedsDisplay() }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Whether some of it is out of sight.
    var isScrollable: Bool { scroll.contentSize.width > scroll.bounds.width + 0.5 }

    func show(_ picture: EquationPicture) {
        self.picture = picture
        canvas.picture = picture
        canvas.setNeedsDisplay()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let picture, bounds.width > 0 else { return }
        scroll.frame = bounds
        let size = picture.size(width: bounds.width)
        canvas.frame = CGRect(x: 0, y: 0, width: size.width, height: bounds.height)
        scroll.contentSize = canvas.frame.size
    }
}

final class EquationBlockView: UIView, EmbedOptions, UIPointerInteractionDelegate {
    private weak var editor: BlockEditor?
    private(set) var block: Block
    let equation = EquationView()

    init(_ block: Block, _ editor: BlockEditor) {
        self.editor = editor
        self.block = block
        super.init(frame: .zero)
        equation.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(equation)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIPointerInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "Edits the equation"
        accessibilityIdentifier = "equation"
        show(block)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ block: Block) {
        self.block = block
        let picture = EquationPicture(block.text.plain, (editor?.theme ?? BlockTheme()).toned(block.color)), equation = picture.setting.equation
        self.equation.show(picture)
        accessibilityLabel = equation.isEmpty ? "Empty equation" : "Equation: \(equation.spoken)" + (equation.problem.map { ". \($0.message)" } ?? "")
    }

    var options: [UIMenuElement] {
        [UIMenu(options: .displayInline, children: [UIAction(title: "Edit equation…", image: UIImage(systemName: "function")) { [weak self] _ in self?.edit() }])]
    }

    @objc private func tapped() { edit() }
    func edit() { (enclosingText ?? editor?.view)?.editEquation(block.id) }

    override func accessibilityActivate() -> Bool {
        edit()
        return true
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { UIPointerStyle(effect: .hover(UITargetedPreview(view: self), preferredTintMode: .overlay, prefersShadow: false, prefersScaledContent: false)) }
}
#endif
