#if canImport(UIKit)
import FormeModel
import UIKit

/// Blocks in named tabs, one tab on show at a time.
struct TabsEmbed: PartsEmbed {
    func layout(_ block: Block, width: CGFloat, format: BlockText) -> PartsLayout {
        guard let open = format.openTab(block) else { return PartsLayout(height: TabBar.height) }
        let blocks = block.contents(of: open), top = TabBar.height + Self.headroom(blocks), height = format.height(of: blocks, width: width)
        return PartsLayout(frames: [.init(part: open, frame: CGRect(x: 0, y: top, width: width, height: height))], height: top + height)
    }

    /// On paper there's nothing to press, so they follow one another.
    func printed(_ block: Block) -> [Block]? {
        let inside = Set(block.contents.map(\.id))
        return block.writtenOut.map { block in
            var block = block
            // The names aren't headings of the document's own.
            if !inside.contains(block.id) { block.isTitle = true }
            return block
        }
    }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { TabsView(block, editor, self) }
}

final class TabsView: PartsView, EmbedOptions {
    let bar = TabBar()

    var open: String? { arrangement.frames.first?.part }
    var options: [UIMenuElement] { open.map { editor?.view.tabMenu(block.id, $0, inTab: false) ?? [] } ?? [] }

    override func name(of index: Int, among count: Int) -> String { open.map { "\(block.tabTitle($0)), tab contents" } ?? "" }
    override func isEdge(_ point: CGPoint) -> Bool { point.y < TabBar.height }

    override func arranged() {
        if bar.superview == nil { addSubview(bar) }
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: TabBar.height)
        guard let editor else { return }
        bar.show(block, open: open, editor)
    }

    /// The tab whose name is at a point.
    func tab(at point: CGPoint) -> (part: String, frame: CGRect)? { bar.tab(at: convert(point, to: bar)).map { ($0.part, convert($0.frame, from: bar)) } }
}

/// The names of the tabs, in a row that scrolls if there are many.
final class TabBar: UIScrollView {
    /// The height of the names follows the size of the reader's words, whoever's typeface they're in.
    private static var font: UIFont { .preferredFont(forTextStyle: .subheadline) }
    /// Room for a finger, whatever the size of the words.
    static var height: CGFloat { (max(font.lineHeight + 14, 34) + 10).rounded() }

    private var buttons: [TabButton] = []
    private let add = ReachingButton(type: .system)
    private let line = UIView()
    private var shown: String?
    private weak var editor: BlockEditor?
    private var id = UUID()

    init() {
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        alwaysBounceHorizontal = false
        scrollsToTop = false
        contentInsetAdjustmentBehavior = .never
        accessibilityIdentifier = "tabBar"
        accessibilityTraits = .tabBar
        accessibilityContainerType = .semanticGroup
        accessibilityLabel = "Tabs"
        addSubview(line)
        add.accessibilityLabel = "Add a tab"
        add.isPointerInteractionEnabled = true
        add.addAction(UIAction { [weak self] _ in
            guard let self, let part = shown else { return }
            editor?.view.run(.add, tab: part, of: id)
        }, for: .touchUpInside)
        addSubview(add)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ block: Block, open: String?, _ editor: BlockEditor) {
        (self.editor, id) = (editor, block.id)
        let parts = block.parts.map(\.id), theme = editor.theme
        while buttons.count > parts.count { buttons.removeLast().removeFromSuperview() }
        while buttons.count < parts.count {
            let button = TabButton()
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                self.editor?.view.open(tab: button.part, of: id, takingCaret: true)
            }, for: .touchUpInside)
            buttons.append(button)
            addSubview(button)
        }
        for (index, (button, part)) in zip(buttons, parts).enumerated() {
            button.part = part
            button.show(block.tabTitle(part), theme.interfaceFont(15, style: .subheadline), isOpen: part == open, theme)
            // Pressing the one that's open has nowhere else to go.
            button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak editor] give in give(editor?.view.tabMenu(block.id, part, inTab: false) ?? []) }])
            button.showsMenuAsPrimaryAction = part == open
            button.accessibilityHint = part == open ? "Opens the tab’s options" : nil
            button.accessibilityValue = "\(index + 1) of \(parts.count)"
            button.accessibilityCustomActions = [TabCommand.rename, .moveLeft, .moveRight, .delete].filter { editor.view.canRun($0, tab: part, of: block.id) }.map { command in
                UIAccessibilityCustomAction(name: command.title) { [weak editor] _ in editor?.view.run(command, tab: part, of: block.id); return true }
            }
        }
        add.tintColor = theme.quiet
        add.setImage(theme.image("plus", size: 17, UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)), for: .normal)
        line.backgroundColor = theme.hairline
        let isNew = shown != open
        shown = open
        arrange()
        if isNew { reveal(animated: window != nil) }
    }

    private func arrange() {
        var x: CGFloat = 0
        let height = bounds.height - 10
        for button in buttons {
            let width = min(max(button.intrinsicContentSize.width.rounded(.up), 44), max(bounds.width * 0.7, 120))
            button.frame = CGRect(x: x, y: 0, width: width, height: height)
            x += width + 4
        }
        add.frame = CGRect(x: x, y: 0, width: 44, height: height)
        contentSize = CGSize(width: x + 44, height: bounds.height)
        line.frame = CGRect(x: -500, y: bounds.height - 6, width: max(contentSize.width, bounds.width) + 1000, height: 1 / max(traitCollection.displayScale, 1))
    }

    /// Scrolls the open one into sight.
    private func reveal(animated: Bool) {
        guard let button = buttons.first(where: { $0.part == shown }) else { return }
        // With a bit of its neighbours, so it's clear that there are more.
        scrollRectToVisible(button.frame.insetBy(dx: -36, dy: 0), animated: animated)
    }

    func tab(at point: CGPoint) -> (part: String, frame: CGRect)? {
        guard bounds.contains(point) else { return nil }
        return buttons.first { $0.frame.contains(point) }.map { ($0.part, $0.frame) }
    }

    /// A swipe that starts on a name scrolls too.
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

private final class TabButton: UIButton {
    var part = ""

    init() {
        super.init(frame: .zero)
        preferredBehavioralStyle = .pad
        isPointerInteractionEnabled = true
        accessibilityIdentifier = "tab"
        // A popover over the page greys the tint, which took the chosen tab's words with it and left it solid black.
        tintAdjustmentMode = .normal
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Reaches down to the line under the names, as there's nothing above to reach into.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        CGRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, 44)).contains(point)
    }

    func show(_ title: String, _ font: UIFont, isOpen: Bool, _ theme: BlockTheme) {
        var look = UIButton.Configuration.plain()
        look.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        look.titleLineBreakMode = .byTruncatingTail
        let heavy = theme.fonts?(.standard, true, font.pointSize, .semibold, false)
            ?? UIFont(descriptor: font.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]]), size: font.pointSize)
        let font = isOpen ? heavy : font
        look.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
        look.baseForegroundColor = isOpen ? theme.onAccent : theme.quiet
        look.background.backgroundColor = isOpen ? theme.accent : .clear
        look.background.cornerRadius = 10
        configuration = look
        accessibilityLabel = title
        accessibilityTraits = isOpen ? [.button, .selected] : .button
    }
}

/// What can be done to a tab, or to the tabs it's one of.
public enum TabCommand: Hashable, Sendable, CaseIterable {
    case next, previous, rename, moveLeft, moveRight, add, delete, moveOut, moveUp, moveDown, duplicate, takeApart, deleteAll

    var title: String {
        switch self {
        case .next: "Next tab"
        case .previous: "Previous tab"
        case .rename: "Rename tab…"
        case .moveLeft: "Move tab left"
        case .moveRight: "Move tab right"
        case .add: "Add a tab"
        case .delete: "Delete tab"
        case .moveOut: "Move out of the tabs"
        case .moveUp: "Move tabs up"
        case .moveDown: "Move tabs down"
        case .duplicate: "Duplicate tabs"
        case .takeApart: "Remove tabs, keep contents"
        case .deleteAll: "Delete tabs and contents"
        }
    }

    var symbol: String {
        switch self {
        case .next, .moveRight: "arrow.right"
        case .previous, .moveLeft: "arrow.left"
        case .rename: "pencil"
        case .add: "plus"
        case .delete, .deleteAll: "trash"
        case .moveOut: "arrow.down.to.line"
        case .moveUp: "arrow.up"
        case .moveDown: "arrow.down"
        case .duplicate: "plus.square.on.square"
        case .takeApart: "rectangle"
        }
    }
}

extension BlockTextView {
    // MARK: Showing one

    /// Puts another tab on show. Nothing about the document changes, so there's nothing to undo or save.
    /// - Parameter takingCaret: Whether the caret goes along if it's in these tabs.
    func open(tab part: String, of id: UUID, takingCaret: Bool) {
        guard !isPart, let editor, let block = block(id), block.kind == .tabs, block.parts.contains(where: { $0.id == part }), format.openTab(block) != part else { return }
        let left = editor.text.container?.block.id == id ? editor.text : nil, wasWriting = left?.isFirstResponder == true
        left?.closeSlash()
        editor.openTabs[id] = part
        editor.onOpenTab?()
        remeasure(container: id)
        guard let view = embedViews[id]?.view as? TabsView else { return }
        view.setNeedsLayout()
        layoutIfNeeded()
        view.layoutIfNeeded()
        guard takingCaret, left != nil || field.map({ ($0 as? UIView)?.isDescendant(of: view) == true }) == true, let text = view.shownTexts.first else { return }
        if wasWriting || field != nil { _ = text.becomeFirstResponder() } else { text.takeFocus() }
    }

    /// The caret can only go to a block that's on show.
    func bringForward(_ id: UUID) {
        guard !isPart, let info = BlockText.first(in: textStorage, where: { info, _ in info.kind == .tabs && info.contents.contains { $0.id == id } })?.info,
              let part = info.contents.first(where: { $0.id == id })?.place?.part else { return }
        open(tab: part, of: info.id, takingCaret: false)
    }

    /// Every set of tabs, by its id.
    var tabs: [UUID: BlockInfo] {
        var result: [UUID: BlockInfo] = [:]
        BlockText.eachBlock(in: textStorage) { info, _ in if info.kind == .tabs { result[info.id] = info } }
        return result
    }

    /// Undoing something in a tab that isn't on show would look as if nothing had happened.
    func showChanged(since before: [UUID: BlockInfo]) {
        for (id, info) in tabs {
            guard let old = before[id], old != info else { continue }
            let block = info.block(RichText()), was = old.block(RichText()), parts = Set(was.parts.map(\.id))
            if let part = block.parts.first(where: { !parts.contains($0.id) || !Self.same(block.contents(of: $0.id), was.contents(of: $0.id)) }) { open(tab: part.id, of: id, takingCaret: true) }
        }
    }

    // MARK: Commands

    /// New tabs, with the caret in the first.
    func insertTabs() {
        guard !isPart else { return }
        let tabs = Block.tabs(["Tab 1", "Tab 2"])
        insert([tabs])
        // Not while the keyboard is still busy with the Return that chose this.
        DispatchQueue.main.async { [weak self] in _ = self?.focus(embed: tabs.id) }
    }

    /// For the tab the caret is in.
    func runTabs(_ command: TabCommand) {
        guard let container, container.block.kind == .tabs, let part = container.part(of: self) else { return }
        root.run(command, tab: part, of: container.block.id, blocks: ids(in: family(of: editable(selectedRange))))
    }

    func canRun(_ command: TabCommand, tab part: String, of id: UUID) -> Bool {
        guard let block = root.block(id), block.kind == .tabs, let index = block.parts.firstIndex(where: { $0.id == part }) else { return false }
        switch command {
        case .next, .previous, .delete: return block.parts.count > 1
        case .moveLeft: return index > 0
        case .moveRight: return index < block.parts.count - 1
        case .moveUp, .moveDown:
            guard let range = root.range(of: id) else { return false }
            return command == .moveUp ? range.location > 0 : NSMaxRange(range) < root.string.length
        default: return true
        }
    }

    /// - Parameter blocks: The ones to move out.
    func run(_ command: TabCommand, tab part: String, of id: UUID, blocks: [UUID] = []) {
        guard !isPart, canRun(command, tab: part, of: id), let block = block(id), let index = block.parts.firstIndex(where: { $0.id == part }) else { return }
        let parts = block.parts, count = parts.count
        switch command {
        case .next: open(tab: parts[(index + 1) % count].id, of: id, takingCaret: true)
        case .previous: open(tab: parts[(index + count - 1) % count].id, of: id, takingCaret: true)
        case .rename: askForName(of: part, in: id)
        case .moveLeft: change(id, name: command.title, joining: nil) { $0.movePart(part, to: index - 1) }
        case .moveRight: change(id, name: command.title, joining: nil) { $0.movePart(part, to: index + 1) }
        case .add:
            let new = Block(), name = block.nextTabName
            rearrange(command.title, selecting: .init(new.id, 0)) { blocks in
                guard let place = blocks.firstIndex(where: { $0.id == id }) else { return }
                let part = blocks[place].addPart(at: index + 1, props: ["name": .string(name)])
                blocks[place].setContents([new], of: part)
            }
        case .delete:
            // To the tab before, or the one after if it's the first.
            guard let next = block.contents(of: parts[index > 0 ? index - 1 : 1].id).first else { return }
            rearrange(command.title, selecting: .init(next.id, 0)) { BlockTree.remove(part: part, of: id, in: &$0) }
        case .moveOut: rearrange(command.title) { $0 = BlockTree.move(Set(blocks), to: .after(id), in: $0) }
        case .moveUp, .moveDown:
            moveContainer(id, up: command == .moveUp, name: command.title)
        case .takeApart: rearrange(command.title) { BlockTree.takeApart(id, in: &$0) }
        case .duplicate:
            rearrange(command.title) { blocks in if let place = blocks.firstIndex(where: { $0.id == id }) { blocks.insert(blocks[place].renewed(), at: place + 1) } }
        case .deleteAll:
            // The caret goes to what's left, before the tabs take it with them.
            if editor?.text.isFirstResponder == true { _ = becomeFirstResponder() } else { takeFocus() }
            delete(id)
        }
    }

    /// Moves the whole of a container past a neighbour. The caret stays in it.
    func moveContainer(_ id: UUID, up: Bool, name: String) {
        guard let range = range(of: id), up ? range.location > 0 : NSMaxRange(range) < string.length else { return }
        let inner = innerSelection, wasWriting = editor?.text.isFirstResponder == true
        selectedRange = NSRange(location: range.location, length: 0)
        history.group(name) { self.run(up ? .moveUp : .moveDown) }
        if let inner { place(inner, focus: wasWriting) }
    }

    private func askForName(of part: String, in id: UUID) {
        guard let block = block(id), let index = block.parts.firstIndex(where: { $0.id == part }) else { return }
        let field = BlockPrompt.Field("Tab \(index + 1)", text: block.parts[index].name, clears: true)
        let done = BlockPrompt.Button("Done", role: .main) { [weak self] typed in self?.rename(tab: part, of: id, to: typed.first ?? "") }
        editor?.ask(BlockPrompt("Rename tab", fields: [field], buttons: [.init("Cancel", role: .cancel), done]))
    }

    func rename(tab part: String, of id: UUID, to name: String) {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        change(id, name: "Rename tab", joining: nil) { $0.renameTab(part, to: name) }
    }

    /// - Parameter inTab: Whether it's for a block in the tab, and not for the tab itself.
    func tabMenu(_ id: UUID, _ part: String, inTab: Bool) -> [UIMenuElement] {
        var groups: [[TabCommand]] = [[.rename, .moveLeft, .moveRight], [.add, .duplicate, .moveUp, .moveDown], [.takeApart, .delete, .deleteAll]]
        if inTab { groups.insert([.moveOut], at: 0) }
        // Taken now, as opening a menu can take the caret away.
        let blocks = inTab ? editor.map { $0.text.ids(in: $0.text.family(of: $0.text.editable($0.text.selectedRange))) } ?? [] : []
        return groups.map { group in
            UIMenu(options: .displayInline, children: group.filter { root.canRun($0, tab: part, of: id) }.map { command in
                UIAction(title: command.title, image: editor?.theme.image(command.symbol), attributes: command == .delete || command == .deleteAll ? .destructive : []) { [weak self] _ in
                    self?.root.run(command, tab: part, of: id, blocks: blocks)
                }
            })
        }
    }
}
#endif
