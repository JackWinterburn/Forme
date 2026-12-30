#if canImport(UIKit)
import FormeModel
import SwiftUI

/// Buttons for everything the keyboard can do. Put it wherever suits the app: it has no background of its own.
public struct FormatBar: View {
    private let editor: BlockEditor
    private let canAddImages: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    public init(_ editor: BlockEditor, canAddImages: Bool = true) {
        self.editor = editor
        self.canAddImages = canAddImages
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            buttons
            ScrollView(.horizontal, showsIndicators: false) { buttons }
        }
    }

    private var theme: BlockTheme { editor.theme }

    /// The words here stop growing before they push the buttons off the bar, as words in the app's other bars do.
    private func face(_ size: CGFloat, style: UIFont.TextStyle? = nil) -> Font {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(textSize, .xxxLarge)))
        return Font(theme.interfaceFont(size, .medium, style: style, traits: traits) as CTFont)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            addButton
            turnMenu
            if let table = editor.state.table { tableMenu(table) }
            separator
            ForEach([TextStyle.bold, .italic, .underline, .strikethrough, .highlight, .code], id: \.self) { button(.style($0), isOn: editor.state.styles.contains($0)) }
            ColorButton(editor: editor)
            button(.link, isOn: editor.state.isLink)
            button(.inlineEquation).disabled(editor.state.isInTable || editor.state.kind == .code)
            separator
            button(.outdent).disabled(!editor.state.canOutdent)
            button(.indent).disabled(!editor.state.canIndent)
            if canAddImages {
                separator
                button(.addImage)
            }
        }
        .foregroundStyle(Color(theme.text))
        .buttonStyle(.plain)
    }

    private var addButton: some View {
        Button { editor.run(.addBlock) } label: {
            HStack(spacing: 6) {
                theme.picture(BlockCommand.addBlock.symbol, size: 20).font(face(16))
                Text("Add").font(face(15, style: .subheadline)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(BlockCommand.addBlock.title)
        .help(BlockCommand.addBlock.title)
    }

    private var turnMenu: some View {
        Menu {
            Picker("Turn into", selection: Binding { editor.state.kind } set: { kind in if let kind, kind != editor.state.kind { editor.run(.turnInto(kind)) } }) {
                ForEach(BlockCommand.kinds, id: \.self) { kind in
                    Label { Text(BlockCommand.turnInto(kind).title) } icon: { Image(uiImage: BlockCommand.turnInto(kind).icon(in: theme)) }.tag(Optional(kind))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(editor.state.kind.map { BlockCommand.turnInto($0).title } ?? "Mixed").font(face(15, style: .subheadline)).lineLimit(1).fixedSize()
                theme.picture("chevron.up.chevron.down", size: 13).font(theme.face(11, style: nil))
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("Turn into")
        .disabled(editor.state.kind?.isText == false)
    }

    private func tableMenu(_ table: TableState) -> some View {
        Menu { TableMenuItems(theme: theme, groups: TableCommand.menu(table)) { editor.run(.table($0)) } } label: {
            theme.picture("tablecells", size: 20).font(face(16)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Table")
    }

    private var separator: some View { Rectangle().fill(Color(theme.hairline)).frame(width: 1, height: 22).padding(.horizontal, 4) }

    private func button(_ command: BlockCommand, isOn: Bool = false) -> some View {
        Button { editor.run(command) } label: {
            theme.picture(command.symbol, size: 20)
                .font(face(16))
                .foregroundStyle(Color(isOn ? theme.onAccent : theme.text))
                .frame(width: 44, height: 44)
                .background(isOn ? Color(theme.accent) : .clear, in: .rect(cornerRadius: 12))
                .contentShape(.rect)
        }
        .accessibilityLabel(command.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(command.title)
    }
}
#endif
