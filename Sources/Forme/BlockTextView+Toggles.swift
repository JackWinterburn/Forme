#if canImport(UIKit)
import FormeModel
import UIKit

extension NSAttributedString.Key {
    /// On every character of an open toggle with nothing in it, which keeps room beneath it for a hint.
    static let hollow = NSAttributedString.Key("forme.hollow")
}

extension BlockTheme {
    var hollowRoom: CGFloat { (font(.paragraph).lineHeight * 1.15).rounded() + 2 }

    func hollow(_ style: NSParagraphStyle) -> NSParagraphStyle {
        guard let style = style.mutableCopy() as? NSMutableParagraphStyle else { return style }
        style.paragraphSpacing += hollowRoom
        return style
    }
}

/// Toggles fold as headings do. This is the rest of what they need.
extension BlockTextView {
    /// Most typing leaves every block what it was, and then no toggle can have become empty.
    func concernsToggles(_ old: NSAttributedString, _ new: NSAttributedString) -> Bool {
        func shape(_ text: NSAttributedString) -> [BlockInfo] {
            var result: [BlockInfo] = []
            BlockText.eachBlock(in: text) { info, _ in result.append(info) }
            return result
        }
        func isHollow(_ text: NSAttributedString) -> Bool { text.length > 0 && text.attribute(.hollow, at: text.length - 1, effectiveRange: nil) != nil }
        return isHollow(old) != isHollow(new) || shape(old) != shape(new)
    }

    /// Whether a toggle is empty and open depends on its neighbour and on this screen, so it isn't part of the document.
    func updateHollows() {
        guard hollowsAreStale, markedTextRange == nil else { return }
        var wrong: [(NSRange, Bool)] = [], last: (info: BlockInfo, range: NSRange)?
        func settle(_ next: BlockInfo?) {
            guard let (info, range) = last else { return }
            let isHollow = info.kind == .toggle && info.indent < Block.maxIndent && (next?.indent ?? 0) <= info.indent && !folded.contains(info.id)
            if (textStorage.attribute(.hollow, at: NSMaxRange(range) - 1, effectiveRange: nil) != nil) != isHollow { wrong.append((range, isHollow)) }
        }
        BlockText.eachBlock(in: textStorage) { info, range in
            settle(info)
            last = (info, range)
        }
        settle(nil)
        if !wrong.isEmpty {
            history.pause {
                rewrite {
                    for (range, isHollow) in wrong {
                        if isHollow { textStorage.addAttribute(.hollow, value: true, range: range) } else { textStorage.removeAttribute(.hollow, range: range) }
                        format.style(textStorage, in: range)
                    }
                }
            }
        }
        hollowsAreStale = false
    }

    // MARK: Showing

    /// The triangle in the margin, and the hint beneath one that's empty.
    func layoutToggles(_ visible: [(info: BlockInfo, fragment: BlockFragment, location: Int)]) {
        var kept: Set<UUID> = [], hollow: Set<UUID> = []
        for (info, fragment, _) in visible where info.kind == .toggle {
            guard let marker = fragment.markerRect() else { continue }
            kept.insert(info.id)
            let origin = fragment.layoutFragmentFrame.origin
            let button = toggles[info.id] ?? makeToggle(info.id), isFolded = folded.contains(info.id)
            button.bounds.size = CGSize(width: 32, height: 32)
            button.center = CGPoint(x: origin.x + textContainerInset.left + marker.minX + 9, y: origin.y + textContainerInset.top + marker.midY)
            let label = isFolded ? "Unfold toggle" : "Fold toggle"
            if button.accessibilityLabel != label {
                button.accessibilityLabel = label
                button.setImage(UIImage(systemName: isFolded ? "arrowtriangle.right.fill" : "arrowtriangle.down.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11)), for: .normal)
            }
            button.tintColor = info.color.map(theme.color) ?? (isFolded ? theme.accent : theme.quiet)
            guard fragment.attributes[.hollow] != nil else { continue }
            hollow.insert(info.id)
            let hint = hollows[info.id] ?? makeHollow(info.id)
            hint.titleLabel?.font = theme.font(.paragraph)
            hint.setTitleColor(theme.faint, for: .normal)
            let left = textContainerInset.left + BlockTheme.inset(.toggle, indent: info.indent)
            hint.frame = CGRect(x: left, y: frame(of: fragment).maxY + 3, width: min(hint.intrinsicContentSize.width, textContainerInset.left + textContainer.size.width - left), height: theme.hollowRoom)
        }
        for (id, button) in toggles where !kept.contains(id) {
            button.removeFromSuperview()
            toggles[id] = nil
        }
        for (id, button) in hollows where !hollow.contains(id) {
            button.removeFromSuperview()
            hollows[id] = nil
        }
    }

    private func makeToggle(_ id: UUID) -> UIButton {
        let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.toggleFold(id) })
        button.isPointerInteractionEnabled = true
        button.accessibilityIdentifier = "toggle"
        addSubview(button)
        toggles[id] = button
        return button
    }

    private func makeHollow(_ id: UUID) -> UIButton {
        let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.writeInside(id) })
        button.setTitle("Empty. Add something inside", for: .normal)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.contentHorizontalAlignment = .leading
        button.accessibilityLabel = "Empty toggle. Add something inside"
        button.accessibilityIdentifier = "emptyToggle"
        addSubview(button)
        hollows[id] = button
        return button
    }

    // MARK: Writing

    func writeInside(_ id: UUID) {
        guard let range = range(of: id) else { return }
        edit(range, name: "Add Block") { blocks in
            let new = Block(indent: min(blocks[0].indent + 1, Block.maxIndent))
            blocks.append(new)
            return Selection(new.id, 0)
        }
        if !isFirstResponder { _ = becomeFirstResponder() }
    }

    func isShut(_ info: BlockInfo, at location: Int) -> Bool { info.kind == .toggle && folded.contains(info.id) && hasSection(info, at: location) }

    /// Return in an open toggle starts what's in it. In a folded one it starts another after everything that's folded away. False if
    /// it's to do what it does anywhere else.
    func returnInToggle(_ caret: Int) -> Bool {
        let paragraph = paragraph(at: caret), info = info(at: caret), offset = caret - paragraph.location
        guard info.kind == .toggle, offset > 0 else { return false }
        let isShut = isShut(info, at: paragraph.location)
        edit(isShut ? unit(at: paragraph.location) : paragraph) { blocks in
            let rest = blocks[0].text.suffix(from: offset)
            let new = isShut ? Block(.toggle, rest, indent: info.indent, props: blocks[0].colorProps) : Block(.paragraph, rest, indent: min(info.indent + 1, Block.maxIndent))
            blocks[0].text = blocks[0].text.prefix(offset)
            if isShut { blocks.append(new) } else { blocks.insert(new, at: 1) }
            return Selection(new.id, 0)
        }
        return true
    }

    /// Taking all the words of a folded toggle takes what's folded away under it.
    func takingFolded(_ range: NSRange) -> NSRange {
        let range = editable(range), end = NSMaxRange(range)
        guard range.length > 0, case let last = paragraph(at: end), end == NSMaxRange(last) - 1, range.location <= last.location, isShut(info(at: end), at: last.location) else { return range }
        return NSRange(location: range.location, length: NSMaxRange(unit(at: last.location)) - 1 - range.location)
    }

    /// How far in blocks have to be to go in at a place without cutting a toggle in two.
    func leastIndent(at location: Int) -> Int {
        let info = info(at: location)
        if info.kind == .toggle, hasSection(info, at: location) { return min(info.indent + 1, Block.maxIndent) }
        return sections(over: info.id).last { $0.level == nil && $0.id != info.id }.map { min($0.indent + 1, Block.maxIndent) } ?? 0
    }

    // MARK: Moving

    /// Where to put blocks that go up to a place, so that the toggle there isn't cut in two, and a toggle that's moved doesn't take in
    /// what was beside it.
    func clearOfToggles(_ target: Int, moving range: NSRange) -> Int {
        let own = info(at: range.location)
        var target = target
        if own.kind == .toggle { while target > 0, info(at: target).indent > own.indent { target = paragraph(at: target - 1).location } }
        let outer = sections(over: info(at: target).id).first { $0.level == nil && $0.indent >= own.indent }
        return outer.flatMap { self.range(of: $0.id)?.location } ?? target
    }

    /// Blocks dropped among those in a toggle become part of it.
    func drop(_ range: NSRange, at target: Int) {
        var step = 0
        if target < string.length {
            let next = info(at: target).id, own = info(at: range.location).indent
            if let toggle = sections(over: next).last(where: { $0.level == nil && $0.id != next }), toggle.indent >= own { step = toggle.indent + 1 - own }
        }
        move(range, to: target, indenting: step)
    }
}
#endif
