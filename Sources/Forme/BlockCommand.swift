#if canImport(UIKit)
import FormeModel
import UIKit

/// Everything a person can do to a document. Menus, shortcuts, the slash menu, toolbars and your own buttons all go through
/// `BlockEditor.run`.
public enum BlockCommand: Hashable, Sendable {
    /// Changes the words selected, or the next ones typed.
    case style(TextStyle)
    /// Colours the words selected, or the next ones typed. The same again takes it away.
    case color(ColorChoice)
    /// The same for the whole of the blocks at the selection.
    case blockColor(ColorChoice)
    /// Whichever colour was used last, on words.
    case lastColor
    /// Changes what the blocks at the selection are. For an image or divider, adds one.
    case turnInto(BlockKind)
    case indent, outdent
    case moveUp, moveDown
    case duplicate, delete
    case toggleDone
    case link
    /// Makes a formula of the words selected, or changes the one at the caret, or adds one.
    case inlineEquation
    case addImage
    case selectBlock
    case addBlock
    /// Offers dates, or emoji, to put in at the caret.
    case date, emoji
    /// Hides or shows what's under a heading or in a toggle.
    case fold
    /// Changes the table with the caret in it.
    case table(TableCommand)
    /// Adds this many empty columns.
    case columns(Int)
    /// Adds tabs with nothing in them.
    case tabs
    /// Changes the tabs with the caret in them.
    case tab(TabCommand)
    /// Adds a synced block with nothing in it, or makes one of the blocks at the selection.
    case synced, sync
    /// Changes the synced block with the caret in it.
    case syncedBlock(SyncedCommand)
    /// Makes columns of the block and the one above it.
    case putBeside
    /// Changes the columns with the caret in them.
    case column(ColumnCommand)
    /// One of the app's own.
    case insert(BlockInsert)
    case undo, redo

    /// The kinds on offer, in order.
    public static let kinds: [BlockKind] = [.paragraph, .heading1, .heading2, .heading3, .heading4, .todo, .bullet, .numbered, .toggle, .quote, .callout, .code]
    /// Everything the slash menu offers.
    public static let insertable: [BlockCommand] = kinds.map(turnInto) + [.turnInto(.table), .addImage, .turnInto(.divider), .turnInto(.contents), .turnInto(.equation), .inlineEquation, .turnInto(.template), .date, .emoji] + (2...4).map(columns) + [.tabs, .synced]

    /// Containers don't go in one another, so these aren't offered there.
    var makesContainer: Bool { if case .columns = self { true } else { self == .tabs || self == .synced } }
    /// What it offers besides, once enough has been typed to know that a colour is wanted.
    static let colors: [BlockCommand] = (ColorChoice.all(background: false) + ColorChoice.all(background: true)).map(blockColor)

    public var title: String {
        switch self {
        case .style(.bold): "Bold"
        case .style(.italic): "Italic"
        case .style(.underline): "Underline"
        case .style(.strikethrough): "Strikethrough"
        case .style(.highlight): "Highlight"
        case .style(.code): "Inline code"
        case .style(let style): style.rawValue.capitalized
        case .color(let choice), .blockColor(let choice): choice.title
        case .lastColor: "Last colour used"
        case .turnInto(.paragraph): "Text"
        case .turnInto(.heading1): "Heading 1"
        case .turnInto(.heading2): "Heading 2"
        case .turnInto(.heading3): "Heading 3"
        case .turnInto(.heading4): "Heading 4"
        case .turnInto(.todo): "To-do list"
        case .turnInto(.bullet): "Bulleted list"
        case .turnInto(.numbered): "Numbered list"
        case .turnInto(.toggle): "Toggle list"
        case .turnInto(.quote): "Quote"
        case .turnInto(.callout): "Callout"
        case .turnInto(.code): "Code"
        case .turnInto(.divider): "Divider"
        case .turnInto(.table): "Table"
        case .turnInto(.contents): "Table of contents"
        case .turnInto(.equation): "Equation"
        case .turnInto(.template): "Template button"
        case .turnInto(let kind): kind.rawValue.capitalized
        case .indent: "Indent"
        case .outdent: "Outdent"
        case .moveUp: "Move up"
        case .moveDown: "Move down"
        case .duplicate: "Duplicate"
        case .delete: "Delete"
        case .toggleDone: "Mark as done"
        case .link: "Link"
        case .inlineEquation: "Inline equation"
        case .addImage: "Image"
        case .selectBlock: "Select block"
        case .addBlock: "Add a block"
        case .date: "Date"
        case .emoji: "Emoji"
        case .fold: "Fold section"
        case .table(let command): command.title
        case .columns(let count): "\(count) columns"
        case .tabs: "Tabs"
        case .tab(let command): command.title
        case .synced: "Synced block"
        case .sync: "Turn into synced block"
        case .syncedBlock(let command): command.title
        case .putBeside: "Put beside the block above"
        case .column(let command): command.title
        case .insert(let insert): insert.title
        case .undo: "Undo"
        case .redo: "Redo"
        }
    }

    /// Its icon as the system draws it.
    @MainActor public var image: UIImage { icon(in: BlockTheme()) }

    /// Its icon, drawn the theme's way. Headings are H1 to H4, which there are no symbols for.
    @MainActor public func icon(in theme: BlockTheme) -> UIImage {
        if case .color(let choice) = self { return choice.image(theme) }
        if case .blockColor(let choice) = self { return choice.image(theme) }
        let level: String? = switch self {
        case .turnInto(.heading1): "H1"
        case .turnInto(.heading2): "H2"
        case .turnInto(.heading3): "H3"
        case .turnInto(.heading4): "H4"
        default: nil
        }
        guard let level else { return theme.image(symbol) ?? UIImage() }
        let words = NSAttributedString(string: level, attributes: [.font: theme.interfaceFont(14, .semibold)])
        let size = words.size()
        return UIGraphicsImageRenderer(size: size).image { _ in words.draw(at: .zero) }.withRenderingMode(.alwaysTemplate)
    }

    /// The system symbol closest to it.
    public var symbol: String {
        switch self {
        case .style(.bold): "bold"
        case .style(.italic): "italic"
        case .style(.underline): "underline"
        case .style(.strikethrough): "strikethrough"
        case .style(.highlight): "highlighter"
        case .style: "chevron.left.forwardslash.chevron.right"
        case .color, .blockColor: "paintpalette"
        case .lastColor: "paintbrush.pointed"
        case .turnInto(.paragraph): "text.alignleft"
        case .turnInto(.heading1), .turnInto(.heading2), .turnInto(.heading3), .turnInto(.heading4): "textformat.size"
        case .turnInto(.todo): "checklist"
        case .turnInto(.bullet): "list.bullet"
        case .turnInto(.numbered): "list.number"
        case .turnInto(.toggle): "arrowtriangle.right.square"
        case .turnInto(.quote): "text.quote"
        case .turnInto(.callout): "lightbulb"
        case .turnInto(.code): "curlybraces"
        case .turnInto(.divider): "minus"
        case .turnInto(.table): "tablecells"
        case .turnInto(.contents): "list.bullet.indent"
        case .turnInto(.equation): "function"
        case .turnInto(.template): "plus.rectangle.on.rectangle"
        case .turnInto: "square.dashed"
        case .indent: "increase.indent"
        case .outdent: "decrease.indent"
        case .moveUp: "arrow.up"
        case .moveDown: "arrow.down"
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        case .toggleDone: "checkmark.square"
        case .link: "link"
        case .inlineEquation: "x.squareroot"
        case .addImage: "photo"
        case .selectBlock: "selection.pin.in.out"
        case .addBlock: "plus"
        case .date: "calendar"
        case .emoji: "face.smiling"
        case .fold: "chevron.down"
        case .table(let command): command.symbol
        case .columns(2): "rectangle.split.2x1"
        case .columns: "rectangle.split.3x1"
        case .tabs: "rectangle.topthird.inset.filled"
        case .tab(let command): command.symbol
        case .synced, .sync: SyncedCommand.symbol
        case .syncedBlock(let command): command.symbol
        case .putBeside: "rectangle.righthalf.inset.filled"
        case .column(let command): command.symbol
        case .insert(let insert): insert.symbol
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        }
    }

    /// Other words people might type to find it.
    var aliases: [String] {
        switch self {
        case .turnInto(.paragraph): ["paragraph", "plain", "body"]
        case .turnInto(.heading1): ["h1", "title"]
        case .turnInto(.heading2): ["h2", "subtitle"]
        case .turnInto(.heading3): ["h3"]
        case .turnInto(.heading4): ["h4"]
        case .turnInto(.todo): ["todo", "checkbox", "task", "checklist"]
        case .turnInto(.bullet): ["ul", "points", "unordered"]
        case .turnInto(.numbered): ["ol", "ordered"]
        case .turnInto(.toggle): ["collapse", "fold", "details", "expand"]
        case .turnInto(.callout): ["note", "info", "box"]
        case .date: ["today", "tomorrow", "yesterday", "now", "time", "calendar", "day"]
        case .emoji: ["smiley", "emoticon"]
        case .turnInto(.divider): ["line", "rule", "separator", "hr"]
        case .turnInto(.table): ["grid", "columns", "rows"]
        case .turnInto(.contents): ["contents", "toc", "outline", "index", "headings"]
        case .turnInto(.equation), .inlineEquation: ["maths", "math", "latex", "tex", "formula", "katex"]
        case .turnInto(.template): ["button", "repeat", "copy"]
        case .addImage: ["photo", "picture"]
        case .columns: ["columns", "side by side", "layout"]
        case .tabs: ["tabbed"]
        case .synced: ["shared", "mirror"]
        case .insert(let insert): insert.aliases
        default: []
        }
    }

    /// What to type for it at the start of a block, shown beside it in the slash menu.
    var typed: String? {
        switch self {
        case .turnInto(.heading1): "#"
        case .turnInto(.heading2): "##"
        case .turnInto(.heading3): "###"
        case .turnInto(.heading4): "####"
        case .turnInto(.todo): "[]"
        case .turnInto(.bullet): "-"
        case .turnInto(.numbered): "1."
        case .turnInto(.toggle): ">>"
        case .turnInto(.quote): ">"
        case .turnInto(.code): "```"
        case .turnInto(.divider): "---"
        case .turnInto(.equation): "$$"
        case .date: "@"
        case .emoji: ":"
        case .insert(let insert): insert.typed
        default: nil
        }
    }

    // MARK: Shortcuts

    static let shortcuts: [(command: BlockCommand, input: String, modifiers: UIKeyModifierFlags)] = [
        (.style(.bold), "b", .command), (.style(.italic), "i", .command), (.style(.underline), "u", .command),
        (.style(.strikethrough), "x", [.command, .shift]), (.style(.highlight), "h", [.command, .shift]), (.style(.code), "e", .command),
        (.link, "k", .command), (.inlineEquation, "e", [.command, .alternate]), (.lastColor, "c", [.command, .shift]),
        (.turnInto(.paragraph), "0", [.command, .alternate]), (.turnInto(.heading1), "1", [.command, .alternate]),
        (.turnInto(.heading2), "2", [.command, .alternate]), (.turnInto(.heading3), "3", [.command, .alternate]),
        (.turnInto(.todo), "4", [.command, .alternate]), (.turnInto(.bullet), "5", [.command, .alternate]),
        (.turnInto(.numbered), "6", [.command, .alternate]), (.turnInto(.quote), "7", [.command, .alternate]),
        (.turnInto(.code), "8", [.command, .alternate]), (.turnInto(.callout), "9", [.command, .alternate]),
        (.indent, "]", .command), (.outdent, "[", .command),
        (.moveUp, UIKeyCommand.inputUpArrow, [.alternate, .command]), (.moveDown, UIKeyCommand.inputDownArrow, [.alternate, .command]),
        (.duplicate, "d", .command), (.toggleDone, "\r", .command), (.fold, "t", [.command, .alternate]),
    ]

    @MainActor func keyCommand(_ theme: BlockTheme) -> UIKeyCommand? {
        guard let index = Self.shortcuts.firstIndex(where: { $0.command == self }) else { return nil }
        let shortcut = Self.shortcuts[index]
        let command = UIKeyCommand(title: title, image: icon(in: theme), action: #selector(BlockTextView.runShortcut(_:)),
                                   input: shortcut.input, modifierFlags: shortcut.modifiers, propertyList: index)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// For the menu bar, which also lists kinds of block without a shortcut.
    @MainActor func menuCommand(_ theme: BlockTheme) -> UICommand? {
        if let command = keyCommand(theme) { return command }
        guard case .turnInto(let kind) = self else { return nil }
        return UICommand(title: title, image: icon(in: theme), action: #selector(BlockTextView.runShortcut(_:)), propertyList: kind.rawValue)
    }

    /// What an item made by either of those does.
    static func of(_ item: UICommand) -> BlockCommand? {
        if let index = item.propertyList as? Int { return shortcuts.indices.contains(index) ? shortcuts[index].command : nil }
        return (item.propertyList as? String).map { .turnInto(BlockKind($0)) }
    }
}

/// Something of your app's own in the slash menu.
public struct BlockInsert: Hashable, Sendable {
    public var title: String
    /// A system symbol.
    public var symbol: String
    /// Other words people might type to find it.
    public var aliases: [String]
    /// Typing this does the same without the menu.
    public var typed: String?
    public var action: @MainActor @Sendable (BlockEditor) -> Void

    public init(_ title: String, symbol: String, aliases: [String] = [], typed: String? = nil, action: @escaping @MainActor @Sendable (BlockEditor) -> Void) {
        self.title = title
        self.symbol = symbol
        self.aliases = aliases
        self.typed = typed
        self.action = action
    }

    public static func == (a: BlockInsert, b: BlockInsert) -> Bool { a.title == b.title }
    public func hash(into hasher: inout Hasher) { hasher.combine(title) }
}

/// The Format menu, for an app to put in its menu bar. It acts on whichever document has the caret, and is dimmed when none has.
@MainActor
public enum BlockMenu {
    /// Set once the menu is in use, because the same shortcut can't be offered twice.
    private(set) static var isInstalled = false

    /// Call from `buildMenu(with:)`. Takes the place of the system's own Format menu, which not every app is given.
    /// The theme is for the icons, which an app may draw its own.
    public static func install(in builder: UIMenuBuilder, theme: BlockTheme = BlockTheme()) {
        guard builder.menu(for: .edit) != nil else { return }
        builder.remove(menu: .format)
        builder.insertSibling(make(theme), afterMenu: .edit)
        isInstalled = true
    }

    static func make(_ theme: BlockTheme = BlockTheme()) -> UIMenu {
        func group(_ commands: [BlockCommand]) -> UIMenu { UIMenu(options: .displayInline, children: commands.compactMap { $0.menuCommand(theme) }) }
        return UIMenu(title: "Format", identifier: .format, children: [
            group([.style(.bold), .style(.italic), .style(.underline), .style(.strikethrough), .style(.highlight), .style(.code), .lastColor, .link, .inlineEquation]),
            group(BlockCommand.kinds.map { .turnInto($0) }),
            group([.toggleDone, .indent, .outdent, .moveUp, .moveDown, .duplicate, .fold]),
        ])
    }
}
#endif
