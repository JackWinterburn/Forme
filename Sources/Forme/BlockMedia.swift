#if canImport(UIKit)
import AVFoundation
import FormeModel
import UIKit

/// Whether a file that a block needs can be used.
public enum BlockFileState: Sendable {
    case ready
    /// Known about, but not brought to this device. `BlockMedia.download` asks for it.
    case away
    /// Added on another device, and not heard of here yet.
    case unsynced
    case missing
}

/// What bookmarks and attached files need from the app, which looks after the files as it does for images: `BlockEditor.image`
/// finds one by its name.
@MainActor
public final class BlockMedia {
    /// What sort of file someone asked to add.
    public enum Choice: Sendable { case any, pdf, recording }

    /// Looks a web page up for a bookmark, and keeps its picture. Called only when someone makes a bookmark or refreshes one,
    /// never to show one. Without this, bookmarks show their address.
    public var lookUp: ((URL) async throws -> Bookmark)?
    /// Someone asked to add a file. Choose one, keep it, then call `BlockEditor.insertFiles`.
    public var choose: ((Choice) -> Void)?
    /// Files dropped or pasted in, copied to a temporary folder each. Keep them, then call `BlockEditor.insertFiles`.
    public var take: (([URL]) -> Void)?
    /// Blocks pasted from another document need a file that was too large to bring along. Copy it from where that document has it.
    public var copy: ((_ source: String, URL) -> Void)?
    /// Asks for a file that's away.
    public var download: ((_ source: String) -> Void)?
    public lazy var state: (_ source: String) -> BlockFileState = { [weak self] source in
        self?.editor?.image(source).map { FileManager.default.fileExists(atPath: $0.path) } == true ? .ready : .missing
    }

    private(set) weak var editor: BlockEditor?
    private(set) var loading: Set<UUID> = []
    /// What was found, for a bookmark whose making is undone and redone.
    private var found: [UUID: Bookmark] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private let players = NSHashTable<UIView>.weakObjects()
    private nonisolated(unsafe) var leaving: NSObjectProtocol?
    /// The last thing somebody had to be told.
    private(set) var told: String?

    init() {
        // The system would cut the sound off, and start it again by itself later.
        leaving = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
        }
    }

    deinit { if let leaving { NotificationCenter.default.removeObserver(leaving) } }

    func attach(_ editor: BlockEditor) { self.editor = editor }

    /// For an editor of part of the same document, whose files are in the same place.
    func follow(_ other: BlockMedia) { (lookUp, copy, download, state) = (other.lookUp, other.copy, other.download, other.state) }

    func tell(_ title: String, _ message: String) {
        told = "\(title) \(message)"
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        editor?.view.present(alert)
    }

    // MARK: Bookmarks

    /// Fetches what a bookmark's page says about itself.
    func look(up id: UUID, again: Bool = false) {
        guard let editor, let lookUp, let old = editor.block(id)?.bookmark, let url = old.url, loading.insert(id).inserted else { return }
        show(id)
        tasks[id] = Task { [weak self] in
            var result: Result<Bookmark, Error>
            do { result = .success(try await lookUp(url)) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            self?.finish(id, old, result, again: again)
        }
    }

    private func finish(_ id: UUID, _ old: Bookmark, _ result: Result<Bookmark, Error>, again: Bool) {
        loading.remove(id)
        tasks[id] = nil
        switch result {
        case .success(var new):
            new.address = old.address
            // A page that says nothing this time hasn't changed its mind.
            guard new.hasDetails || !old.hasDetails else { break }
            if new.title.isEmpty { new.title = old.title }
            if !again { found[id] = new }
            // It may have been deleted meanwhile, or turned back into a link. Nobody asked for the details as such, so undoing
            // a new bookmark takes it away in one step.
            if editor?.block(id)?.bookmark?.address == old.address { editor?.change(id, name: "Refresh Bookmark", undoable: again) { $0.bookmark = new } }
        case .failure(let error):
            // A new one shows its address, which is all there is to say.
            if again { tell("The bookmark wasn’t refreshed", error.localizedDescription) }
        }
        show(id)
    }

    /// Redoing brings back a bookmark as it was when it was made, before its page had answered.
    func complete(_ block: Block) {
        guard let bookmark = block.bookmark, !bookmark.hasDetails, let known = found[block.id], known.address == bookmark.address, known.hasDetails else { return }
        DispatchQueue.main.async { [weak self] in
            guard self?.editor?.block(block.id)?.bookmark == bookmark else { return }
            self?.editor?.change(block.id, undoable: false) { $0.bookmark = known }
        }
    }

    // MARK: Files

    /// Files have arrived, or gone. Shows the ones on screen as they are now.
    public func filesChanged() {
        guard let view = editor?.view else { return }
        for (shown, _) in ([view] + view.partTexts).flatMap(\.embedViews.values) {
            (shown as? FileBlockView)?.check()
            (shown as? BookmarkBlockView)?.loadPicture()
        }
    }

    /// Brings one block's view up to date with something that isn't in the block.
    private func show(_ id: UUID) { (editor?.text(holding: id)?.embedViews[id]?.view as? CardView)?.refresh() }

    // MARK: Playing

    /// One thing plays at a time.
    func started(_ player: UIView & BlockPlayer) {
        for other in players.allObjects where other !== player { (other as? BlockPlayer)?.pause() }
        players.add(player)
    }

    public func pause() { for player in players.allObjects { (player as? BlockPlayer)?.pause() } }

    /// Ends whatever is playing or being looked up. Call it when the document closes.
    public func stop() {
        for player in players.allObjects { (player as? BlockPlayer)?.stop() }
        for task in tasks.values { task.cancel() }
        (tasks, loading) = ([:], [])
    }
}

/// Something in a document that makes a sound.
@MainActor
protocol BlockPlayer {
    func pause()
    /// Lets go of the file too.
    func stop()
}

extension BlockEditor {
    /// The block with the caret in it.
    public var caretBlock: UUID { text.info(at: text.selectedRange.location).id }

    /// Puts a card for a web page in at the caret, and looks the page up.
    @discardableResult
    public func insertBookmark(_ address: String) -> UUID? {
        guard Bookmark(address).url != nil else { return nil }
        let block = Block.bookmark(Bookmark(address))
        text.insert([block])
        media.look(up: block.id)
        return block.id
    }

    /// Puts files in that the app has kept, at the caret. Keeping a large one takes a while, so they go after `place` if the
    /// caret has gone elsewhere since.
    public func insertFiles(_ files: [AttachedFile], after place: UUID? = nil) {
        let blocks = files.map(Block.file)
        guard !blocks.isEmpty else { return }
        guard let place, place != caretBlock, let there = text(holding: place), let range = there.range(of: place) else { return text.insert(blocks) }
        there.edit(range, name: "Insert") { here in
            here = here[0].kind == .paragraph && here[0].text.isEmpty ? blocks : here + blocks
            return nil
        }
    }
}

extension BlockInsert {
    /// Entries for `BlockEditor.inserts`. The last three need `BlockMedia.choose`.
    public static let bookmark = BlockInsert("Web bookmark", symbol: "bookmark", aliases: ["bookmark", "website", "url", "preview", "embed", "page"]) { $0.text.askForBookmark() }
    public static let file = BlockInsert("File", symbol: "paperclip", aliases: ["attachment", "attach", "document", "upload"]) { $0.media.choose?(.any) }
    public static let pdf = BlockInsert("PDF", symbol: "doc.richtext", aliases: ["document", "paper"]) { $0.media.choose?(.pdf) }
    public static let recording = BlockInsert("Audio or video", symbol: "play.rectangle", aliases: ["video", "movie", "film", "music", "sound", "recording", "media"]) { $0.media.choose?(.recording) }
}
#endif
