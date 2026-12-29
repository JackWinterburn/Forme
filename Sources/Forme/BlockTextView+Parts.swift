#if canImport(UIKit)
import FormeModel
import UIKit

/// How the main text and the parts of its containers keep in step, and the caret goes between them.
extension BlockTextView {
    // MARK: Contents

    /// Containers don't go inside one another, so what they hold is laid out one block after the other instead.
    func fitting(_ blocks: [Block]) -> [Block] {
        if isPart { return BlockTree.dissolve(blocks) }
        return BlockTree.nest(editor?.allowsSynced == false ? BlockTree.unsynced(blocks) : blocks)
    }

    static func same(_ a: [Block], _ b: [Block]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.id == $1.id && $0.hasSameContent(as: $1) } }

    /// Tells the document about a change made in this part.
    func passUp(typing before: Selection? = nil) { container?.pass(up: self, typing: before) }

    /// Shows the parts of containers what's become of them. At once, not at the next layout, because what's typed there before
    /// that would put the old blocks back.
    func passDown(_ blocks: [Block]) {
        for block in blocks where block.kind.isContainer {
            guard let known = embedViews[block.id], let parts = known.view as? PartsView else { continue }
            embedViews[block.id] = (parts, block)
            parts.show(block)
        }
    }

    /// The document changed what's in this part.
    func receive(_ blocks: [Block]) { if !Self.same(blocks, self.blocks) { show(blocks) } }

    /// The parts that have a view, which are those near the screen.
    var partTexts: [BlockTextView] { embedViews.values.compactMap { $0.view as? PartsView }.flatMap(\.shownTexts) }

    /// The container a block is in.
    func container(of id: UUID) -> UUID? { BlockText.first(in: textStorage) { info, _ in info.contents.contains { $0.id == id } }?.info.id }

    /// A container is taller or shorter without its block having changed, as when a section in it is folded.
    func remeasure(container id: UUID) {
        guard let range = range(of: id), let manager = textLayoutManager, let start = manager.location(manager.documentRange.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length), let whole = NSTextRange(location: start, end: end) else { return }
        manager.invalidateLayout(for: whole)
        manager.textViewportLayoutController.layoutViewport()
        embedViews[id]?.view.setNeedsLayout()
        setNeedsLayout()
    }

    func holdsCaret(_ view: UIView) -> Bool {
        if view.isFirstResponder { return true }
        return view.subviews.contains(where: holdsCaret)
    }

    // MARK: Changing the document as a whole

    /// Rearranges blocks across the main text and containers, as one step.
    /// - Parameter selection: Where the caret goes. It stays with its words if nil.
    func rearrange(_ name: String, selecting selection: Selection? = nil, _ change: (inout [Block]) -> Void) {
        if isPart { return editor?.view.rearrange(name, selecting: selection, change) ?? () }
        let old = blocks
        var new = old
        change(&new)
        if new.isEmpty { new = [Block()] }
        guard !Self.same(old, new) else { return }
        let wasWriting = editor?.text.isFirstResponder == true, before = innerSelection ?? self.selection
        func same(_ a: Block, _ b: Block) -> Bool { a.id == b.id && a.hasSameContent(as: b) }
        var head = zip(old, new).prefix { same($0, $1) }.count
        var tail = zip(old.dropFirst(head).reversed(), new.dropFirst(head).reversed()).prefix { same($0, $1) }.count
        // There has to be something to replace.
        if head + tail == old.count { if tail > 0 { tail -= 1 } else { head -= 1 } }
        var ranges: [NSRange] = []
        BlockText.eachBlock(in: textStorage) { ranges.append($1) }
        history.group(name) {
            edit(NSUnionRange(ranges[head], ranges[old.count - tail - 1])) { blocks in
                blocks = Array(new[head..<(new.count - tail)])
                return nil
            }
            // Going into a synced block or out of one gives a block another id.
            func follow(_ place: Place) -> Place { Place(block: BlockTree.follow(place.block, from: old, to: new) ?? place.block, offset: place.offset) }
            place(selection ?? Selection(follow(before.start), follow(before.end)), focus: wasWriting)
        }
        settle()
    }

    /// Where the caret is, if that's in a part.
    var innerSelection: Selection? { editor.flatMap { $0.text.isPart ? $0.text.selection : nil } }

    /// Notes where the caret ended up, for redoing the last step.
    private func settle() {
        history.settle(selectedRange)
        history.settle(inner: innerSelection)
    }

    /// Sees that there are views for what's in a container. Far out of sight there are none yet, so it's scrolled to.
    func showParts(of id: UUID) {
        layoutIfNeeded()
        if embedViews[id] == nil || embedViews[id]?.view.isHidden == true, let range = range(of: id) {
            scroll(to: range, below: 60)
            layoutIfNeeded()
        }
        embedViews[id]?.view.layoutIfNeeded()
    }

    /// Selects something in whichever text it's in, and scrolls to it.
    func place(_ selection: Selection, focus: Bool) {
        if isPart { return editor?.view.place(selection, focus: focus) ?? () }
        if range(of: selection.start.block) == nil, let outer = container(of: selection.start.block) {
            bringForward(selection.start.block)
            showParts(of: outer)
            if let text = editor?.text(holding: selection.start.block) {
                if !focus || !text.becomeFirstResponder() { text.takeFocus() }
                text.select(selection)
                history.moved(inner: text.selection)
                return text.showSelection()
            }
        }
        if focus, !isFirstResponder { _ = becomeFirstResponder() } else { takeFocus() }
        select(selection)
        showSelection()
    }

    /// Scrolls so the caret can be seen. A part can't scroll by itself.
    func showSelection() {
        guard isPart else { return scrollRangeToVisible(selectedRange) }
        guard let end = selectedTextRange?.end, window != nil else { return }
        root.layoutIfNeeded()
        let caret = caretRect(for: end)
        guard caret.minY.isFinite, caret.height.isFinite else { return }
        root.scrollRectToVisible(convert(caret, to: root).insetBy(dx: 0, dy: -12), animated: false)
    }

    // MARK: Commands

    /// The ids of the blocks a range touches.
    func ids(in range: NSRange) -> [UUID] { BlockText.blocks(in: textStorage.attributedSubstring(from: paragraphs(touching: range))).map(\.id) }

    /// New columns, with the caret in the first.
    func insertColumns(_ count: Int) {
        guard !isPart else { return }
        let columns = Block.columns(count)
        insert([columns])
        // Not while the keyboard is still busy with the Return that chose this.
        DispatchQueue.main.async { [weak self] in _ = self?.focus(embed: columns.id) }
    }

    /// Makes columns of a block and the one above it.
    func putBeside(_ range: NSRange) {
        guard canPutBeside(range) else { return }
        var above = paragraph(at: range.location - 1)
        // Something indented belongs with what it's beneath.
        let least = leastBeside(range)
        while above.location > 0, info(at: above.location).indent > least, info(at: above.location).kind.isText { above = paragraph(at: above.location - 1) }
        let info = info(at: above.location), moved = ids(in: range)
        if info.kind.isContainer {
            guard info.kind == .columns, let columns = block(info.id), columns.parts.count < Block.mostColumns else { return }
            rearrange(BlockCommand.putBeside.title) { $0 = BlockTree.move(Set(moved), to: .part(of: info.id, at: columns.parts.count), in: $0) }
        } else {
            rearrange(BlockCommand.putBeside.title) { $0 = BlockTree.move(Set(moved), to: .rightOf(info.id), in: $0) }
        }
    }

    /// How far in the toggle's contents are that a block is among. The first of them has nothing above it but the toggle.
    private func leastBeside(_ range: NSRange) -> Int {
        let own = info(at: range.location).id
        return sections(over: own).last { $0.level == nil && $0.id != own }.map { $0.indent + 1 } ?? 0
    }

    func canPutBeside(_ range: NSRange) -> Bool {
        guard !isPart, range.location > 0 else { return false }
        let above = info(at: range.location - 1)
        guard above.indent >= leastBeside(range) else { return false }
        return !above.kind.isContainer || (above.kind == .columns && (block(above.id)?.parts.count ?? 0) < Block.mostColumns)
    }

    func runColumns(_ command: ColumnCommand) {
        guard let container, container.block.kind == .columns, let part = container.part(of: self), let index = container.block.parts.firstIndex(where: { $0.id == part }) else { return }
        let id = container.block.id, root = root, parts = container.block.parts
        let moved = Set(ids(in: family(of: editable(selectedRange))))
        func shift(_ step: Int) {
            if parts.indices.contains(index + step) {
                let last = step < 0 ? container.block.contents(of: parts[index - 1].id).last : container.block.contents(of: parts[index + 1].id).last
                if let last { rearrange(command.title) { $0 = BlockTree.move(moved, to: .after(last.id), in: $0) } }
            } else {
                rearrange(command.title) { $0 = BlockTree.move(moved, to: .part(of: id, at: step < 0 ? 0 : parts.count), in: $0) }
            }
        }
        switch command {
        case .moveLeft: shift(-1)
        case .moveRight: shift(1)
        case .moveOut: rearrange(command.title) { $0 = BlockTree.move(moved, to: .after(id), in: $0) }
        case .add:
            guard parts.count < Block.mostColumns else { return }
            let new = Block()
            rearrange(command.title, selecting: .init(new.id, 0)) { blocks in
                guard let place = blocks.firstIndex(where: { $0.id == id }) else { return }
                let part = blocks[place].addPart(at: index + 1)
                blocks[place].setContents([new], of: part)
            }
        case .even: root.change(id, name: command.title, joining: nil) { $0.columnWidths = parts.map { _ in 1 / Double(parts.count) } }
        case .takeApart: rearrange(command.title) { BlockTree.takeApart(id, in: &$0) }
        case .duplicate:
            rearrange(command.title) { blocks in if let place = blocks.firstIndex(where: { $0.id == id }) { blocks.insert(blocks[place].renewed(), at: place + 1) } }
        case .delete:
            // The caret goes to what's left, before the columns take it with them.
            if isFirstResponder { _ = root.becomeFirstResponder() } else { root.takeFocus() }
            root.delete(id)
        }
    }

    func canRun(_ command: ColumnCommand) -> Bool {
        guard let container, container.block.kind == .columns, let part = container.part(of: self), let index = container.block.parts.firstIndex(where: { $0.id == part }) else { return false }
        let count = container.block.parts.count, isAlone = NSEqualRanges(family(of: editable(selectedRange)), NSRange(location: 0, length: string.length))
        switch command {
        case .moveLeft: return index > 0 || (count < Block.mostColumns && !isAlone)
        case .moveRight: return index < count - 1 || (count < Block.mostColumns && !isAlone)
        case .add: return count < Block.mostColumns
        default: return true
        }
    }

    /// Past the top or bottom of its part, out of the container.
    func moveOut(_ range: NSRange, up: Bool) {
        guard let id = container?.block.id else { return }
        let moved = Set(ids(in: range))
        rearrange(up ? BlockCommand.moveUp.title : BlockCommand.moveDown.title) { $0 = BlockTree.move(moved, to: up ? .before(id) : .after(id), in: $0) }
    }

    // MARK: Keyboard

    /// Backspace at the very start of a part takes it away if there's nothing in it.
    func deleteEmptyPart() {
        guard let container, string.length <= 1, let part = container.part(of: self) else { return }
        let parts = container.block.parts, id = container.block.id
        guard container.block.kind == .columns, let index = parts.firstIndex(where: { $0.id == part }) else { return }
        // The end of the column before, or the start of the one after.
        let neighbour = container.block.contents(of: parts[index > 0 ? index - 1 : 1].id)
        guard let next = index > 0 ? neighbour.last : neighbour.first else { return }
        // Once the keyboard is done with this key.
        DispatchQueue.main.async { [weak self] in
            self?.rearrange("Remove column", selecting: .init(next.id, index > 0 ? .max : 0)) { blocks in
                BlockTree.remove(part: part, of: id, in: &blocks)
            }
        }
    }

    /// Arrow keys that lead into a container or out of one. Only at the edges, so they're the system's everywhere else.
    var edgeKeys: [(input: String, direction: PartsView.Direction)] {
        guard !isPicking, markedTextRange == nil, selectedRange.length == 0, let start = selectedTextRange?.start else { return [] }
        let location = selectedRange.location, paragraph = paragraph(at: location), last = max(string.length - 1, 0), isEmbed = !info(at: location).kind.isText
        var result: [(String, PartsView.Direction)] = []
        func isContainer(_ location: Int) -> Bool { location >= 0 && location < string.length && info(at: location).kind.isContainer }
        let here = isContainer(location), above = isPart ? paragraph.location == 0 : here || isContainer(paragraph.location - 1)
        let below = isPart ? NSMaxRange(paragraph) == string.length : here || isContainer(NSMaxRange(paragraph))
        guard above || below else { return [] }
        let caret = caretRect(for: start)
        func edge(_ location: Int) -> CGRect { position(from: beginningOfDocument, offset: location).map(caretRect) ?? caret }
        if above, isEmbed || caret.midY <= edge(paragraph.location).maxY { result.append((UIKeyCommand.inputUpArrow, .up)) }
        if below, isEmbed || caret.midY >= edge(NSMaxRange(paragraph) - 1).minY { result.append((UIKeyCommand.inputDownArrow, .down)) }
        if above, location == paragraph.location { result.append((UIKeyCommand.inputLeftArrow, .left)) }
        if below, location == (isPart ? last : NSMaxRange(paragraph) - 1) || here { result.append((UIKeyCommand.inputRightArrow, .right)) }
        return result
    }

    func goPastEdge(_ direction: PartsView.Direction) {
        let x = caretRect(for: selectedTextRange?.start ?? beginningOfDocument).minX - textContainerInset.left
        let isVertical = direction == .up || direction == .down, up = direction == .up || direction == .left
        if let container { return container.leave(self, direction, x: isVertical ? x : nil) }
        let paragraph = paragraph(at: selectedRange.location), here = info(at: selectedRange.location)
        let target = here.kind.isContainer ? here : info(at: up ? paragraph.location - 1 : NSMaxRange(paragraph))
        guard target.kind.isContainer else { return }
        layoutIfNeeded()
        if embedViews[target.id]?.view.isHidden != false, let range = range(of: target.id) {
            scrollRangeToVisible(NSRange(location: range.location, length: 1))
            layoutIfNeeded()
        }
        (embedViews[target.id]?.view as? PartsView)?.focus(atEnd: up, nearest: isVertical ? x : nil)
    }

    /// The first press takes in the part, the next the whole document.
    override func selectAll(_ sender: Any?) {
        let all = NSRange(location: 0, length: max(string.length - 1, 0))
        guard isPart, selectedRange == all else { return super.selectAll(sender) }
        _ = root.becomeFirstResponder()
        root.selectAll(sender)
    }
}

extension UIView {
    /// The text an embed is in, which may be a column's.
    var enclosingText: BlockTextView? { sequence(first: self, next: \.superview).dropFirst().lazy.compactMap { $0 as? BlockTextView }.first }
}

/// What can be done to the columns the caret is in.
public enum ColumnCommand: Hashable, Sendable, CaseIterable {
    case moveLeft, moveRight, moveOut, add, even, duplicate, takeApart, delete

    var title: String {
        switch self {
        case .moveLeft: "Move to the left"
        case .moveRight: "Move to the right"
        case .moveOut: "Move out of the columns"
        case .add: "Add a column"
        case .even: "Make columns equal"
        case .duplicate: "Duplicate columns"
        case .takeApart: "Remove columns"
        case .delete: "Delete columns and contents"
        }
    }

    var symbol: String {
        switch self {
        case .moveLeft: "arrow.left"
        case .moveRight: "arrow.right"
        case .moveOut: "arrow.down.to.line"
        case .add: "plus.rectangle.on.rectangle"
        case .even: "equal"
        case .duplicate: "plus.square.on.square"
        case .takeApart: "rectangle"
        case .delete: "trash"
        }
    }
}
#endif
