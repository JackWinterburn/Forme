#if canImport(UIKit)
import FormeModel
import ImageIO
import UIKit

struct ImageEmbed: BlockEmbed {
    static let tallest: CGFloat = 640
    /// How tall an image can be made, against the width of the column. In proportion, so it's the same everywhere, and short
    /// enough for a page.
    private static let tallestShare: CGFloat = 1.4

    var isInteractive: Bool { true }

    static func natural(_ block: Block) -> CGSize? {
        let size = CGSize(width: block.props["width"]?.number ?? 0, height: block.props["height"]?.number ?? 0)
        return size.width > 0 && size.height > 0 ? size : nil
    }

    static func size(_ block: Block, width: CGFloat) -> CGSize {
        guard let natural = natural(block) else { return CGSize(width: width * CGFloat(block.imageScale ?? 1), height: 56) }
        let scale = block.imageScale.map { min(CGFloat($0), largest(natural)) * width / natural.width } ?? min(width / natural.width, tallest / natural.height, 1)
        return CGSize(width: natural.width * scale, height: natural.height * scale)
    }

    /// The most of the column an image can take up.
    static func largest(_ natural: CGSize) -> CGFloat { min(1, tallestShare * natural.width / natural.height) }

    /// Where the picture and its caption go.
    static func places(_ block: Block, width: CGFloat, theme: BlockTheme) -> (picture: CGRect, caption: CGRect?) {
        let size = size(block, width: width)
        func place(_ wide: CGFloat) -> CGFloat {
            switch block.imageAlignment {
            case .left: 0
            case .center: ((width - wide) / 2).rounded()
            case .right: width - wide
            }
        }
        let picture = CGRect(origin: CGPoint(x: place(size.width), y: 0), size: size)
        guard let caption = block.caption else { return (picture, nil) }
        // Under a small image the words can go on past it.
        let wide = min(max(size.width, 280), width)
        let text = Self.text(caption, block, theme), line = theme.captioned.font(.paragraph).lineHeight * 1.2
        let height = text.boundingRect(with: CGSize(width: max(wide, 1), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        return (picture, CGRect(x: place(wide), y: size.height + 4, width: wide, height: max(height, line).rounded(.up) + 6))
    }

    static func text(_ caption: RichText, _ block: Block, _ theme: BlockTheme) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: TableLayout.text(caption, isHeader: false, theme.captioned)), style = NSMutableParagraphStyle()
        style.alignment = block.imageAlignment.text
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        return text
    }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat {
        let places = Self.places(block, width: width, theme: theme)
        return places.caption?.maxY ?? places.picture.maxY
    }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { ImageBlockView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? ImageBlockView)?.show(block) }
    func focus(_ view: UIView) -> Bool { (view as? ImageBlockView)?.writeCaption() ?? false }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        let places = Self.places(block, width: rect.width, theme: theme)
        if let caption = block.caption, let place = places.caption {
            Self.text(caption, block, theme).draw(with: place.offsetBy(dx: rect.minX, dy: rect.minY + 2), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        var frame = places.picture.offsetBy(dx: rect.minX, dy: rect.minY)
        frame.size.height = min(frame.height, rect.height)
        guard let url = block.source.flatMap(image), let picture = ImageBlockView.load(url, pixels: max(frame.width, frame.height) * 3) else {
            UIColor.secondarySystemFill.setFill()
            return UIBezierPath(roundedRect: frame, cornerRadius: 6).fill()
        }
        picture.draw(in: frame)
    }
}

private extension ImageAlignment {
    var text: NSTextAlignment { self == .left ? .natural : self == .center ? .center : .right }
}

private extension BlockTheme {
    /// Smaller and quieter, for the words under an image.
    var captioned: BlockTheme {
        var theme = self
        theme.size = (size * 0.82).rounded()
        theme.text = quiet
        return theme
    }
}

final class ImageBlockView: UIView, EmbedOptions, UIContextMenuInteractionDelegate {
    private(set) weak var editor: BlockEditor?
    private(set) var block: Block
    let picture = PictureView()
    private let message = UILabel()
    private let menuButton = UIButton(type: .custom)
    let grips = [ImageGrip(isLeft: true), ImageGrip(isLeft: false)]
    private(set) var caption: CaptionField?
    private var shown: URL?
    private var loading: Task<Void, Never>?
    private var live: LiveChange?
    private var start: CGFloat = 0
    /// The caret is beside the image, which is how a tap selects it.
    var isChosen = false { didSet { if isChosen != oldValue { showTools() } } }
    private var isOver = false
    private var isHovered = false { didSet { if isHovered != oldValue { showTools() } } }

    init(_ block: Block, _ editor: BlockEditor) {
        self.editor = editor
        self.block = block
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = 8
        picture.backgroundColor = .secondarySystemFill
        picture.owner = self
        message.font = .preferredFont(forTextStyle: .footnote)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 2
        menuButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)), for: .normal)
        // The same over any picture, light or dark.
        menuButton.tintColor = .white
        menuButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        menuButton.layer.cornerRadius = 16
        menuButton.accessibilityLabel = "Image options"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self.map { $0.options + $0.lastOption } ?? []) }])
        for view in ([picture, message, menuButton] as [UIView]) + grips { addSubview(view) }
        for grip in grips {
            grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
            let twice = UITapGestureRecognizer(target: self, action: #selector(resetSize))
            twice.numberOfTapsRequired = 2
            grip.addGestureRecognizer(twice)
        }
        let twice = UITapGestureRecognizer(target: self, action: #selector(open)), once = UITapGestureRecognizer(target: self, action: #selector(choose))
        twice.numberOfTapsRequired = 2
        picture.isUserInteractionEnabled = true
        picture.addGestureRecognizer(twice)
        picture.addGestureRecognizer(once)
        picture.addInteraction(UIContextMenuInteraction(delegate: self))
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        accessibilityIdentifier = "image"
        showTools()
        show(block)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    var theme: BlockTheme { editor?.theme ?? BlockTheme() }

    func show(_ block: Block) {
        self.block = block
        if let words = block.caption {
            let field = caption ?? CaptionField(self)
            if caption == nil {
                caption = field
                addSubview(field)
            }
            field.show(words)
        } else if let field = caption {
            caption = nil
            // Undone while it was being written.
            if field.isFirstResponder { _ = (enclosingText ?? editor?.view)?.becomeFirstResponder() }
            field.removeFromSuperview()
        }
        showTools()
        setNeedsLayout()
        guard let url = editor?.imageURL(block) else {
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

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let places = ImageEmbed.places(block, width: bounds.width, theme: theme)
        picture.frame = places.picture
        message.frame = picture.frame.insetBy(dx: 12, dy: 0)
        if let place = places.caption { caption?.frame = place }
        let button = CGSize(width: 32, height: 32), room = min(8, max((picture.frame.height - button.height) / 2, 0))
        menuButton.frame = CGRect(origin: CGPoint(x: max(picture.frame.maxX - button.width - 8, picture.frame.minX), y: picture.frame.minY + room), size: button)
        for grip in grips {
            grip.frame = CGRect(x: grip.isLeft ? picture.frame.minX - 14 : picture.frame.maxX - 14, y: picture.frame.minY, width: 28, height: picture.frame.height)
            // They'd cover all of a very small one.
            if picture.frame.width < 60 { grip.frame.origin.x += grip.isLeft ? -10 : 10 }
        }
    }

    private func showTools() {
        let isShown = isChosen || isHovered || live != nil || grips.contains(where: \.isPressed), canResize = ImageEmbed.natural(block) != nil
        menuButton.isHidden = !isShown
        for grip in grips { grip.isHidden = !isShown || !canResize }
        picture.layer.borderWidth = isChosen ? 2 : 0
        picture.layer.borderColor = theme.accent.resolvedColor(with: traitCollection).cgColor
    }

    /// The space beside a narrow image is the document's.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        picture.frame.contains(point) || caption?.frame.contains(point) == true || grips.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        isOver = hover.state == .began || hover.state == .changed
        guard !isOver else { return isHovered = true }
        // Pressing the mouse ends hovering too, and what's pressed mustn't leave from under it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in if let self { self.isHovered = self.isOver } }
    }

    /// Puts the caret beside it, so what's done with the keyboard is done to the image.
    @objc func choose() {
        guard let view = enclosingText ?? editor?.view else { return }
        _ = view.becomeFirstResponder()
        view.select(.init(block.id, 1))
    }

    // MARK: Size

    private var share: CGFloat { bounds.width > 0 ? picture.frame.width / bounds.width : 1 }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let grip = pan.view as? ImageGrip else { return }
        switch pan.state {
        case .began: beginResizing()
        case .changed: resize(by: pan.translation(in: editor?.view).x * (grip.isLeft ? -1 : 1))
        case .ended, .cancelled, .failed: endResizing(keeping: pan.state == .ended)
        default: break
        }
    }

    func beginResizing() {
        live = LiveChange(editor, block.id, name: "Resize Image")
        start = picture.frame.width
    }

    /// In the middle both sides move, so the edge keeps up with the finger only if it counts twice.
    func resize(by distance: CGFloat) {
        guard bounds.width > 0 else { return }
        let scale = limited((start + distance * (block.imageAlignment == .center ? 2 : 1)) / bounds.width)
        live?.show { $0.imageScale = scale }
    }

    func endResizing(keeping: Bool) {
        live?.finish(keeping: keeping)
        live = nil
        showTools()
    }

    private func limited(_ scale: CGFloat) -> Double { Double(max(min(scale, ImageEmbed.natural(block).map { ImageEmbed.largest($0) } ?? 1), 0.1)) }

    /// From VoiceOver, a tenth of the column at a time.
    func step(_ step: CGFloat) {
        let scale = limited(((share * 10).rounded() + step) / 10)
        editor?.change(block.id, name: "Resize Image") { $0.imageScale = scale }
    }

    @objc func resetSize() { editor?.change(block.id, name: "Resize Image") { $0.imageScale = nil } }

    // MARK: Caption

    /// Puts the caret in the caption, making one if there's none.
    @discardableResult
    func writeCaption() -> Bool {
        if block.caption == nil {
            editor?.change(block.id, name: "Add Caption") { $0.caption = RichText() }
            if let block = editor?.block(block.id) { show(block) }
            editor?.view.layoutIfNeeded()
            enclosingText?.layoutIfNeeded()
            layoutIfNeeded()
        }
        guard let caption, caption.becomeFirstResponder() else { return false }
        caption.selectedRange = NSRange(location: caption.textStorage.length, length: 0)
        caption.keepInSight()
        return true
    }

    /// Keeps the caption, and shows it at once.
    func put(_ words: RichText, name: String, joining: String? = nil) {
        editor?.change(block.id, name: name, joining: joining) { $0.caption = words }
        if let block = editor?.block(block.id) { show(block) }
    }

    /// One left empty goes again.
    func finishCaption() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let caption = self.caption, !caption.isFirstResponder, self.editor?.block(self.block.id)?.caption?.isEmpty == true else { return }
            self.editor?.change(self.block.id, undoable: false) { $0.caption = nil }
        }
    }

    private func describe() {
        let alert = UIAlertController(title: "Describe this image", message: "VoiceOver reads this to people who can’t see it.", preferredStyle: .alert), id = block.id
        alert.addTextField { [block] field in
            field.text = block.text.plain
            field.placeholder = "Description"
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let done = UIAlertAction(title: "Done", style: .default) { [weak self, weak alert] _ in
            let words = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self?.editor?.change(id, name: "Describe Image") { $0.text = RichText(words) }
        }
        alert.addAction(done)
        alert.preferredAction = done
        editor?.view.present(alert)
    }

    // MARK: Menu

    private func action(_ title: String, _ symbol: String, _ attributes: UIMenuElement.Attributes = [], state: UIMenuElement.State = .off, _ run: @escaping (ImageBlockView) -> Void) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol), attributes: attributes, state: state) { [weak self] _ in if let self { run(self) } }
    }

    var options: [UIMenuElement] {
        let align = UIMenu(title: "Align", image: UIImage(systemName: block.imageAlignment.symbol), children: ImageAlignment.allCases.map { align in
            action(align.title, align.symbol, state: block.imageAlignment == align ? .on : .off) { $0.align(align) }
        })
        // Once the menu has gone, or it takes the caret back with it.
        let caption = action(block.caption == nil ? "Add caption" : "Edit caption", "text.below.photo") { view in DispatchQueue.main.async { view.writeCaption() } }
        let size = block.imageScale == nil ? [] : [action("Automatic size", "arrow.uturn.backward") { $0.resetSize() }]
        let replace = editor?.onReplaceImage == nil ? [] : [action("Replace", "photo.on.rectangle") { $0.editor?.onReplaceImage?($0.block.id) }]
        return [
            UIMenu(options: .displayInline, children: [action("Full screen", "arrow.up.left.and.arrow.down.right", shown == nil ? .disabled : []) { $0.open() }]),
            UIMenu(options: .displayInline, children: [align] + size + [caption, action("Description", "text.bubble") { $0.describe() }] + replace),
        ]
    }

    /// The options of any block have this already.
    private var lastOption: [UIMenuElement] {
        [UIMenu(options: .displayInline, children: [action(BlockCommand.delete.title, BlockCommand.delete.symbol, .destructive) { $0.editor?.view.delete($0.block.id) }])]
    }

    func align(_ align: ImageAlignment) { editor?.change(block.id, name: "Align Image") { $0.imageAlignment = align } }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(actionProvider: { [weak self] _ in self.map { UIMenu(children: $0.options + $0.lastOption) } })
    }

    @objc func open() {
        guard let shown, let editor else { return }
        editor.view.present(ImageViewer(shown, showing: picture.image, label: picture.accessibilityLabel, editor))
    }

    // MARK: VoiceOver

    var spoken: (label: String, value: String) {
        let words = [block.text, block.caption ?? RichText()].first { !$0.isEmpty }?.plain
        return (words ?? "Image", "\(Int((share * 100).rounded())) per cent of the width")
    }

    var spokenActions: [UIAccessibilityCustomAction] {
        func action(_ name: String, _ run: @escaping (ImageBlockView) -> Void) -> UIAccessibilityCustomAction {
            UIAccessibilityCustomAction(name: name) { [weak self] _ in if let self { run(self) }; return true }
        }
        return [action("Full screen") { $0.open() }] + ImageAlignment.allCases.filter { $0 != block.imageAlignment }.map { align in action("Align \(align.title.lowercased())") { $0.align(align) } }
            + [action(block.caption == nil ? "Add caption" : "Edit caption") { $0.writeCaption() }, action("Description") { $0.describe() }, action("Delete") { $0.editor?.view.delete($0.block.id) }]
    }
}

/// The picture itself, which is what VoiceOver finds.
final class PictureView: UIImageView {
    weak var owner: ImageBlockView?

    override var isAccessibilityElement: Bool { get { true } set {} }
    override var accessibilityTraits: UIAccessibilityTraits { get { owner.flatMap { ImageEmbed.natural($0.block) } == nil ? .image : [.image, .adjustable] } set {} }
    override var accessibilityLabel: String? { get { owner?.spoken.label } set {} }
    override var accessibilityValue: String? { get { owner?.spoken.value } set {} }
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? { get { owner?.spokenActions } set {} }
    override func accessibilityIncrement() { owner?.step(1) }
    override func accessibilityDecrement() { owner?.step(-1) }
}

/// The bar at the side of an image that makes it bigger or smaller.
final class ImageGrip: UIView, UIPointerInteractionDelegate {
    let isLeft: Bool
    private(set) var isPressed = false
    private let bar = UIView()

    init(isLeft: Bool) {
        self.isLeft = isLeft
        super.init(frame: .zero)
        bar.isUserInteractionEnabled = false
        bar.backgroundColor = .white
        bar.layer.cornerRadius = 3
        bar.layer.borderWidth = 1
        bar.layer.borderColor = UIColor.black.withAlphaComponent(0.35).cgColor
        addSubview(bar)
        addInteraction(UIPointerInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { isPressed = true }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { isPressed = false }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { isPressed = false }

    override func layoutSubviews() {
        super.layoutSubviews()
        bar.bounds.size = CGSize(width: 6, height: min(44, max(bounds.height * 0.5, 14)))
        // Just inside the picture's edge.
        bar.center = CGPoint(x: bounds.midX + (isLeft ? 9 : -9), y: bounds.midY)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        let style = UIPointerStyle(shape: .verticalBeam(length: 24))
        style.accessories = [.arrow(.left), .arrow(.right)]
        return style
    }
}

/// The words under an image.
final class CaptionField: WordField {
    private weak var image: ImageBlockView?
    private let hint = UILabel()

    init(_ image: ImageBlockView) {
        self.image = image
        super.init(image.editor, inset: UIEdgeInsets(top: 2, left: 0, bottom: 4, right: 0))
        accessibilityLabel = "Caption"
        accessibilityIdentifier = "caption"
        hint.text = "Write a caption"
        hint.isAccessibilityElement = false
        addSubview(hint)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override var theme: BlockTheme { super.theme.captioned }
    override var home: UUID? { image?.block.id }
    override var alignment: NSTextAlignment { image?.block.imageAlignment.text ?? .natural }

    override func show(_ text: RichText) {
        super.show(text)
        hint.isHidden = textStorage.length > 0
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hint.font = theme.font(.paragraph)
        hint.textColor = theme.faint
        hint.textAlignment = alignment
        hint.frame = CGRect(x: 0, y: textContainerInset.top, width: bounds.width, height: hint.font.lineHeight)
    }

    override func typed() {
        hint.isHidden = textStorage.length > 0
        if image?.block.caption != content { image?.put(content, name: "Typing", joining: "caption") }
    }

    override func put(_ text: RichText, name: String) {
        // One line of thought, so it stays in one piece in Markdown too.
        image?.put(text.changing(0..<text.length) { $0.text = $0.text.replacingOccurrences(of: "\n", with: " ") }, name: name)
    }

    override func deleteBackward() {
        guard textStorage.length == 0, markedTextRange == nil else { return super.deleteBackward() }
        // Nothing left to delete but the caption itself.
        image?.choose()
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        image?.finishCaption()
        return true
    }

    override func breakLine() { returnPressed() }
    override func returnPressed() { if let home { view?.leave(home, up: false) } }
    override func goOn() { returnPressed() }
    override func goBack() { image?.choose() }
    override func goUp() { image?.choose() }
    override func goDown() { returnPressed() }
    override func escape() { image?.choose() }
}
#endif
