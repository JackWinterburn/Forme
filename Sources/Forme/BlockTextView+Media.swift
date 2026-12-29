#if canImport(UIKit)
import FormeModel
import UIKit

/// Offers to show a link that's just been pasted as a bookmark. It goes as soon as anything else is done.
final class BookmarkOffer: UIButton {
    let block: UUID
    let words: RichText
    /// What the link is in, which may be a column.
    weak var text: BlockTextView?

    init(_ block: UUID, _ words: RichText, _ theme: BlockTheme, onPick: @escaping () -> Void) {
        (self.block, self.words) = (block, words)
        super.init(frame: .zero)
        var look = UIButton.Configuration.plain()
        look.title = "Show as bookmark"
        look.image = UIImage(systemName: "bookmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
        look.imagePadding = 6
        look.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 14)
        look.baseForegroundColor = theme.accent
        look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var words = $0; words.font = .preferredFont(forTextStyle: .footnote); return words }
        look.background.backgroundColor = .secondarySystemBackground
        look.background.strokeColor = .separator
        look.background.strokeWidth = 1
        look.cornerStyle = .capsule
        configuration = look
        isPointerInteractionEnabled = true
        accessibilityIdentifier = "bookmarkOffer"
        addAction(UIAction { _ in onPick() }, for: .touchUpInside)
        sizeToFit()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Small to look at, but not to press.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -6, dy: min((bounds.height - 44) / 2, 0)).contains(point) }
}

extension BlockTextView {
    // MARK: Making a bookmark

    func askForBookmark() {
        let alert = UIAlertController(title: "Add a web bookmark", message: "The page is looked up once, for its title and picture.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "example.com"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let done = UIAlertAction(title: "Add", style: .default) { [weak self, weak alert] _ in
            let typed = alert?.textFields?.first?.text ?? ""
            guard let address = Self.webAddress(typed) else {
                if !typed.isEmpty { self?.editor?.media.tell("That isn’t a web address", "It should look like example.com or https://example.com/page.") }
                return
            }
            self?.editor?.insertBookmark(address)
        }
        alert.addAction(done)
        alert.preferredAction = done
        present(alert)
    }

    /// The address of a page from what someone typed.
    static func webAddress(_ typed: String) -> String? {
        address(typed, ["http", "https"]).flatMap { Bookmark($0).url == nil ? nil : $0 }
    }

    /// Takes in a web address by itself on an empty line: as a link, with the choice of a bookmark. False if it's anything else.
    func insert(address text: String) -> Bool {
        let range = editable(selectedRange), info = info(at: range.location), typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard range.length == 0, info.kind == .paragraph, paragraph(at: range.location).length == 1, typed.contains("://") || typed.hasPrefix("www."),
              let link = Self.webAddress(typed) else { return false }
        insert([Block(.paragraph, RichText([.init(typed, link: link)]), indent: info.indent, props: info.block(RichText()).colorProps)])
        offerBookmark()
        return true
    }

    private func offerBookmark() {
        root.offer?.removeFromSuperview()
        let id = info(at: selectedRange.location).id
        guard editor?.media.lookUp != nil, let words = block(id)?.text else { return }
        let button = BookmarkOffer(id, words, theme) { [weak self] in self?.showAsBookmark(id) }
        button.text = self
        root.offer = button
        // Not in a column, which ends where its words do.
        root.addSubview(button)
        root.setNeedsLayout()
        UIAccessibility.post(notification: .announcement, argument: "Pasted a link. It can be shown as a bookmark.")
    }

    /// Under the link, until the caret leaves it or the words change.
    func layoutOffer() {
        if isPart { return root.layoutOffer() }
        guard let offer else { return }
        guard let text = offer.text, text.isDescendant(of: self), editor?.text === text, let caret = text.caret(offering: offer) else {
            offer.removeFromSuperview()
            return self.offer = nil
        }
        guard caret.minY.isFinite, caret.height.isFinite else { return }
        let place = convert(caret, from: text), left = convert(CGPoint(x: text.textContainerInset.left + BlockTheme.inset(.paragraph, indent: text.info(at: text.selectedRange.location).indent), y: 0), from: text).x
        offer.frame.origin = CGPoint(x: min(left, max(bounds.width - offer.bounds.width - 8, 8)), y: place.maxY + 6)
        bringSubviewToFront(offer)
    }

    /// Where the caret is, if it's still at the end of the link as it was pasted.
    private func caret(offering offer: BookmarkOffer) -> CGRect? {
        guard selectedRange.length == 0, info(at: selectedRange.location).id == offer.block, let range = range(of: offer.block), block(offer.block)?.text == offer.words,
              selectedRange.location == NSMaxRange(range) - 1, let end = position(from: beginningOfDocument, offset: selectedRange.location) else { return nil }
        return caretRect(for: end)
    }

    // MARK: To and from a link

    func showAsBookmark(_ id: UUID) {
        guard let range = range(of: id), let link = block(id)?.onlyLink else { return }
        let next = NSMaxRange(range) < string.length ? info(at: NSMaxRange(range)) : nil
        edit(range, name: "Show as Bookmark") { blocks in
            var bookmark = Bookmark(link)
            // Words of its own are a better name than nothing, until the page gives one.
            let words = blocks[0].text.plain
            if words != link, Self.webAddress(words) == nil { bookmark.title = words }
            var card = Block.bookmark(bookmark)
            (card.id, card.indent, card.background) = (id, blocks[0].indent, blocks[0].background)
            if let next, next.kind.isText {
                blocks = [card]
                return Selection(next.id, 0)
            }
            let after = Block(indent: card.indent)
            blocks = [card, after]
            return Selection(after.id, 0)
        }
        editor?.media.look(up: id)
    }

    func turnIntoLink(_ id: UUID) {
        guard let range = range(of: id), let address = block(id)?.bookmark?.url?.absoluteString else { return }
        edit(range, name: "Turn into Link") { blocks in
            let old = blocks[0], words = old.bookmark?.name ?? address
            blocks[0] = Block(id: id, .paragraph, RichText([.init(words, link: address)]), indent: old.indent, props: old.colorProps)
            return Selection(id, .max)
        }
    }

    /// For the options of a line that's only a link.
    func linkOptions(_ id: UUID) -> [UIMenuElement] {
        guard editor?.media.lookUp != nil, block(id)?.onlyLink != nil else { return [] }
        return [UIAction(title: "Show as bookmark", image: UIImage(systemName: "bookmark")) { [weak self] _ in self?.showAsBookmark(id) }]
    }

    // MARK: Copying

    /// The largest file that goes on the clipboard, and the most altogether. It all has to be in memory.
    private static let mostCarried = (each: 10_000_000, all: 25_000_000)

    /// What another document needs along with blocks copied from this one: small files themselves, and where to find the rest.
    func carried(_ blocks: [Block]) -> (files: [String: Data], places: [String: String]) {
        var files: [String: Data] = [:], places: [String: String] = [:], total = 0
        for source in Set(blocks.flatMap(\.files)).sorted() {
            guard let url = editor?.image(source), url.isFileURL, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { continue }
            if size <= Self.mostCarried.each, total + size <= Self.mostCarried.all, let data = try? Data(contentsOf: url) {
                files[source] = data
                total += size
            } else {
                places[source] = url.path
            }
        }
        return (files, places)
    }

    /// Has the app keep the files that came with pasted blocks, except for any this document has already.
    func take(_ files: [String: Data], _ places: [String: String]) {
        func isHere(_ source: String) -> Bool { editor?.image(source).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        for (source, data) in files where !isHere(source) { editor?.onImageFile?(source, data) }
        for (source, path) in places where !isHere(source) { editor?.media.copy?(source, URL(filePath: path)) }
    }

    /// Hands over files from the clipboard, if that's what's on it.
    func pasteFiles(_ board: UIPasteboard) -> Bool {
        guard editor?.media.take != nil, FileIntake.isFile(board.types) else { return false }
        FileIntake.load(board.itemProviders.filter { FileIntake.isFile($0.registeredTypeIdentifiers) }) { [weak self] urls in self?.took(urls) }
        return true
    }

    func took(_ urls: [URL]) {
        guard !urls.isEmpty else { editor?.media.tell("That couldn’t be added", "Folders and some kinds of file can’t be taken in. Compress a folder first, or choose the file with /file."); return }
        editor?.media.take?(urls)
    }
}
#endif
