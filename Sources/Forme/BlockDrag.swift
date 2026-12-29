#if canImport(UIKit)
import FormeModel
import UIKit

/// A block on its way somewhere by its handle.
struct BlockDrag {
    enum Drop: Equatable {
        /// Between blocks: the place in the text they'd go in at.
        case line(BlockTextView, Int)
        /// Beside a block, or as a new column.
        case side(BlockTree.Spot)
    }

    let text: BlockTextView
    let range: NSRange
    let ids: [UUID]
    let ghost: UIView
    /// From the finger to the ghost's top left.
    let offset: CGPoint
    let start: CGPoint
    var point: CGPoint
    var drop: Drop?
}

extension BlockEditorHost {
    @objc func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            guard let (text, range) = handledBlocks else { return }
            for text in texts { text.closeSlash() }
            let ghost = snapshot(range, in: text), point = pan.location(in: overlay)
            overlay.addSubview(ghost)
            drag = BlockDrag(text: text, range: range, ids: text.ids(in: range), ghost: ghost, offset: CGPoint(x: ghost.frame.minX - point.x, y: ghost.frame.minY - point.y), start: point, point: point)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let link = CADisplayLink(target: self, selector: #selector(scrollWhileDragging))
            link.add(to: .main, forMode: .common)
            autoscroll = link
            updateDrag(point)
        case .changed: updateDrag(pan.location(in: overlay))
        case .ended, .cancelled, .failed:
            autoscroll?.invalidate()
            autoscroll = nil
            guard let drag else { return }
            self.drag = nil
            hover(over: nil)
            dropLine.isHidden = true
            UIView.animate(withDuration: 0.15) { drag.ghost.alpha = 0 } completion: { _ in drag.ghost.removeFromSuperview() }
            if pan.state == .ended { finish(drag) }
            hovered = nil
            placeHandle()
        default: break
        }
    }

    private func finish(_ drag: BlockDrag) {
        switch drag.drop {
        case .line(let target, let place) where target === drag.text: target.drop(drag.range, at: place)
        case .line(let target, let place):
            let spot: BlockTree.Spot = place > 0 ? .after(target.info(at: place - 1).id) : .before(target.info(at: 0).id)
            text.rearrange("Move") { $0 = BlockTree.move(Set(drag.ids), to: spot, in: $0) }
        case .side(let spot): text.rearrange("Move") { $0 = BlockTree.move(Set(drag.ids), to: spot, in: $0) }
        case nil: break
        }
    }

    func updateDrag(_ point: CGPoint? = nil) {
        guard var drag, !text.onScreen.isEmpty else { return }
        if let point { drag.point = point }
        let sides = drag.text.isPart || canGoBeside
        drag.ghost.frame.origin = CGPoint(x: sides ? drag.point.x + drag.offset.x : drag.ghost.frame.minX, y: drag.point.y + drag.offset.y)
        handle.center = CGPoint(x: sides ? max(drag.point.x, 16) : handle.center.x, y: drag.point.y)
        let found = drop(for: drag)
        drag.drop = found?.drop
        dropLine.isHidden = found == nil
        if let found { dropLine.frame = found.guide }
        self.drag = drag
    }

    /// Where there's no room for columns, a drag is only up and down.
    private var canGoBeside: Bool { text.textContainer.size.width >= ColumnsEmbed.narrowest }

    /// What letting go here would do, and the line that says so. Nil for nothing.
    private func drop(for drag: BlockDrag) -> (drop: BlockDrag.Drop, guide: CGRect)? {
        let point = drag.point, hoveredBefore = hoveredTab?.part
        defer { if hoveredBefore != nil, !isOverTab(point) { hover(over: nil) } }
        let under = text.onScreen.first { let frame = frame(of: $0.fragment, in: text); return point.y >= frame.minY && point.y <= frame.maxY }
        if let under, let parts = text.embedViews[under.info.id]?.view as? PartsView {
            let area = parts.convert(parts.bounds, to: overlay)
            // Near its top and bottom, above it and below it.
            if let tabs = parts as? TabsView, let tab = tabs.tab(at: parts.convert(point, from: overlay)), !drag.ids.contains(parts.block.id) {
                hover(over: (tabs, tab.part))
                // At the end of that tab, without having to open it.
                guard let last = parts.block.contents(of: tab.part).last(where: { !drag.ids.contains($0.id) }) else { return nil }
                return (.side(.after(last.id)), tabs.convert(CGRect(x: tab.frame.minX, y: tab.frame.maxY, width: tab.frame.width, height: 3), to: overlay))
            }
            if point.y > area.minY + 6, point.y < area.maxY - 6 {
                if let side = side(of: parts, for: drag) { return side.spot.map { (.side($0), side.guide) } }
                let inner = parts.convert(point, from: overlay)
                let target = parts.shownTexts.min { gap($0.frame, inner) < gap($1.frame, inner) }
                return target.flatMap { line(in: $0, for: drag) }
            }
        } else if let under, canGoBeside, !under.info.kind.isContainer, !drag.ids.contains(under.info.id), let side = side(of: under, for: drag) {
            return side
        }
        return line(in: text, for: drag)
    }

    private func isOverTab(_ point: CGPoint) -> Bool {
        text.embedViews.values.contains { entry in (entry.view as? TabsView).map { !$0.isHidden && $0.tab(at: $0.convert(point, from: overlay)) != nil } == true }
    }

    /// Opens the tab a drag has been over for a moment, so the block can go where it should in it.
    private func hover(over tab: (view: TabsView, part: String)?) {
        guard tab?.part != hoveredTab?.part else { return }
        hoveredTab?.work.cancel()
        hoveredTab = nil
        guard let tab, tab.view.open != tab.part else { return }
        let id = tab.view.block.id, part = tab.part
        let work = DispatchWorkItem { [weak self] in
            guard let self, drag != nil else { return }
            text.open(tab: part, of: id, takingCaret: true)
            updateDrag()
        }
        hoveredTab = (part, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func gap(_ frame: CGRect, _ point: CGPoint) -> CGFloat {
        max(frame.minX - point.x, point.x - frame.maxX, 0) + max(frame.minY - point.y, point.y - frame.maxY, 0)
    }

    /// Whether the finger has gone sideways on purpose. The handle is at the left edge of its block to begin with.
    private func hasGoneAcross(_ drag: BlockDrag) -> Bool { abs(drag.point.x - drag.start.x) > 24 }

    /// The left or right edge of an ordinary block.
    private func side(of block: (info: BlockInfo, fragment: BlockFragment, location: Int), for drag: BlockDrag) -> (drop: BlockDrag.Drop, guide: CGRect)? {
        guard hasGoneAcross(drag) else { return nil }
        let left = text.convert(CGPoint(x: text.textContainerInset.left, y: 0), to: overlay).x, width = text.textContainer.size.width, x = drag.point.x
        let across = x - drag.start.x, isLeft = x < left + 40 && (across < 0 || across > 60), isRight = x > left + width - max(60, min(width * 0.2, 130))
        guard isLeft || isRight else { return nil }
        // As tall as everything that would go in the column.
        let whole = text.family(of: NSRange(location: block.location, length: 0))
        guard !text.ids(in: whole).contains(where: drag.ids.contains) else { return nil }
        let frames = text.onScreen.filter { NSLocationInRange($0.location, whole) }.map { frame(of: $0.fragment, in: text) }
        let frame = frames.dropFirst().reduce(frames[0]) { $0.union($1) }
        return (.side(isLeft ? .leftOf(block.info.id) : .rightOf(block.info.id)), CGRect(x: isLeft ? left - 9 : left + width + 6, y: frame.minY - 2, width: 3, height: frame.height + 4))
    }

    /// The gaps between columns, and their outer edges. The spot is nil where letting go would change nothing.
    private func side(of parts: PartsView, for drag: BlockDrag) -> (spot: BlockTree.Spot?, guide: CGRect)? {
        guard parts.block.kind == .columns, !parts.arrangement.isStacked, hasGoneAcross(drag) else { return nil }
        let frames = parts.arrangement.frames.map(\.frame), x = parts.convert(drag.point, from: overlay).x, reach = ColumnsEmbed.gap / 2
        let edges = [-reach] + zip(frames, frames.dropFirst()).map { ($0.maxX + $1.minX) / 2 } + [(frames.last?.maxX ?? 0) + reach]
        guard let index = edges.indices.min(by: { abs(edges[$0] - x) < abs(edges[$1] - x) }), abs(edges[index] - x) < reach + 10 else { return nil }
        // A column on the move by itself makes room for itself.
        let own = drag.text.container === parts && drag.range.length == drag.text.string.length ? parts.shownTexts.firstIndex { $0 === drag.text } : nil
        guard frames.count < Block.mostColumns || own != nil else { return nil }
        let area = parts.convert(parts.bounds, to: overlay)
        let isHome = own == index || own.map { $0 + 1 } == index
        return (isHome ? nil : .part(of: parts.block.id, at: index), CGRect(x: area.minX + min(max(edges[index], -9), parts.bounds.width + 6) - 1.5, y: area.minY - 2, width: 3, height: area.height + 4))
    }

    /// Between the two blocks nearest the finger.
    private func line(in target: BlockTextView, for drag: BlockDrag) -> (drop: BlockDrag.Drop, guide: CGRect)? {
        let visible = target.onScreen
        guard let first = visible.first else { return nil }
        let place: Int, y: CGFloat
        if let after = visible.last(where: { frame(of: $0.fragment, in: target).midY < drag.point.y }) {
            place = NSMaxRange(target.unit(at: after.location))
            y = frame(of: after.fragment, in: target).maxY + 4
        } else {
            place = first.location
            y = frame(of: first.fragment, in: target).minY - 6
        }
        // Dropping a block on itself does nothing, so don't offer to.
        if target === drag.text, place >= drag.range.location, place <= NSMaxRange(drag.range) { return nil }
        // Nor can a container go into itself.
        if let id = target.container?.block.id, drag.ids.contains(id) { return nil }
        let left = target.convert(CGPoint(x: target.textContainerInset.left, y: 0), to: overlay).x
        return (.line(target, place), CGRect(x: left, y: y, width: target.textContainer.size.width, height: 3))
    }

    @objc private func scrollWhileDragging() {
        guard let y = drag?.point.y else { return }
        let edge: CGFloat = 70, top = text.contentInset.top, bottom = bounds.height - text.contentInset.bottom
        let speed = y < top + edge ? (y - top - edge) / 6 : y > bottom - edge ? (y - bottom + edge) / 6 : 0
        guard speed != 0 else { return }
        let lowest = max(text.contentSize.height + text.adjustedContentInset.bottom - text.bounds.height, -text.adjustedContentInset.top)
        text.contentOffset.y = min(max(text.contentOffset.y + speed, -text.adjustedContentInset.top), lowest)
        updateDrag()
    }

    private func snapshot(_ range: NSRange, in text: BlockTextView) -> UIView {
        let frames = text.onScreen.filter { NSLocationInRange($0.location, range) }.map { self.frame(of: $0.fragment, in: text) }
        var frame = frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }.insetBy(dx: 0, dy: -4)
        frame.origin.x = text.convert(CGPoint(x: text.textContainerInset.left, y: 0), to: overlay).x
        frame.size.width = text.textContainer.size.width
        frame.size.height = min(frame.height, 240)
        let picture = overlay.superview?.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) ?? UIView()
        picture.frame = frame
        picture.alpha = 0.75
        picture.layer.shadowOpacity = 0.2
        picture.layer.shadowRadius = 8
        picture.isUserInteractionEnabled = false
        return picture
    }
}
#endif
