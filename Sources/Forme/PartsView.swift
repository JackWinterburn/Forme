#if canImport(UIKit)
import FormeModel
import UIKit

/// An editor for each part of a container.
///
/// The document's own text has the only true copy of what's in them, in the container's `contents`. A part passes each change
/// up to it as a change to the container, and that's what's recorded, saved and undone. What the document changes is passed
/// down through `show`.
class PartsView: UIView {
    enum Direction { case up, down, left, right }

    private(set) weak var editor: BlockEditor?
    private(set) var block: Block
    let embed: PartsEmbed
    /// Made as they're first shown.
    private(set) var texts: [String: BlockTextView] = [:]
    private(set) var arrangement = PartsLayout()

    init(_ block: Block, _ editor: BlockEditor, _ embed: PartsEmbed) {
        (self.block, self.editor, self.embed) = (block, editor, embed)
        super.init(frame: .zero)
        accessibilityIdentifier = block.kind.rawValue
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// The parts on show, in order.
    var shownTexts: [BlockTextView] { arrangement.frames.compactMap { texts[$0.part] } }

    func part(of text: BlockTextView) -> String? { texts.first { $0.value === text }?.key }

    // MARK: Contents

    func show(_ block: Block) {
        let old = self.block
        self.block = block
        let parts = Set(block.parts.map(\.id))
        for (part, text) in texts {
            if parts.contains(part) {
                let blocks = block.contents(of: part)
                if text !== source, blocks != old.contents(of: part) { text.receive(blocks) }
            } else {
                text.removeFromSuperview()
                texts[part] = nil
            }
        }
        setNeedsLayout()
    }

    /// The part whose change is being passed up. It has it already.
    private weak var source: BlockTextView?

    /// Something was changed in one of the parts.
    /// - Parameter typing: For typing, where the caret was before it. What's typed in one go is undone together.
    func pass(up text: BlockTextView, typing: BlockTextView.Selection? = nil) {
        guard let editor, let part = part(of: text) else { return }
        let blocks = text.blocks
        guard !BlockTextView.same(blocks, block.contents(of: part)) else { return }
        source = text
        defer { source = nil }
        editor.view.history.typing(typing, in: "\(block.id) \(part)", isComposing: text.markedTextRange != nil) {
            editor.view.change(block.id, name: nil, joining: nil) { $0.setContents(blocks, of: part) }
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, let editor else { return }
        arrangement = embed.layout(block, width: bounds.width, format: editor.format)
        for (part, text) in texts where !arrangement.frames.contains(where: { $0.part == part }) { text.isHidden = true }
        for (index, place) in arrangement.frames.enumerated() {
            let text = texts[place.part] ?? make(place.part, editor)
            text.isHidden = false
            if text.frame != place.frame { text.frame = place.frame }
            text.accessibilityLabel = name(of: index, among: arrangement.frames.count)
        }
        arranged()
    }

    /// For what goes around the parts.
    func arranged() {}

    /// Whether a point is on something that belongs to the whole of it, such as a row of tabs, so that it's what the handle
    /// beside it moves.
    func isEdge(_ point: CGPoint) -> Bool { false }

    /// What VoiceOver calls a part.
    func name(of index: Int, among count: Int) -> String { "Part \(index + 1) of \(count)" }

    private func make(_ part: String, _ editor: BlockEditor) -> BlockTextView {
        let text = BlockTextView(editor, in: self)
        texts[part] = text
        text.load(block.contents(of: part))
        addSubview(text)
        editor.view.search.remark(text)
        return text
    }

    // MARK: The caret

    /// The caret came to one of the parts, or left it.
    func caretChanged() {}

    var hasCaret: Bool { texts.values.contains(where: \.isFirstResponder) }

    @discardableResult
    func focus(atEnd: Bool, nearest x: CGFloat? = nil) -> Bool {
        layoutIfNeeded()
        let places = arrangement.frames
        var place = atEnd ? places.last : places.first
        // Straight up or down from where the caret was.
        if let x, !arrangement.isStacked { place = places.min { abs($0.frame.midX - x) - $0.frame.width / 2 < abs($1.frame.midX - x) - $1.frame.width / 2 } }
        return focus(place?.part, atEnd: atEnd)
    }

    @discardableResult
    func focus(_ part: String?, atEnd: Bool) -> Bool {
        layoutIfNeeded()
        guard let part, let text = texts[part], !text.isHidden, text.becomeFirstResponder() else { return false }
        text.selectedRange = NSRange(location: atEnd ? max(text.string.length - 1, 0) : 0, length: 0)
        text.showSelection()
        return true
    }

    /// The caret went past the edge of a part.
    func leave(_ text: BlockTextView, _ direction: Direction, x: CGFloat? = nil) {
        let texts = shownTexts
        guard let index = texts.firstIndex(where: { $0 === text }) else { return }
        let goesBack = direction == .up || direction == .left, next = index + (goesBack ? -1 : 1)
        if texts.indices.contains(next), arrangement.isStacked || direction == .left || direction == .right {
            focus(arrangement.frames[next].part, atEnd: goesBack)
        } else if let view = editor?.view {
            view.leave(block.id, up: goesBack, x: x.map { convert(CGPoint(x: $0, y: 0), from: text).x })
        }
    }
}
#endif
