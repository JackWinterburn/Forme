#if canImport(UIKit)
import FormeModel
import UIKit

/// Folding a heading puts everything under it out of sight, down to the next heading as big, and folding a toggle what's in it. The
/// text itself doesn't change: the layout is told to pass over those paragraphs.
extension BlockTextView: NSTextContentStorageDelegate {
    func textContentManager(_ manager: NSTextContentManager, shouldEnumerate element: NSTextElement, options: NSTextContentManager.EnumerationOptions) -> Bool {
        guard !foldedAway.isEmpty, let text = (element as? NSTextParagraph)?.attributedString, text.length > 0,
              let info = text.attribute(.block, at: text.length - 1, effectiveRange: nil) as? BlockInfo else { return true }
        return !foldedAway.contains(info.id)
    }

    /// What's under the folded headings and toggles, by the one it's under. The outermost, if there are several.
    private func sections() -> [UUID: Set<UUID>] {
        var result: [UUID: Set<UUID>] = [:], sections = BlockSections()
        BlockText.eachBlock(in: textStorage) { info, _ in
            sections.arrive(at: info)
            if let over = sections.open.first(where: { folded.contains($0.id) }) { result[over.id, default: []].insert(info.id) }
            sections.enter(info)
        }
        return result
    }

    /// Works out afresh what's out of sight. Only folding hides things: if an edit put blocks that were in sight under a
    /// folded heading, the heading unfolds instead.
    func updateHidden(afterEditing: Bool = false) {
        defer { updateHollows() }
        guard !folded.isEmpty || !foldedAway.isEmpty else { return }
        var sections = sections()
        if afterEditing {
            var opened: Set<UUID> = []
            while let id = sections.first(where: { !$0.value.isSubset(of: foldedAway) })?.key {
                root.isOpening = true
                folded.remove(id)
                root.isOpening = false
                opened.insert(id)
                sections = self.sections()
            }
            if !opened.isEmpty { editor?.onFold?() }
        }
        let now = sections.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        guard now != foldedAway else { return }
        foldedAway = now
        if let id = container?.block.id { root.remeasure(container: id) }
        guard let manager = textLayoutManager else { return }
        manager.invalidateLayout(for: manager.documentRange)
        isUnmeasured = true
        manager.textViewportLayoutController.layoutViewport()
        setNeedsLayout()
    }

    /// The headings and toggles a block comes under, and itself if it's one, outermost first.
    func sections(over id: UUID) -> [BlockSections.Section] {
        var sections = BlockSections()
        let found = BlockText.first(in: textStorage) { info, _ in
            sections.arrive(at: info)
            sections.enter(info)
            return info.id == id
        }
        return found == nil ? [] : sections.open
    }

    /// The caret can end up in a folded section by undoing, searching or pressing Return at the end of its heading.
    func showCaret() {
        guard !foldedAway.isEmpty else { return }
        let id = info(at: selectedRange.location).id
        if foldedAway.contains(id) { unfold(over: id) }
    }

    func unfold(over id: UUID) {
        folded.subtract(sections(over: id).map(\.id).filter { $0 != id })
        editor?.onFold?()
    }

    func toggleFold(_ id: UUID? = nil) {
        guard let id = id ?? sections(over: info(at: selectedRange.location).id).last?.id else { return }
        // Before folding, bring the caret out of what's about to go.
        if !folded.contains(id), let heading = range(of: id), sections(over: info(at: selectedRange.location).id).contains(where: { $0.id == id }), !NSLocationInRange(selectedRange.location, heading) {
            selectedRange = NSRange(location: NSMaxRange(heading) - 1, length: 0)
        }
        folded.formSymmetricDifference([id])
        editor?.onFold?()
    }

    /// Whether there's anything under a heading or in a toggle.
    func hasSection(_ info: BlockInfo, at location: Int) -> Bool {
        guard info.kind.hasSection, case let end = NSMaxRange(paragraph(at: location)), end < string.length else { return false }
        let next = self.info(at: end)
        guard let level = info.kind.headingLevel else { return next.indent > info.indent }
        // It may be the last thing in a toggle.
        if next.indent < info.indent, !sections(over: next.id).contains(where: { $0.id == info.id }) { return false }
        return next.kind.headingLevel.map { $0 > level } ?? true
    }

    /// A block and whatever is folded away beneath it.
    func unit(at location: Int) -> NSRange {
        var range = paragraph(at: location)
        while NSMaxRange(range) < string.length, foldedAway.contains(info(at: NSMaxRange(range)).id) { range.length += paragraph(at: NSMaxRange(range)).length }
        return range
    }

    /// Where a folded section goes when it's moved one step: past the whole of the section next to it, so neither ends up
    /// inside the other.
    func neighbour(of range: NSRange, up: Bool) -> Int? {
        guard folded.contains(info(at: range.location).id), let level = info(at: range.location).kind.headingLevel else { return nil }
        // One in a toggle goes no further than that.
        let toggle = sections(over: info(at: range.location).id).last { $0.level == nil }?.indent ?? -1
        func ends(_ location: Int) -> Bool { info(at: location).indent <= toggle || info(at: location).kind.headingLevel.map { $0 <= level } ?? false }
        if up {
            var target = paragraph(at: range.location - 1).location
            while target > 0, !ends(target) { target = paragraph(at: target - 1).location }
            return target
        }
        var target = NSMaxRange(paragraph(at: NSMaxRange(range)))
        while target < string.length, !ends(target) { target = NSMaxRange(paragraph(at: target)) }
        return target
    }

    /// Some headings or toggles were folded or unfolded, here or in a container.
    func foldedChanged(_ ids: Set<UUID>) {
        hollowsAreStale = true
        if !isOpening { updateHidden() }
        BlockText.eachBlock(in: textStorage) { info, _ in
            guard info.contents.contains(where: { ids.contains($0.id) }) else { return }
            for text in (embedViews[info.id]?.view as? PartsView)?.texts.values.map(\.self) ?? [] {
                text.hollowsAreStale = true
                if !isOpening { text.updateHidden() }
            }
            remeasure(container: info.id)
        }
    }

    func reveal(_ id: UUID, flashing: Bool = false) {
        if !isPart, range(of: id) == nil, let outer = container(of: id) { return reveal(id, in: outer, flashing) }
        guard let range = range(of: id) else { return }
        if foldedAway.contains(id) { unfold(over: id) }
        selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
        scroll(to: range, below: 12)
        if flashing { flash(id) }
    }

    /// The first block to start on screen and how far down that is, unless the document is at its very beginning.
    var topBlock: (id: UUID, distance: CGFloat)? {
        let top = contentOffset.y + adjustedContentInset.top
        guard top > 1 else { return nil }
        func distance(_ fragment: BlockFragment) -> CGFloat { fragment.layoutFragmentFrame.minY + textContainerInset.top - top }
        let blocks = visibleBlocks()
        // One long paragraph can fill it.
        guard let block = blocks.first(where: { distance($0.fragment) >= 0 && distance($0.fragment) < bounds.height }) ?? blocks.last(where: { distance($0.fragment) < 0 }) else { return nil }
        return (block.info.id, distance(block.fragment))
    }

    /// Puts a block so far below the top of the screen.
    func scroll(to range: NSRange, below distance: CGFloat) {
        guard let manager = textLayoutManager else { return }
        layoutIfNeeded()
        // Everything above has to be measured before it's known how far down this is.
        manager.ensureLayout(for: manager.documentRange)
        guard let start = manager.location(manager.documentRange.location, offsetBy: range.location), let fragment = manager.textLayoutFragment(for: start) else { return }
        scroll(to: fragment.layoutFragmentFrame.minY + textContainerInset.top - distance)
    }

    private func scroll(to y: CGFloat) {
        guard let manager = textLayoutManager else { return }
        let top = -adjustedContentInset.top, lowest = max(manager.usageBoundsForTextContainer.maxY + textContainerInset.top + textContainerInset.bottom + adjustedContentInset.bottom - bounds.height, top)
        let y = y - adjustedContentInset.top
        setContentOffset(CGPoint(x: 0, y: min(max(y, top), lowest)), animated: false)
        setNeedsLayout()
    }

    private func reveal(_ id: UUID, in outer: UUID, _ flashing: Bool) {
        let wasWriting = editor?.text.isFirstResponder == true
        bringForward(id)
        reveal(outer)
        layoutIfNeeded()
        guard let text = editor?.text(holding: id), let range = text.range(of: id) else { return }
        if text.foldedAway.contains(id) { text.unfold(over: id) }
        if wasWriting { _ = text.becomeFirstResponder() } else { text.takeFocus() }
        text.selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
        layoutIfNeeded()
        guard let shown = text.visibleBlocks().first(where: { $0.info.id == id }) else { return }
        scroll(to: convert(text.frame(of: shown.fragment), from: text).minY - 12)
        if flashing { text.flash(id) }
    }
}
#endif
