#if canImport(UIKit)
import FormeModel
import UIKit

/// Finds words in the whole document for the system's find bar.
///
/// A text view only looks through its own text, and what's in a container has text views of its own, or none at all while it's
/// far from the screen. The find bar will work with anything that is `UITextSearching`, so it's given this. It looks through
/// the blocks, says where words are by block, and has whichever text view shows that block mark them.
@MainActor
final class DocumentSearch: NSObject, UITextSearching {
    /// Words in a block.
    final class Match: UITextRange {
        let block: UUID
        /// In UTF-16 units from the start of the block.
        let range: NSRange

        init(_ block: UUID, _ range: NSRange) { (self.block, self.range) = (block, range) }

        private final class Place: UITextPosition {}
        private let ends = (Place(), Place())
        override var start: UITextPosition { ends.0 }
        override var end: UITextPosition { ends.1 }
        override var isEmpty: Bool { range.length == 0 }
        override var hash: Int { block.hashValue ^ range.location }
        override func isEqual(_ object: Any?) -> Bool { (object as? Match).map { $0.block == block && $0.range == range } ?? false }
    }

    private weak var root: BlockTextView?
    private var editor: BlockEditor? { root?.editor }
    /// What's marked, by block, for a text view that's only made once it's scrolled to.
    private(set) var marks: [UUID: [Match: UITextSearchFoundTextStyle]] = [:]
    /// The one the find bar is at, or where it was before that was replaced.
    private(set) var current: Match?
    /// Where blocks come in the document, until it changes.
    private var order: [UUID: Int]?
    private var wasWriting = false
    /// What was last looked for, to look for it again.
    private var last: (query: String, options: UITextSearchOptions)?
    private var again: Task<Void, Never>?
    /// Texts with marks that have changed since they were drawn.
    private var undrawn: Set<BlockTextView> = []

    init(_ root: BlockTextView) { self.root = root }

    // MARK: Looking

    var selectedTextRange: UITextRange? {
        if let current { return current }
        guard let text = editor?.text else { return nil }
        let range = text.editable(text.selectedRange), place = text.place(at: range.location)
        return Match(place.block, NSRange(location: place.offset, length: range.length))
    }

    func compare(_ found: UITextRange, toRange other: UITextRange, document: AnyHashable??) -> ComparisonResult { compare(found, other) }

    private func compare(_ a: UITextRange, _ b: UITextRange) -> ComparisonResult {
        guard let a = a as? Match, let b = b as? Match else { return .orderedSame }
        let first = (place(a.block), a.range.location), second = (place(b.block), b.range.location)
        return first < second ? .orderedAscending : first > second ? .orderedDescending : .orderedSame
    }

    private func place(_ block: UUID) -> Int {
        if order == nil {
            var places: [UUID: Int] = [:]
            root?.eachBlock { places[$0.id] = places.count }
            order = places
        }
        return order?[block] ?? .max
    }

    func performTextSearch(queryString: String, options: UITextSearchOptions, resultAggregator: UIKit.UITextSearchAggregator<AnyHashable?>) {
        last = (queryString, options)
        for match in matches(queryString, options.stringCompareOptions, options.wordMatchMethod) { resultAggregator.foundRange(match, searchString: queryString, document: nil) }
        resultAggregator.finishedSearching()
    }

    /// In the order they're read: down one column, then the next. A synced block that's shown twice is looked through once, as
    /// changing one place changes both.
    func matches(_ query: String, _ options: NSString.CompareOptions, _ method: UITextSearchOptions.WordMatchMethod) -> [Match] {
        guard let root, !query.isEmpty else { return [] }
        var seen: Set<UUID> = []
        let blocks = root.blocks.filter { $0.syncedID.map { seen.insert($0).inserted } ?? true }
        return BlockTree.flatten(blocks).filter(\.kind.isText).flatMap { block in Self.ranges(of: query, in: block.text.plain, options, method).map { Match(block.id, $0) } }
    }

    static func ranges(of query: String, in words: String, _ options: NSString.CompareOptions, _ method: UITextSearchOptions.WordMatchMethod) -> [NSRange] {
        let words = words as NSString
        var result: [NSRange] = [], from = 0
        func isLetter(at index: Int) -> Bool {
            guard index >= 0, index < words.length else { return false }
            return words.substring(with: words.rangeOfComposedCharacterSequence(at: index)).unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
        }
        while from < words.length {
            let found = words.range(of: query, options: options.subtracting([.backwards, .anchored]), range: NSRange(location: from, length: words.length - from), locale: .current)
            guard found.location != NSNotFound, found.length > 0 else { break }
            let starts = !isLetter(at: found.location - 1), ends = !isLetter(at: NSMaxRange(found))
            if method == .contains || (starts && (method == .startsWith || ends)) {
                result.append(found)
                from = NSMaxRange(found)
            } else {
                from = NSMaxRange(words.rangeOfComposedCharacterSequence(at: found.location))
            }
        }
        return result
    }

    // MARK: Showing

    func decorate(foundTextRange: UITextRange, document: AnyHashable??, usingStyle style: UITextSearchFoundTextStyle) {
        guard let match = foundTextRange as? Match else { return }
        // It says when a match becomes the one it's at, but not always in what order.
        let style = style == .found && match == current ? .highlighted : style
        marks[match.block, default: [:]][match] = style == .normal ? nil : style
        if let text = text(marking: match.block) { mark(match, style, in: text) }
    }

    func clearAllDecoratedFoundText() {
        for (id, matches) in marks { if let text = text(marking: id) { for match in matches.keys { mark(match, .normal, in: text) } } }
        marks = [:]
    }

    /// The text view that has a block, though it may be in a tab that isn't open.
    private func text(marking id: UUID) -> BlockTextView? {
        guard let root else { return nil }
        if root.range(of: id) != nil { return root }
        return root.embedViews.values.lazy.compactMap { $0.view as? PartsView }.flatMap(\.texts.values).first { $0.range(of: id) != nil }
    }

    /// For a text view that's new, or that has changed.
    func remark(_ text: BlockTextView) {
        guard !marks.isEmpty else { return }
        BlockText.eachBlock(in: text.textStorage) { info, _ in for (match, style) in marks[info.id] ?? [:] { mark(match, style, in: text) } }
    }

    /// The text system keeps a changed mark but doesn't draw it until the text is laid out again. Once does for any number.
    private func redraw(_ text: BlockTextView) {
        if undrawn.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                for text in undrawn { text.textLayoutManager?.textViewportLayoutController.layoutViewport() }
                undrawn = []
            }
        }
        undrawn.insert(text)
    }

    private func mark(_ match: Match, _ style: UITextSearchFoundTextStyle, in text: BlockTextView) {
        // A formula is marked whole, as the source that's in it isn't on screen.
        guard let manager = text.textLayoutManager, let range = text.range(of: match).map({ text.aroundEquations($0, from: NSRange()) }), let start = manager.location(manager.documentRange.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length), let words = NSTextRange(location: start, end: end) else { return }
        redraw(text)
        manager.removeRenderingAttribute(.backgroundColor, for: words)
        manager.removeRenderingAttribute(.foregroundColor, for: words)
        guard style != .normal else { return }
        manager.addRenderingAttribute(.backgroundColor, value: style == .highlighted ? UIColor.systemYellow : UIColor.systemYellow.withAlphaComponent(0.35), for: words)
        // Yellow is as bright in the dark.
        if style == .highlighted { manager.addRenderingAttribute(.foregroundColor, value: UIColor.black, for: words) }
    }

    func willHighlight(foundTextRange: UITextRange, document: AnyHashable??) {
        guard let match = foundTextRange as? Match else { return }
        let old = current
        current = match
        if let old, old != match, marks[old.block]?[old] != nil { decorate(foundTextRange: old, document: nil, usingStyle: .found) }
        root?.uncover(match.block)
        decorate(foundTextRange: match, document: nil, usingStyle: .highlighted)
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument: AnyHashable??) {
        guard let match = range as? Match else { return }
        root?.uncover(match.block)
        guard let root, let text = editor?.text(holding: match.block), let words = text.range(of: match) else { return }
        root.layoutIfNeeded()
        guard let start = text.position(from: text.beginningOfDocument, offset: words.location) else { return }
        let caret = text.caretRect(for: start)
        if caret.minY.isFinite { root.scrollRectToVisible(text.convert(caret, to: root).insetBy(dx: 0, dy: -60), animated: false) }
    }

    func begin() {
        (current, order) = (nil, nil)
        wasWriting = editor?.text.isFirstResponder == true
    }

    /// The find bar has gone. The caret goes to the words it was at.
    func finish() {
        again?.cancel()
        clearAllDecoratedFoundText()
        defer { (current, last) = (nil, nil) }
        guard let match = current, let root, root.block(match.block) != nil else { return }
        root.place(.init(.init(block: match.block, offset: match.range.location), .init(block: match.block, offset: NSMaxRange(match.range))), focus: wasWriting)
    }

    // MARK: Replacing

    var supportsTextReplacement: Bool { true }

    func shouldReplace(foundTextRange: UITextRange, document: AnyHashable??, withText: String) -> Bool { true }

    func replace(foundTextRange: UITextRange, document: AnyHashable??, withText text: String) {
        guard let match = foundTextRange as? Match, let editor else { return }
        // It goes on from the end of the new words, which may have the old ones in them.
        current = Match(match.block, NSRange(location: match.range.location + (text as NSString).length, length: 0))
        editor.change(match.block, name: "Replace") { $0.text = Self.replacing([match.range], in: $0.text, with: text) }
    }

    /// All at once, as one step to undo.
    func replaceAll(queryString: String, options: UITextSearchOptions, withText text: String) {
        replaceAll(matches(queryString, options.stringCompareOptions, options.wordMatchMethod), with: text)
    }

    func replaceAll(_ matches: [Match], with text: String) {
        let ranges = Dictionary(grouping: matches, by: \.block).mapValues { $0.map(\.range) }
        root?.rearrange("Replace All") { blocks in
            for index in blocks.indices {
                if let ranges = ranges[blocks[index].id] { blocks[index].text = Self.replacing(ranges, in: blocks[index].text, with: text) }
                for block in blocks[index].contents { if let ranges = ranges[block.id] { blocks[index].change(block.id) { $0.text = Self.replacing(ranges, in: $0.text, with: text) } } }
            }
        }
    }

    /// New words look like those they take the place of.
    private static func replacing(_ ranges: [NSRange], in words: RichText, with text: String) -> RichText {
        let result = ranges.sorted { $0.location > $1.location }.reduce(words) { words, range in
            let range = range.location..<NSMaxRange(range), old = words.slice(range).runs.first
            return words.replacing(range, with: RichText(text.isEmpty ? [] : [.init(text, old?.styles ?? [], link: old?.link)]))
        }
        // What's left of a formula that was cut into is only words.
        return RichText(result.runs.map { $0.styles.contains(.equation) && $0.equations == nil ? .init($0.text, $0.styles.subtracting([.equation]), link: $0.link) : $0 })
    }

    /// The words may not be where they were, so the find bar looks again once there's been a moment without a change.
    func changed() {
        order = nil
        guard let last, let find = root?.findInteraction, find.activeFindSession != nil else { return }
        clearAllDecoratedFoundText()
        again?.cancel()
        again = Task { [weak self, weak find] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, self != nil, let find, let session = find.activeFindSession else { return }
            session.invalidateFoundResults()
            session.performSearch(query: last.query, options: last.options)
            find.updateResultCount()
        }
    }
}

extension BlockTextView {
    fileprivate func range(of match: DocumentSearch.Match) -> NSRange? {
        range(of: match.block).flatMap { NSMaxRange(match.range) < $0.length ? NSRange(location: $0.location + match.range.location, length: match.range.length) : nil }
    }

    /// Unfolds what a block is under, opens its tab, and sees that there's a text view showing it.
    func uncover(_ id: UUID) {
        let outer = range(of: id) == nil ? container(of: id) : nil
        if foldedAway.contains(outer ?? id) { unfold(over: outer ?? id) }
        layoutIfNeeded()
        guard let outer else { return }
        bringForward(id)
        showParts(of: outer)
        guard let text = editor?.text(holding: id) else { return }
        if text.foldedAway.contains(id) { text.unfold(over: id) }
    }

    // MARK: The system's find bar

    override func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        guard !isPart else { return super.findInteraction(interaction, sessionFor: view) }
        // Before the find bar takes the keyboard.
        search.begin()
        return UITextSearchingFindSession(searchableObject: search)
    }

    override func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        // It needn't have one.
        if UITextView.instancesRespond(to: #selector(UIFindInteractionDelegate.findInteraction(_:didEnd:))) { super.findInteraction(interaction, didEnd: session) }
        search.finish()
    }
}
#endif
