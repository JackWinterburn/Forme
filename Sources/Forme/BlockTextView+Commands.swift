#if canImport(UIKit)
import FormeModel
import UIKit

extension BlockTextView {
    func run(_ command: BlockCommand) {
        closeSlash()
        let range = editable(selectedRange)
        switch command {
        case .style(let style): toggle(style)
        case .color(let choice): color(words: choice)
        case .blockColor(let choice): color(blocks: range, choice)
        case .lastColor: color(words: ColorChoice.lastUsed ?? .usualFirst)
        case .turnInto(let kind): turn(range, into: kind)
        case .indent: changeIndent(1)
        case .outdent: changeIndent(-1)
        case .moveUp: moveSelection(-1)
        case .moveDown: moveSelection(1)
        case .duplicate: duplicate(range)
        case .delete: delete(blocks: family(of: range))
        case .toggleDone:
            edit(range, name: command.title) { blocks in
                let done = !blocks.filter { $0.kind == .todo }.allSatisfy(\.isDone)
                for index in blocks.indices where blocks[index].kind == .todo { blocks[index].isDone = done }
                return nil
            }
        case .link: editLink()
        case .inlineEquation: insertInlineEquation()
        case .addImage: editor?.onAddImage?()
        case .selectBlock:
            let block = paragraphs(touching: range)
            selectedRange = NSRange(location: block.location, length: block.length - 1)
        case .addBlock: addBlock(after: paragraphs(touching: range))
        case .fold: toggleFold()
        case .table: break
        case .date, .emoji:
            selectedRange = NSRange(location: NSMaxRange(range), length: 0)
            if !isFirstResponder { _ = becomeFirstResponder() }
            if command == .date { openDates(at: selectedRange.location) } else { openEmoji(at: selectedRange.location) }
        case .columns(let count): insertColumns(count)
        case .tabs: insertTabs()
        case .tab(let command): runTabs(command)
        case .synced: insertSynced()
        case .sync: sync(family(of: range))
        case .syncedBlock(let command): runSynced(command)
        case .putBeside: putBeside(family(of: range))
        case .column(let command): runColumns(command)
        case .insert(let insert): if let editor { insert.action(editor) }
        case .undo: undoManager?.undo()
        case .redo: undoManager?.redo()
        }
    }

    // MARK: Words

    private func toggle(_ style: TextStyle) {
        let range = editable(selectedRange)
        guard range.length > 0 else {
            let now = stylesAtCaret.styles
            return choose(now.contains(style) ? now.subtracting([style]) : now.putting(style))
        }
        let isOn = selectionHas { $0.styles.contains(style) }
        change(words: range, name: BlockCommand.style(style).title) { run in
            if isOn { run.styles.remove(style) } else { run.styles.put(style) }
        }
    }

    func change(words range: NSRange, name: String, _ change: (inout RichText.Run) -> Void) {
        let whole = paragraphs(touching: range), start = range.location - whole.location, end = NSMaxRange(range) - whole.location
        edit(range, name: name) { blocks in
            var position = 0
            for index in blocks.indices {
                let length = blocks[index].kind.isText ? blocks[index].text.length : 1
                let from = min(max(start - position, 0), length), to = min(max(end - position, 0), length)
                if from < to, blocks[index].kind.isText { blocks[index].text = blocks[index].text.changing(from..<to, change) }
                position += length + 1
            }
            return nil
        }
    }

    // MARK: Kinds

    private func turn(_ range: NSRange, into kind: BlockKind) {
        if kind == .table {
            let table = Block.table(BlockTable(rows: 3, columns: 3))
            insert([table])
            // Not while the keyboard is still busy with the Return that chose this, or it goes on typing here.
            DispatchQueue.main.async { [weak self] in _ = self?.focus(embed: table.id) }
            return
        }
        if kind == .equation { return addEquation() }
        if kind == .template { return insertTemplate() }
        guard kind.isText else { return insert([Block(kind)]) }
        edit(range, name: "Change Block") { blocks in
            // Choosing the same kind again goes back to plain text.
            let kind = blocks.allSatisfy({ $0.kind == kind }) ? .paragraph : kind
            for index in blocks.indices where blocks[index].kind.isText {
                blocks[index].kind = kind
                if kind != .todo { blocks[index].props["done"] = nil }
                if kind != .callout { blocks[index].props["icon"] = nil }
                if kind != .code { blocks[index].language = nil }
                if kind == .code { blocks[index].text = RichText(blocks[index].text.plain) }
            }
            return nil
        }
    }

    func toggleDone(_ id: UUID) {
        guard let range = range(of: id) else { return }
        edit(range, name: BlockCommand.toggleDone.title) { blocks in
            blocks[0].isDone.toggle()
            return nil
        }
    }

    /// Indented blocks beneath come along. A block goes at most one step further in than the one above it.
    private func changeIndent(_ step: Int) {
        let range = family(of: editable(selectedRange))
        let limit = range.location > 0 ? min(info(at: range.location - 1).indent + 1, Block.maxIndent) : 0
        let first = info(at: range.location).indent
        guard step > 0 ? first < limit : true else { return }
        edit(range, name: step > 0 ? "Indent" : "Outdent") { blocks in
            for index in blocks.indices { blocks[index].indent = min(max(blocks[index].indent + step, 0), Block.maxIndent) }
            return nil
        }
    }

    // MARK: Moving

    /// The blocks a range touches, and those indented beneath the last of them.
    func family(of range: NSRange) -> NSRange {
        var result = paragraphs(touching: range)
        result = NSUnionRange(result, unit(at: NSMaxRange(result) - 1))
        let indent = info(at: NSMaxRange(result) - 1).indent
        while NSMaxRange(result) < string.length, info(at: NSMaxRange(result)).indent > indent {
            result.length += paragraph(at: NSMaxRange(result)).length
        }
        return result
    }

    private func moveSelection(_ step: Int) {
        let range = family(of: editable(selectedRange))
        if step < 0 {
            guard range.location > 0 else { return moveOut(range, up: true) }
            var target = paragraph(at: range.location - 1).location
            while target > 0, foldedAway.contains(info(at: target).id) { target = paragraph(at: target - 1).location }
            move(range, to: neighbour(of: range, up: true) ?? clearOfToggles(target, moving: range))
        } else {
            guard NSMaxRange(range) < string.length else { return moveOut(range, up: false) }
            // Past the whole of the next block, with whatever is beneath it.
            move(range, to: neighbour(of: range, up: false) ?? NSMaxRange(family(of: NSRange(location: NSMaxRange(range), length: 0))))
        }
    }

    /// Moves whole blocks to the start of another, or to the very end.
    func move(_ range: NSRange, to target: Int, indenting step: Int = 0) {
        guard target < range.location || target > NSMaxRange(range) else { return }
        let isUp = target < range.location
        let union = isUp ? NSRange(location: target, length: NSMaxRange(range) - target) : NSRange(location: range.location, length: target - range.location)
        let count = BlockText.blocks(in: textStorage.attributedSubstring(from: range)).count
        edit(NSRange(location: union.location, length: union.length - 1 > 0 ? union.length : 0), name: "Move") { blocks in
            if step != 0 { for index in isUp ? blocks.indices.suffix(count) : blocks.indices.prefix(count) { blocks[index].indent = min(blocks[index].indent + step, Block.maxIndent) } }
            if isUp {
                let moved = Array(blocks.suffix(count))
                blocks.removeLast(count)
                blocks.insert(contentsOf: moved, at: 0)
            } else {
                let moved = Array(blocks.prefix(count))
                blocks.removeFirst(count)
                blocks += moved
            }
            return nil
        }
    }

    private func duplicate(_ range: NSRange) {
        edit(family(of: range), name: "Duplicate") { blocks in
            let copies = blocks.map { $0.renewed() }
            blocks += copies
            return Selection(copies[0].id, 0)
        }
    }

    func delete(blocks range: NSRange) {
        guard range.length < string.length else {
            return edit(range, name: "Delete") { blocks in
                blocks = [Block()]
                return Selection(blocks[0].id, 0)
            }
        }
        // Take in a neighbour, so there's somewhere for the caret to go.
        let isLast = NSMaxRange(range) == string.length
        let neighbour = isLast ? paragraph(at: range.location - 1) : paragraph(at: NSMaxRange(range))
        edit(NSUnionRange(range, neighbour), name: "Delete") { blocks in
            blocks = [isLast ? blocks[0] : blocks[blocks.count - 1]]
            return Selection(blocks[0].id, isLast ? .max : 0)
        }
    }

    // MARK: Adding

    /// Starts an empty block after others and offers what it could be.
    func addBlock(after range: NSRange) {
        let last = info(at: NSMaxRange(range) - 1)
        if last.kind == .paragraph, paragraph(at: NSMaxRange(range) - 1).length == 1 {
            selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
        } else {
            // Among what's in an open toggle, and after all of what's in a folded one.
            let start = paragraph(at: NSMaxRange(range) - 1).location, isShut = isShut(last, at: start)
            edit(isShut ? unit(at: start) : paragraph(at: start)) { blocks in
                blocks.append(Block(indent: last.kind == .toggle && !isShut ? min(last.indent + 1, Block.maxIndent) : last.indent))
                return Selection(blocks[blocks.count - 1].id, 0)
            }
        }
        if !isFirstResponder { _ = becomeFirstResponder() }
        openSlash(at: selectedRange.location, typed: false)
    }

    /// Puts blocks in at the caret, over whatever is selected.
    func insert(_ new: [Block]) {
        let new = fitting(new)
        guard !new.isEmpty else { return }
        history.group("Insert") {
            loosenDates(cutBy: editable(selectedRange))
            if selectedRange.length > 0 { deleteSelection() }
            put(new)
        }
    }

    private func put(_ new: [Block]) {
        let caret = editable(selectedRange).location, offset = caret - paragraph(at: caret).location
        let taken = Set(BlockTree.flatten(root.blocks).map(\.id))
        // What's in a synced block goes by other ids than it would outside.
        let synced = container?.block.syncedID != nil ? container?.block.id : nil
        var new = new.map { block in (synced.map(block.crossing) ?? block).renewed(where: taken.contains) }
        // Among what's in a toggle they become part of it, or they would cut it in two.
        let further = leastIndent(at: caret) - (new.map(\.indent).min() ?? 0)
        if further > 0 { for index in new.indices { new[index].indent = min(new[index].indent + further, Block.maxIndent) } }
        let end = NSMaxRange(paragraph(at: caret)), next = end < string.length ? info(at: end) : nil
        edit(paragraph(at: caret)) { blocks in
            let here = blocks[0]
            guard here.kind.isText else {
                blocks = offset == 0 ? new + [here] : [here] + new
                return Selection(new[new.count - 1].id, .max)
            }
            var head = here, tail = here
            head.text = here.text.prefix(offset)
            tail.text = here.text.suffix(from: offset)
            // Words alone join the words already there.
            if new[0].kind == .paragraph || (new.count == 1 && new[0].kind == here.kind), !here.text.isEmpty || here.kind != .paragraph {
                let first = new.removeFirst()
                head.text.append(first.text)
                if new.isEmpty {
                    let caret = head.text.length
                    head.text.append(tail.text)
                    blocks = [head]
                    return Selection(head.id, caret)
                }
            }
            blocks = head.text.isEmpty ? new : [head] + new
            tail.id = UUID()
            guard let last = blocks.last else { return nil }
            if tail.text.isEmpty {
                // Somewhere to carry on after an image, unless there's text there already.
                if !last.kind.isText {
                    if let next, next.kind.isText { return Selection(next.id, 0) }
                    tail = Block(indent: here.indent)
                    blocks.append(tail)
                    return Selection(tail.id, 0)
                }
                return Selection(last.id, .max)
            }
            let end = last.text.length
            if last.kind.isText, last.kind == tail.kind || last.kind == .paragraph {
                blocks[blocks.count - 1].text.append(tail.text)
                return Selection(last.id, end)
            }
            blocks.append(tail)
            return Selection(last.id, .max)
        }
    }

    func insert(markdown text: String) {
        let blocks = Markdown.read(text)
        // Part of a line keeps the spaces around it, which mean nothing to Markdown but join it to the words here.
        if blocks.count == 1, blocks[0].kind == .paragraph, !text.contains(where: \.isNewline) { return insert([Block(.paragraph, Markdown.parse(text))]) }
        insert(blocks)
    }

    /// Text exactly as it is, each line a block of the same kind as the one it lands in.
    func insert(plain text: String) {
        let info = info(at: editable(selectedRange).location)
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if info.kind.holdsLines { return insert([Block(info.kind, RichText(text))]) }
        insert(text.components(separatedBy: "\n").enumerated().compactMap { index, line in
            line.isEmpty && index > 0 ? nil : Block(info.kind.isList ? info.kind : .paragraph, RichText(line), indent: info.indent)
        })
    }

    func deleteSelection() {
        let range = editable(selectedRange)
        if range.length > 0 { join(range, inserting: RichText()) }
    }

    // MARK: Links

    private func editLink() {
        var range = editable(selectedRange)
        // With the caret in a link, the whole of it.
        if range.length == 0, range.location < string.length, textStorage.attribute(.target, at: range.location, effectiveRange: nil) != nil {
            textStorage.attribute(.target, at: range.location, longestEffectiveRange: &range, in: paragraph(at: range.location))
        }
        let now = range.location < string.length ? textStorage.attribute(.target, at: range.location, effectiveRange: nil) as? String : nil
        askForLink(now: now) { [weak self] link in
            guard let link else { self?.change(words: range, name: "Remove Link") { $0.link = nil }; return }
            self?.setLink(link, on: range)
        }
    }

    /// Asks for an address, and gives back nil to take the link away.
    func askForLink(now: String?, then done: @escaping (String?) -> Void) {
        let schemes = editor?.linkSchemes ?? []
        let alert = UIAlertController(title: now == nil ? "Add a link" : "Change link", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "example.com"
            field.text = now
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let now {
            if let url = URL(string: now) { alert.addAction(UIAlertAction(title: "Open", style: .default) { [weak self] _ in self?.editor?.onOpenLink(url) }) }
            alert.addAction(UIAlertAction(title: "Remove link", style: .destructive) { _ in done(nil) })
        }
        let finish = UIAlertAction(title: "Done", style: .default) { [weak alert] _ in
            if let link = Self.address(alert?.textFields?.first?.text ?? "", schemes) { done(link) }
        }
        alert.addAction(finish)
        alert.preferredAction = finish
        present(alert)
    }

    func present(_ controller: UIViewController) {
        var presenter = window?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        presenter?.present(controller, animated: true)
    }

    func setLink(_ link: String, on range: NSRange) {
        if range.length > 0 { return change(words: range, name: "Link") { $0.link = link } }
        insert([Block(.paragraph, RichText([.init(link, link: link)]))])
    }

    func insertLink(_ address: String, title: String) {
        let range = editable(selectedRange)
        if range.length > 0 { return change(words: range, name: "Link") { $0.link = address } }
        insert([Block(.paragraph, RichText([.init(title, link: address)]))])
    }

    /// A full address from what someone typed, or nil if it can't be one.
    static func address(_ typed: String, _ schemes: Set<String> = ["http", "https", "mailto", "tel"]) -> String? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if let scheme = URL(string: typed)?.scheme?.lowercased(), schemes.contains(scheme) { return typed }
        guard !typed.contains("://") else { return nil }
        return typed.contains("@") && !typed.contains("/") ? "mailto:\(typed)" : typed.contains(".") ? "https://\(typed)" : nil
    }

    /// The link at a point. While editing, a tap places the caret, and the link opens with ⌘ held down.
    func link(at point: CGPoint) -> URL? {
        guard let position = closestPosition(to: point) else { return nil }
        let index = offset(from: beginningOfDocument, to: position)
        for index in [index, index - 1] where index >= 0 && index < string.length {
            guard let link = textStorage.attribute(.target, at: index, effectiveRange: nil) as? String,
                  let start = self.position(from: beginningOfDocument, offset: index), let end = self.position(from: start, offset: 1),
                  let range = textRange(from: start, to: end), firstRect(for: range).insetBy(dx: -2, dy: -4).contains(point) else { continue }
            return URL(string: link)
        }
        return nil
    }

    @objc func tapped(_ tap: UITapGestureRecognizer) {
        if let date = date(at: tap.location(in: self)) { chooseDate(at: date.range.location) } else if let url = link(at: tap.location(in: self)) { editor?.onOpenLink(url) }
    }

    // MARK: Keyboard

    /// Someone's typing in a view of the app's, such as a field in one of its blocks. The keys are its own then.
    private var isTypingInApps: Bool {
        guard !isFirstResponder else { return false }
        func hasFocus(_ view: UIView) -> Bool { view.isFirstResponder || view.subviews.contains(where: hasFocus) }
        return editor?.headerView.map { hasFocus($0.view) } == true || embedViews.values.contains { BlockText.builtIn[$0.block.kind] == nil && hasFocus($0.view) }
    }

    override var keyCommands: [UIKeyCommand]? {
        if isTypingInApps { return nil }
        func key(_ input: String, _ modifiers: UIKeyModifierFlags = [], _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        var commands = [
            key("\t", [], #selector(tabPressed)), key("\t", .shift, #selector(shiftTabPressed)),
            key("\r", .shift, #selector(breakLine)), key(UIKeyCommand.inputEscape, [], #selector(escapePressed)),
        ]
        if isPicking {
            commands += [key(UIKeyCommand.inputUpArrow, [], #selector(menuUp)), key(UIKeyCommand.inputDownArrow, [], #selector(menuDown))]
        }
        commands += edgeKeys.map { edge in
            switch edge.direction {
            case .up: key(edge.input, [], #selector(edgeUp))
            case .down: key(edge.input, [], #selector(edgeDown))
            case .left: key(edge.input, [], #selector(edgeLeft))
            case .right: key(edge.input, [], #selector(edgeRight))
            }
        }
        if container?.block.kind == .tabs { commands += [key("\t", .control, #selector(nextTab)), key("\t", [.control, .shift], #selector(previousTab))] }
        if !BlockMenu.isInstalled { commands += BlockCommand.shortcuts.compactMap(\.command.keyCommand) }
        return commands + (super.keyCommands ?? [])
    }

    @objc func runShortcut(_ sender: UICommand) {
        if let command = BlockCommand.of(sender) { editor?.run(command) }
    }

    @objc private func tabPressed() {
        let info = info(at: selectedRange.location)
        if !isPicking, !info.kind.isText, embedViews[info.id].map({ format.embed($0.block.kind).isInteractive }) == true, info.kind != .image || info.props["caption"] != nil {
            DispatchQueue.main.async { [weak self] in _ = self?.focus(embed: info.id) }
            return
        }
        indentOrPick()
    }

    private func indentOrPick() { if isPicking { picking?.menu.pick() } else if info(at: selectedRange.location).kind == .code { insertText("    ") } else { run(.indent) } }
    @objc private func shiftTabPressed() { run(.outdent) }
    @objc private func escapePressed() { if isPicking { closeSlash() } else { run(.selectBlock) } }
    @objc private func nextTab() { runTabs(.next) }
    @objc private func previousTab() { runTabs(.previous) }
    @objc private func edgeUp() { goPastEdge(.up) }
    @objc private func edgeDown() { goPastEdge(.down) }
    @objc private func edgeLeft() { goPastEdge(.left) }
    @objc private func edgeRight() { goPastEdge(.right) }
    @objc private func menuUp() { picking?.menu.step(-1) }
    @objc private func menuDown() { picking?.menu.step(1) }

    override func toggleBoldface(_ sender: Any?) { editor?.run(.style(.bold)) }
    override func toggleItalics(_ sender: Any?) { editor?.run(.style(.italic)) }
    override func toggleUnderline(_ sender: Any?) { editor?.run(.style(.underline)) }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(toggleBoldface), #selector(toggleItalics), #selector(toggleUnderline): isFirstResponder || field != nil
        case #selector(runShortcut): isFirstResponder || field != nil
        case #selector(paste(_:)): UIPasteboard.general.hasStrings || UIPasteboard.general.hasImages || (editor?.media.take != nil && FileIntake.isFile(UIPasteboard.general.types)) || UIPasteboard.general.contains(pasteboardTypes: [Self.blocksType])
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        guard command.action == #selector(runShortcut), let action = BlockCommand.of(command) else { return }
        switch action {
        case .turnInto(let kind): command.state = editor?.state.kind == kind ? .on : .off
        case .style(let style): command.state = editor?.state.styles.contains(style) == true ? .on : .off
        case .toggleDone: command.attributes = editor?.state.kind == .todo ? [] : .disabled
        default: break
        }
    }

    // MARK: Menus at the caret

    /// Whether one is open that the arrows, Return and Esc are for.
    var isPicking: Bool { picking?.menu.isOffering == true }

    /// Opens, narrows or closes the slash menu, or one like it, to match what's been typed.
    func followSlash() {
        if let (start, trigger) = triggerTyped {
            triggerTyped = nil
            guard start < string.length, string.substring(with: NSRange(location: start, length: 1)) == trigger, selectedRange.location == start + 1 else { return }
            switch trigger {
            case "@": openDates(at: start, trigger: trigger)
            case ":": openEmoji(at: start, trigger: trigger)
            default: openSlash(at: start, typed: true)
            }
            return
        }
        guard let (start, menu) = picking else { return }
        let caret = selectedRange.location, from = start + (menu.trigger as NSString).length
        guard selectedRange.length == 0, caret >= from, from <= string.length, string.substring(with: NSRange(location: start, length: from - start)) == menu.trigger,
              paragraph(at: caret).location == paragraph(at: start).location else { return closeSlash() }
        if !menu.filter(string.substring(with: NSRange(location: from, length: caret - from))) { closeSlash() }
    }

    func openSlash(at start: Int, typed: Bool) {
        open(SlashMenu(wasTyped: typed, theme: theme, canAddImages: editor?.onAddImage != nil, isPart: isPart, allowsSynced: editor?.allowsSynced ?? true, inserts: editor?.inserts ?? []) { [weak self] command in self?.choose(command) }, at: start)
    }

    func openEmoji(at start: Int, trigger: String = "") {
        open(EmojiMenu(trigger: trigger, theme: theme) { [weak self] match in
            guard let self else { return }
            replaceTyped(with: RichText([.init(match.emoji, stylesAtCaret.styles)]), name: "Emoji")
        }, at: start)
    }

    func open(_ menu: PickMenu, at start: Int) {
        closeSlash()
        guard let host else { return }
        layoutIfNeeded()
        picking = (start, menu)
        host.show(menu, beside: spot(of: selectedTextRange?.start ?? endOfDocument), in: self)
        setNeedsLayout()
    }

    /// Closes whichever is open.
    func closeSlash() {
        guard let menu = picking?.menu else { return }
        picking = nil
        menu.removeFromSuperview()
        setNeedsLayout()
    }

    /// Puts words in place of what was typed to find them.
    func replaceTyped(with text: RichText, name: String) {
        guard let start = picking?.start else { return }
        closeSlash()
        let info = info(at: start), offset = start - paragraph(at: start).location, length = max(editable(selectedRange).location - start, 0)
        guard info.kind.isText else { return insert([Block(.paragraph, text)]) }
        let text = info.kind == .code ? RichText(text.plain) : text
        edit(NSRange(location: start, length: length), name: name) { blocks in
            blocks[0].text = blocks[0].text.replacing(offset..<(offset + length), with: text)
            return Selection(blocks[0].id, offset + text.length)
        }
    }

    /// Takes away what was typed to find the command, then runs it.
    private func choose(_ command: BlockCommand) {
        guard let start = slash?.start else { return }
        closeSlash()
        let range = NSRange(location: start, length: max(editable(selectedRange).location - start, 0))
        history.group(command.title) {
            if range.length > 0 {
                let offset = start - paragraph(at: start).location
                edit(range) { blocks in
                    blocks[0].text = blocks[0].text.replacing(offset..<(offset + range.length), with: RichText())
                    return Selection(blocks[0].id, offset)
                }
            }
            // Text stays text here, where the shortcut for a kind already in use would undo it.
            if case .turnInto(let kind) = command, kind == info(at: selectedRange.location).kind { return }
            run(command)
        }
    }
}

extension BlockTextView: UIGestureRecognizerDelegate {
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        // The caret and the magnifier stay out of a table's cells, and anything else that has touches of its own.
        if !isPart, recognizer === panGestureRecognizer, header.drags(recognizer.location(in: self)) { return false }
        if recognizer !== panGestureRecognizer, embed(at: recognizer.location(in: self)) != nil { return false }
        if recognizer === equationTap { return link(at: recognizer.location(in: self)) == nil && equation(at: recognizer.location(in: self)) != nil }
        guard recognizer === linkTap else { return super.gestureRecognizerShouldBegin(recognizer) }
        // A date opens its calendar while writing too, as there's little to change in it by hand.
        if date(at: recognizer.location(in: self)) != nil { return true }
        return (!isFirstResponder || recognizer.modifierFlags.contains(.command)) && link(at: recognizer.location(in: self)) != nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        (recognizer === linkTap || recognizer === equationTap) && other is UITapGestureRecognizer
    }
}
#endif
