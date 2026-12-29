#if canImport(UIKit)
import FormeModel
import UIKit

/// Where the parts of a container go in the room it has.
struct PartsLayout: Equatable {
    struct Frame: Equatable {
        var part: String
        var frame: CGRect
    }

    /// In the order the caret goes through them. A part that isn't on show is left out.
    var frames: [Frame] = []
    var height: CGFloat = 0
    /// Whether they're one above the other, for the arrow keys.
    var isStacked = false
}

/// A block with named parts that each hold blocks, such as columns.
///
/// Its blocks are in `Block.contents`, and `PartsView` keeps an editor for each part. All a kind has to say is where its parts
/// go. `docs/design.md` says how to make another.
@MainActor
protocol PartsEmbed: BlockEmbed {
    func layout(_ block: Block, width: CGFloat, format: BlockText) -> PartsLayout
    /// What to print in its place, for one that isn't printed with its parts side by side.
    func printed(_ block: Block) -> [Block]?
}

extension PartsEmbed {
    var isInteractive: Bool { true }
    func printed(_ block: Block) -> [Block]? { nil }

    /// Room above a part with something close over it. The panel of code or a callout that comes first reaches above its words.
    static func headroom(_ blocks: [Block]) -> CGFloat { [.code, .callout].contains(blocks.first?.kind) ? BlockTheme.boxPadding : 0 }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { PartsView(block, editor, self) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { (view as? PartsView)?.show(block) }
    func focus(_ view: UIView) -> Bool { (view as? PartsView)?.focus(atEnd: false) ?? false }

    // `BlockText.height` and `BlockRenderer` see to these, as they need to know every other kind of block too.
    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { layout(block, width: width, format: BlockText(theme: theme, embeds: BlockText.builtIn)).height }
    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {}
}

extension BlockText {
    /// How tall an embed is.
    func height(of block: Block, width: CGFloat) -> CGFloat {
        let embed = embed(block.kind)
        return (embed as? PartsEmbed)?.layout(block, width: width, format: self).height ?? embed.height(block, width: width, theme: theme)
    }

    /// How tall one part's blocks are, set in a certain width.
    func height(of blocks: [Block], width: CGFloat) -> CGFloat { PartHeights.height(of: blocks, width: width, self) }

    /// The blocks under folded headings and in folded toggles.
    func hidden(in blocks: [Block]) -> Set<UUID> {
        var result: Set<UUID> = [], sections = BlockSections()
        for info in blocks.map(BlockInfo.init) {
            sections.arrive(at: info)
            if sections.open.contains(where: { isFolded($0.id) }) { result.insert(info.id) }
            sections.enter(info)
        }
        return result
    }

    /// The open toggles with nothing in them, which have a hint beneath. Not on paper.
    func hollow(in blocks: [Block]) -> Set<UUID> {
        guard theme.hasControls else { return [] }
        return Set(blocks.indices.filter { index in
            let block = blocks[index], next = index + 1 < blocks.count ? blocks[index + 1].indent : 0
            return block.kind == .toggle && block.indent < Block.maxIndent && next <= block.indent && !isFolded(block.id)
        }.map { blocks[$0].id })
    }
}

/// Measures the text of a part without a view for it. Each block is measured once and remembered, so typing in a long column
/// measures only the block typed in.
@MainActor
enum PartHeights {
    private struct Key: Hashable {
        /// Without its id.
        var block: Block
        var isFirst: Bool
        var width: CGFloat
        var fonts: [UIFont]
        var spacing: NSParagraphStyle
        var isPrinting: Bool
        /// Of one that isn't made from its block alone, such as a table of contents.
        var height: CGFloat?
    }

    private struct Size {
        /// From its top to the top of the next.
        var step: CGFloat
        /// From its top to the bottom of its last line, or of the panel around it.
        var bottom: CGFloat
    }

    /// A whole part, as it was asked for lately.
    private struct Whole {
        var blocks: [Block]
        var width: CGFloat
        var fonts: [UIFont]
        var spacing: NSParagraphStyle
        var isPrinting: Bool
        var hidden: Set<UUID>, hollow: Set<UUID>
        var hasControls: Bool
        var outline: ObjectIdentifier, revision: Int
        var height: CGFloat
    }

    private static var known: [Key: Size] = [:]
    private static var lately: [Whole] = []
    private static let nobody = UUID()

    static func forget() { (known, lately) = ([:], []) }

    /// Measures without anything that's remembered, and leaves that as it was. For checking it against.
    static func afresh<T>(_ body: () -> T) -> T {
        let kept = (known, lately)
        defer { (known, lately) = kept }
        forget()
        return body()
    }

    static func height(of blocks: [Block], width: CGFloat, _ format: BlockText) -> CGFloat {
        let hidden = format.hidden(in: blocks), hollow = format.hollow(in: blocks), fonts = [format.theme.font(.paragraph), format.theme.font(.heading1)], spacing = format.theme.paragraphStyle(.paragraph, indent: 0)
        let outline = ObjectIdentifier(format.outline), revision = format.outline.revision
        // One letter asks for each part's height several times.
        if let whole = lately.last(where: { $0.width == width && $0.isPrinting == format.isPrinting && $0.outline == outline && $0.revision == revision && $0.hidden == hidden && $0.hollow == hollow && $0.hasControls == format.theme.hasControls
            && $0.fonts == fonts && $0.spacing == spacing && $0.blocks == blocks }) { return whole.height }
        let shown = hidden.isEmpty ? blocks : blocks.filter { !hidden.contains($0.id) }
        // The hints aren't in the size of any block.
        let height = height(of: shown, width, format, fonts, spacing) + (CGFloat(shown.count { hollow.contains($0.id) }) * format.theme.hollowRoom).rounded(.up)
        if lately.count >= 24 { lately.removeFirst(12) }
        lately.append(Whole(blocks: blocks, width: width, fonts: fonts, spacing: spacing, isPrinting: format.isPrinting, hidden: hidden, hollow: hollow, hasControls: format.theme.hasControls, outline: outline, revision: revision, height: height))
        return height
    }

    private static func height(of shown: [Block], _ width: CGFloat, _ format: BlockText, _ fonts: [UIFont], _ spacing: NSParagraphStyle) -> CGFloat {
        let keys = shown.enumerated().map { index, block in
            var block = block
            let height = format.outlineReaders.contains(block.kind) ? format.height(of: block, width: width - BlockTheme.inset(block.kind, indent: block.indent)) : nil
            (block.id, block.version) = (nobody, Version())
            return Key(block: block, isFirst: index == 0, width: width, fonts: fonts, spacing: spacing, isPrinting: format.isPrinting, height: height)
        }
        var sizes = keys.map { known[$0] }
        if let first = sizes.firstIndex(where: { $0 == nil }), let last = sizes.lastIndex(where: { $0 == nil }) {
            if known.count > 4000 { known = [:] }
            for (index, size) in zip(first...last, measure(Array(shown[first...last]), isFirst: first == 0, width, format)) {
                sizes[index] = size
                known[keys[index]] = size
            }
        }
        // The room above the first block isn't in its size.
        let header = shown.first?.kind == .code ? format.theme.codeHeader : 0
        return (header + sizes.dropLast().reduce(0) { $0 + ($1?.step ?? 0) } + (sizes.last.flatMap { $0 }?.bottom ?? 0)).rounded(.up)
    }

    /// With an empty line above and below, because the first and last blocks of a text are laid out a little differently.
    private static func measure(_ blocks: [Block], isFirst: Bool, _ width: CGFloat, _ format: BlockText) -> [Size] {
        let storage = NSTextContentStorage(), manager = NSTextLayoutManager(), supplier = FragmentSupplier(theme: format.theme)
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        manager.delegate = supplier
        storage.delegate = supplier
        storage.addTextLayoutManager(manager)
        storage.textStorage?.setAttributedString(format.attributed((isFirst ? [] : [Block()]) + blocks + [Block()]))
        manager.ensureLayout(for: manager.documentRange)
        var fragments: [BlockFragment] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? BlockFragment, fragment.info != nil { fragments.append(fragment) }
            return true
        }
        if !isFirst { fragments.removeFirst() }
        return zip(fragments, fragments.dropFirst()).map { fragment, next in
            let info = fragment.info, padding = info?.kind == .code || info?.kind == .callout ? BlockTheme.boxPadding : info?.band == nil ? 0 : BlockTheme.bandBottom
            return Size(step: next.layoutFragmentFrame.minY - fragment.layoutFragmentFrame.minY, bottom: fragment.textBounds.maxY + padding)
        }
    }
}

/// Makes the fragments that draw blocks, for text that has no view.
@MainActor final class FragmentSupplier: NSObject, NSTextLayoutManagerDelegate, NSTextContentStorageDelegate {
    private let theme: BlockTheme
    private let flattensSymbols: Bool
    private let painter = CodePainter()

    init(theme: BlockTheme, flattensSymbols: Bool = false) { (self.theme, self.flattensSymbols) = (theme, flattensSymbols) }

    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in element: NSTextElement) -> NSTextLayoutFragment {
        let fragment = BlockFragment(textElement: element, range: element.elementRange)
        fragment.theme = theme
        fragment.painter = painter
        fragment.flattensSymbols = flattensSymbols
        return fragment
    }

    func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? { storage.textStorage.flatMap { InlineEquations.paragraph($0, range) } }
}
#endif
