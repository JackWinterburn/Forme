#if canImport(UIKit)
import FormeModel
import ImageIO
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
    public func reading(_ outline: BlockOutline) -> BlockEmbed? { nil }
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

struct ImageEmbed: BlockEmbed {
    static let tallest: CGFloat = 640

    static func size(_ block: Block, width: CGFloat) -> CGSize {
        let natural = CGSize(width: block.props["width"]?.number ?? 0, height: block.props["height"]?.number ?? 0)
        guard natural.width > 0, natural.height > 0 else { return CGSize(width: width, height: 56) }
        let scale = min(width / natural.width, tallest / natural.height, 1)
        return CGSize(width: natural.width * scale, height: natural.height * scale)
    }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { Self.size(block, width: width).height }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { ImageBlockView(block, url: editor.imageURL(block)) }

    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? ImageBlockView)?.show(block, url: editor.imageURL(block)) }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        let size = Self.size(block, width: rect.width)
        let frame = CGRect(origin: rect.origin, size: CGSize(width: size.width, height: min(size.height, rect.height)))
        guard let url = block.source.flatMap(image), let picture = ImageBlockView.load(url, pixels: max(frame.width, frame.height) * 3) else {
            UIColor.secondarySystemFill.setFill()
            return UIBezierPath(roundedRect: frame, cornerRadius: 6).fill()
        }
        picture.draw(in: frame)
    }
}

final class ImageBlockView: UIView {
    private let picture = UIImageView()
    private let message = UILabel()
    private var block: Block
    private var shown: URL?
    private var loading: Task<Void, Never>?

    init(_ block: Block, url: URL?) {
        self.block = block
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = 8
        picture.backgroundColor = .secondarySystemFill
        message.font = .preferredFont(forTextStyle: .footnote)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 2
        addSubview(picture)
        addSubview(message)
        isAccessibilityElement = true
        accessibilityTraits = .image
        show(block, url: url)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ block: Block, url: URL?) {
        self.block = block
        accessibilityLabel = block.text.isEmpty ? "Image" : block.text.plain
        setNeedsLayout()
        guard let url else {
            message.text = "This image isn’t in the document."
            return
        }
        guard url != shown else { return }
        shown = url
        reload(url)
    }

    private func reload(_ url: URL) {
        loading?.cancel()
        loading = Task { [weak self] in
            // A picture added on another device can take a while to arrive.
            for attempt in 0..<6 {
                let image = await Task.detached(priority: .userInitiated) { ImageBlockView.load(url, pixels: 1800) }.value
                guard let self, !Task.isCancelled else { return }
                if let image {
                    self.picture.image = image
                    self.message.text = nil
                    return
                }
                self.message.text = "Waiting for this image"
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 2))
            }
            self?.message.text = "This image couldn’t be found."
            self?.shown = nil
        }
    }

    /// Decoded no larger than needed, so a few big photos don't fill the memory.
    nonisolated static func load(_ url: URL, pixels: CGFloat) -> UIImage? {
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(UIImage.init(cgImage:))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = CGRect(origin: .zero, size: ImageEmbed.size(block, width: bounds.width))
        message.frame = picture.frame.insetBy(dx: 12, dy: 0)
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
