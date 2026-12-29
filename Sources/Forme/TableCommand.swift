#if canImport(UIKit)
import FormeModel
import SwiftUI
import UIKit

/// What can be done to the table with the caret in it. Each acts on the cells chosen, or else on the caret's.
public enum TableCommand: Hashable, Sendable {
    public enum Part: Hashable, Sendable { case cells, rows, columns }

    case addRowAbove, addRowBelow, moveRowUp, moveRowDown, deleteRow
    case addColumnBefore, addColumnAfter, moveColumnLeft, moveColumnRight, deleteColumn
    /// Back to a width that looks after itself.
    case automaticWidth
    case wider, narrower
    /// The colour of the words. Nil for the usual.
    case color(BlockColor?, Part)
    /// The colour behind them.
    case background(BlockColor?, Part)
    /// Starts choosing several cells, with a corner to drag.
    case chooseCells
    case merge, unmerge
    case header, headerColumn, fitWidth

    var title: String {
        switch self {
        case .addRowAbove: "Add row above"
        case .addRowBelow: "Add row below"
        case .moveRowUp: "Move row up"
        case .moveRowDown: "Move row down"
        case .deleteRow: "Delete row"
        case .addColumnBefore: "Add column before"
        case .addColumnAfter: "Add column after"
        case .moveColumnLeft: "Move column left"
        case .moveColumnRight: "Move column right"
        case .deleteColumn: "Delete column"
        case .automaticWidth: "Automatic width"
        case .wider: "Make column wider"
        case .narrower: "Make column narrower"
        case .color(let color, _): color?.title ?? "Default"
        case .background(let color, _): color?.title ?? "None"
        case .chooseCells: "Select cells"
        case .merge: "Merge cells"
        case .unmerge: "Unmerge cells"
        case .header: "Header row"
        case .headerColumn: "Header column"
        case .fitWidth: "Fit to width"
        }
    }

    var symbol: String {
        switch self {
        case .addRowAbove: "arrow.up.to.line"
        case .addRowBelow: "arrow.down.to.line"
        case .addColumnBefore: "arrow.left.to.line"
        case .addColumnAfter: "arrow.right.to.line"
        case .moveRowUp: "arrow.up"
        case .moveRowDown: "arrow.down"
        case .moveColumnLeft: "arrow.left"
        case .moveColumnRight: "arrow.right"
        case .deleteRow, .deleteColumn: "trash"
        case .automaticWidth: "arrow.uturn.backward"
        case .wider: "arrow.left.and.right"
        case .narrower: "arrow.right.and.line.vertical.and.arrow.left"
        case .color: "textformat"
        case .background: "square.fill"
        case .chooseCells: "rectangle.dashed"
        case .merge: "arrow.triangle.merge"
        case .unmerge: "arrow.triangle.branch"
        case .header: "tablecells"
        case .headerColumn: "tablecells"
        case .fitWidth: "arrow.left.and.right.square"
        }
    }

    var image: UIImage? {
        switch self {
        case .color(let color?, _): UIImage(systemName: symbol)?.withTintColor(BlockTheme().color(color), renderingMode: .alwaysOriginal)
        // Those behind words are too pale to tell apart in a menu.
        case .background(let color?, _): UIImage(systemName: symbol)?.withTintColor(BlockTheme().color(color), renderingMode: .alwaysOriginal)
        case .background(nil, _): UIImage(systemName: "square.slash")
        default: UIImage(systemName: symbol)
        }
    }

    var isDestructive: Bool { self == .deleteRow || self == .deleteColumn }

    // MARK: Menu

    /// Something in the table's menu, with what's inside it if it's a menu too.
    enum Item: Hashable {
        case command(TableCommand, title: String, isOn: Bool = false, isEnabled: Bool = true)
        case menu(String, symbol: String, [[Item]])
    }

    private static let colors: [BlockColor?] = [nil] + BlockColor.allCases.map(Optional.some)

    /// Everything on offer, a menu for each thing it could be about.
    static func menu(_ state: TableState) -> [[Item]] {
        func item(_ command: TableCommand, _ title: String? = nil, isOn: Bool = false, isEnabled: Bool = true) -> Item {
            .command(command, title: title ?? command.title, isOn: isOn, isEnabled: isEnabled)
        }
        func palettes(_ part: Part) -> [Item] {
            // What's ticked is the first cell's, so for a whole row it would only mislead.
            let isCells = part == .cells
            return [
                .menu("Text colour", symbol: "textformat", [colors.map { item(.color($0, part), isOn: isCells && state.color == $0) }]),
                .menu("Background", symbol: "paintbrush", [colors.map { item(.background($0, part), isOn: isCells && state.background == $0) }]),
            ]
        }
        let rows = state.rows > 1 ? "\(state.rows) rows" : "row", columns = state.columns > 1 ? "\(state.columns) columns" : "column"
        return [
            [
                .menu("Row", symbol: "rectangle.split.1x2", [
                    [item(.addRowAbove, "Add above"), item(.addRowBelow, "Add below")],
                    [item(.moveRowUp, "Move up", isEnabled: state.canMoveUp), item(.moveRowDown, "Move down", isEnabled: state.canMoveDown)],
                    palettes(.rows), [item(.deleteRow, "Delete \(rows)")],
                ]),
                .menu("Column", symbol: "rectangle.split.2x1", [
                    [item(.addColumnBefore, "Add before"), item(.addColumnAfter, "Add after")],
                    [item(.moveColumnLeft, "Move left", isEnabled: state.canMoveLeft), item(.moveColumnRight, "Move right", isEnabled: state.canMoveRight)],
                    palettes(.columns) + (state.hasWidth ? [item(.automaticWidth)] : []), [item(.deleteColumn, "Delete \(columns)")],
                ]),
                .menu(state.rows * state.columns > 1 ? "Cells" : "Cell", symbol: "square", [
                    palettes(.cells),
                    (state.isChoosing ? [] : [item(.chooseCells)]) + (state.canMerge ? [item(.merge)] : []) + (state.canUnmerge ? [item(.unmerge)] : []),
                ].filter { !$0.isEmpty }),
            ],
            [item(.header, isOn: state.hasHeader), item(.headerColumn, isOn: state.hasHeaderColumn), item(.fitWidth, isOn: state.fitsWidth)],
        ]
    }

    @MainActor static func elements(_ groups: [[Item]], run: @escaping (TableCommand) -> Void) -> [UIMenuElement] {
        groups.map { group in
            UIMenu(options: .displayInline, children: group.map { item in
                switch item {
                case .command(let command, let title, let isOn, let isEnabled):
                    UIAction(title: title, image: command.image, attributes: isEnabled ? (command.isDestructive ? .destructive : []) : .disabled, state: isOn ? .on : .off) { _ in run(command) }
                case .menu(let title, let symbol, let groups): UIMenu(title: title, image: UIImage(systemName: symbol), children: elements(groups, run: run))
                }
            })
        }
    }
}

/// What the table's menu needs to know about the table and the cells it would act on.
struct TableState: Equatable, Sendable {
    var rows = 1, columns = 1
    var hasHeader = false, hasHeaderColumn = false, fitsWidth = false, hasWidth = false
    var canMoveUp = false, canMoveDown = false, canMoveLeft = false, canMoveRight = false
    var isChoosing = false, canMerge = false, canUnmerge = false
    var color: BlockColor?, background: BlockColor?
}

/// The same menu for SwiftUI.
struct TableMenuItems: View {
    let groups: [[TableCommand.Item]]
    let run: (TableCommand) -> Void

    var body: some View {
        ForEach(groups, id: \.self) { group in
            Section {
                ForEach(group, id: \.self) { item in
                    switch item {
                    case .command(let command, let title, let isOn, let isEnabled):
                        if isOn {
                            Toggle(isOn: Binding { true } set: { _ in run(command) }) { label(title, command) }
                        } else {
                            Button(role: command.isDestructive ? .destructive : nil) { run(command) } label: { label(title, command) }.disabled(!isEnabled)
                        }
                    case .menu(let title, let symbol, let groups):
                        Menu(title, systemImage: symbol) { TableMenuItems(groups: groups, run: run) }
                    }
                }
            }
        }
    }

    private func label(_ title: String, _ command: TableCommand) -> some View { Label { Text(title) } icon: { command.image.map(Image.init(uiImage:)) } }
}
#endif
