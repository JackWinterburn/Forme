#if canImport(UIKit)
import FormeModel
import SwiftUI

/// A colour as an A on a tile, for buttons.
struct ColorTile: View {
    let choice: ColorChoice
    var isOn = false
    var side: CGFloat = 26

    var body: some View {
        let theme = BlockTheme(), shape = RoundedRectangle(cornerRadius: side * 0.27)
        Text("A")
            .font(.system(size: side * 0.56, weight: .semibold))
            .foregroundStyle(Color((choice.isBackground ? nil : choice.color).map(theme.color) ?? theme.text))
            .frame(width: side, height: side)
            .background(choice.isBackground ? choice.color.map { Color(theme.background($0)) } ?? .clear : .clear, in: shape)
            .overlay { shape.strokeBorder(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: isOn ? 2 : 1) }
    }
}

/// A row of colours, or two where there isn't the width.
struct ColorRow: View {
    let title: String
    let background: Bool
    let current: BlockColor?
    let choose: (ColorChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 3).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                row(ColorChoice.all(background: background)[...])
                VStack(alignment: .leading, spacing: 0) {
                    row(ColorChoice.all(background: background)[..<5])
                    row(ColorChoice.all(background: background)[5...])
                }
            }
        }
    }

    private func row(_ choices: ArraySlice<ColorChoice>) -> some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                Button { choose(choice) } label: { ColorTile(choice: choice, isOn: choice.color == current).frame(width: 32, height: 38).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.title)
                    .accessibilityAddTraits(choice.color == current ? .isSelected : [])
                    .help(choice.title)
            }
        }
    }
}

/// The colours for words, with the last one used first.
struct WordColors: View {
    let color: BlockColor?
    let background: BlockColor?
    let last: ColorChoice?
    let choose: (ColorChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last {
                Button { choose(last) } label: {
                    HStack(spacing: 8) {
                        ColorTile(choice: last)
                        Text(last.title).font(.subheadline)
                        Spacer(minLength: 12)
                        Text("Last used").font(.footnote).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 3)
                    .frame(minHeight: 38)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Last used: \(last.title)")
                Divider()
            }
            ColorRow(title: "Text", background: false, current: color, choose: choose)
            ColorRow(title: "Background", background: true, current: background, choose: choose)
        }
        .fixedSize(horizontal: true, vertical: true)
        .padding(12)
        // The tiles don't grow, so the words beside them mustn't by much either.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The format bar's button for colours.
struct ColorButton: View {
    let editor: BlockEditor
    @State private var isOpen = false
    /// As it was when it opened. On a Mac a popover takes the keyboard from a table's cell, which is then no longer asked.
    @State private var before = BlockEditor.State()

    var body: some View {
        let state = editor.state
        Button {
            before = state
            isOpen = true
            // Without its keyboard a cell would lose the caret to the text around the table.
            editor.keepsFocusAway = state.isInTable
        } label: {
            ZStack {
                if state.color == nil, state.background == nil {
                    Image(systemName: "paintpalette").font(.system(size: 16, weight: .medium))
                } else {
                    Text("A")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(state.color.map { Color(editor.theme.color($0)) } ?? .primary)
                        .frame(width: 30, height: 30)
                        .background(state.background.map { Color(editor.theme.background($0)) } ?? .clear, in: .circle)
                        .overlay { Circle().strokeBorder(Color(.separator)) }
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(.circle)
        }
        .accessibilityLabel("Colour")
        .accessibilityValue([state.color.map { ColorChoice.text($0).title }, state.background.map { ColorChoice.background($0).title }].compactMap(\.self).joined(separator: ", "))
        .help("Colour")
        .onChange(of: isOpen) { _, isOpen in if !isOpen, before.isInTable { editor.keepsFocusAway = false } }
        .popover(isPresented: $isOpen) {
            WordColors(color: before.color, background: before.background, last: ColorChoice.lastUsed) { choice in
                editor.run(.color(choice))
                isOpen = false
                editor.keepsFocusAway = false
                if before.isEditing { editor.focus() }
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}
#endif
