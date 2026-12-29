#if canImport(UIKit)
import FormeModel
import UIKit

/// A table of contents: the document's headings, each a way to go there. The block itself holds nothing.
struct ContentsEmbed: BlockEmbed {
    static let nothing = "Add headings to fill this in"

    private let outline: BlockOutline?
    private let measure = ContentsMeasure()

    init(_ outline: BlockOutline? = nil) { self.outline = outline }

    var isInteractive: Bool { true }

    func reading(_ outline: BlockOutline) -> BlockEmbed? { ContentsEmbed(outline) }

    func layout(width: CGFloat, theme: BlockTheme) -> ContentsLayout { measure.layout(outline, width: width, font: theme.font(.paragraph)) }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { layout(width: width, theme: theme).height }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { ContentsBlockView(block, self, editor) }

    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? ContentsBlockView)?.show(block) }

    func cuts(_ block: Block, width: CGFloat, theme: BlockTheme) -> [CGFloat] { layout(width: width, theme: theme).rows.dropFirst().map(\.frame.minY) }

    func links(_ block: Block, width: CGFloat, theme: BlockTheme) -> [(rect: CGRect, block: UUID)] { layout(width: width, theme: theme).rows.map { ($0.frame, $0.heading.id) } }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        // Only what shows, or a PDF would have the words from every page on each of them.
        let layout = layout(width: rect.width, theme: theme), shown = UIGraphicsGetCurrentContext()?.boundingBoxOfClipPath ?? rect
        for row in layout.rows {
            let frame = row.frame.offsetBy(dx: rect.minX, dy: rect.minY)
            guard frame.midY > shown.minY, frame.midY < shown.maxY else { continue }
            layout.words(row, block, theme).draw(with: frame.insetBy(dx: 0, dy: ContentsLayout.padding), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }
}

/// Where the rows of a table of contents go.
@MainActor
struct ContentsLayout {
    static let padding: CGFloat = 6
    private static let step: CGFloat = 20
    /// Longer headings end in an ellipsis.
    static let mostLines = 2

    struct Row {
        var heading: BlockHeading
        var isTop: Bool
        var frame: CGRect
    }

    let rows: [Row]
    let height: CGFloat
    let font: UIFont

    /// `lines` says how many lines a title takes at a width.
    init(_ headings: [BlockHeading], width: CGFloat, font: UIFont, lines: (String, CGFloat) -> Int) {
        self.font = font
        let top = headings.topLevel, line = font.lineHeight.rounded(.up)
        var y: CGFloat = 0
        rows = headings.map { heading in
            let left = min(CGFloat(heading.level - top) * Self.step, width / 2)
            let frame = CGRect(x: left, y: y, width: width - left, height: line * CGFloat(lines(heading.title, width - left)) + Self.padding * 2)
            y = frame.maxY
            return Row(heading: heading, isTop: heading.level == top, frame: frame)
        }
        height = rows.isEmpty ? line + Self.padding * 2 : y
    }

    func words(_ row: Row, _ block: Block, _ theme: BlockTheme) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: row.heading.title, attributes: [
            .font: font, .foregroundColor: block.color.map(theme.color) ?? (row.isTop ? theme.text : theme.quiet), .paragraphStyle: style,
            .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: theme.faint,
        ])
    }
}

/// Keeps the layout until the headings, the width or the font change, because it's asked for with every scroll. Then only the
/// titles that are new are measured.
@MainActor
private final class ContentsMeasure {
    private struct Key: Equatable {
        var revision: Int
        var width: CGFloat
        var font: UIFont
    }

    private struct Title: Hashable {
        var words: String
        var width: CGFloat
    }

    private var known: (key: Key, layout: ContentsLayout)?
    private var lines: (font: UIFont, counts: [Title: Int])?

    func layout(_ outline: BlockOutline?, width: CGFloat, font: UIFont) -> ContentsLayout {
        let key = Key(revision: outline?.revision ?? 0, width: width, font: font)
        if let known, known.key == key { return known.layout }
        let old = lines?.font == font ? lines?.counts ?? [:] : [:]
        var counts: [Title: Int] = [:]
        let layout = ContentsLayout(outline?.headings ?? [], width: width, font: font) { words, width in
            let title = Title(words: words, width: width), count = old[title] ?? counts[title] ?? Self.count(words, width, font)
            counts[title] = count
            return count
        }
        known = (key, layout)
        lines = (font, counts)
        return layout
    }

    private static func count(_ words: String, _ width: CGFloat, _ font: UIFont) -> Int {
        let words = words as NSString
        if words.size(withAttributes: [.font: font]).width <= width { return 1 }
        let height = words.boundingRect(with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil).height
        return min(max(Int((height / font.lineHeight).rounded()), 1), ContentsLayout.mostLines)
    }
}

final class ContentsBlockView: UIView, UIPointerInteractionDelegate {
    private weak var editor: BlockEditor?
    private let embed: ContentsEmbed
    private var block: Block
    private(set) var rows: [Row] = []
    private let nothing = UILabel()

    init(_ block: Block, _ embed: ContentsEmbed, _ editor: BlockEditor) {
        self.block = block
        self.embed = embed
        self.editor = editor
        super.init(frame: .zero)
        nothing.text = ContentsEmbed.nothing
        addSubview(nothing)
        accessibilityContainerType = .list
        accessibilityLabel = "Table of contents"
        accessibilityIdentifier = "contents"
        addInteraction(UIPointerInteraction(delegate: self))
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ContentsBlockView, _) in view.setNeedsLayout() }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ block: Block) {
        self.block = block
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, let theme = editor?.theme else { return }
        let layout = embed.layout(width: bounds.width, theme: theme)
        while rows.count > layout.rows.count { rows.removeLast().removeFromSuperview() }
        while rows.count < layout.rows.count {
            let row = Row(theme.fill)
            row.addAction(UIAction { [weak self, weak row] _ in if let id = row?.heading { self?.editor?.reveal(id) } }, for: .touchUpInside)
            addSubview(row)
            rows.append(row)
        }
        for (row, place) in zip(rows, layout.rows) { row.show(place.heading, layout.words(place, block, theme), in: place.frame) }
        nothing.isHidden = !rows.isEmpty
        nothing.font = layout.font
        nothing.textColor = theme.faint
        nothing.adjustsFontSizeToFitWidth = true
        nothing.frame = bounds
    }

    // MARK: Pointer

    private func row(at point: CGPoint) -> Row? { rows.first { $0.frame.contains(point) } }

    /// The Mac has no pointer effects of its own, so the row lights up instead.
    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        #if targetEnvironment(macCatalyst)
        let over = hover.state == .began || hover.state == .changed ? row(at: hover.location(in: self)) : nil
        for row in rows where row.isHovered != (row === over) { row.isHovered = row === over }
        #endif
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        rows.firstIndex { $0.frame.contains(request.location) }.map { UIPointerRegion(rect: rows[$0].frame, identifier: $0) }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        guard let index = region.identifier as? Int, rows.indices.contains(index) else { return nil }
        return UIPointerStyle(effect: .highlight(UITargetedPreview(view: rows[index])))
    }

    final class Row: UIControl {
        private(set) var heading: UUID?
        private let label = UILabel(), back = UIView()
        var isHovered = false { didSet { light() } }
        override var isHighlighted: Bool { didSet { light() } }

        init(_ fill: UIColor) {
            super.init(frame: .zero)
            back.backgroundColor = fill
            back.layer.cornerRadius = 6
            back.isUserInteractionEnabled = false
            back.isHidden = true
            label.numberOfLines = ContentsLayout.mostLines
            addSubview(back)
            addSubview(label)
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityHint = "Goes to this heading"
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        private func light() { back.isHidden = !isHighlighted && !isHovered }

        func show(_ heading: BlockHeading, _ words: NSAttributedString, in frame: CGRect) {
            self.heading = heading.id
            if self.frame != frame { self.frame = frame }
            if label.attributedText != words {
                label.attributedText = words
                label.lineBreakMode = .byTruncatingTail
                accessibilityLabel = heading.title
            }
            // No wider than its words, so hundreds of them take little memory.
            let place = bounds.insetBy(dx: 0, dy: ContentsLayout.padding)
            label.frame = CGRect(origin: place.origin, size: CGSize(width: min(label.sizeThatFits(place.size).width, place.width), height: place.height))
            back.frame = bounds.insetBy(dx: -6, dy: 0)
        }
    }
}
#endif
