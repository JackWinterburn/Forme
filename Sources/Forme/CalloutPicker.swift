#if canImport(UIKit)
import FormeModel
import SwiftUI

extension BlockTextView {
    /// Puts a button over a callout's icon. The icon itself is drawn with the text.
    func placeIcon(_ info: BlockInfo, _ fragment: BlockFragment, at marker: CGRect) {
        let button = icons[info.id] ?? {
            let button = ReachingButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.chooseIcon(info.id) })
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
        guard let editor, let range = range(of: id) else { return }
        popover(CalloutPicker(editor: editor, id: id), from: icons[id]?.frame ?? caretRect(for: position(from: beginningOfDocument, offset: range.location) ?? beginningOfDocument))
    }
}

/// Keeps a popover a popover on a phone, where it would be a sheet.
final class PopoverKeeper: NSObject, UIPopoverPresentationControllerDelegate {
    static let shared = PopoverKeeper()
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

struct CalloutPicker: View {
    let editor: BlockEditor
    let id: UUID
    @State private var icon = CalloutIcon.usual
    @State private var background: BlockColor?

    private static let emoji = ["💡", "📌", "⚠️", "✅", "❌", "❓", "❗️", "📝", "🎯", "🔥", "⭐️"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                PickerTitle("Icon", editor.theme)
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    IconRows(theme: editor.theme, icons: [CalloutIcon.none] + CalloutIcon.symbols.map(CalloutIcon.symbol), current: icon, pick: set)
                    IconRows(theme: editor.theme, icons: Self.emoji.map(CalloutIcon.emoji), current: icon, other: other, takesAnother: true, pick: set)
                }
            }
            ColorRow(theme: editor.theme, title: "Colour", background: true, current: background) { choice in
                let color = choice.color == background ? nil : choice.color
                background = color
                if color != nil { ColorChoice.lastUsed = choice }
                editor.change(id, name: "Colour") { $0.background = color }
            }
        }
        .fixedSize()
        .padding(6)
        .foregroundStyle(Color(editor.theme.text))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onAppear { if let block = editor.block(id) { (icon, background) = (block.icon, block.background) } }
    }

    /// An emoji that isn't one of those on offer.
    private var other: String? { if case .emoji(let emoji) = icon, !Self.emoji.contains(emoji) { emoji } else { nil } }

    private func set(_ new: CalloutIcon) {
        icon = new
        editor.change(id, name: "Icon") { $0.icon = new }
    }
}

/// Rows of icons to choose from, with a place at the end for any other emoji.
struct IconRows: View {
    let theme: BlockTheme
    let icons: [CalloutIcon]
    let current: CalloutIcon?
    /// An emoji that isn't one of those on offer.
    var other: String?
    var takesAnother = false
    let pick: (CalloutIcon) -> Void
    private static let across = 6

    var body: some View {
        ForEach(Array(stride(from: 0, to: icons.count, by: Self.across)), id: \.self) { start in
            GridRow {
                ForEach(icons[start..<min(start + Self.across, icons.count)], id: \.self, content: button)
                if start + Self.across > icons.count, takesAnother { EmojiField(current: other, fill: theme.fill) { pick(.emoji($0)) }.frame(width: 44, height: 44).accessibilityLabel("Another emoji") }
            }
        }
    }

    private func button(_ choice: CalloutIcon) -> some View {
        Button { pick(choice) } label: {
            Group {
                switch choice {
                case .none: theme.picture("nosign").foregroundStyle(Color(theme.quiet))
                case .symbol(let name): theme.picture(name)
                case .emoji(let emoji): Text(emoji)
                }
            }
            .font(theme.face(18, style: nil))
            .frame(width: 44, height: 44)
            .background(choice == current ? Color(theme.selected) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(choice))
        .accessibilityAddTraits(choice == current ? .isSelected : [])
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
    let fill: UIColor
    let onPick: (String) -> Void

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? { UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 18)
        field.attributedPlaceholder = NSAttributedString(string: "☺︎", attributes: [.foregroundColor: UIColor.secondaryLabel])
        field.backgroundColor = fill
        field.layer.cornerRadius = 10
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
