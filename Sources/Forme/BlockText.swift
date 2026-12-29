#if canImport(UIKit)
import FormeModel
import UIKit

extension NSAttributedString.Key {
    /// A `BlockInfo`, on every character of a block.
    static let block = NSAttributedString.Key("forme.block")
    /// A `Set<TextStyle>`, where there are any.
    static let styles = NSAttributedString.Key("forme.styles")
    /// The address a link opens.
    static let target = NSAttributedString.Key("forme.link")
    /// An item's place in its numbered list.
    static let number = NSAttributedString.Key("forme.number")
}

/// What a paragraph of the text is, besides its words.
struct BlockInfo: Hashable {
    var id: UUID
    var kind: BlockKind
    var indent: Int
    var props: [String: JSONValue]
    /// An embed's words, such as an image's description. They aren't part of the text.
    var caption: RichText?
    /// The blocks in a container.
    var contents: [Block] { holder?.contents ?? [] }
    /// Has nothing but the contents. They're in a block so that every copy shares them.
    private var holder: Block?
    private static let nobody = UUID()

    init(_ block: Block) {
        id = block.id
        kind = block.kind
        indent = block.indent
        props = block.props
        caption = block.kind.isText ? nil : block.text
        guard !block.contents.isEmpty else { return }
        var held = block
        if block.contents.contains(where: { $0.version != Version() }) {
            held = Block(kind, contents: block.contents.map { block in
                var block = block
                block.version = Version()
                return block
            })
        }
        (held.id, held.text, held.indent, held.props, held.version) = (Self.nobody, RichText(), 0, [:], Version())
        holder = held
    }

    func block(_ text: RichText) -> Block {
        guard var block = holder else { return Block(id: id, kind, caption ?? text, indent: indent, props: props) }
        (block.id, block.kind, block.text, block.indent, block.props) = (id, kind, caption ?? text, indent, props)
        return block
    }

    /// The text system asks for this over and over, and a container can hold hundreds of blocks.
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(kind)
        hasher.combine(indent)
    }
}

/// Turns blocks into one text and back.
///
/// Every block is a paragraph, and every paragraph ends in a newline that says what the block is, the last included. So
/// even an empty block at the very end knows what it is. Lines within a block are separated by U+2028, which starts a line
/// without ending the paragraph.
@MainActor
struct BlockText {
    static let lineBreak = "\u{2028}"
    static let object = "\u{FFFC}"

    var theme: BlockTheme
    var embeds: [BlockKind: BlockEmbed]
    /// Whether a heading's section is folded away, for measuring what's left.
    var isFolded: @MainActor (UUID) -> Bool = { _ in false }
    /// Which of some tabs is on show.
    var openTab: @MainActor (Block) -> String? = { $0.parts.first?.id }
    var isPrinting = false
    /// The document's headings, for the embeds that are made from them.
    let outline = BlockOutline()
    let outlineReaders: Set<BlockKind>

    init(theme: BlockTheme, embeds: [BlockKind: BlockEmbed]) {
        self.theme = theme
        let outline = outline, readers = embeds.compactMapValues { $0.reading(outline) }
        self.embeds = embeds.merging(readers) { $1 }
        outlineReaders = Set(readers.keys)
    }

    /// The embeds every editor and every PDF has, before the app's own.
    static let builtIn: [BlockKind: BlockEmbed] = [
        .divider: DividerEmbed(),
        .image: ImageEmbed(),
        .table: TableEmbed(),
        .columns: ColumnsEmbed(),
        .tabs: TabsEmbed(),
        .synced: SyncedEmbed(),
        .contents: ContentsEmbed(),
        .equation: EquationEmbed(),
        .bookmark: BookmarkEmbed(),
        .file: FileEmbed(),
        .template: TemplateEmbed(),
    ]

    func embed(_ kind: BlockKind) -> BlockEmbed { embeds[kind] ?? UnknownEmbed() }

    // MARK: Writing

    func attributed(_ blocks: [Block]) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        for block in blocks {
            let start = result.length
            if block.kind.isText {
                for run in block.text.runs {
                    var attributes: [NSAttributedString.Key: Any] = [:]
                    if !run.styles.isEmpty { attributes[.styles] = run.styles }
                    if let link = run.link { attributes[.target] = link }
                    result.append(NSAttributedString(string: run.text.replacingOccurrences(of: "\n", with: Self.lineBreak), attributes: attributes))
                }
            } else {
                result.append(NSAttributedString(string: Self.object, attributes: [.attachment: EmbedAttachment(block, self)]))
            }
            result.append(NSAttributedString(string: "\n"))
            result.addAttribute(.block, value: BlockInfo(block), range: NSRange(location: start, length: result.length - start))
        }
        style(result, in: NSRange(location: 0, length: result.length))
        return result
    }

    /// Dresses the paragraphs touching a range to match what they are. Their newlines decide: characters typed or put into
    /// a paragraph take on its block, wherever they came from.
    func style(_ text: NSMutableAttributedString, in range: NSRange) {
        let string = text.string as NSString
        guard string.length > 0 else { return }
        let whole = string.paragraphRange(for: NSRange(location: min(range.location, string.length - 1), length: min(range.length, string.length - min(range.location, string.length - 1))))
        var location = whole.location
        while location < NSMaxRange(whole) {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            stylise(text, paragraph)
            location = NSMaxRange(paragraph)
        }
    }

    private func stylise(_ text: NSMutableAttributedString, _ range: NSRange) {
        guard let info = text.attribute(.block, at: NSMaxRange(range) - 1, effectiveRange: nil) as? BlockInfo else { return }
        let style = theme.paragraphStyle(info), isHollow = text.attribute(.hollow, at: NSMaxRange(range) - 1, effectiveRange: nil) != nil
        text.addAttributes([.block: info, .paragraphStyle: isHollow ? theme.hollow(style) : style], range: range)
        if isHollow { text.addAttribute(.hollow, value: true, range: range) }
        // The number is drawn from the first character, which may only just have been typed.
        if let number = text.attribute(.number, at: NSMaxRange(range) - 1, effectiveRange: nil) { text.addAttribute(.number, value: number, range: range) }
        if let joins = text.attribute(.joins, at: NSMaxRange(range) - 1, effectiveRange: nil) { text.addAttribute(.joins, value: joins, range: range) }
        // The end of a block belongs to no style, or the next one would start in it.
        text.removeAttribute(.styles, range: NSRange(location: NSMaxRange(range) - 1, length: 1))
        text.removeAttribute(.target, range: NSRange(location: NSMaxRange(range) - 1, length: 1))
        let isDone = info.kind == .todo && info.props["done"]?.bool == true
        text.enumerateAttributes(in: range) { attributes, run, _ in
            let styles = attributes[.styles] as? Set<TextStyle> ?? []
            let link = attributes[.target] != nil
            var look = Self.look(info.kind, styles, link: link, isDone: isDone, color: info.color, theme)
            for key in [NSAttributedString.Key.backgroundColor, .underlineStyle, .strikethroughStyle] where look[key] == nil { text.removeAttribute(key, range: run) }
            if attributes[.attachment] != nil { look[.font] = nil }
            text.addAttributes(look, range: run)
        }
    }

    static func look(_ kind: BlockKind, _ styles: Set<TextStyle>, link: Bool, isDone: Bool = false, color: BlockColor? = nil, _ theme: BlockTheme) -> [NSAttributedString.Key: Any] {
        // The words' own colour first, then a link's, then the block's. A to-do that's done is greyed out all the same.
        // On screen a link is told apart by its line and weight. Paper keeps its colour.
        let isMarked = link && theme.hasControls
        let linked = isMarked ? theme.text : theme.accent
        let usual = link ? linked : styles.date != nil ? theme.accent : isDone ? theme.quiet : color.map(theme.color) ?? (kind == .quote ? theme.quiet : theme.text)
        var look: [NSAttributedString.Key: Any] = [.font: theme.font(kind, styles, atLeast: isMarked ? .medium : nil), .foregroundColor: styles.color.map(theme.color) ?? usual]
        if let color = styles.background { look[.backgroundColor] = theme.background(color) as UIColor } else if styles.contains(.highlight) { look[.backgroundColor] = theme.highlight } else if styles.contains(.code), kind != .code { look[.backgroundColor] = theme.fill }
        if styles.contains(.underline) || link { look[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if styles.contains(.strikethrough) || isDone { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return look
    }

    /// Counts numbered lists afresh, and joins up what's drawn behind blocks, touching only those that are wrong.
    static func renumber(_ text: NSMutableAttributedString) {
        for (range, number) in misnumbered(text) {
            if let number { text.addAttribute(.number, value: number, range: range) } else { text.removeAttribute(.number, range: range) }
        }
        rejoin(text)
    }

    /// The blocks whose number is wrong, with what it should be.
    static func misnumbered(_ text: NSAttributedString) -> [(NSRange, Int?)] {
        var counts: [Int: Int] = [:], result: [(NSRange, Int?)] = []
        eachBlock(in: text) { info, range in
            counts = counts.filter { $0.key < info.indent || ($0.key == info.indent && info.kind == .numbered) }
            var number: Int?
            if info.kind == .numbered {
                counts[info.indent, default: 0] += 1
                number = counts[info.indent]
            }
            var covered = NSRange()
            let current = text.attribute(.number, at: range.location, longestEffectiveRange: &covered, in: range) as? Int
            if current != number || covered != range { result.append((range, number)) }
        }
        return result
    }

    // MARK: Reading

    static func eachBlock(in text: NSAttributedString, _ body: (BlockInfo, NSRange) -> Void) {
        _ = first(in: text) { body($0, $1); return false }
    }

    /// The first block that passes, looking no further once it's found.
    static func first(in text: NSAttributedString, where test: (BlockInfo, NSRange) -> Bool) -> (info: BlockInfo, range: NSRange)? {
        let string = text.string as NSString
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            let info = text.attribute(.block, at: NSMaxRange(range) - 1, effectiveRange: nil) as? BlockInfo ?? BlockInfo(Block())
            if test(info, range) { return (info, range) }
            location = NSMaxRange(range)
        }
        return nil
    }

    static func blocks(in text: NSAttributedString) -> [Block] {
        var result: [Block] = []
        eachBlock(in: text) { info, range in
            let hasNewline = (text.string as NSString).character(at: NSMaxRange(range) - 1) == 10
            let words = NSRange(location: range.location, length: range.length - (hasNewline ? 1 : 0))
            result.append(info.block(info.kind.isText ? richText(text, in: words) : RichText()))
        }
        return result
    }

    static func richText(_ text: NSAttributedString, in range: NSRange) -> RichText {
        var result = RichText()
        text.enumerateAttributes(in: range) { attributes, run, _ in
            let words = (text.string as NSString).substring(with: run).replacingOccurrences(of: lineBreak, with: "\n").replacingOccurrences(of: object, with: "")
            result.append(.init(words, attributes[.styles] as? Set<TextStyle> ?? [], link: attributes[.target] as? String))
        }
        return result
    }
}
#endif
