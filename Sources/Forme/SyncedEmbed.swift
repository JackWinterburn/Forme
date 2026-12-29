#if canImport(UIKit)
import FormeModel
import UIKit

/// Blocks that are the same in every place they're shown, with a line around them to say so.
struct SyncedEmbed: PartsEmbed {
    /// Clear of the line, and of the button in the corner.
    private static let inset = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 40)

    func layout(_ block: Block, width: CGFloat, format: BlockText) -> PartsLayout {
        guard let part = block.parts.first?.id else { return PartsLayout(height: 44) }
        let blocks = block.contents(of: part), top = Self.inset.top + Self.headroom(blocks)
        let room = max(width - Self.inset.left - Self.inset.right, 1), height = format.height(of: blocks, width: room)
        return PartsLayout(frames: [.init(part: part, frame: CGRect(x: Self.inset.left, y: top, width: room, height: height))], height: max(top + height + Self.inset.bottom, 44))
    }

    /// On paper there's nothing to change.
    func printed(_ block: Block) -> [Block]? { block.writtenOut }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { SyncedView(block, editor, self) }
}

final class SyncedView: PartsView, EmbedOptions {
    let badge = ReachingButton(type: .system)

    var options: [UIMenuElement] { editor?.view.syncedMenu(block.id) ?? [] }

    override func name(of index: Int, among count: Int) -> String { "Synced block" }
    override func isEdge(_ point: CGPoint) -> Bool { !(arrangement.frames.first.map { point.y >= $0.frame.minY && point.y <= $0.frame.maxY } ?? false) }

    override func arranged() {
        if badge.superview == nil {
            layer.cornerRadius = 12
            layer.borderWidth = 1
            let theme = editor?.theme ?? BlockTheme()
            badge.setImage(theme.image(SyncedCommand.symbol, size: 17, UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)), for: .normal)
            badge.accessibilityLabel = "Synced block options"
            badge.accessibilityIdentifier = "syncedOptions"
            badge.isPointerInteractionEnabled = true
            badge.showsMenuAsPrimaryAction = true
            badge.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] give in give(self?.options ?? []) }])
            addSubview(badge)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SyncedView, _) in view.caretChanged() }
        }
        badge.frame = CGRect(x: bounds.width - 40, y: 0, width: 40, height: 44)
        caretChanged()
    }

    override func caretChanged() {
        guard let theme = editor?.theme else { return }
        traitCollection.performAsCurrent { layer.borderColor = (hasCaret ? theme.accent.withAlphaComponent(0.7) : theme.edge).cgColor }
        badge.tintColor = hasCaret ? theme.accent : theme.quiet
    }
}

/// What can be done to one place for a synced block.
public enum SyncedCommand: Hashable, Sendable, CaseIterable {
    case copy, moveOut, moveUp, moveDown, unsync, delete

    static let symbol = "arrow.trianglehead.2.clockwise.rotate.90"

    var title: String {
        switch self {
        case .copy: "Copy synced block"
        case .moveOut: "Move out of the synced block"
        case .moveUp: "Move synced block up"
        case .moveDown: "Move synced block down"
        case .unsync: "Unsync here"
        case .delete: "Delete synced block here"
        }
    }

    var symbol: String {
        switch self {
        case .copy: "doc.on.doc"
        case .moveOut: "arrow.down.to.line"
        case .moveUp: "arrow.up"
        case .moveDown: "arrow.down"
        case .unsync: "rectangle.on.rectangle.slash"
        case .delete: "trash"
        }
    }
}

extension BlockTextView {
    // MARK: Keeping them the same

    /// Every place for a synced block, in the main text.
    var syncedPlaces: [Block] {
        var result: [Block] = []
        BlockText.eachBlock(in: textStorage) { info, _ in if info.kind == .synced { result.append(info.block(RichText())) } }
        return result
    }

    /// Puts what was changed in a place into its synced block, and that in the other places here. Call it within the step that
    /// changed it, so it's all undone together.
    /// - Returns: Whether anything here had to change.
    @discardableResult
    func shareSynced(since old: [Block]) -> Bool {
        guard !isPart, let editor else { return false }
        let new = syncedPlaces
        guard !new.isEmpty else { return false }
        let shown = editor.synced.changed(old, to: new, by: editor)
        for (id, blocks) in shown { fill(id, with: blocks) }
        return !shown.isEmpty
    }

    /// Something else changed a synced block, such as another device. Nobody did it here, so there's nothing to undo, and what
    /// could be undone was about other words.
    func showSynced(_ id: UUID, _ blocks: [Block]) {
        guard !isPart else { return }
        let places = syncedPlaces.filter { $0.syncedID == id && !Self.same($0.sharedBlocks, blocks) }
        guard !places.isEmpty else { return }
        editor?.text.closeSlash()
        history.pause { for place in places { fill(place.id, with: blocks) } }
        history.removeAllActions()
        contentsChanged()
    }

    private func fill(_ id: UUID, with blocks: [Block]) {
        guard let range = range(of: id), var block = BlockText.blocks(in: textStorage.attributedSubstring(from: range)).first else { return }
        block.sharedBlocks = blocks
        replace(range, with: block)
        passDown([block])
    }

    // MARK: Commands

    /// A new one, with the caret in it.
    func insertSynced() {
        guard !isPart, let editor, editor.allowsSynced else { return }
        let id = UUID(), place = Block.synced(id)
        editor.synced.add(id, place.sharedBlocks, by: editor)
        insert([place])
        // Not while the keyboard is still busy with the Return that chose this.
        DispatchQueue.main.async { [weak self] in _ = self?.focus(embed: place.id) }
    }

    /// Makes one of the blocks a range touches.
    func sync(_ range: NSRange) {
        guard canSync(range), let editor else { return }
        let ids = Set(ids(in: range)), id = UUID()
        var tree = blocks
        guard BlockTree.sync(ids, as: id, in: &tree), let place = tree.first(where: { $0.syncedID == id }) else { return }
        editor.synced.add(id, place.sharedBlocks, by: editor)
        rearrange(BlockCommand.sync.title) { $0 = tree }
    }

    func canSync(_ range: NSRange) -> Bool {
        guard !isPart, editor?.allowsSynced != false else { return false }
        var isPlain = true
        BlockText.eachBlock(in: textStorage.attributedSubstring(from: paragraphs(touching: range))) { info, _ in if info.kind.isContainer { isPlain = false } }
        return isPlain
    }

    /// For the one the caret is in.
    func runSynced(_ command: SyncedCommand) {
        guard let container, container.block.kind == .synced else { return }
        root.run(command, synced: container.block.id, blocks: ids(in: family(of: editable(selectedRange))))
    }

    /// - Parameter blocks: The ones to move out.
    func run(_ command: SyncedCommand, synced id: UUID, blocks: [UUID] = []) {
        guard !isPart, let block = block(id), block.kind == .synced else { return }
        switch command {
        case .copy: copy(blocks: [block])
        case .moveOut: rearrange(command.title) { $0 = BlockTree.move(Set(blocks), to: .after(id), in: $0) }
        case .moveUp, .moveDown: moveContainer(id, up: command == .moveUp, name: command.title)
        case .unsync: rearrange(command.title) { BlockTree.takeApart(id, in: &$0) }
        case .delete:
            if editor?.text.isFirstResponder == true { _ = becomeFirstResponder() } else { takeFocus() }
            delete(id)
        }
    }

    /// - Parameter inside: Whether it's for a block in it, and not for the whole.
    func syncedMenu(_ id: UUID, inside: Bool = false) -> [UIMenuElement] {
        guard let synced = root.block(id)?.syncedID else { return [] }
        // Taken now, as opening a menu can take the caret away.
        let blocks = inside ? editor.map { $0.text.ids(in: $0.text.family(of: $0.text.editable($0.text.selectedRange))) } ?? [] : []
        let groups: [[SyncedCommand]] = (inside ? [[.moveOut]] : []) + [[.copy, .moveUp, .moveDown], [.unsync, .delete]]
        var menus: [UIMenuElement] = groups.map { group in
            UIMenu(options: .displayInline, children: group.map { command in
                UIAction(title: command.title, image: editor?.theme.image(command.symbol), attributes: command == .delete ? .destructive : []) { [weak self] _ in
                    self?.root.run(command, synced: id, blocks: blocks)
                }
            })
        }
        if let places = editor?.syncedActions(synced), !places.isEmpty { menus.append(UIMenu(title: "Also in", options: .displayInline, children: places)) }
        return menus
    }
}
#endif
