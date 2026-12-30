#if canImport(UIKit)
import FormeModel
import SwiftUI

/// The choice of emoji for a document, from the same grid as a callout's.
struct IconPicker: View {
    let editor: BlockEditor

    private static let emoji = ["📄", "📝", "📚", "💡", "📌", "🎯", "✅", "⭐️", "🔥", "❤️", "🌱", "☀️", "🏠", "💼", "✈️", "🍳", "🎨", "🎵", "💬", "📅", "🔬", "💰", "🎉"]

    var body: some View {
        let icon = editor.icon
        VStack(alignment: .leading, spacing: 6) {
            PickerTitle("Icon", editor.theme)
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                IconRows(theme: editor.theme, icons: Self.emoji.map(CalloutIcon.emoji), current: icon.map(CalloutIcon.emoji), other: icon.flatMap { Self.emoji.contains($0) ? nil : $0 }, takesAnother: true) { choice in
                    if case .emoji(let emoji) = choice { editor.icon = emoji }
                }
            }
            if icon != nil {
                Divider()
                PickerRow("Remove icon", "trash", editor.theme) {
                    editor.icon = nil
                    editor.dismissPicker()
                }
            }
        }
        .fixedSize()
        .padding(6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The choice of cover: a colour, or a picture from wherever the app offers.
struct CoverPicker: View {
    let editor: BlockEditor
    private static let across = 5

    var body: some View {
        let cover = editor.cover, choices = PageCover.choices.map(PageCover.colors)
        VStack(alignment: .leading, spacing: 6) {
            PickerTitle("Cover", editor.theme)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: choices.count, by: Self.across)), id: \.self) { start in
                    GridRow { ForEach(choices[start..<min(start + Self.across, choices.count)], id: \.self) { tile($0, isOn: $0 == cover) } }
                }
            }
            .padding(.bottom, 4)
            if !editor.coverSources.isEmpty || cover != nil { Divider() }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(editor.coverSources, id: \.self) { source in PickerRow(source.title, source.symbol, editor.theme) { editor.dismissPicker { source.action(editor) } } }
                if cover?.source != nil { PickerRow("Reposition", "arrow.up.and.down", editor.theme) { editor.dismissPicker { editor.view.header.moveCover() } } }
                if cover != nil {
                    PickerRow("Remove cover", "trash", editor.theme) {
                        editor.cover = nil
                        editor.dismissPicker()
                    }
                }
            }
        }
        .fixedSize()
        .padding(6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func tile(_ cover: PageCover, isOn: Bool) -> some View {
        Button { editor.cover = cover } label: {
            let shape = RoundedRectangle(cornerRadius: 10)
            shape.fill(LinearGradient(colors: colors(cover), startPoint: .leading, endPoint: .trailing))
                .overlay { shape.strokeBorder(Color(isOn ? editor.theme.accent : editor.theme.hairline), lineWidth: isOn ? 2 : 1) }
                .frame(width: 46, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(cover.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(cover.title)
    }

    private func colors(_ cover: PageCover) -> [Color] {
        guard case .colors(let colors) = cover else { return [] }
        return colors.map { Color(editor.theme.background($0)) }
    }
}

struct PickerTitle: View {
    let title: String, theme: BlockTheme
    init(_ title: String, _ theme: BlockTheme) { (self.title, self.theme) = (title, theme) }

    var body: some View {
        Text(title).font(theme.face(13, .medium, style: .footnote)).foregroundStyle(Color(theme.quiet)).padding(.leading, 3).accessibilityAddTraits(.isHeader)
    }
}

private struct PickerRow: View {
    let title: String, symbol: String, theme: BlockTheme, action: () -> Void
    init(_ title: String, _ symbol: String, _ theme: BlockTheme, action: @escaping () -> Void) {
        (self.title, self.symbol, self.theme, self.action) = (title, symbol, theme, action)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                theme.picture(symbol).foregroundStyle(Color(theme.quiet)).frame(width: 22)
                Text(title)
                Spacer(minLength: 0)
            }
            .font(theme.face(15, style: .subheadline))
            .foregroundStyle(Color(theme.text))
            .padding(.horizontal, 3)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension BlockTextView {
    /// Shows a choice of something beside what it's for, on a phone too.
    func popover(_ picker: some View, from rect: CGRect) {
        let card = format.theme.card
        guard let presenter else { return }
        let controller = PickerController(rootView: AnyView(picker))
        controller.sizingOptions = .preferredContentSize
        controller.modalPresentationStyle = .popover
        controller.overrideUserInterfaceStyle = traitCollection.userInterfaceStyle
        guard let popover = controller.popoverPresentationController else { return }
        popover.delegate = PopoverKeeper.shared
        popover.backgroundColor = card
        controller.view.backgroundColor = card
        popover.sourceView = self
        popover.sourceRect = rect
        presenter.present(controller, animated: true)
    }
}

/// Known by its type, so nothing else is ever closed in its place.
final class PickerController: UIHostingController<AnyView> {}

extension BlockEditor {
    /// Closes whatever `popover` opened, and then goes on.
    func dismissPicker(then next: (() -> Void)? = nil) {
        guard let picker = view.presenter as? PickerController else { next?(); return }
        picker.dismiss(animated: true, completion: next)
    }
}
#endif
