#if canImport(UIKit)
import FormeModel
import UIKit

/// A document's headings, kept up to date as it's written. An embed that's made from them gets it by way of
/// `BlockEmbed.reading`.
@MainActor
public final class BlockOutline {
    /// Those with words in, in order.
    public private(set) var headings: [BlockHeading] = []
    /// Goes up whenever they change, so what was worked out from them can be kept until then.
    public private(set) var revision = 0
    /// Where each starts in the text.
    private var starts: [Int] = []
    /// The blocks made from it, those in columns included.
    private(set) var readers: [BlockInfo] = []
    /// The same, but with the columns in place of what's in them.
    private(set) var holders: [BlockInfo] = []

    /// Reads them from the text afresh. False if they are the same as before.
    @discardableResult
    func read(_ text: NSAttributedString, readers kinds: Set<BlockKind>) -> Bool {
        var found: [BlockHeading] = []
        (starts, readers, holders) = ([], [], [])
        BlockText.eachBlock(in: text) { info, range in
            if kinds.contains(info.kind) { readers.append(info) }
            let inner = info.contents.filter { kinds.contains($0.kind) }
            readers += inner.map(BlockInfo.init)
            if kinds.contains(info.kind) || !inner.isEmpty { holders.append(info) }
            for heading in info.contents.listedHeadings {
                found.append(heading)
                starts.append(range.location)
            }
            guard let level = info.kind.headingLevel, info.props["isTitle"]?.bool != true else { return }
            let words = BlockText.richText(text, in: NSRange(location: range.location, length: range.length - 1)).plain
            guard let heading = BlockHeading(id: info.id, level: level, title: words).listed else { return }
            found.append(heading)
            starts.append(range.location)
        }
        guard found != headings else { return false }
        headings = found
        revision += 1
        return true
    }

    /// Something else in the text changed length.
    func shift(from location: Int, by delta: Int) {
        guard delta != 0 else { return }
        for index in starts.indices.reversed() {
            guard starts[index] >= location else { break }
            starts[index] += delta
        }
    }

    /// The heading a place in the text comes under.
    func index(over location: Int) -> Int? {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= location { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }
}

extension BlockTextView {
    /// Most typing has nothing to do with the headings, and then they aren't read again.
    func replaced(_ location: Int, _ old: NSAttributedString, with new: NSAttributedString) {
        if !hollowsAreStale, concernsToggles(old, new) { hollowsAreStale = true }
        guard !outlineIsStale else { return }
        // Typing in a column changes the whole of the columns, as far as this text knows.
        if let before = container(old), let after = container(new), before.id == after.id, listed(before) == listed(after) { return }
        if concernsOutline(old) || concernsOutline(new) { outlineIsStale = true } else { format.outline.shift(from: location + old.length, by: new.length - old.length) }
    }

    /// What there is to a text that's one container and nothing else.
    private func container(_ text: NSAttributedString) -> BlockInfo? {
        guard text.length == 2, let info = text.attribute(.block, at: 1, effectiveRange: nil) as? BlockInfo, info.kind.isContainer else { return nil }
        return info
    }

    /// All that the outline takes from a container.
    private func listed(_ info: BlockInfo) -> [BlockHeading] {
        info.contents.filter { $0.kind.isHeading || format.outlineReaders.contains($0.kind) }.flatMap { block in
            format.outlineReaders.contains(block.kind) ? [BlockHeading(id: block.id, level: -block.indent, title: block.kind.rawValue)] : [block].listedHeadings
        }
    }

    private func concernsOutline(_ text: NSAttributedString) -> Bool {
        var result = false
        text.enumerateAttribute(.block, in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { value, _, stop in
            guard let info = value as? BlockInfo, ([info.kind] + info.contents.map(\.kind)).contains(where: { $0.isHeading || format.outlineReaders.contains($0) }) else { return }
            result = true
            stop.pointee = true
        }
        return result
    }

    /// Catches up with the headings, and has the blocks made from them measured again. Nothing in the document changes, so
    /// there's nothing to undo or to save.
    func updateOutline() {
        // The main text sees to it for all of them.
        guard !isPart, outlineIsStale else { return }
        outlineIsStale = false
        let outline = format.outline
        func heights() -> [UUID: CGFloat] {
            outline.holders.reduce(into: [:]) { heights, info in
                let width = textContainer.size.width - BlockTheme.inset(info.kind, indent: info.indent)
                heights[info.id] = format.height(of: info.block(RichText()), width: width)
            }
        }
        let before = heights()
        guard outline.read(textStorage, readers: format.outlineReaders) else { return }
        let after = heights()
        for info in outline.holders where before[info.id] != after[info.id] {
            remeasure(info.id)
            guard info.kind.isContainer, let parts = embedViews[info.id]?.view as? PartsView else { continue }
            for text in parts.texts.values { for block in text.blocks where format.outlineReaders.contains(block.kind) { text.remeasure(block.id) } }
            parts.setNeedsLayout()
        }
        if let editor {
            for info in outline.readers {
                if let view = editor.text(holding: info.id)?.embedViews[info.id]?.view { format.embed(info.kind).update(view, info.block(RichText()), editor: editor) }
            }
        }
        setNeedsLayout()
    }

    /// Measures some of the app's own blocks again, wherever they are.
    func remeasure(_ ids: Set<UUID>) {
        guard !isPart else { return }
        for (id, known) in embedViews {
            if ids.contains(id) { remeasure(id) }
            guard let parts = known.view as? PartsView else { continue }
            var changed = false
            for text in parts.texts.values { for inner in text.blocks where ids.contains(inner.id) { text.remeasure(inner.id); text.setNeedsLayout(); changed = true } }
            if changed {
                remeasure(id)
                parts.setNeedsLayout()
            }
        }
        setNeedsLayout()
    }

    /// Lays an embed out again at its new height. If its top is out of sight above, what's beneath it stays where it is.
    private func remeasure(_ id: UUID) {
        guard let manager = textLayoutManager, let range = range(of: id), let start = manager.location(manager.documentRange.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length), let place = NSTextRange(location: start, end: end) else { return }
        // The system sees to it when all of it is out of sight, and then it isn't among these.
        let old = visibleBlocks().first { $0.info.id == id }.map { frame(of: $0.fragment).offsetBy(dx: 0, dy: -contentOffset.y) }
        manager.invalidateLayout(for: place)
        isUnmeasured = true
        guard let old, old.minY < contentInset.top else { return }
        manager.ensureLayout(for: place)
        guard let fragment = manager.textLayoutFragment(for: start) as? BlockFragment else { return }
        contentOffset.y = max(frame(of: fragment).maxY - old.maxY, -adjustedContentInset.top)
    }
}
#endif
