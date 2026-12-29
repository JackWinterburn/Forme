#if canImport(UIKit)
import FormeModel
import PDFKit
import UIKit

enum PDFPainter {
    /// Draws a page as lines and letters, not as a picture, so it's sharp at any size.
    static func draw(_ page: PDFPage, in rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let box = page.bounds(for: .cropBox), isTurned = page.rotation % 180 != 0
        let size = isTurned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(rect.width / size.width, rect.height / size.height)
        context.saveGState()
        UIColor.white.setFill()
        context.fill(rect)
        context.clip(to: rect)
        // A PDF's pages are drawn from the bottom up.
        context.translateBy(x: rect.midX - size.width * scale / 2, y: rect.midY + size.height * scale / 2)
        context.scaleBy(x: scale, y: -scale)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
    }
}

/// Draws pages away from the main thread. The document is read from its file as it's needed, never all at once.
private actor PDFPages {
    private let url: URL
    private var document: PDFDocument?

    init(_ url: URL) { self.url = url }

    func page(_ index: Int, pixels: CGSize) -> (image: UIImage?, count: Int) {
        if document == nil { document = PDFDocument(url: url) }
        guard let document, !document.isLocked, let page = document.page(at: index) else { return (nil, document?.pageCount ?? 0) }
        let settings = UIGraphicsImageRendererFormat()
        settings.scale = 1
        settings.opaque = true
        return (UIGraphicsImageRenderer(size: pixels, format: settings).image { _ in PDFPainter.draw(page, in: CGRect(origin: .zero, size: pixels)) }, document.pageCount)
    }
}

/// One page of a PDF at a time. Which one isn't part of the document, so looking through it changes nothing.
final class PDFPager: UIView, FileContent {
    private let pages: PDFPages
    private let look: CardLook
    private let onOpen: () -> Void
    private var file: AttachedFile
    private let page = UIImageView()
    private let label = UILabel()
    private let back = UIButton(type: .custom), on = UIButton(type: .custom)
    private(set) var index = 0
    private var count: Int
    private var drawn: (index: Int, width: CGFloat)?
    private var drawing: Task<Void, Never>?

    init(_ url: URL, _ file: AttachedFile, _ theme: BlockTheme, onOpen: @escaping () -> Void) {
        (pages, self.file, look, self.onOpen, count) = (PDFPages(url), file, CardLook(theme), onOpen, file.pages ?? 1)
        super.init(frame: .zero)
        backgroundColor = .secondarySystemFill
        page.backgroundColor = .white
        page.contentMode = .scaleAspectFit
        page.isUserInteractionEnabled = true
        page.isAccessibilityElement = true
        page.accessibilityTraits = .button
        page.accessibilityHint = "Opens the file"
        page.accessibilityIdentifier = "pdfPage"
        page.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            page.addGestureRecognizer(swipe)
        }
        for (button, symbol, title, step) in [(back, "chevron.left", "Previous page", -1), (on, "chevron.right", "Next page", 1)] {
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
            button.tintColor = theme.accent
            button.accessibilityLabel = title
            button.isPointerInteractionEnabled = true
            button.addAction(UIAction { [weak self] _ in self?.turn(step) }, for: .touchUpInside)
            addSubview(button)
        }
        label.font = look.small
        label.textColor = theme.quiet
        label.textAlignment = .center
        label.isAccessibilityElement = false
        addSubview(label)
        addSubview(page)
        say()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ file: AttachedFile) { self.file = file }

    @objc private func tapped() { onOpen() }
    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) { turn(swipe.direction == .left ? 1 : -1) }

    func turn(_ step: Int) {
        guard (0..<count).contains(index + step) else { return }
        index += step
        say()
        setNeedsLayout()
        UIAccessibility.post(notification: .announcement, argument: label.text)
    }

    private func say() {
        label.text = "Page \(index + 1) of \(count)"
        page.accessibilityLabel = label.text
        back.isEnabled = index > 0
        on.isEnabled = index < count - 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = FileLayout(file, width: bounds.width, look), top = layout.header.height
        guard let content = layout.content else { return }
        page.frame = layout.page(in: content).offsetBy(dx: 0, dy: -top)
        for view in [back, on, label] { view.isHidden = layout.controls == nil }
        if let controls = layout.controls?.offsetBy(dx: 0, dy: -top) {
            // Close together in a narrow column.
            let half = min(76, max(controls.width / 2 - 44, 0))
            back.frame = CGRect(x: controls.midX - half - 44, y: controls.minY - 6, width: 44, height: controls.height)
            on.frame = CGRect(x: controls.midX + half, y: controls.minY - 6, width: 44, height: controls.height)
            label.frame = CGRect(x: controls.midX - half, y: controls.minY - 6, width: half * 2, height: controls.height)
            label.adjustsFontSizeToFitWidth = true
        }
        draw()
    }

    private func draw() {
        let size = page.bounds.size
        guard size.width > 0, drawn?.index != index || drawn?.width != size.width else { return }
        drawn = (index, size.width)
        drawing?.cancel()
        let index = index, scale = max(traitCollection.displayScale, 1), pages = pages
        drawing = Task { [weak self] in
            let (image, count) = await pages.page(index, pixels: CGSize(width: size.width * scale, height: size.height * scale))
            guard !Task.isCancelled, let self else { return }
            self.page.image = image
            guard count > 0, count != self.count else { return }
            self.count = count
            self.say()
        }
    }
}
#endif
