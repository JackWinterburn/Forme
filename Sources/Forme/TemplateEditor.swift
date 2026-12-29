#if canImport(UIKit)
import FormeModel
import Observation
import SwiftUI

/// A template button being changed. Its blocks are in an editor of their own, and nothing is changed in the document until it's
/// saved.
@MainActor @Observable
public final class TemplateDraft: Identifiable {
    public let id: UUID
    public var label: String
    public var addsAbove: Bool
    /// What the button adds. To have images in it, give this its own `onAddImage` and `onImageData`.
    @ObservationIgnored public let editor: BlockEditor
    @ObservationIgnored private weak var document: BlockEditor?
    @ObservationIgnored private let before: Block

    init?(_ id: UUID, in document: BlockEditor) {
        guard let block = document.block(id), block.kind == .template else { return nil }
        self.id = id
        self.document = document
        before = block
        label = block.text.plain
        addsAbove = block.addsAbove
        // The app's own blocks are looked at here and not changed, as what they keep outside the document is there for one editor.
        let own = document.format.embeds.filter { BlockText.builtIn[$0.key] == nil }.mapValues { StillEmbed(embed: $0) as BlockEmbed }
        editor = BlockEditor(BlockDocument(block.templateBlocks), device: "template", theme: document.theme, embeds: own)
        editor.image = document.image
        editor.linkSchemes = document.linkSchemes
        editor.onImageFile = document.onImageFile
        editor.media.follow(document.media)
        editor.floatsContents = false
        editor.allowsSynced = false
        // They'd lead away from what's being written.
        editor.onOpenLink = { _ in }
    }

    /// Whether there's anything to lose by closing it.
    var isChanged: Bool { label != before.text.plain || addsAbove != before.addsAbove || editor.state.canUndo }

    /// Changes the button, as one step.
    public func save() {
        let blocks = editor.isEmpty ? [] : editor.document.blocks, label = label.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        document?.change(id, name: "Edit Template") { block in
            if label != block.text.plain { block.text = RichText(label) }
            if block.addsAbove != addsAbove { block.addsAbove = addsAbove }
            // Left as they are unless they've been changed, with anything a newer version put there.
            if editor.state.canUndo { block.templateBlocks = blocks }
        }
    }
}

extension BlockEditor {
    /// Opens a template button to be changed.
    public func editTemplate(_ id: UUID) {
        guard let draft = TemplateDraft(id, in: self) else { return }
        if let onEditTemplate { return onEditTemplate(draft) }
        let sheet = UIHostingController(rootView: TemplateEditor(draft).tint(Color(theme.accent)))
        sheet.overrideUserInterfaceStyle = view.traitCollection.userInterfaceStyle
        sheet.modalPresentationStyle = .formSheet
        view.presenter?.present(sheet, animated: true)
    }
}

/// The label of a template button and what it adds. Show it in a sheet.
public struct TemplateEditor: View {
    @Bindable private var draft: TemplateDraft
    @Environment(\.dismiss) private var dismiss

    public init(_ draft: TemplateDraft) { self.draft = draft }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Label", text: $draft.label, prompt: Text("What the button says"))
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color(draft.editor.theme.fill), in: .rect(cornerRadius: 10))
                        .accessibilityIdentifier("templateLabel")
                    Picker("Where the blocks go", selection: $draft.addsAbove) {
                        Text("Add below").tag(false)
                        Text("Add above").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text("Each press adds a copy of these blocks").font(draft.editor.theme.face(13, style: .footnote)).foregroundStyle(Color(draft.editor.theme.quiet))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Divider()
                BlockEditorView(draft.editor)
                Divider()
                FormatBar(draft.editor, canAddImages: draft.editor.onAddImage != nil).padding(.horizontal, 8).padding(.vertical, 4)
            }
            .navigationTitle("Template button")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        draft.save()
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(draft.isChanged)
    }
}

/// One of the app's blocks as it would be printed, where it isn't to be touched.
private struct StillEmbed: BlockEmbed {
    let embed: BlockEmbed

    private final class Still: UIView {
        var draws: ((CGRect) -> Void)? { didSet { setNeedsDisplay() } }

        override func draw(_ rect: CGRect) { draws?(bounds) }
    }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { embed.height(block, width: width, theme: theme) }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView {
        let view = Still()
        view.contentMode = .redraw
        view.backgroundColor = .clear
        view.layer.cornerRadius = 8
        view.layer.borderWidth = 1
        view.layer.borderColor = editor.theme.hairline.resolvedColor(with: UITraitCollection.current).cgColor
        view.isAccessibilityElement = true
        view.accessibilityLabel = block.kind.rawValue.capitalized
        update(view, block, editor: editor)
        return view
    }

    func update(_ view: UIView, _ block: Block, editor: BlockEditor) {
        (view as? Still)?.draws = { [embed, weak editor] rect in if let editor { embed.draw(block, in: rect, theme: editor.theme, image: editor.image) } }
    }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) { embed.draw(block, in: rect, theme: theme, image: image) }
}
#endif
