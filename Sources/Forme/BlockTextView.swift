#if canImport(UIKit)
import FormeModel
import UIKit

/// The whole document in one text view, so typing, selecting, dictating and correcting are the system's own, across blocks
/// too.
///
/// Typing within a block is left to the system. Anything that adds, removes or changes blocks goes through `edit`, which
/// rewrites whole paragraphs as one undo step.
final class BlockTextView: UITextView, UIScribbleInteractionDelegate {
    /// A place in the document that still means something after blocks have moved.
    struct Place: Equatable {
        var block: UUID
        var offset: Int
    }

    struct Selection: Equatable {
        var start: Place
        var end: Place

        init(_ start: Place, _ end: Place? = nil) {
            self.start = start
            self.end = end ?? start
        }

        init(_ block: UUID, _ offset: Int) { self.init(Place(block: block, offset: offset)) }
    }

    /// Weak, because the view can stay on screen a moment longer than the document is open.
    private(set) weak var editor: BlockEditor?
    private(set) var format: BlockText
    var theme: BlockTheme { format.theme }

    /// The container this is a part of, or nil for the main text. See `PartsView`.
    private(set) weak var container: PartsView?
    let isPart: Bool
    /// The document has one history, whichever text was changed.
    var history: History { isPart ? root.ownHistory : ownHistory }
    private let ownHistory = History()
    /// The main text.
    var root: BlockTextView { isPart ? editor?.view ?? self : self }
    /// Where the caret was before what's being typed in a part, until that's been passed up.
    private var beforeTyping: Selection?
    private var isLoading = false
    /// The last change may have left paragraphs that don't know what they are.
    private var needsRepair = false
    /// Styles chosen for the next words typed, until the caret goes elsewhere.
    private var chosen: (location: Int, styles: Set<TextStyle>)?
    var embedViews: [UUID: (view: UIView, block: Block)] = [:]
    var checkboxes: [UUID: UIButton] = [:]
    let hint = UILabel()
    private var laidOutWidth: CGFloat = 0
    /// What to keep where it is if the width changes.
    private var mark: Mark?
    /// How far down the page was, for when that's no line.
    private var scrolled: CGFloat = 0
    private var lastHeight: CGFloat = 0
    private var topInset: CGFloat = 0
    /// The menu that narrows with what's typed at the caret, while there is one.
    var picking: (start: Int, menu: PickMenu)?
    var slash: (start: Int, menu: SlashMenu)? { picking.flatMap { picking in (picking.menu as? SlashMenu).map { (picking.start, $0) } } }
    /// Where a slash or the like is about to be typed that should open one.
    var triggerTyped: (start: Int, trigger: String)?
    var host: BlockEditorHost? {
        get { root.ownHost }
        set { ownHost = newValue }
    }
    private weak var ownHost: BlockEditorHost?
    /// The blocks on screen as of the last layout, for the host.
    private(set) var onScreen: [(info: BlockInfo, fragment: BlockFragment, location: Int)] = []
    /// What has the caret instead of the text, such as a cell of a table.
    var field: (any BlockField)? {
        get { root.ownField }
        set { root.ownField = newValue }
    }
    private weak var ownField: (any BlockField)? { didSet { if let ownField { ownLastField = ownField } } }
    /// What last had it, for coming back to from a sheet or a menu.
    var lastField: (any BlockField)? { root.ownLastField }
    private weak var ownLastField: (any BlockField)?
    var folded: Set<UUID> {
        get { root.ownFolded }
        set { root.ownFolded = newValue }
    }
    private var ownFolded: Set<UUID> = [] { didSet { if ownFolded != oldValue { foldedChanged(ownFolded.symmetricDifference(oldValue)) } } }
    /// Something may be a different height, or be new.
    var isUnmeasured = true
    /// The blocks in folded sections.
    var foldedAway: Set<UUID> = []
    var isOpening = false
    /// What the system's find bar looks through. The main text's is the only one used.
    private(set) lazy var search = DocumentSearch(self)
    /// A change may have made the outline wrong.
    var outlineIsStale = true
    private var folds: [UUID: UIButton] = [:]
    /// While a formula is being written.
    var equationEditor: EquationEditor?
    /// What was selected before, which says which way a selection is going.
    private var lastSelected = NSRange()
    /// Under a link that's just been pasted.
    weak var offer: BookmarkOffer?
    /// The cover and icon.
    private(set) lazy var header = PageHeader(self)
    /// The buttons over callouts' icons.
    var icons: [UUID: UIButton] = [:]
    /// The triangles beside toggles, and the hints under empty ones.
    var toggles: [UUID: UIButton] = [:]
    var hollows: [UUID: UIButton] = [:]
    /// A change may have emptied a toggle, or put something in one.
    var hollowsAreStale = true
    var codeBars: [UUID: CodeBar] = [:]
    let painter = CodePainter()
    /// The code block just made with backticks, whose first line can still be the name of its language.
    var fenced: UUID?

    /// A part's own text system, which nothing else holds on to.
    private let partWords: NSTextContentStorage?

    init(_ editor: BlockEditor, in container: PartsView? = nil) {
        self.editor = editor
        self.container = container
        isPart = container != nil
        format = editor.format
        // The main text's scrolls, which gives it all the room there is anyway.
        let words = container == nil ? nil : NSTextContentStorage(), manager = NSTextLayoutManager()
        if let words {
            words.addTextLayoutManager(manager)
            words.primaryTextLayoutManager = manager
            manager.textContainer = EndlessContainer(size: .zero)
            manager.textContainer?.widthTracksTextView = true
        }
        partWords = words
        super.init(frame: .zero, textContainer: words == nil ? nil : manager.textContainer)
        delegate = self
        ownHistory.restore = { [weak self] changes, selection, inner in self?.restore(changes, selection, inner) }
        ownHistory.onReplace = { [weak self] in self?.replaced($0, $1, with: $2) }
        textStorage.delegate = self
        textLayoutManager?.delegate = self
        (textLayoutManager?.textContentManager as? NSTextContentStorage)?.delegate = self
        backgroundColor = theme.background
        tintColor = theme.accent
        font = theme.font(.paragraph)
        textContainer.lineFragmentPadding = 0
        alwaysBounceVertical = true
        contentInsetAdjustmentBehavior = .never // the host sees to it
        #if targetEnvironment(macCatalyst)
        // It would be a band with a line under it, across the top of the page.
        if #available(iOS 26, *) { topEdgeEffect.isHidden = true }
        #endif
        keyboardDismissMode = .interactive
        isFindInteractionEnabled = true
        // The format bar has these.
        inputAssistantItem.trailingBarButtonGroups = []
        allowsEditingTextAttributes = false
        accessibilityIdentifier = "document"
        // Dragging words about would carry paragraph ends with it. Pictures and text from elsewhere are taken in below.
        textDragInteraction?.isEnabled = false
        if let drop = textDropInteraction { removeInteraction(drop) }
        addInteraction(UIDropInteraction(delegate: self))
        addInteraction(UIScribbleInteraction(delegate: self))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
        linkTap = tap
        let edit = UITapGestureRecognizer(target: self, action: #selector(equationTapped))
        edit.delegate = self
        addGestureRecognizer(edit)
        equationTap = edit
        hint.isUserInteractionEnabled = false
        hint.isAccessibilityElement = false
        addSubview(hint)
        if !isPart {
            // Tables, equations and what's in columns are made again with it.
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: BlockTextView, _) in view.restyle(view.format) }
        }
        guard isPart else {
            addSubview(header)
            return
        }
        // As tall as what's in it. The main text does the scrolling, and finding.
        isScrollEnabled = false
        alwaysBounceVertical = false
        keyboardDismissMode = .none
        isFindInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
        textContainerInset = .zero
        accessibilityIdentifier = "part"
    }

    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set { super.contentOffset = isPart ? .zero : newValue }
    }

    /// While the page is being changed the system thinks it's shorter, and would scroll it up to its end.
    override var contentSize: CGSize {
        get { super.contentSize }
        set { super.contentSize = !isPart && isUnmeasured && super.contentSize.width == newValue.width ? super.contentSize : newValue }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    private(set) weak var linkTap: UITapGestureRecognizer?
    private(set) weak var equationTap: UITapGestureRecognizer?

    override var undoManager: UndoManager? { history }

    // MARK: Reading

    var string: NSString { textStorage.string as NSString }
    /// Containers have theirs in `contents`.
    var blocks: [Block] { BlockText.blocks(in: textStorage) }

    func eachBlock(_ body: (BlockInfo) -> Void) {
        BlockText.eachBlock(in: textStorage) { info, _ in
            body(info)
            for block in info.contents { body(BlockInfo(block)) }
        }
    }

    func block(_ id: UUID) -> Block? {
        var inner: Block?
        let found = BlockText.first(in: textStorage) { info, _ in
            if info.id == id { return true }
            inner = info.contents.first { $0.id == id }
            return inner != nil
        }
        return inner ?? found.flatMap { BlockText.blocks(in: textStorage.attributedSubstring(from: $0.range)).first }
    }

    func paragraph(at location: Int) -> NSRange {
        string.length == 0 ? NSRange() : string.paragraphRange(for: NSRange(location: min(max(location, 0), string.length - 1), length: 0))
    }

    func info(at location: Int) -> BlockInfo {
        guard textStorage.length > 0 else { return BlockInfo(Block()) }
        return textStorage.attribute(.block, at: NSMaxRange(paragraph(at: location)) - 1, effectiveRange: nil) as? BlockInfo ?? BlockInfo(Block())
    }

    /// The last newline says what the last block is, so it can't be selected or replaced.
    func editable(_ range: NSRange) -> NSRange {
        let end = max(string.length - 1, 0), start = min(range.location, end)
        return NSRange(location: start, length: min(NSMaxRange(range), end) - start)
    }

    /// The whole paragraphs a range touches. A selection that ends right at the start of a block doesn't take that one in.
    func paragraphs(touching range: NSRange) -> NSRange {
        let first = paragraph(at: range.location)
        guard range.length > 0 else { return first }
        return NSUnionRange(first, paragraph(at: NSMaxRange(range) - 1))
    }

    func place(at location: Int) -> Place {
        let range = paragraph(at: location)
        return Place(block: info(at: location).id, offset: max(location - range.location, 0))
    }

    func location(of place: Place) -> Int? {
        BlockText.first(in: textStorage) { info, _ in info.id == place.block }.map { $0.range.location + min(place.offset, $0.range.length - 1) }
    }

    var selection: Selection {
        let range = editable(selectedRange)
        return Selection(place(at: range.location), place(at: NSMaxRange(range)))
    }

    func range(of block: UUID) -> NSRange? { location(of: Place(block: block, offset: 0)).map(paragraph) }

    // MARK: Showing

    func load(_ blocks: [Block]) {
        isLoading = true
        let blocks = fitting(blocks), text = format.attributed(blocks.isEmpty ? [Block()] : blocks)
        BlockText.renumber(text)
        history.pause { textStorage.setAttributedString(text) }
        isLoading = false
        isUnmeasured = true
        if !isPart { history.removeAllActions() }
        selectedRange = NSRange(location: 0, length: 0)
        updateHidden()
        updateOutline()
        refresh()
    }

    /// Changes to other contents, touching only the blocks that differ, so the page stays where it is.
    func show(_ new: [Block], keepsHistory: Bool = false) {
        closeSlash()
        let old = blocks, new = new.isEmpty ? [Block()] : fitting(new)
        func same(_ a: Block, _ b: Block) -> Bool { !keepsHistory && a.id == b.id && a.hasSameContent(as: b) }
        let head = zip(old, new).prefix { same($0, $1) }.count
        let tail = zip(old.dropFirst(head).reversed(), new.dropFirst(head).reversed()).prefix { same($0, $1) }.count
        var ranges: [NSRange] = []
        BlockText.eachBlock(in: textStorage) { ranges.append($1) }
        let start = head < ranges.count ? ranges[head].location : string.length
        let end = tail > 0 ? ranges[ranges.count - tail].location : string.length
        let selection = selection
        isLoading = true
        history.pause {
            textStorage.beginEditing()
            textStorage.replaceCharacters(in: NSRange(location: start, length: end - start), with: format.attributed(Array(new[head..<(new.count - tail)])))
            BlockText.renumber(textStorage)
            textStorage.endEditing()
        }
        isLoading = false
        isUnmeasured = true
        select(selection)
        // Steps from before refer to positions that have moved. When only sizes changed, they haven't.
        if !keepsHistory, !isPart { history.removeAllActions() }
        passDown(new)
        updateHidden()
        updateOutline()
        showCaret()
        refresh()
        if !isPart { search.changed() }
    }

    /// Shows the same blocks in another theme.
    func restyle(_ format: BlockText) {
        let inner = innerSelection, wasInside = inner != nil && editor?.text.isFirstResponder == true
        defer { if let inner { place(inner, focus: wasInside) } }
        let top = topBlock, cell = (field as? TableCell).flatMap { cell in cell.table.map { (table: $0.block.id, row: cell.row, column: cell.column, selected: cell.selectedRange) } }
        self.format = format
        PartHeights.forget()
        backgroundColor = theme.background
        tintColor = theme.accent
        // They were made to match the old one.
        for entry in embedViews.values { entry.view.removeFromSuperview() }
        embedViews = [:]
        laidOutWidth = 0
        fitColumn()
        show(blocks, keepsHistory: true)
        // Measured whole and at once. If the part on screen goes first, the rest is a guess that TextKit doesn't correct, and
        // the page then jumps and has gaps in it.
        if let manager = textLayoutManager { manager.ensureLayout(for: manager.documentRange) }
        host?.restyle()
        if let top, let range = range(of: top.id) { scroll(to: range, below: top.distance) }
        guard let cell else { return }
        // The cell being written in went with its table.
        layoutIfNeeded()
        if let outer = container(of: cell.table) { embedViews[outer]?.view.layoutIfNeeded() }
        guard let holder = editor?.text(holding: cell.table) else { return }
        holder.layoutIfNeeded()
        guard let table = holder.embedViews[cell.table]?.view as? TableBlockView, table.focus(cell.row, cell.column) else { return }
        table.cells[cell.row][cell.column].selectedRange = cell.selected
    }

    func select(_ selection: Selection) {
        guard let start = location(of: selection.start) else { return selectedRange = editable(selectedRange) }
        let end = location(of: selection.end) ?? start
        selectedRange = NSRange(location: min(start, end), length: abs(end - start))
    }

    // MARK: Changing blocks

    /// Rewrites the blocks a range touches as one undoable step. Every change to the structure of a document comes through
    /// here.
    func edit(_ range: NSRange, name: String? = nil, _ change: (inout [Block]) -> Selection?) {
        let range = paragraphs(touching: range)
        var blocks = BlockText.blocks(in: textStorage.attributedSubstring(from: range))
        let before = selection
        let selection = change(&blocks) ?? before
        blocks = fitting(blocks)
        if blocks.isEmpty, range.length == string.length { blocks = [Block()] }
        let places = isPart ? [] : syncedPlaces
        chosen = nil
        history.group(name) {
            rewrite {
                textStorage.replaceCharacters(in: range, with: format.attributed(blocks))
                BlockText.renumber(textStorage)
            }
            select(selection)
            passDown(blocks)
            passUp()
            shareSynced(since: places)
        }
        changed()
        showSelection()
    }

    /// Changes one block for its view, leaving the caret and the page where they are.
    func change(_ id: UUID, name: String?, joining: String?, _ change: (inout Block) -> Void) {
        guard let range = range(of: id) else {
            // It's in a container, and changes by way of that.
            guard !isPart, let outer = container(of: id) else { return }
            return self.change(outer, name: name, joining: joining.map { "\(id) \($0)" }) { $0.change(id, change) }
        }
        let before = BlockText.blocks(in: textStorage.attributedSubstring(from: range))[0]
        var block = before
        change(&block)
        block.id = id
        guard !block.hasSameContent(as: before) else { return }
        let selection = selection, selected = selectedRange
        let movesNumbers = block.kind != before.kind || block.indent != before.indent || block.background != before.background
        history.group(name, key: joining.map { "\(id) \($0)" }) {
            let places = block.kind == .synced ? syncedPlaces : []
            let isSameLength = replace(range, with: block, movesNumbers: movesNumbers)
            // This can come with every movement of a pen, so nothing is looked for that hasn't moved.
            if !isSameLength { select(selection) } else if selectedRange != selected { selectedRange = selected }
            passDown([block])
            passUp()
            if block.kind == .synced { shareSynced(since: places) }
        }
        changed()
    }

    /// Puts a block in the place of one that's there.
    /// - Returns: Whether everything after it is still where it was.
    @discardableResult
    func replace(_ range: NSRange, with block: Block, movesNumbers: Bool = false) -> Bool {
        let new = format.attributed([block]), isSameLength = new.length == range.length
        rewrite {
            if !movesNumbers, let number = textStorage.attribute(.number, at: range.location, effectiveRange: nil) { new.addAttribute(.number, value: number, range: NSRange(location: 0, length: new.length)) }
            if !movesNumbers, let joins = textStorage.attribute(.joins, at: range.location, effectiveRange: nil) { new.addAttribute(.joins, value: joins, range: NSRange(location: 0, length: new.length)) }
            textStorage.replaceCharacters(in: range, with: new)
            if movesNumbers { BlockText.renumber(textStorage) }
        }
        return isSameLength
    }

    /// What's in a container was changed by something else than an edit here.
    func contentsChanged() {
        updateOutline()
        refresh()
        search.changed()
        editor?.showedSynced()
    }

    /// Changes the storage directly, telling the keyboard so its suggestions keep up.
    func rewrite(_ body: () -> Void) {
        inputDelegate?.textWillChange(self)
        isLoading = true
        isUnmeasured = true
        textStorage.beginEditing()
        body()
        textStorage.endEditing()
        isLoading = false
        isUnmeasured = true
        inputDelegate?.textDidChange(self)
    }

    private func restore(_ changes: [(range: NSRange, text: NSAttributedString)], _ selection: NSRange, _ inner: Selection?) {
        let wasWriting = isFirstResponder || editor?.text.isFirstResponder == true
        editor?.text.closeSlash()
        closeSlash()
        chosen = nil
        let tabs = tabs, places = syncedPlaces
        rewrite {
            for (range, text) in changes {
                textStorage.replaceCharacters(in: range, with: text)
                // The text size may have changed since.
                format.style(textStorage, in: NSRange(location: range.location, length: text.length))
            }
        }
        selectedRange = editable(selection)
        for (_, text) in changes { passDown(BlockText.blocks(in: text)) }
        // A synced block that comes back shows what it says now. Then the steps before and after are about other words.
        if shareSynced(since: places) { history.removeAllActions() }
        changed()
        showChanged(since: tabs)
        guard field == nil else { return }
        if let inner { place(inner, focus: wasWriting) } else {
            // Taken back before its container goes, or the keyboard would go with it.
            if wasWriting, !isFirstResponder { _ = becomeFirstResponder() } else { editor?.lastText = self }
            history.moved(inner: nil)
            scrollRangeToVisible(selectedRange)
        }
    }

    private func changed() {
        if isPart {
            passUp(typing: beforeTyping)
            beforeTyping = nil
            if editor?.text === self { history.settle(inner: selection) }
        } else {
            history.settle(selectedRange)
        }
        updateHidden(afterEditing: true)
        updateOutline()
        showCaret()
        refresh()
        guard !isPart else { return }
        search.changed()
        editor?.changed()
    }

    /// Catches up with a change to the words or the selection.
    func refresh() {
        updateTypingAttributes()
        updateState()
        setNeedsLayout()
    }

    // MARK: Typing attributes

    /// The styles the next words typed will have.
    var stylesAtCaret: (styles: Set<TextStyle>, link: String?) {
        let range = editable(selectedRange)
        if range.length == 0, let chosen, chosen.location == range.location { return (chosen.styles, nil) }
        let paragraph = paragraph(at: range.location)
        guard textStorage.length > 0, range.length > 0 || range.location > paragraph.location else { return ([], nil) }
        let attributes = textStorage.attributes(at: range.length > 0 ? range.location : range.location - 1, effectiveRange: nil)
        let link = attributes[.target] as? String
        // Typing inside a link carries it on. Typing after one doesn't.
        let goesOn = link != nil && textStorage.attribute(.target, at: range.location, effectiveRange: nil) as? String == link
        // What's typed beside a formula isn't part of it, nor beside a date.
        return ((attributes[.styles] as? Set<TextStyle> ?? []).subtracting([.equation]).withoutDate, goesOn ? link : nil)
    }

    func choose(_ styles: Set<TextStyle>) {
        chosen = (selectedRange.location, styles)
        updateTypingAttributes()
        updateState()
    }

    private func updateTypingAttributes() {
        guard markedTextRange == nil, textStorage.length > 0 else { return }
        if let chosen, chosen.location != selectedRange.location || selectedRange.length > 0 { self.chosen = nil }
        let info = info(at: selectedRange.location), (styles, link) = stylesAtCaret
        var attributes = BlockText.look(info.kind, styles, link: link != nil, isDone: info.props["done"]?.bool == true, color: info.color, theme)
        attributes[.block] = info
        attributes[.paragraphStyle] = theme.paragraphStyle(info)
        if !styles.isEmpty { attributes[.styles] = styles }
        if let link { attributes[.target] = link }
        typingAttributes = attributes
    }

    /// Return and Markdown are dealt with here and not in `shouldChangeTextIn`. Refusing a key there leaves the keyboard
    /// thinking the line never ended, and it goes on to correct words that aren't what it thinks they are.
    override func insertText(_ text: String) {
        takeFocus()
        var goesAhead = true
        loosenDates(cutBy: editable(selectedRange))
        // Return over a selection deletes it first, and both are one step.
        if selectedRange.length > 0, text == "\n" {
            history.group { goesAhead = shouldType(text, in: editable(selectedRange)) }
        } else {
            goesAhead = shouldType(text, in: editable(selectedRange))
        }
        guard goesAhead else { return }
        // A tap that moves the caret makes the system forget these.
        if typingAttributes[.block] == nil { updateTypingAttributes() }
        super.insertText(text)
    }

    func updateState() {
        // The system gives up the keyboard while this is being made, before the editor has it.
        if let editor, editor.view != nil, editor.text !== self { return editor.text.updateState() }
        let range = editable(selectedRange)
        var state = BlockEditor.State()
        var kinds: Set<BlockKind> = [], indents: [Int] = [], colors: Set<BlockColor?> = [], backgrounds: Set<BlockColor?> = []
        let touched = paragraphs(touching: range)
        BlockText.eachBlock(in: textStorage.attributedSubstring(from: touched)) { info, _ in
            kinds.insert(info.kind)
            indents.append(info.indent)
            backgrounds.insert(info.background)
            if info.kind.takesColor { colors.insert(info.color) }
        }
        if colors.count == 1 { state.blockColor = colors.first ?? nil }
        if backgrounds.count == 1 { state.blockBackground = backgrounds.first ?? nil }
        state.kind = kinds.count == 1 ? kinds.first : nil
        if range.length == 0 {
            (state.styles, _) = stylesAtCaret
            (state.color, state.background) = (state.styles.color, state.styles.background)
        } else {
            let runs = selectedRuns
            if !runs.isEmpty {
                state.styles = Set(TextStyle.all.filter { style in runs.allSatisfy { $0.styles.contains(style) } })
                state.isLink = runs.allSatisfy { $0.link != nil }
                let colors = Set(runs.map(\.styles.color)), backgrounds = Set(runs.map(\.styles.background))
                if colors.count == 1 { state.color = colors.first ?? nil }
                if backgrounds.count == 1 { state.background = backgrounds.first ?? nil }
            }
        }
        state.isEditing = isFirstResponder
        state.canUndo = history.canUndo
        state.canRedo = history.canRedo
        state.canIndent = indents.contains { $0 < Block.maxIndent }
        state.canOutdent = indents.contains { $0 > 0 }
        if let field {
            (state.styles, state.isLink, state.isInTable, state.isEditing) = (field.styles, field.isLink, field is TableCell, true)
            (state.canIndent, state.canOutdent) = (false, false)
            state.table = (field as? TableCell)?.situation
            (state.color, state.background) = (field.color, field.background)
        }
        if let editor, state != editor.state { editor.state = state }
        editor?.revision += 1
    }

    private var selectedRuns: [RichText.Run] { BlockText.blocks(in: textStorage.attributedSubstring(from: editable(selectedRange))).filter(\.kind.isText).flatMap(\.text.runs) }

    /// Whether all the words selected are a certain way.
    func selectionHas(_ test: (RichText.Run) -> Bool) -> Bool {
        let runs = selectedRuns
        return !runs.isEmpty && runs.allSatisfy(test)
    }

    // MARK: Layout

    override func layoutSubviews() {
        let isResized = laidOutWidth > 0 && bounds.width != laidOutWidth
        fitColumn()
        super.layoutSubviews()
        measure()
        if !isPart {
            if isResized { hold() }
            (mark, scrolled) = (marked(), contentOffset.y + adjustedContentInset.top)
            header.place()
        }
        layoutExtras()
        // The keyboard came up: keep the caret in sight.
        if bounds.height < lastHeight, !isPart, let text = editor?.text, text.isFirstResponder { DispatchQueue.main.async { text.showSelection() } }
        lastHeight = bounds.height
    }

    /// A line of the page, and how far down the window it is.
    struct Mark {
        var character: Int
        /// How far down the line, from 0 to 1. A picture or a table is one line.
        var part: CGFloat
        var y: CGFloat
    }

    /// The caret's line if it's in sight, or the first one that's whole. Nil when the page's cover or icon is still in view above it.
    private func marked() -> Mark? {
        guard let manager = textLayoutManager, bounds.height > 0 else { return nil }
        let first = contentOffset.y + adjustedContentInset.top, last = contentOffset.y + bounds.height - adjustedContentInset.bottom
        guard first > textContainerInset.top else { return nil }
        let caret = isFirstResponder ? selectedTextRange.map { spot(of: $0.end).midY }.flatMap { $0 > first && $0 < last ? $0 : nil } : nil
        let y = (caret ?? first) - textContainerInset.top
        guard let start = manager.textLayoutFragment(for: CGPoint(x: textContainer.size.width / 2, y: y)) else { return nil }
        var mark: Mark?
        manager.enumerateTextLayoutFragments(from: start.rangeInElement.location, options: []) { fragment in
            for line in fragment.textLineFragments {
                let top = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY, height = max(line.typographicBounds.height, 1)
                // Waiting for a whole picture or table could mean waiting for the end of the page.
                guard top > y - 1 || top + height > y && (caret != nil || height > 60) else { continue }
                let part = min(max((y - top) / height, 0), 1), from = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
                mark = Mark(character: from + line.characterRange.location, part: part, y: top + height * part + self.textContainerInset.top - self.contentOffset.y)
                return false
            }
            return true
        }
        return mark
    }

    /// Scrolls to put a line back where it was. The words wrap differently in another width, so what was being read would be
    /// somewhere else entirely, and the system moves the page as well.
    private func hold() {
        let top = -adjustedContentInset.top, lowest = max(contentSize.height + adjustedContentInset.bottom - bounds.height, top)
        let y = mark.flatMap(height).map { $0 - (mark?.y ?? 0) } ?? top + scrolled
        setContentOffset(CGPoint(x: contentOffset.x, y: min(max(y, top), lowest)), animated: false)
    }

    /// How far down the page a line is now.
    private func height(of mark: Mark) -> CGFloat? {
        guard let manager = textLayoutManager, let place = manager.location(manager.documentRange.location, offsetBy: min(mark.character, max(string.length - 1, 0))),
              let fragment = manager.textLayoutFragment(for: place), let last = fragment.textLineFragments.last else { return nil }
        let character = manager.offset(from: fragment.rangeInElement.location, to: place)
        let line = fragment.textLineFragments.first { NSMaxRange($0.characterRange) > character } ?? last
        return textContainerInset.top + fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + line.typographicBounds.height * mark.part
    }

    /// Finds out how tall the page is. For what it hasn't laid out the text system goes by the number of letters, and an embed
    /// has one letter however tall it is. It doesn't correct that guess either: a page can be cut off where it can't be
    /// scrolled to, or jump while something is written near its end. Once it's been done, doing it again takes next to no time.
    func measure() {
        guard !isPart, bounds.width > 0, let manager = textLayoutManager else { return }
        if isUnmeasured {
            isUnmeasured = false
            manager.ensureLayout(for: manager.documentRange)
        }
        // The system can go on using its guess after that, such as when the window's width has changed.
        let height = (manager.usageBoundsForTextContainer.maxY + textContainerInset.top + textContainerInset.bottom).rounded(.up)
        if abs(contentSize.height - height) > 1 { contentSize.height = height }
    }

    /// The system's own does nothing if the words are somewhere it hasn't been yet.
    override func scrollRangeToVisible(_ range: NSRange) {
        guard !isPart else { return super.scrollRangeToVisible(range) }
        guard bounds.height > 0 else { return }
        layoutIfNeeded()
        measure()
        func caret(_ location: Int) -> CGRect? {
            let rect = position(from: beginningOfDocument, offset: min(max(location, 0), string.length)).map(spot)
            return rect.flatMap { $0.minY.isFinite && $0.height.isFinite ? $0 : nil }
        }
        guard let end = caret(NSMaxRange(range)) else { return }
        // All of it if there's room, or else where it ends.
        let whole = caret(range.location).map(end.union) ?? end, room = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        show((whole.height < room - 40 ? whole : end).insetBy(dx: 0, dy: -12))
    }

    /// Where the caret goes, whether or not it's drawn.
    func spot(of position: UITextPosition) -> CGRect { super.caretRect(for: position) }

    /// What the system draws the caret by. A chosen picture has a frame round it, and a caret as tall as it is would only get in the way.
    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = spot(of: position)
        if string.length > 0, info(at: min(offset(from: beginningOfDocument, to: position), string.length - 1)).kind == .image { rect = CGRect(x: -1000, y: rect.minY, width: 0, height: 0) }
        return rect
    }

    /// Scrolls no further than it takes to see something. The system's way of doing it is ignored at times while writing.
    func show(_ rect: CGRect) {
        guard bounds.height > 0, rect.minY.isFinite, rect.height.isFinite else { return }
        let top = -adjustedContentInset.top, lowest = max(contentSize.height + adjustedContentInset.bottom - bounds.height, top)
        let first = contentOffset.y + adjustedContentInset.top, last = contentOffset.y + bounds.height - adjustedContentInset.bottom
        var y = contentOffset.y
        if rect.maxY > last { y += rect.maxY - last }
        if rect.minY < first + y - contentOffset.y { y = rect.minY + top }
        y = min(max(y, top), lowest)
        if abs(y - contentOffset.y) > 0.5 { setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false) }
    }

    /// Room on the left for the handle that moves a block.
    private static func margins(_ width: CGFloat) -> (left: CGFloat, right: CGFloat) { width < 600 ? (34, 20) : (56, 56) }

    /// How wide the lines are in a window of a width.
    func columnWidth(in width: CGFloat) -> CGFloat {
        let (left, right) = Self.margins(width)
        return max(min(width - left - right, theme.columnWidth), 0)
    }

    /// Sets how wide the lines are.
    func fitColumn(afresh: Bool = false) {
        if afresh || bounds.width != laidOutWidth, bounds.width > 0, !isPart {
            laidOutWidth = bounds.width
            isUnmeasured = true
            let (left, right) = Self.margins(bounds.width), spare = (bounds.width - left - right - columnWidth(in: bounds.width)) / 2
            textContainerInset = UIEdgeInsets(top: header.measure(bounds.width).words, left: left + spare, bottom: 28, right: right + spare)
        }
        // The room code has above it for its buttons isn't given to the very first paragraph.
        let top = (isPart ? 0 : header.layout.words) + (string.length > 0 && info(at: 0).kind == .code ? theme.codeHeader : 0)
        if textContainerInset.top != top { textContainerInset.top = top }
    }

    #if targetEnvironment(macCatalyst)
    /// A Mac's find bar goes at the top of this, where the floating bars would cover it.
    override var safeAreaInsets: UIEdgeInsets {
        var insets = super.safeAreaInsets
        if !isPart, let host { insets.top = max(insets.top, host.insets.top) }
        return insets
    }
    #endif

    /// Room for floating bars arrives after the text does. At the top, stay at the top.
    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        if contentOffset.y <= 1 - topInset { contentOffset.y = -adjustedContentInset.top }
        topInset = adjustedContentInset.top
    }

    /// The blocks on screen, with their fragments.
    func visibleBlocks() -> [(info: BlockInfo, fragment: BlockFragment, location: Int)] {
        guard let manager = textLayoutManager else { return [] }
        if isPart {
            // All of it, as nothing says when more of a part scrolls into sight.
            var result: [(BlockInfo, BlockFragment, Int)] = []
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let fragment = fragment as? BlockFragment, let info = fragment.info {
                    result.append((info, fragment, manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)))
                }
                return true
            }
            return result
        }
        guard let viewport = manager.textViewportLayoutController.viewportRange else { return [] }
        let bottom = bounds.maxY - textContainerInset.top + 200
        var result: [(BlockInfo, BlockFragment, Int)] = [], start = viewport.location
        // After scrolling up, the system's range still begins where the page was.
        let above = CGPoint(x: textContainer.size.width / 2, y: max(bounds.minY - textContainerInset.top - 200, 0))
        if let first = manager.textLayoutFragment(for: above), first.state == .layoutAvailable, first.rangeInElement.location.compare(start) == .orderedAscending { start = first.rangeInElement.location }
        manager.enumerateTextLayoutFragments(from: start, options: []) { fragment in
            // One that isn't laid out yet has no place, so it can't say that it's too far down.
            if fragment.state != .layoutAvailable, fragment.rangeInElement.location.compare(viewport.endLocation) != .orderedAscending { return false }
            if let fragment = fragment as? BlockFragment, let info = fragment.info {
                result.append((info, fragment, manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)))
            }
            return fragment.layoutFragmentFrame.minY < bottom
        }
        return result
    }

    /// Around a block's words, in this view's coordinates.
    func frame(of fragment: BlockFragment) -> CGRect {
        let origin = fragment.layoutFragmentFrame.origin
        return fragment.textBounds.offsetBy(dx: origin.x + textContainerInset.left, dy: origin.y + textContainerInset.top)
    }

    /// Puts embeds, tick boxes and the hint over the places kept for them.
    private func layoutExtras() {
        guard let editor else { return }
        var embeds: Set<UUID> = [], boxes: Set<UUID> = [], headings: Set<UUID> = [], callouts: Set<UUID> = []
        let visible = visibleBlocks(), caret = editable(selectedRange), touched = [caret.location, NSMaxRange(caret)].map { self.info(at: $0).id }
        onScreen = visible
        // The text isn't always laid out yet the first time round, and nothing says when it is.
        if visible.isEmpty, bounds.height > 0, window != nil { DispatchQueue.main.async { [weak self] in self?.setNeedsLayout() } }
        for (info, fragment, location) in visible {
            if !info.kind.isText {
                embeds.insert(info.id)
                let embed = format.embed(info.kind), block = info.block(RichText())
                let view: UIView
                if let known = embedViews[info.id] {
                    view = known.view
                    if known.block != block { embed.update(view, block, editor: editor) }
                } else {
                    view = embed.makeView(block, editor: editor)
                    view.isUserInteractionEnabled = embed.isInteractive
                    addSubview(view)
                }
                embedViews[info.id] = (view, block)
                let width = textContainer.size.width - BlockTheme.inset(info.kind, indent: info.indent)
                view.frame = CGRect(x: textContainerInset.left + BlockTheme.inset(info.kind, indent: info.indent), y: frame(of: fragment).minY,
                                    width: width, height: format.height(of: block, width: width))
                view.isHidden = false
                (view as? ImageBlockView)?.isChosen = isFirstResponder && field == nil && touched.contains(info.id)
            } else if info.kind == .todo, let marker = fragment.markerRect() {
                boxes.insert(info.id)
                let button = checkboxes[info.id] ?? makeCheckbox(info.id)
                let origin = fragment.layoutFragmentFrame.origin
                button.frame = marker.offsetBy(dx: origin.x + textContainerInset.left, dy: origin.y + textContainerInset.top).insetBy(dx: -4, dy: -4)
                button.isSelected = info.props["done"]?.bool == true
                button.accessibilityLabel = button.isSelected ? "Done" : "Not done"
            } else if info.kind == .callout, let marker = fragment.markerRect() {
                callouts.insert(info.id)
                placeIcon(info, fragment, at: marker)
            } else if info.kind.isHeading, hasSection(info, at: location), let line = fragment.writtenLines.last?.typographicBounds {
                headings.insert(info.id)
                let button = folds[info.id] ?? makeFold(info.id), isFolded = folded.contains(info.id)
                let origin = fragment.layoutFragmentFrame.origin
                button.bounds.size = CGSize(width: 32, height: 32)
                button.center = CGPoint(x: min(origin.x + textContainerInset.left + line.maxX + 18, bounds.width - 16), y: origin.y + textContainerInset.top + line.midY)
                let label = isFolded ? "Unfold section" : "Fold section"
                if button.accessibilityLabel != label {
                    button.setImage(UIImage(systemName: isFolded ? "chevron.right" : "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)), for: .normal)
                    button.accessibilityLabel = label
                }
                button.tintColor = isFolded ? theme.accent : theme.faint
            }
        }
        for (id, entry) in embedViews where !embeds.contains(id) {
            // Kept while it might scroll back, unless the block has gone.
            entry.view.isHidden = true
            if (embedViews.count > 40 && !holdsCaret(entry.view)) || range(of: id) == nil {
                entry.view.removeFromSuperview()
                embedViews[id] = nil
            }
        }
        for (id, button) in checkboxes where !boxes.contains(id) {
            button.removeFromSuperview()
            checkboxes[id] = nil
        }
        for (id, button) in folds where !headings.contains(id) {
            button.removeFromSuperview()
            folds[id] = nil
        }
        removeIcons(except: callouts)
        layoutToggles(visible)
        layoutCode(visible)
        layoutHint()
        layoutOffer()
        host?.layoutOverlay()
    }

    private func makeCheckbox(_ id: UUID) -> UIButton {
        // The box itself is drawn with the text. This only takes the taps.
        let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.toggleDone(id) })
        button.accessibilityTraits = .button
        button.isPointerInteractionEnabled = true
        addSubview(button)
        checkboxes[id] = button
        return button
    }

    private func makeFold(_ id: UUID) -> UIButton {
        let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.toggleFold(id) })
        button.isPointerInteractionEnabled = true
        addSubview(button)
        folds[id] = button
        return button
    }

    /// Handwriting becomes typed words, except where an embed wants the Pencil for itself.
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool { embed(at: location) == nil }

    /// The embed under a point, if it deals with touches itself.
    func embed(at point: CGPoint) -> UIView? {
        if !isPart, header.takes(point) { return header }
        return embedViews.values.first { !$0.view.isHidden && $0.view.isUserInteractionEnabled && $0.view.frame.contains(point) && $0.view.point(inside: convert(point, to: $0.view), with: nil) }?.view
    }

    /// Puts the caret in an embed, such as a table.
    @discardableResult
    func focus(embed id: UUID) -> Bool {
        if !isPart, let text = editor?.text(holding: id), text !== self { return text.focus(embed: id) }
        layoutIfNeeded()
        guard let (view, block) = embedViews[id] else { return false }
        return format.embed(block.kind).focus(view)
    }

    /// From an embed back to the words above or below it.
    /// - Parameter x: Where the caret was across the page, to carry straight on up or down.
    func leave(_ id: UUID, up: Bool, x: CGFloat? = nil) {
        guard let range = range(of: id) else {
            if !isPart, let text = editor?.text(holding: id), text !== self { text.leave(id, up: up) }
            return
        }
        let next = up ? range.location - 1 : NSMaxRange(range)
        if next >= 0, next < string.length, case let info = info(at: next), info.kind.isContainer, let parts = embedViews[info.id]?.view as? PartsView {
            parts.focus(atEnd: up, nearest: x)
            return
        }
        _ = becomeFirstResponder()
        if next >= 0, next < string.length {
            selectedRange = NSRange(location: next, length: 0)
            let line = spot(of: selectedTextRange?.start ?? beginningOfDocument)
            if let x, let position = closestPosition(to: CGPoint(x: textContainerInset.left + x, y: line.midY)) {
                let index = offset(from: beginningOfDocument, to: position)
                if NSLocationInRange(index, paragraph(at: next)) { selectedRange = NSRange(location: index, length: 0) }
            }
        } else {
            edit(range) { blocks in
                let new = Block()
                blocks.insert(new, at: up ? 0 : 1)
                return Selection(new.id, 0)
            }
        }
        showSelection()
    }

    func delete(_ id: UUID) {
        if let range = range(of: id) { delete(blocks: range) } else if !isPart, let text = editor?.text(holding: id), text !== self { text.delete(id) }
    }

    private func layoutHint() {
        let range = paragraph(at: selectedRange.location), info = info(at: selectedRange.location)
        let isAlone = string.length <= 1
        let words: String? = switch info.kind {
        case .heading1, .heading2, .heading3, .heading4: BlockCommand.turnInto(info.kind).title
        case .paragraph where isPart: isFirstResponder ? "Press /" : "Empty"
        case .paragraph: isAlone ? "Write, or press / for blocks" : "Press / for blocks"
        case .todo: "To do"
        case .toggle: "Toggle"
        case .code: fenced == info.id ? "Language or code" : nil
        case .quote, .callout, .bullet, .numbered: nil
        default: nil
        }
        guard let words, range.length <= 1, selectedRange.length == 0, isFirstResponder || isAlone, picking == nil else { return hint.isHidden = true }
        let caret = spot(of: position(from: beginningOfDocument, offset: range.location) ?? beginningOfDocument)
        guard caret.minY.isFinite, caret.height.isFinite else { return hint.isHidden = true }
        hint.isHidden = false
        hint.text = words
        hint.font = theme.font(info.kind)
        hint.textColor = theme.faint
        hint.sizeToFit()
        hint.frame.origin = CGPoint(x: caret.minX + 1, y: caret.midY - hint.bounds.height / 2)
    }

    // MARK: Focus

    override var canBecomeFirstResponder: Bool { editor?.keepsFocusAway != true && super.canBecomeFirstResponder }

    override func becomeFirstResponder() -> Bool {
        defer { refresh() }
        root.header.cover.isMoving = false
        root.ownLastField = nil
        guard super.becomeFirstResponder() else { return false }
        takeFocus()
        container?.caretChanged()
        return true
    }

    /// Commands act here from now on.
    func takeFocus() {
        guard let editor, editor.text !== self else { return }
        editor.lastText = self
        if isPart {
            if let id = container?.block.id { root.select(.init(id, 1)) }
            history.moved(inner: selection)
        } else {
            history.moved(inner: nil)
        }
    }

    override func resignFirstResponder() -> Bool {
        closeSlash()
        defer {
            refresh()
            container?.caretChanged()
        }
        return super.resignFirstResponder()
    }
}

// MARK: - Text system

extension BlockTextView: NSTextLayoutManagerDelegate, NSTextStorageDelegate {
    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in element: NSTextElement) -> NSTextLayoutFragment {
        let fragment = BlockFragment(textElement: element, range: element.elementRange)
        fragment.theme = theme
        fragment.painter = painter
        fragment.isHidden = { [weak self] in self?.foldedAway.contains($0) == true }
        return fragment
    }

    func textStorage(_ storage: NSTextStorage, willProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int) {
        guard !isLoading, mask.contains(.editedCharacters) else { return }
        // Find and replace, Writing Tools and the like can put in paragraphs of their own.
        if (storage.string as NSString).substring(with: range).contains("\n") || delta < 0 { needsRepair = true }
        format.style(storage, in: range)
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int) {
        // The main text finds out from its history.
        if isPart { hollowsAreStale = true }
        if !isPart { history.record(storage, isComposing: markedTextRange != nil) } else if !isLoading, mask.contains(.editedCharacters), beforeTyping == nil { beforeTyping = history.inner ?? selection }
    }

    /// Deleting a whole word or line can join an image to the words beside it.
    private func separateEmbeds() {
        var joined: [NSRange] = []
        BlockText.eachBlock(in: textStorage) { info, range in
            if string.substring(with: range).contains(BlockText.object), range.length > 2 || info.kind.isText { joined.append(range) }
        }
        for range in joined.reversed() {
            var embeds: [Block] = []
            textStorage.enumerateAttribute(.attachment, in: range) { value, _, _ in if let value = value as? EmbedAttachment { embeds.append(value.block) } }
            history.group(joiningTyping: true) {
                edit(range) { blocks in
                    let words = BlockText.richText(textStorage, in: NSRange(location: range.location, length: range.length - 1))
                    let kind = blocks[0].kind.isText ? blocks[0].kind : .paragraph
                    blocks = embeds + (words.isEmpty ? [] : [Block(kind, words, indent: blocks[0].indent)])
                    return nil
                }
            }
        }
    }

    /// Makes sure every paragraph is a block, no two alike, after a change the system made by itself.
    private func repair() {
        guard needsRepair, markedTextRange == nil else { return }
        needsRepair = false
        separateEmbeds()
        mendEquations()
        var seen: Set<UUID> = [], fixes: [(NSRange, BlockInfo)] = []
        BlockText.eachBlock(in: textStorage) { info, range in
            if info.kind.isContainer, seen.contains(info.id) {
                let copy = info.block(RichText()).renewed()
                fixes.append((range, BlockInfo(copy)))
                return
            }
            var fixed = info
            if !seen.insert(info.id).inserted || textStorage.attribute(.block, at: NSMaxRange(range) - 1, effectiveRange: nil) == nil {
                fixed.id = UUID()
                seen.insert(fixed.id)
            }
            // An embed whose place was typed over is just words now.
            if !info.kind.isText, textStorage.attribute(.attachment, at: range.location, effectiveRange: nil) == nil { fixed = BlockInfo(Block()) }
            if fixed != info { fixes.append((range, fixed)) }
        }
        let endsInNewline = string.length > 0 && string.character(at: string.length - 1) == 10
        guard !fixes.isEmpty || !endsInNewline || !BlockText.misnumbered(textStorage).isEmpty || !BlockText.misjoined(textStorage).isEmpty else { return }
        history.group(joiningTyping: true) {
            rewrite {
                if !endsInNewline { textStorage.append(NSAttributedString(string: "\n", attributes: [.block: BlockInfo(Block())])) }
                for (range, info) in fixes { textStorage.addAttribute(.block, value: info, range: range) }
                format.style(textStorage, in: NSRange(location: 0, length: textStorage.length))
                BlockText.renumber(textStorage)
            }
        }
        selectedRange = editable(selectedRange)
    }
}

extension BlockTextView: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        repair()
        changed()
        followSlash()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        defer { lastSelected = selectedRange }
        guard !isLoading else { return }
        let allowed = aroundEquations(editable(selectedRange), from: lastSelected)
        if allowed != selectedRange, markedTextRange == nil { selectedRange = allowed }
        if selectedRange.length == 0 { showCaret() }
        if let fenced, info(at: selectedRange.location).id != fenced { self.fenced = nil }
        if !isPart {
            history.moved(selectedRange)
        } else if editor?.text === self, beforeTyping == nil {
            history.moved(inner: selection)
            if isFirstResponder { showSelection() }
        }
        refresh()
        followSlash()
    }

    /// Asked before every key, which `insertText` and `deleteBackward` then deal with, and before changes that don't go
    /// through either.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Delete just after a date takes the whole of it, which `deleteBackward` sees to.
        if !text.isEmpty || date(endingAt: selectedRange.location) == nil { loosenDates(cutBy: editable(range)) }
        guard text.count > 1, text.contains(where: \.isNewline) else { return !replaceEquations(range, with: text) }
        selectedRange = editable(range)
        insert(plain: text)
        return false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { host?.scrolled() }
}

/// Always leaves room for the empty line the system adds after the last. In a text view that doesn't scroll it's only as tall as
/// the view, and with no room that line becomes a copy of the last one with no width, where the caret is then put.
private final class EndlessContainer: NSTextContainer {
    override var size: CGSize {
        get { super.size }
        set { super.size = CGSize(width: newValue.width, height: 10_000_000) } // 0 is endless too, but then a touch anywhere counts as one on the first line
    }
}
#endif
