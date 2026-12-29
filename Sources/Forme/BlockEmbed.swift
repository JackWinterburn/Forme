#if canImport(UIKit)
import FormeModel
import UIKit

/// A block that isn't words: an image, a line, a table, or whatever your app adds, such as a drawing or a board.
///
/// The text keeps one character's place for it, as tall as `height` says, and the editor keeps a view over that place.
/// Register your own by kind in `BlockEditor.init`, and offer them in the slash menu with `BlockEditor.inserts`. A view
/// changes its own block with `BlockEditor.change`.
@MainActor
public protocol BlockEmbed {
    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat
    /// Made once for each block and then only moved, so it can hold its own state.
    func makeView(_ block: Block, editor: BlockEditor) -> UIView
    /// The block's details changed, or the outline it reads did.
    func update(_ view: UIView, _ block: Block, editor: BlockEditor)
    /// Draws it into a PDF or a picture. `image` finds the file for an image's source.
    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?)
    /// Whether touches go to the view. If not, they place the caret as they would in text.
    var isInteractive: Bool { get }
    /// Puts the caret, or whatever it has in place of one, in the view. False if there's nothing to put it in.
    func focus(_ view: UIView) -> Bool
    /// Where a PDF can break a block too tall for its page, measured down from its top.
    func cuts(_ block: Block, width: CGFloat, theme: BlockTheme) -> [CGFloat]
    /// Places in it that lead to other blocks, measured from its top left corner, for a PDF.
    func links(_ block: Block, width: CGFloat, theme: BlockTheme) -> [(rect: CGRect, block: UUID)]
    /// Where all of it leads on the web, for a PDF.
    func address(_ block: Block) -> URL?
    /// For one that's made from the document's headings as well as its own block: itself, with those to read. Its blocks are
    /// measured and updated again whenever the headings change. Each document asks for one of its own.
    func reading(_ outline: BlockOutline) -> BlockEmbed?
}

extension BlockEmbed {
    public func update(_ view: UIView, _ block: Block, editor: BlockEditor) {}
    public var isInteractive: Bool { false }
    public func focus(_ view: UIView) -> Bool { false }
    public func cuts(_ block: Block, width: CGFloat, theme: BlockTheme) -> [CGFloat] { [] }
    public func links(_ block: Block, width: CGFloat, theme: BlockTheme) -> [(rect: CGRect, block: UUID)] { [] }
    public func address(_ block: Block) -> URL? { nil }
    public func reading(_ outline: BlockOutline) -> BlockEmbed? { nil }
}

/// A view with something of its own to add to its block's options.
@MainActor
protocol EmbedOptions: UIView {
    var options: [UIMenuElement] { get }
}

/// Changes a block as something is dragged, so everything around it keeps up, and leaves one step to undo.
@MainActor
final class LiveChange {
    private weak var editor: BlockEditor?
    private let id: UUID, name: String, before: [String: JSONValue]

    init?(_ editor: BlockEditor?, _ id: UUID, name: String) {
        guard let editor, let block = editor.block(id) else { return nil }
        (self.editor, self.id, self.name, before) = (editor, id, name, block.props)
    }

    func show(_ change: (inout Block) -> Void) { editor?.change(id, undoable: false, change) }

    func finish(keeping: Bool = true) {
        guard let editor, let now = editor.block(id)?.props, now != before else { return }
        editor.change(id, undoable: false) { $0.props = before }
        if keeping { editor.change(id, name: name) { $0.props = now } }
    }
}

/// Holds an embed's place in the text.
final class EmbedAttachment: NSTextAttachment {
    let block: Block
    private let embed: BlockEmbed?
    private let theme: BlockTheme

    init(_ block: Block, _ embed: BlockEmbed, _ theme: BlockTheme) {
        self.block = block
        self.embed = embed
        self.theme = theme
        super.init(data: nil, ofType: nil)
        // Without a picture of its own the system draws a file icon.
        image = UIImage()
    }

    required init?(coder: NSCoder) {
        block = Block()
        embed = nil
        theme = BlockTheme()
        super.init(coder: coder)
    }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?,
                                   proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let width = (textContainer?.size.width ?? proposedLineFragment.width) - BlockTheme.inset(block.kind, indent: block.indent)
        return MainActor.assumeIsolated { CGRect(x: 0, y: 0, width: width, height: embed?.height(block, width: width, theme: theme) ?? 0) }
    }
}

// MARK: - Built in

struct DividerEmbed: BlockEmbed {
    private final class Line: UIView {
        override func draw(_ rect: CGRect) {
            UIColor.separator.setFill()
            UIRectFill(CGRect(x: 0, y: bounds.midY.rounded(), width: bounds.width, height: 1))
        }
    }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { 20 }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView {
        let line = Line()
        line.backgroundColor = .clear
        line.contentMode = .redraw
        line.isAccessibilityElement = true
        line.accessibilityLabel = "Divider"
        return line
    }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        UIColor.separator.setFill()
        UIRectFill(CGRect(x: rect.minX, y: rect.midY.rounded(), width: rect.width, height: 1))
    }
}

/// Stands in for a kind this version doesn't know. The block itself is kept.
struct UnknownEmbed: BlockEmbed {
    private static let words = "Update the app to see this block"

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { 48 }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView {
        let label = UILabel()
        label.text = Self.words
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.backgroundColor = .secondarySystemFill
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        return label
    }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {}
}
#endif
