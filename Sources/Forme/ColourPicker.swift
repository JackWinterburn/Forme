#if canImport(UIKit)
import FormeModel
import SwiftUI

/// A colour as an A on a tile, for buttons.
struct ColorTile: View {
    let choice: ColorChoice
    var isOn = false
    var side: CGFloat = 26
    var theme = BlockTheme()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.27)
        Text("A")
            .font(theme.face(side * 0.56, .semibold, style: nil))
            .foregroundStyle(Color((choice.isBackground ? nil : choice.color).map(theme.color) ?? theme.text))
            .frame(width: side, height: side)
            .background(choice.isBackground ? choice.color.map { Color(theme.background($0)) } ?? .clear : .clear, in: shape)
            .overlay { shape.strokeBorder(Color(isOn ? theme.accent : theme.hairline), lineWidth: isOn ? 2 : 1) }
    }
}

/// A row of colours, or two where there isn't the width.
struct ColorRow: View {
    let theme: BlockTheme
    let title: String
    let background: Bool
    let current: BlockColor?
    let choose: (ColorChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PickerTitle(title, theme)
            // Two rows of five, so that each is as wide as a finger on any screen.
            row(ColorChoice.all(background: background)[..<5])
            row(ColorChoice.all(background: background)[5...])
        }
    }

    private func row(_ choices: ArraySlice<ColorChoice>) -> some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                Button { choose(choice) } label: { ColorTile(choice: choice, isOn: choice.color == current, theme: theme).frame(width: 44, height: 44).contentShape(.rect) }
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
    let theme: BlockTheme
    let color: BlockColor?
    let background: BlockColor?
    let last: ColorChoice?
    let choose: (ColorChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last {
                Button { choose(last) } label: {
                    HStack(spacing: 8) {
                        ColorTile(choice: last, theme: theme)
                        Text(last.title).font(theme.face(15, style: .subheadline))
                        Spacer(minLength: 12)
                        Text("Last used").font(theme.face(13, style: .footnote)).foregroundStyle(Color(theme.quiet))
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 3)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Last used: \(last.title)")
                Divider()
            }
            ColorRow(theme: theme, title: "Text", background: false, current: color, choose: choose)
            ColorRow(theme: theme, title: "Background", background: true, current: background, choose: choose)
        }
        .fixedSize(horizontal: true, vertical: true)
        .padding(6)
        .foregroundStyle(Color(theme.text))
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
        let state = editor.state, theme = editor.theme
        Button {
            before = state
            isOpen = true
            // Without its keyboard a cell would lose the caret to the text around the table.
            editor.keepsFocusAway = state.isInTable
        } label: {
            ZStack {
                if state.color == nil, state.background == nil {
                    theme.picture("paintpalette", size: 20).font(theme.face(16, .medium, style: nil))
                } else {
                    Text("A")
                        .font(theme.face(16, .semibold, style: nil))
                        .foregroundStyle(Color(state.color.map(theme.color) ?? theme.text))
                        .frame(width: 30, height: 30)
                        .background(state.background.map { Color(editor.theme.background($0)) } ?? .clear, in: .circle)
                        .overlay { Circle().strokeBorder(Color(theme.hairline)) }
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("Colour")
        .accessibilityValue([state.color.map { ColorChoice.text($0).title }, state.background.map { ColorChoice.background($0).title }].compactMap(\.self).joined(separator: ", "))
        .help("Colour")
        .onChange(of: isOpen) { _, isOpen in if !isOpen, before.isInTable { editor.keepsFocusAway = false } }
        .popover(isPresented: $isOpen) {
            WordColors(theme: theme, color: before.color, background: before.background, last: ColorChoice.lastUsed) { choice in
                editor.run(.color(choice))
                isOpen = false
                editor.keepsFocusAway = false
                if before.isEditing { editor.focus() }
            }
            .presentationCompactAdaptation(.popover)
            .presentationBackground(Color(theme.card))
        }
    }
}
#endif
