#if canImport(UIKit)
import FormeModel
import SwiftUI

extension BlockTextView {
    /// Puts a button over a callout's icon. The icon itself is drawn with the text.
    func placeIcon(_ info: BlockInfo, _ fragment: BlockFragment, at marker: CGRect) {
        let button = icons[info.id] ?? {
            let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.chooseIcon(info.id) })
            button.accessibilityLabel = "Callout style"
            button.accessibilityIdentifier = "calloutIcon"
            button.isPointerInteractionEnabled = true
            addSubview(button)
            icons[info.id] = button
            return button
        }()
        let origin = fragment.layoutFragmentFrame.origin
        button.frame = marker.offsetBy(dx: origin.x + textContainerInset.left, dy: origin.y + textContainerInset.top).insetBy(dx: -6, dy: -6)
    }

    func removeIcons(except kept: Set<UUID>) {
        for (id, button) in icons where !kept.contains(id) {
            button.removeFromSuperview()
            icons[id] = nil
        }
    }

    /// What's in front of everything.
    var presenter: UIViewController? {
        var presenter = window?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        return presenter
    }

    /// Opens the choice of icon and colour for a callout, from its icon if it has one.
    func chooseIcon(_ id: UUID) {
        layoutIfNeeded()
        guard let editor, let presenter, let range = range(of: id) else { return }
        let picker = UIHostingController(rootView: CalloutPicker(editor: editor, id: id))
        picker.sizingOptions = .preferredContentSize
        picker.modalPresentationStyle = .popover
        picker.overrideUserInterfaceStyle = traitCollection.userInterfaceStyle
        guard let popover = picker.popoverPresentationController else { return }
        popover.delegate = PopoverKeeper.shared
        popover.sourceView = self
        popover.sourceRect = icons[id]?.frame ?? caretRect(for: position(from: beginningOfDocument, offset: range.location) ?? beginningOfDocument)
        presenter.present(picker, animated: true)
    }
}

/// Keeps a popover a popover on a phone, where it would be a sheet.
private final class PopoverKeeper: NSObject, UIPopoverPresentationControllerDelegate {
    static let shared = PopoverKeeper()
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

struct CalloutPicker: View {
    let editor: BlockEditor
    let id: UUID
    @State private var icon = CalloutIcon.usual
    @State private var background: BlockColor?

    private static let emoji = ["💡", "📌", "⚠️", "✅", "❌", "❓", "❗️", "📝", "🎯", "🔥", "⭐️"]
    private static let across = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Icon").font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 3).accessibilityAddTraits(.isHeader)
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    rows([CalloutIcon.none] + CalloutIcon.symbols.map(CalloutIcon.symbol))
                    rows(Self.emoji.map(CalloutIcon.emoji), then: AnyView(EmojiField(current: other) { set(.emoji($0)) }))
                }
            }
            ColorRow(title: "Colour", background: true, current: background) { choice in
                let color = choice.color == background ? nil : choice.color
                background = color
                if color != nil { ColorChoice.lastUsed = choice }
                editor.change(id, name: "Colour") { $0.background = color }
            }
        }
        .fixedSize()
        .padding(12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onAppear { if let block = editor.block(id) { (icon, background) = (block.icon, block.background) } }
    }

    /// An emoji that isn't one of those on offer.
    private var other: String? { if case .emoji(let emoji) = icon, !Self.emoji.contains(emoji) { emoji } else { nil } }

    private func set(_ new: CalloutIcon) {
        icon = new
        editor.change(id, name: "Icon") { $0.icon = new }
    }

    private func rows(_ icons: [CalloutIcon], then last: AnyView? = nil) -> some View {
        ForEach(Array(stride(from: 0, to: icons.count, by: Self.across)), id: \.self) { start in
            GridRow {
                ForEach(icons[start..<min(start + Self.across, icons.count)], id: \.self, content: button)
                if start + Self.across > icons.count, let last { last.frame(width: 44, height: 36).accessibilityLabel("Another emoji") }
            }
        }
    }

    private func button(_ choice: CalloutIcon) -> some View {
        Button { set(choice) } label: {
            Group {
                switch choice {
                case .none: Image(systemName: "nosign").foregroundStyle(.secondary)
                case .symbol(let name): Image(systemName: name)
                case .emoji(let emoji): Text(emoji)
                }
            }
            .font(.system(size: 18))
            .frame(width: 44, height: 36)
            .background(choice == icon ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(choice))
        .accessibilityAddTraits(choice == icon ? .isSelected : [])
    }

    private func label(_ choice: CalloutIcon) -> String {
        switch choice {
        case .none: "No icon"
        case .symbol(let name): name.split(separator: ".").first.map { $0 == "exclamationmark" ? "Warning" : $0 == "checkmark" ? "Tick" : $0 == "questionmark" ? "Question" : $0.capitalized } ?? name
        case .emoji(let emoji): emoji
        }
    }
}

/// Takes one emoji, and opens the emoji keyboard where there is one.
private struct EmojiField: UIViewRepresentable {
    let current: String?
    let onPick: (String) -> Void

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? { UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 18)
        field.attributedPlaceholder = NSAttributedString(string: "☺︎", attributes: [.foregroundColor: UIColor.secondaryLabel])
        field.backgroundColor = .tertiarySystemFill
        field.layer.cornerRadius = 8
        field.tintColor = .clear
        field.accessibilityLabel = "Another emoji"
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addAction(UIAction { [onPick] action in
            guard let field = action.sender as? UITextField, field.markedTextRange == nil else { return }
            let picked = field.text?.last(where: Self.isEmoji).map(String.init)
            field.text = picked
            if let picked { onPick(picked) }
        }, for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Field, context: Context) { if !field.isFirstResponder { field.text = current } }

    nonisolated static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1)
    }
}
#endif
