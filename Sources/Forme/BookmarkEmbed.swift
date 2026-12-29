#if canImport(UIKit)
import FormeModel
import UIKit

struct BookmarkEmbed: BlockEmbed {
    var isInteractive: Bool { true }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { BookmarkLayout(Bookmark(block), width: width, CardLook(theme)).height }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { BookmarkBlockView(block, editor) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? BookmarkBlockView)?.show(block) }
    func address(_ block: Block) -> URL? { Bookmark(block).url }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        let look = CardLook(theme), bookmark = Bookmark(block), layout = BookmarkLayout(bookmark, width: rect.width, look)
        if let place = layout.picture?.offsetBy(dx: rect.minX, dy: rect.minY) {
            if let picture = bookmark.picture.flatMap(image).flatMap({ ImageBlockView.load($0, pixels: 700) }) {
                CardLook.fill(place, with: picture, corners: [.topRight, .bottomRight])
            } else {
                look.symbol("photo", 22, theme.faint, centred: place)
            }
        }
        layout.draw(bookmark, at: rect.origin, look)
        look.frame(rect)
    }
}

/// Where the parts of a bookmark go. Words on the left, the picture on the right if there's room.
@MainActor
struct BookmarkLayout {
    let height: CGFloat
    let title: CGRect, detail: CGRect?, site: CGRect?, picture: CGRect?
    /// What to say under the title. A page that told us nothing has its address there.
    private static func detail(_ bookmark: Bookmark) -> String { bookmark.hasDetails ? bookmark.description : bookmark.address }
    private static func title(_ bookmark: Bookmark) -> String { bookmark.title.isEmpty ? bookmark.siteName : bookmark.title }

    init(_ bookmark: Bookmark, width: CGFloat, _ look: CardLook) {
        let pad = CardLook.padding
        // Large text needs the room more than a picture does.
        let across = bookmark.picture == nil || width < look.title.lineHeight * 12 ? 0 : min(width * 0.32, 230).rounded()
        // The options go over the picture, or beside the title.
        let words = max(width - across - pad * 2 - (across > 0 ? 0 : CardLook.button - pad), 40)
        title = CGRect(x: pad, y: pad, width: words, height: look.height(Self.title(bookmark), look.title, width: words, lines: 2))
        var bottom = title.maxY
        let about = Self.detail(bookmark)
        if about.isEmpty { detail = nil } else {
            detail = CGRect(x: pad, y: bottom + 3, width: words, height: look.height(about, look.small, width: words, lines: 2))
            bottom = detail!.maxY
        }
        if bookmark.title.isEmpty { site = nil } else {
            site = CGRect(x: pad, y: bottom + 6, width: words, height: look.small.lineHeight.rounded(.up))
            bottom = site!.maxY
        }
        height = max(bottom + pad, across > 0 ? 96 : 0)
        picture = across > 0 ? CGRect(x: width - across, y: 0, width: across, height: height) : nil
    }

    func draw(_ bookmark: Bookmark, at origin: CGPoint, isLoading: Bool = false, _ look: CardLook) {
        func place(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: origin.x, dy: origin.y) }
        look.draw(Self.title(bookmark), look.title, look.theme.text, in: place(title))
        if let detail { look.draw(isLoading ? "Getting details…" : Self.detail(bookmark), look.small, look.theme.quiet, in: place(detail)) }
        guard let site else { return }
        let rect = place(site), size = look.small.pointSize
        look.symbol("globe", size * 0.9, look.theme.quiet, centred: CGRect(x: rect.minX, y: rect.minY, width: size, height: rect.height))
        look.draw(bookmark.siteName, look.small, look.theme.quiet, in: CGRect(x: rect.minX + size + 6, y: rect.minY, width: rect.width - size - 6, height: rect.height), cut: .byTruncatingTail)
    }
}

final class BookmarkBlockView: CardView {
    private let picture = UIImageView()
    private var shown: String?
    private var loading: Task<Void, Never>?
    private var bookmark: Bookmark { Bookmark(block) }

    override init(_ block: Block, _ editor: BlockEditor) {
        super.init(block, editor)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.backgroundColor = .secondarySystemFill
        insertSubview(picture, belowSubview: more)
        face.accessibilityTraits = .link
        face.accessibilityIdentifier = "bookmark"
        face.paint = { [weak self] rect in
            guard let self else { return }
            BookmarkLayout(self.bookmark, width: rect.width, self.look).draw(self.bookmark, at: .zero, isLoading: self.isLoading, self.look)
        }
        show(block)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    private var isLoading: Bool { editor?.media.loading.contains(block.id) == true }

    override func refresh() {
        super.refresh()
        let said = [bookmark.name, bookmark.description, bookmark.siteName].filter { !$0.isEmpty }.joined(separator: ", ")
        face.accessibilityLabel = isLoading ? "Web bookmark, getting details, \(bookmark.address)" : "Web bookmark, \(said)"
        editor?.media.complete(block)
        loadPicture()
    }

    func loadPicture() {
        guard let source = bookmark.picture, let url = editor?.image(source) else {
            (picture.image, shown) = (nil, nil)
            return
        }
        guard source != shown || (picture.image == nil && loading == nil) else { return }
        if source != shown { picture.image = nil }
        shown = source
        loading?.cancel()
        loading = Task { [weak self] in
            // It may still be on its way from the device that made this.
            for attempt in 0..<5 {
                let image = await Task.detached(priority: .userInitiated) { ImageBlockView.load(url, pixels: 700) }.value
                guard !Task.isCancelled else { return }
                if let image { self?.picture.image = image; break }
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 2))
                guard !Task.isCancelled else { return }
            }
            self?.loading = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        face.frame = bounds
        let place = BookmarkLayout(bookmark, width: bounds.width, look).picture
        picture.isHidden = place == nil
        picture.frame = place ?? .zero
        guard place != nil else {
            more.backgroundColor = nil
            return more.tintColor = theme.quiet
        }
        // Over a picture it needs something behind it.
        more.frame = CGRect(x: bounds.width - 40, y: 8, width: 32, height: 32)
        more.tintColor = .white
        more.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        more.layer.cornerRadius = 16
    }

    override func open() { if let url = bookmark.url { editor?.onOpenLink(url) } }

    override var options: [UIMenuElement] {
        guard let editor, bookmark.url != nil else { return [] }
        let id = block.id, address = bookmark.address, name = bookmark.name
        let refresh = editor.media.lookUp == nil || isLoading ? [] : [action("Refresh", "arrow.clockwise") { [weak editor] in editor?.media.look(up: id, again: true) }]
        return [UIMenu(options: .displayInline, children: [
            action("Open link", "safari") { [weak self] in self?.open() },
            action("Copy link", "doc.on.doc") { [weak editor] in editor?.copyLink(address, title: name) },
        ] + refresh + [action("Turn into link", "link") { [weak editor] in editor?.text(holding: id)?.turnIntoLink(id) }])]
    }
}
#endif
