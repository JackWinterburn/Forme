#if canImport(UIKit)
import FormeModel
import PDFKit
import UIKit

/// A file kept with the document: its name and size, and under them its pages or its player if it's shown in place.
struct FileEmbed: BlockEmbed {
    var isInteractive: Bool { true }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { FileLayout(AttachedFile(block), width: width, CardLook(theme)).height }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { FileBlockView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? FileBlockView)?.show(block) }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        let look = CardLook(theme), file = AttachedFile(block), layout = FileLayout(file, width: rect.width, look)
        layout.drawHeader(file, file.facts, at: rect.origin, look)
        if let content = layout.content?.offsetBy(dx: rect.minX, dy: rect.minY) {
            switch file.sort {
            case .pdf:
                let place = layout.page(in: content)
                if let page = image(file.source).flatMap({ PDFDocument(url: $0) })?.page(at: 0) { PDFPainter.draw(page, in: place) } else { look.symbol("doc.richtext", 40, theme.faint, centred: place) }
                if let pages = file.pages, pages > 1, let controls = layout.controls {
                    let text = "Page 1 of \(pages)", place = controls.offsetBy(dx: rect.minX, dy: rect.minY), width = (text as NSString).size(withAttributes: [.font: look.small]).width
                    look.draw(text, look.small, theme.quiet, in: CGRect(x: place.midX - width / 2, y: place.minY + 6, width: width + 2, height: look.small.lineHeight + 1))
                }
            case .video:
                if let poster = file.poster.flatMap(image).flatMap({ ImageBlockView.load($0, pixels: 1400) }) {
                    CardLook.fill(content, with: poster, corners: [.bottomLeft, .bottomRight])
                } else {
                    UIColor.secondarySystemFill.setFill()
                    UIBezierPath(roundedRect: content, byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: CardLook.corner, height: CardLook.corner)).fill()
                }
                look.symbol("play.circle.fill", 44, .white, centred: content)
            case .audio:
                let line = CGRect(x: content.minX + 56, y: content.midY - 1.5, width: max(content.width - 56 - CardLook.padding, 0), height: 3)
                look.symbol("play.circle.fill", 24, theme.faint, centred: CGRect(x: content.minX + 6, y: content.minY, width: 44, height: content.height))
                theme.fill.setFill()
                UIBezierPath(roundedRect: line, cornerRadius: 1.5).fill()
            case .other: break
            }
        }
        look.frame(rect)
    }
}

/// Where the parts of a file go.
@MainActor
struct FileLayout {
    static let controlsHeight: CGFloat = 44

    let height: CGFloat
    let header: CGRect
    /// Pages, a picture or a player.
    let content: CGRect?
    /// For turning pages.
    let controls: CGRect?
    private let pageSize: CGSize

    init(_ file: AttachedFile, width: CGFloat, _ look: CardLook) {
        let tall = max((look.title.lineHeight + look.small.lineHeight + 2 + CardLook.padding * 2).rounded(.up), 56)
        header = CGRect(x: 0, y: 0, width: width, height: tall)
        guard file.isInline else {
            (content, controls, height, pageSize) = (nil, nil, tall, .zero)
            return
        }
        let ratio = file.size.map { $0.height / $0.width }
        switch file.sort {
        case .pdf:
            let ratio = min(max(ratio ?? 1.414, 0.1), 10), wide = max(min(width - CardLook.padding * 2, 600 / ratio), 1)
            pageSize = CGSize(width: wide.rounded(), height: (wide * ratio).rounded())
            let area = CGRect(x: 0, y: tall, width: width, height: pageSize.height + CardLook.padding * 2)
            content = area
            controls = (file.pages ?? 1) > 1 ? CGRect(x: 0, y: area.maxY, width: width, height: max(Self.controlsHeight, look.small.lineHeight + 16)) : nil
            height = (controls ?? area).maxY
        case .video:
            pageSize = .zero
            content = CGRect(x: 0, y: tall, width: width, height: min(width * min(max(ratio ?? 0.5625, 0.1), 10), 480).rounded())
            controls = nil
            height = content!.maxY
        case .audio:
            pageSize = .zero
            content = CGRect(x: 0, y: tall, width: width, height: max(48, look.small.lineHeight + 20).rounded())
            controls = nil
            height = content!.maxY
        case .other: (content, controls, height, pageSize) = (nil, nil, tall, .zero)
        }
    }

    func page(in content: CGRect) -> CGRect { CGRect(x: (content.midX - pageSize.width / 2).rounded(), y: content.minY + CardLook.padding, width: pageSize.width, height: pageSize.height) }

    func drawHeader(_ file: AttachedFile, _ detail: String, symbol: String? = nil, at origin: CGPoint, _ look: CardLook) {
        let pad = CardLook.padding, icon = min(look.title.pointSize * 1.8, 44), lines = look.title.lineHeight + 2 + look.small.lineHeight
        let top = origin.y + (header.height - lines) / 2, left = origin.x + pad + icon + 10, wide = max(header.width - pad - icon - 10 - CardLook.button, 20)
        look.symbol(symbol ?? file.symbol, icon * 0.72, look.theme.accent, centred: CGRect(x: origin.x + pad, y: origin.y, width: icon, height: header.height))
        look.draw(file.name.isEmpty ? "File" : file.name, look.title, look.theme.text, in: CGRect(x: left, y: top, width: wide, height: look.title.lineHeight.rounded(.up)), cut: .byTruncatingMiddle)
        look.draw(detail, look.small, look.theme.quiet, in: CGRect(x: left, y: top + look.title.lineHeight + 2, width: wide, height: look.small.lineHeight.rounded(.up)), cut: .byTruncatingTail)
    }
}

extension AttachedFile {
    /// Such as "PDF, 12 pages, 3 MB".
    @MainActor var facts: String {
        var parts = [kindName]
        if let pages { parts.append(pages == 1 ? "1 page" : "\(pages) pages") }
        if let duration { parts.append(PlayTime.text(duration)) }
        if bytes > 0 { parts.append(bytes.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: ", ")
    }

    private var kindName: String {
        switch sort {
        case .pdf: "PDF"
        case .audio: "Audio"
        case .video: "Video"
        case .other:
            // The system's names are long, and in the reader's language already.
            if let name = type?.localizedDescription { name.prefix(1).uppercased() + name.dropFirst() } else { (fileName as NSString).pathExtension.isEmpty ? "File" : "\((fileName as NSString).pathExtension.uppercased()) file" }
        }
    }

    var symbol: String {
        switch sort {
        case .pdf: "doc.richtext"
        case .audio: "waveform"
        case .video: "film"
        case .other: type?.conforms(to: .image) == true ? "photo" : type?.conforms(to: .archive) == true ? "doc.zipper" : type?.conforms(to: .spreadsheet) == true ? "tablecells" : "doc"
        }
    }

    /// Whether there's a way to show it in place, which was worked out when it was added.
    public var canBeInline: Bool {
        switch sort {
        case .pdf: size != nil
        case .audio, .video: duration != nil
        case .other: false
        }
    }
}

final class FileBlockView: CardView {
    private(set) var state = BlockFileState.ready
    private(set) var content: (UIView & FileContent)?
    private let message = UILabel()
    private var waiting: Task<Void, Never>?
    private var isAsked = false
    var file: AttachedFile { AttachedFile(block) }

    override init(_ block: Block, _ editor: BlockEditor) {
        super.init(block, editor)
        message.numberOfLines = 0
        message.textAlignment = .center
        message.backgroundColor = .secondarySystemFill
        message.isAccessibilityElement = false
        addSubview(message)
        face.accessibilityTraits = .button
        face.accessibilityIdentifier = "file"
        face.paint = { [weak self] rect in
            guard let self else { return }
            FileLayout(self.file, width: rect.width, self.look).drawHeader(self.file, self.detail, symbol: self.symbol, at: .zero, self.look)
        }
        show(block)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func show(_ block: Block) {
        let isOther = block.source != self.block.source
        super.show(block)
        if isOther { dropContent() }
        check()
    }

    // MARK: Whether it's here

    /// Looks for the file again, and keeps looking for as long as it's not here and this is on screen.
    func check() {
        guard let media = editor?.media else { return }
        state = media.state(file.source)
        if state == .ready { isAsked = false }
        arrange()
        refresh()
        waiting?.cancel()
        waiting = nil
        guard state != .ready, window != nil else { return }
        waiting = Task { [weak self] in
            for seconds in [2.0, 3, 5, 8, 13] + Array(repeating: 20.0, count: 60) {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { return }
                if self.editor?.media.state(self.file.source) != self.state { return self.check() }
            }
        }
    }

    private var detail: String {
        switch state {
        case .ready: file.facts
        case .away: isAsked ? "Downloading…" : "In iCloud. Tap to download."
        case .unsynced: "Hasn’t synced to this device yet"
        case .missing: "This file is missing"
        }
    }

    private var symbol: String? {
        switch state {
        case .ready: nil
        case .away: "icloud.and.arrow.down"
        case .unsynced: "icloud"
        case .missing: "exclamationmark.triangle"
        }
    }

    override func refresh() {
        super.refresh()
        face.accessibilityLabel = "\(file.name.isEmpty ? "File" : file.name), \(detail)"
        face.accessibilityHint = state == .ready ? "Opens the file" : state == .away ? "Downloads the file" : "Says more"
        message.text = state == .ready ? nil : detail
        message.font = look.small
        message.textColor = theme.quiet
    }

    // MARK: What's shown in place

    private func arrange() {
        guard state == .ready, file.isInline, let editor, let url = editor.image(file.source) else { return dropContent() }
        if let content { return content.show(file) }
        let new: UIView & FileContent
        switch file.sort {
        case .pdf: new = PDFPager(url, file, theme) { [weak self] in self?.open() }
        case .audio: new = AudioPlayerView(url, file, editor)
        case .video: new = VideoPlayerView(url, file, editor)
        case .other: return
        }
        content = new
        insertSubview(new, belowSubview: more)
    }

    private func dropContent() {
        (content as? BlockPlayer)?.stop()
        content?.removeFromSuperview()
        content = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, state != .ready { check() }
        if window == nil { waiting?.cancel() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = FileLayout(file, width: bounds.width, look)
        face.frame = layout.header
        let rest = layout.content.map { layout.controls?.union($0) ?? $0 }
        content?.frame = rest ?? .zero
        message.isHidden = rest == nil || content != nil
        message.frame = rest ?? .zero
        more.frame = CGRect(x: bounds.width - CardLook.button - 4, y: (layout.header.height - CardLook.button) / 2, width: CardLook.button, height: CardLook.button)
    }

    // MARK: Opening

    /// Shows the file, or says why it can't.
    override func open() {
        guard let editor else { return }
        // It can have come or gone since it was last looked for.
        check()
        let name = file.name.isEmpty ? "This file" : "“\(file.name)”"
        switch state {
        case .ready:
            editor.media.pause()
            if let url = editor.image(file.source) { editor.view.present(FilePreview(url, title: file.name)) }
        case .away:
            isAsked = true
            editor.media.download?(file.source)
            refresh()
        case .unsynced: editor.media.tell("\(name) hasn’t arrived yet", "It was added on another device, and will open here once it has synced. Both devices need a connection, and the other one may have to be awake.")
        case .missing: editor.media.tell("\(name) is missing", "The file isn’t with this document any more. If you have another copy, add it again and delete this one.")
        }
    }

    private func share() {
        guard let editor, let url = editor.image(file.source) else { return }
        FileSharing.share(url, as: file.fileName, from: more, editor)
    }

    override var options: [UIMenuElement] {
        guard let editor else { return [] }
        let id = block.id
        var actions: [UIMenuElement] = []
        if state == .ready {
            actions = [action("Open", "arrow.up.left.and.arrow.down.right") { [weak self] in self?.open() }, action(FileSharing.title, FileSharing.symbol) { [weak self] in self?.share() }]
        } else if state == .away {
            actions = [action("Download", "icloud.and.arrow.down") { [weak self] in self?.open() }]
        }
        if file.canBeInline {
            let title = file.isInline ? "Show as a file" : file.sort == .pdf ? "Show pages here" : "Show player here", isInline = file.isInline
            actions.append(action(title, isInline ? "rectangle.compress.vertical" : "rectangle.expand.vertical") { [weak editor] in editor?.change(id, name: title) { $0.file?.isInline = !isInline } })
        }
        return actions.isEmpty ? [] : [UIMenu(options: .displayInline, children: actions)]
    }
}

/// A file's pages or its player.
@MainActor
protocol FileContent {
    func show(_ file: AttachedFile)
}
#endif
