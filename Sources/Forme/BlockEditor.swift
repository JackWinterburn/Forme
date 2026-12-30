#if canImport(UIKit)
import FormeModel
import Observation
import SwiftUI
import UIKit

/// One open document and everything that can be done to it. Show it with `BlockEditorView`.
///
///     let editor = BlockEditor(document, device: "ipad-1")
///     editor.onChange = { save(editor.document) }
@MainActor @Observable
public final class BlockEditor {
    /// What toolbars need to know. Changes as the caret moves.
    public struct State: Equatable, Sendable {
        /// The kind of the blocks selected, if they are all one kind.
        public var kind: BlockKind? = .paragraph
        /// The styles all of the selected words have.
        public var styles: Set<TextStyle> = []
        public var isEditing = false
        public var canUndo = false
        public var canRedo = false
        public var canIndent = false
        public var canOutdent = false
        public var isLink = false
        /// The colours all of the selected words have.
        public var color: BlockColor?
        public var background: BlockColor?
        /// The colours of the blocks themselves, if they all have the same.
        public var blockColor: BlockColor?
        public var blockBackground: BlockColor?
        /// The caret is in one of a table's cells.
        public var isInTable = false
        /// What the table's menu needs to know.
        var table: TableState?
    }

    public internal(set) var state = State()
    /// Goes up whenever the words or the selection may have changed, for a view that has to work something out afresh.
    public internal(set) var revision = 0

    /// Called after every change, however small. Reading `document` costs more, so wait for a pause before saving.
    @ObservationIgnored public var onChange: (() -> Void)?
    /// Someone asked to add an image. Choose one, keep its file, then call `insertImage`.
    @ObservationIgnored public var onAddImage: (() -> Void)?
    /// Someone asked for another image in place of one. Choose it, keep its file, then call `replaceImage`. Without this it
    /// isn't offered.
    @ObservationIgnored public var onReplaceImage: ((UUID) -> Void)?
    /// Pictures pasted or dropped in. Keep them, then call `insertImage`.
    @ObservationIgnored public var onImageData: ((Data) -> Void)?
    /// Blocks pasted from another document brought an image along. Keep its file under the source given.
    @ObservationIgnored public var onImageFile: ((_ source: String, Data) -> Void)?
    /// Finds the file for an image's source.
    @ObservationIgnored public var image: (String) -> URL? = { URL(string: $0) }
    @ObservationIgnored public var onOpenLink: (URL) -> Void = { UIApplication.shared.open($0) }
    /// The kinds of address that can be a link. Add your app's own to let its links be typed and pasted.
    @ObservationIgnored public var linkSchemes: Set<String> = ["http", "https", "mailto", "tel"]
    /// Your app's own entries in the slash menu.
    @ObservationIgnored public var inserts: [BlockInsert] = []
    /// Whether an empty document, or a pointer above the words, brings up buttons to add an icon and a cover. They can be
    /// changed and removed either way.
    @ObservationIgnored public var offersHeader = false { didSet { if offersHeader != oldValue { view.setNeedsLayout() } } }
    /// Your app's ways to choose a picture for the cover. Keep its file as you would an image's, then set `cover`.
    @ObservationIgnored public var coverSources: [BlockInsert] = []
    /// Someone wants to change a template button. Show a `TemplateEditor`, or leave this out to have it shown for you.
    @ObservationIgnored public var onEditTemplate: ((TemplateDraft) -> Void)?
    /// Your app's own entries in the menu beside a block.
    @ObservationIgnored public var blockActions: [BlockAction] = []
    /// Called when a section is folded or unfolded here.
    @ObservationIgnored public var onFold: (() -> Void)?

    /// Your app's own way of asking, say for a link's address. Without it the system's alerts are used.
    @ObservationIgnored public var prompts: (any BlockPrompts)?

    /// What bookmarks and attached files need from your app.
    @ObservationIgnored public let media = BlockMedia()

    /// While an embed's view has a menu open. The system would give the text the focus then, as if someone had gone back to writing.
    @ObservationIgnored public var keepsFocusAway = false

    /// The app's, with the document's own settings on top.
    @ObservationIgnored public var theme: BlockTheme { format.theme }
    /// The app's alone. Setting it shows the document afresh.
    @ObservationIgnored public var baseTheme: BlockTheme { didSet { restyle() } }
    @ObservationIgnored private(set) var format: BlockText
    /// The document's own settings, such as its font. Change them with `set`.
    public private(set) var settings: DocumentSettings
    /// The synced blocks it shows. Give several editors the same, and they're the same in all of them.
    public let synced: SyncedBlocks
    /// Off while a template button is changed, whose blocks are only there to be copied.
    @ObservationIgnored var allowsSynced = true
    /// Your app's entries in a synced block's menu, such as the other documents it's in.
    @ObservationIgnored public var syncedActions: (UUID) -> [UIAction] = { _ in [] }
    @ObservationIgnored private let device: String
    @ObservationIgnored private var saved: BlockDocument
    @ObservationIgnored private var isStale = false
    /// The main text.
    @ObservationIgnored private(set) var view: BlockTextView!
    /// The text that has the caret, or last had it, if that's a part of a container.
    @ObservationIgnored weak var lastText: BlockTextView?
    /// Where commands act.
    var text: BlockTextView { lastText.flatMap { $0.isDescendant(of: view) ? $0 : nil } ?? view }
    /// The text a block is in, if it has a view.
    func text(holding id: UUID) -> BlockTextView? { view.range(of: id) != nil ? view : view.partTexts.first { $0.range(of: id) != nil } }

    /// - Parameters:
    ///   - device: A short name that is always the same on this device and never the same on another. Merging relies on it.
    ///   - embeds: Views for your own kinds of block.
    ///   - synced: The synced blocks, for them to be the same in other documents too.
    public init(_ document: BlockDocument, device: String, theme: BlockTheme = BlockTheme(), embeds: [BlockKind: BlockEmbed] = [:], synced: SyncedBlocks? = nil) {
        self.device = device
        let synced = synced ?? SyncedBlocks(device: device)
        var document = document
        synced.settle(&document)
        self.synced = synced
        baseTheme = theme
        saved = document
        settings = document.settings
        format = BlockText(theme: theme.applying(document.settings), embeds: BlockText.builtIn.merging(embeds) { $1 })
        format.isFolded = { [weak self] id in self?.view?.folded.contains(id) == true }
        format.openTab = { [weak self] block in
            let parts = block.parts.map(\.id)
            return self?.openTabs[block.id].flatMap { parts.contains($0) ? $0 : nil } ?? parts.first
        }
        view = BlockTextView(self)
        media.attach(self)
        view.load(document.blocks)
        synced.watch(self) { [weak self] id in
            guard let self, let blocks = synced.document(id)?.blocks else { return }
            view.showSynced(id, blocks)
        }
    }

    /// The document as it stands.
    public var document: BlockDocument {
        if isStale {
            isStale = false
            saved.update(to: view.blocks, by: device)
            synced.settle(&saved, by: self)
        }
        return saved
    }

    public var isEmpty: Bool { view.blocks.allSatisfy { $0.kind == .paragraph && $0.text.isEmpty } }

    /// Brings in a copy changed elsewhere. What's been written here since is kept, and so is the caret's place.
    public func merge(_ other: BlockDocument) {
        let mine = document
        var merged = BlockDocument.merge(mine, other)
        synced.settle(&merged, by: self)
        guard merged != mine else { return }
        saved = merged
        if settings != merged.settings { settingsChanged() }
        let shown = BlockTree.nest(merged.blocks)
        if !BlockTextView.same(shown.isEmpty ? [Block()] : shown, view.blocks) {
            // The words with the caret may be in another text now.
            let inner = view.innerSelection, wasWriting = text.isFirstResponder
            view.show(shown)
            if let inner, wasWriting || lastText == nil { view.place(inner, focus: wasWriting) }
        }
        // Showing them isn't a change made here.
        isStale = false
    }

    /// Changes one of the document's settings, or with nil goes back to the usual. Can be undone.
    public func set(_ key: String, to value: JSONValue?, name: String) {
        let before = settings[key]
        guard value != before else { return }
        put(key, value)
        recordUndo(name, undo: { [weak self] in self?.put(key, before) }, redo: { [weak self] in self?.put(key, value) })
    }

    private func put(_ key: String, _ value: JSONValue?) {
        guard saved.set(key, to: value, by: device) else { return }
        settingsChanged()
        onChange?()
    }

    private func settingsChanged() {
        let before = settings
        settings = saved.settings
        if settings.differsBelowHeader(from: before) { restyle() }
        view.headerChanged()
    }

    private func restyle() {
        format.theme = baseTheme.applying(settings)
        view.restyle(format)
    }

    public func run(_ command: BlockCommand) {
        var field = view.field
        // Choosing one can take the keyboard from a table's cell, which is still where it belongs.
        if case .color = command { field = field ?? view.lastField }
        if field?.run(command) != true { text.run(command) }
    }

    /// Puts blocks in at the caret.
    public func insert(_ blocks: [Block]) { text.insert(blocks) }

    /// Puts linked words in at the caret, or makes a link of the words selected.
    public func insertLink(_ address: String, title: String) { if let field = view.field ?? view.lastField { field.insertLink(address, title: title) } else { text.insertLink(address, title: title) } }

    public func block(_ id: UUID) -> Block? { view.block(id) }

    /// Which synced block a block is in, if it's in one.
    public func syncedID(holding id: UUID) -> UUID? { view.container(of: id).flatMap(view.block)?.syncedID }

    /// The block that had an id once, for a link to it. Making a synced block of it, or undoing that, gives it another.
    public func current(_ id: UUID) -> UUID? {
        if view.block(id) != nil { return id }
        return view.syncedPlaces.lazy.map { (id.crossing($0.id), $0) }.first { inner, place in place.contents.contains { $0.id == inner } }?.0
    }

    /// Takes blocks out of the document as one step, such as when they've been moved to another.
    public func remove(_ ids: Set<UUID>, name: String) { view.remove(ids, name: name) }

    /// Puts a link on the clipboard. Pasted into a document it's the title, leading to the address.
    public func copyLink(_ address: String, title: String) { BlockTextView.copy(link: address, title: title) }

    /// How many blocks have this source, such as the original of an image and its copies. Those a template button would add count
    /// too.
    public func count(ofSource source: String) -> Int {
        var count = 0, seen: Set<[UUID]> = []
        BlockText.eachBlock(in: view.textStorage) { info, _ in
            let block = info.block(RichText()), synced = block.syncedID
            count += block.sources.count { $0 == source }
            for inner in block.contents where inner.sources.contains(source) {
                // A synced block is the same one wherever it's shown.
                if let synced, !seen.insert([synced, inner.id.crossing(block.id)]).inserted { continue }
                count += inner.sources.count { $0 == source }
            }
        }
        return count
    }

    /// Changes one block. This is how an embed's view changes its own.
    /// - Parameters:
    ///   - joining: Changes in quick succession with the same one of these are undone together, as typing is.
    ///   - undoable: False for changes nobody asked for, such as a drawing growing to fit.
    public func change(_ id: UUID, name: String? = nil, joining: String? = nil, undoable: Bool = true, _ change: (inout Block) -> Void) {
        if undoable { view.change(id, name: name, joining: joining, change) } else { view.history.pause { view.change(id, name: nil, joining: nil, change) } }
    }

    /// Measures blocks again, for an embed whose height depends on something outside the document. Nothing in the document changes.
    public func remeasure(_ ids: Set<UUID>) { view.remeasure(ids) }

    /// A view of the app's between the icon and the words, which goes with the page as it scrolls. `height` is asked for a width.
    /// Set it again, or call `headerViewChanged`, when that would be different.
    @ObservationIgnored public var headerView: (view: UIView, height: @MainActor (CGFloat) -> CGFloat)? {
        didSet {
            if oldValue?.view !== headerView?.view { oldValue?.view.removeFromSuperview() }
            headerViewChanged()
        }
    }
    public func headerViewChanged() { view.headerChanged() }

    /// The document's history. Return it from the `undoManager` of an embed's view, so the system's undo works there too.
    public var undoManager: UndoManager { view.history }

    /// Adds a step to the undo history for something kept outside the document, such as ink in a file of its own.
    public func recordUndo(_ name: String, undo: @escaping () -> Void, redo: @escaping () -> Void) {
        // The Edit menu goes straight to the history, so the state is brought up to date from there.
        view.history.record(name, undo: { [weak self] in undo(); self?.view.updateState() }, redo: { [weak self] in redo(); self?.view.updateState() })
        view.updateState()
    }

    // MARK: Sections

    public typealias Heading = BlockHeading

    /// The headings, in order.
    public var headings: [Heading] {
        BlockTree.flatten(view.blocks).compactMap { block in block.kind.headingLevel.map { Heading(id: block.id, level: $0, title: block.text.plain) } }
    }

    /// Whether there's a table of contents in the document. Put one in with `insert([Block(.contents)])`.
    public var hasContents: Bool { format.outline.readers.contains { $0.kind == .contents } }

    /// Whether the headings are listed beside the document when there's room, unless its own settings say. See
    /// `DocumentSettings.floatingContents`.
    @ObservationIgnored public var floatsContents = true { didSet { if floatsContents != oldValue { view.setNeedsLayout() } } }

    /// Everything that can be folded: the headings, and the toggles.
    public var foldable: Set<UUID> {
        var result: Set<UUID> = []
        view.eachBlock { if $0.kind.hasSection { result.insert($0.id) } }
        return result
    }

    /// The headings and toggles whose sections are out of sight. A way of looking at the document and no part of it, so it isn't saved
    /// or undone. Keep it yourself if it should be there next time.
    public var folded: Set<UUID> {
        get { view.folded }
        set { view.folded = newValue }
    }

    /// The tab on show in each set of tabs, by the tabs' block, where it isn't the first. As with `folded`, it isn't part of the
    /// document. Set it before the document is shown.
    @ObservationIgnored public var openTabs: [UUID: String] = [:]
    /// Called when another tab is opened here.
    @ObservationIgnored public var onOpenTab: (() -> Void)?

    /// Scrolls to a block, unfolding whatever hides it, or opening its tab.
    /// - Parameter flashing: Lights it up for a moment, so it's found at a glance.
    public func reveal(_ id: UUID, flashing: Bool = false) { view.reveal(id, flashing: flashing) }

    /// Puts an image after the block with the caret, or in its place if it's empty.
    public func insertImage(_ source: String, size: CGSize) {
        text.insert([.image(source, width: size.width, height: size.height)])
    }

    /// Puts another picture in an image's place, with the same caption, alignment and share of the column.
    public func replaceImage(_ id: UUID, with source: String, size: CGSize) {
        change(id, name: "Replace Image") { block in
            block.source = source
            (block.props["width"], block.props["height"]) = (.number(size.width), .number(size.height))
            // The old one's description would be wrong.
            block.text = RichText()
        }
    }

    /// Reads Markdown in at the caret.
    public func insert(markdown: String) { text.insert(markdown: markdown) }

    /// Opens the find bar, as ⌘F does.
    public func find() { view.findInteraction?.presentFindNavigator(showingReplace: false) }

    /// Puts the caret back where it was, in the text or in a table.
    public func focus() { _ = (view.lastField ?? text).becomeFirstResponder() }
    public func endEditing() {
        view.endEditing(true)
        _ = view.resignFirstResponder()
    }

    func changed() {
        isStale = true
        onChange?()
    }

    /// Someone else changed a synced block. It isn't a change to this document, though what's saved with it is out of date.
    func showedSynced() { isStale = true }

    func imageURL(_ block: Block) -> URL? { block.source.flatMap(image) }
}

/// Shows a document for editing. It fills the screen from edge to edge, and keeps its words clear of the safe area and the keyboard.
public struct BlockEditorView: View {
    private let editor: BlockEditor
    private let insets: UIEdgeInsets

    /// `insets` keeps clear of bars that float over the text, which still scrolls beneath them.
    public init(_ editor: BlockEditor, insets: UIEdgeInsets = .zero) {
        self.editor = editor
        self.insets = insets
    }

    public var body: some View {
        GeometryReader { space in
            HostView(editor: editor, insets: insets, safeTop: space.safeAreaInsets.top).ignoresSafeArea(.container)
        }
    }
}

private struct HostView: UIViewRepresentable {
    let editor: BlockEditor
    let insets: UIEdgeInsets
    /// UIKit's own changes with every frame while the editor is scaled in or out, and the words would slide about.
    let safeTop: CGFloat

    func makeUIView(context: Context) -> BlockEditorHost { BlockEditorHost(editor.view) }

    func updateUIView(_ host: BlockEditorHost, context: Context) {
        host.insets = UIEdgeInsets(top: insets.top + safeTop, left: insets.left, bottom: insets.bottom, right: insets.right)
    }
}
#endif
