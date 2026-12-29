#if canImport(UIKit)
import FormeModel
import SwiftUI

/// Buttons for everything the keyboard can do. Put it wherever suits the app: it has no background of its own.
public struct FormatBar: View {
    private let editor: BlockEditor
    private let canAddImages: Bool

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

    private var buttons: some View {
        HStack(spacing: 0) {
            button(.addBlock)
            Menu {
                Picker("Turn into", selection: Binding { editor.state.kind } set: { kind in if let kind, kind != editor.state.kind { editor.run(.turnInto(kind)) } }) {
                    ForEach(BlockCommand.kinds, id: \.self) { kind in
                        Label { Text(BlockCommand.turnInto(kind).title) } icon: { Image(uiImage: BlockCommand.turnInto(kind).image) }.tag(Optional(kind))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(editor.state.kind.map { BlockCommand.turnInto($0).title } ?? "Mixed").font(.subheadline.weight(.medium)).lineLimit(1).fixedSize()
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .padding(.horizontal, 10)
                .frame(height: 40)
                .contentShape(.rect)
            }
            .accessibilityLabel("Turn into")
            .disabled(editor.state.kind?.isText == false)
            if editor.state.isInTable {
                Menu {
                    ForEach([[TableCommand.addRowAbove, .addRowBelow], [.addColumnBefore, .addColumnAfter], [.header], [.deleteRow, .deleteColumn]], id: \.self) { group in
                        Section {
                            ForEach(group, id: \.self) { command in
                                Button(command.title, systemImage: command.symbol, role: group.contains(.deleteRow) ? .destructive : nil) { editor.run(.table(command)) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "tablecells").font(.system(size: 16, weight: .medium)).frame(width: 40, height: 40).contentShape(.circle)
                }
                .accessibilityLabel("Table")
            }
            separator
            ForEach([TextStyle.bold, .italic, .underline, .strikethrough, .highlight, .code], id: \.self) { button(.style($0), isOn: editor.state.styles.contains($0)) }
            ColorButton(editor: editor)
            button(.link, isOn: editor.state.isLink)
            separator
            button(.outdent).disabled(!editor.state.canOutdent)
            button(.indent).disabled(!editor.state.canIndent)
            if canAddImages {
                separator
                button(.addImage)
            }
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
    }

    private var separator: some View { Divider().frame(height: 22).padding(.horizontal, 4) }

    private func button(_ command: BlockCommand, isOn: Bool = false) -> some View {
        Button { editor.run(command) } label: {
            Image(systemName: command.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 40, height: 40)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .circle)
                .contentShape(.circle)
        }
        .accessibilityLabel(command.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(command.title)
    }
}
#endif
