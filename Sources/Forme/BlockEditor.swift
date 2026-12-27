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
    }

    public internal(set) var state = State()

    /// Called after every change, however small. Reading `document` costs more, so wait for a pause before saving.
    @ObservationIgnored public var onChange: (() -> Void)?
    /// Someone asked to add an image. Choose one, keep its file, then call `insertImage`.
    @ObservationIgnored public var onAddImage: (() -> Void)?
    /// Pictures pasted or dropped in. Keep them, then call `insertImage`.
    @ObservationIgnored public var onImageData: ((Data) -> Void)?
    /// Blocks pasted from another document brought an image along. Keep its file under the source given.
    @ObservationIgnored public var onImageFile: ((_ source: String, Data) -> Void)?
    /// Finds the file for an image's source.
    @ObservationIgnored public var image: (String) -> URL? = { URL(string: $0) }
    @ObservationIgnored public var onOpenLink: (URL) -> Void = { UIApplication.shared.open($0) }

    @ObservationIgnored public let theme: BlockTheme
    @ObservationIgnored let format: BlockText
    @ObservationIgnored private let device: String
    @ObservationIgnored private var saved: BlockDocument
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private(set) var view: BlockTextView!

    /// - Parameters:
    ///   - device: A short name that is always the same on this device and never the same on another. Merging relies on it.
    ///   - embeds: Views for your own kinds of block.
    public init(_ document: BlockDocument, device: String, theme: BlockTheme = BlockTheme(), embeds: [BlockKind: BlockEmbed] = [:]) {
        self.device = device
        self.theme = theme
        saved = document
        format = BlockText(theme: theme, embeds: [.divider: DividerEmbed(), .image: ImageEmbed()].merging(embeds) { $1 })
        view = BlockTextView(self)
        view.load(document.blocks)
    }

    /// The document as it stands.
    public var document: BlockDocument {
        if isStale {
            isStale = false
            saved.update(to: view.blocks, by: device)
        }
        return saved
    }

    public var isEmpty: Bool { view.blocks.allSatisfy { $0.kind == .paragraph && $0.text.isEmpty } }

    /// Brings in a copy changed elsewhere. What's been written here since is kept, and so is the caret's place.
    public func merge(_ other: BlockDocument) {
        let mine = document
        let merged = BlockDocument.merge(mine, other)
        guard merged != mine else { return }
        saved = merged
        let same = merged.blocks.count == mine.blocks.count && zip(merged.blocks, mine.blocks).allSatisfy { $0.id == $1.id && $0.hasSameContent(as: $1) }
        if !same { view.show(merged.blocks) }
        // Showing them isn't a change made here.
        isStale = false
    }

    public func run(_ command: BlockCommand) { view.run(command) }

    /// Puts an image after the block with the caret, or in its place if it's empty.
    public func insertImage(_ source: String, size: CGSize) {
        view.insert([.image(source, width: size.width, height: size.height)])
    }

    /// Reads Markdown in at the caret.
    public func insert(markdown: String) { view.insert(markdown: markdown) }

    public func focus() { _ = view.becomeFirstResponder() }
    public func endEditing() { _ = view.resignFirstResponder() }

    func changed() {
        isStale = true
        onChange?()
    }

    func imageURL(_ block: Block) -> URL? { block.source.flatMap(image) }
}

/// Shows a document for editing.
public struct BlockEditorView: UIViewRepresentable {
    private let editor: BlockEditor
    private let insets: UIEdgeInsets

    /// `insets` keeps clear of bars that float over the text, which still scrolls beneath them.
    public init(_ editor: BlockEditor, insets: UIEdgeInsets = .zero) {
        self.editor = editor
        self.insets = insets
    }

    public func makeUIView(context: Context) -> UIView { BlockEditorHost(editor.view) }

    public func updateUIView(_ view: UIView, context: Context) {
        guard editor.view.contentInset != insets else { return }
        editor.view.contentInset = insets
        editor.view.verticalScrollIndicatorInsets = insets
    }
}
#endif
