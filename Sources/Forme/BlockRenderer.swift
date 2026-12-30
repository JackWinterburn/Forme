#if canImport(UIKit)
import FormeModel
import UIKit

/// Draws a document into a PDF or a picture, with the same layout and drawing as the editor. Dark words on white, unless the theme asks for the dark.
@MainActor
public struct BlockRenderer {
    public nonisolated static let a4 = CGSize(width: 595, height: 842)

    private let theme: BlockTheme
    private let format: BlockText
    private let image: (String) -> URL?
    private let storage = NSTextContentStorage()
    private let manager = NSTextLayoutManager()
    private let supplier: FragmentSupplier
    private let fragments: [BlockFragment]
    /// What's in the containers, by the index of the container's fragment.
    private let parts: [Int: [PrintedPart]]
    private let icon: String?, cover: PageCover?

    /// - Parameter width: The width of the words, without margins.
    public init(_ document: BlockDocument, width: CGFloat, theme: BlockTheme = BlockTheme(), embeds: [BlockKind: BlockEmbed] = [:], image: @escaping (String) -> URL?) {
        var theme = theme.applying(document.settings)
        theme.followsTextSize = false
        theme.hasControls = false
        var format = BlockText(theme: theme, embeds: BlockText.builtIn.merging(embeds) { $1 })
        format.isPrinting = true
        self.init(BlockTree.nest(document.blocks), width: width, format: format, image: image, isPart: false, icon: document.settings.icon, cover: document.settings.cover)
    }

    private init(_ blocks: [Block], width: CGFloat, format: BlockText, image: @escaping (String) -> URL?, isPart: Bool = true, icon: String? = nil, cover: PageCover? = nil) {
        let blocks = blocks.flatMap { (format.embed($0.kind) as? PartsEmbed)?.printed($0) ?? [$0] }
        self.format = format
        self.image = image
        (self.icon, self.cover) = (icon, cover)
        theme = format.theme
        supplier = FragmentSupplier(theme: theme, flattensSymbols: true)
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        manager.delegate = supplier
        storage.delegate = supplier
        storage.addTextLayoutManager(manager)
        let text = format.attributed(blocks)
        BlockText.renumber(text)
        // The document's headings, not only those in this part of it.
        if !isPart { format.outline.read(text, readers: format.outlineReaders) }
        storage.textStorage?.setAttributedString(text)
        manager.ensureLayout(for: manager.documentRange)
        var fragments: [BlockFragment] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? BlockFragment, fragment.info != nil { fragments.append(fragment) }
            return true
        }
        self.fragments = fragments
        var parts: [Int: [PrintedPart]] = [:]
        for (index, fragment) in fragments.enumerated() {
            guard let info = fragment.info, let embed = format.embed(info.kind) as? PartsEmbed else { continue }
            let block = info.block(RichText()), inset = BlockTheme.inset(info.kind, indent: info.indent)
            parts[index] = embed.layout(block, width: width - inset, format: format).frames.map { place in
                PrintedPart(renderer: BlockRenderer(block.contents(of: place.part), width: place.frame.width, format: format, image: image), origin: CGPoint(x: inset + place.frame.minX, y: place.frame.minY))
            }
        }
        self.parts = parts
    }

    /// One part of a container, with a layout of its own.
    private struct PrintedPart {
        let renderer: BlockRenderer
        /// From the left of the page's words, and the top of the container.
        let origin: CGPoint
    }

    // MARK: Output

    public func pdf(title: String, page: CGSize = BlockRenderer.a4) -> Data {
        let width = manager.textContainer?.size.width ?? page.width, margin = (page.width - width) / 2
        let settings = UIGraphicsPDFRendererFormat()
        settings.documentInfo = [kCGPDFContextTitle as String: title]
        // Only headings that something leads to are given a name.
        let targets = targets
        let header = PrintedHeader(icon: icon, cover: cover, page: page.width, margin: margin)
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page), format: settings).pdfData { output in
            let pages = pages(height: page.height - margin * 2, first: page.height - margin - header.words)
            for slice in pages.slices {
                output.beginPage()
                let context = output.cgContext
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: page))
                if slice.lowerBound == 0 { header.draw(in: context, theme: theme, image: image) }
                context.saveGState()
                context.translateBy(x: margin, y: (slice.lowerBound == 0 ? header.words : margin) - slice.lowerBound)
                draw(slice, pages, in: context)
                addLinks(slice, pages, to: output)
                addPlaces(slice, pages, targets, to: output)
                context.restoreGState()
            }
        }
    }

    /// The top of the document, for a cover.
    public func picture(size: CGSize, margin: CGFloat, scale: CGFloat = 1) -> UIImage {
        let settings = UIGraphicsImageRendererFormat()
        settings.scale = scale
        settings.opaque = true
        return UIGraphicsImageRenderer(size: size, format: settings).image { output in
            (theme.isDark ? theme.background.resolvedColor(with: theme.traits) : .white).setFill()
            output.fill(CGRect(origin: .zero, size: size))
            let header = PrintedHeader(icon: icon, cover: cover, page: size.width, margin: margin)
            header.draw(in: output.cgContext, theme: theme, image: image)
            output.cgContext.translateBy(x: margin, y: header.words)
            draw(0..<size.height, Pages(), in: output.cgContext)
        }
    }

    private func draw(_ slice: Range<CGFloat>, _ pages: Pages, in context: CGContext) {
        let width = manager.textContainer?.size.width ?? 0
        context.saveGState()
        context.clip(to: CGRect(x: -40, y: slice.lowerBound - (slice.lowerBound == 0 ? 20 : 0), width: width + 80, height: slice.upperBound - slice.lowerBound + (slice.lowerBound == 0 ? 20 : 0)))
        theme.traits.performAsCurrent {
            for (index, fragment) in fragments.enumerated() where pages.extent(index, extent(fragment)).overlaps(slice) {
                var origin = fragment.layoutFragmentFrame.origin
                origin.y += pages.shift(index)
                fragment.draw(at: origin, in: context)
                guard let info = fragment.info, !info.kind.isText else { continue }
                if parts[index] != nil {
                    eachPiece(of: index, pages, within: slice) { part, piece, place in
                        context.saveGState()
                        context.translateBy(x: place.x, y: place.y)
                        part.draw(piece, Pages(), in: context)
                        context.restoreGState()
                    }
                    continue
                }
                let inset = BlockTheme.inset(info.kind, indent: info.indent), block = info.block(RichText()), embed = format.embed(info.kind)
                let rect = CGRect(x: inset, y: origin.y + fragment.textBounds.minY, width: width - inset, height: format.height(of: block, width: width - inset))
                UIGraphicsPushContext(context)
                embed.draw(block, in: rect, theme: theme, image: image)
                UIGraphicsPopContext()
            }
        }
        context.restoreGState()
    }

    // MARK: Pages

    /// From the top of a block to the bottom, with the panel around it if there is one.
    private func extent(_ fragment: BlockFragment) -> Range<CGFloat> {
        let words = fragment.textBounds.offsetBy(dx: 0, dy: fragment.layoutFragmentFrame.minY)
        let padding = fragment.info?.kind == .code || fragment.info?.kind == .callout ? BlockTheme.boxPadding : 0
        // One joined to the next goes right down to it, so there's no gap when both are on the page.
        if let info = fragment.info, let band = fragment.band(info)?.rect { return (fragment.layoutFragmentFrame.minY + band.minY)..<(fragment.layoutFragmentFrame.minY + band.maxY) }
        return (words.minY - padding)..<max(words.maxY + padding, words.minY - padding + 1)
    }

    /// Where the page can end within these blocks: between them if possible, never just under a heading, and never so that a
    /// single line is left on its own.
    private var cuts: [(y: CGFloat, index: Int)] {
        var cuts: [(CGFloat, Int)] = []
        var afterHeading = false
        for (index, fragment) in fragments.enumerated() {
            let extent = extent(fragment)
            if !afterHeading { cuts.append((extent.lowerBound, index)) }
            afterHeading = fragment.info?.kind.isHeading == true
            if parts[index] != nil { continue }
            if let info = fragment.info, !info.kind.isText {
                let width = (manager.textContainer?.size.width ?? 0) - BlockTheme.inset(info.kind, indent: info.indent)
                cuts += format.embed(info.kind).cuts(info.block(RichText()), width: width, theme: theme).map { (extent.lowerBound + $0, index) }
                continue
            }
            let lines = fragment.writtenLines
            guard lines.count > 3 else { continue }
            for line in lines[2..<(lines.count - 1)] { cuts.append((fragment.layoutFragmentFrame.minY + line.typographicBounds.minY, index)) }
        }
        return cuts
    }

    private var end: CGFloat { fragments.last.map { extent($0).upperBound } ?? 0 }

    /// How the document is cut up. Lines in one column seldom end level with those in the next, so each column is cut where
    /// suits it, and what comes after the cut moves down to the next page.
    private struct Pages {
        struct Break {
            /// In the part's own measure.
            var at: CGFloat
            var gap: CGFloat
        }

        var slices: [Range<CGFloat>] = []
        /// By the container's index, then the part's.
        var breaks: [Int: [Int: [Break]]] = [:]
        /// How much taller each container has become.
        var growth: [Int: CGFloat] = [:]

        /// How far down a block has moved.
        func shift(_ index: Int) -> CGFloat { growth.isEmpty ? 0 : growth.reduce(0) { $1.key < index ? $0 + $1.value : $0 } }

        func extent(_ index: Int, _ extent: Range<CGFloat>) -> Range<CGFloat> {
            let shift = shift(index)
            return (extent.lowerBound + shift)..<(extent.upperBound + shift + (growth[index] ?? 0))
        }
    }

    /// - Parameter first: The room on the first page, if the icon or cover leaves it less.
    func slices(height: CGFloat, first: CGFloat? = nil) -> [Range<CGFloat>] { pages(height: height, first: first).slices }

    private func pages(height: CGFloat, first: CGFloat? = nil) -> Pages {
        var pages = Pages()
        let first = first ?? height
        guard !fragments.isEmpty else {
            pages.slices = [0..<first]
            return pages
        }
        let cuts = cuts, containers = parts.keys.sorted()
        var top: CGFloat = 0
        func bottom() -> CGFloat { end + pages.shift(fragments.count) }
        while case let limit = top + (top == 0 ? first : height), bottom() > limit {
            if let index = containers.first(where: { let extent = pages.extent($0, extent(fragments[$0])); return extent.lowerBound < limit && extent.upperBound > limit }),
               split(index, at: limit, from: top, &pages) {
                pages.slices.append(top..<limit)
                top = limit
                continue
            }
            // With nowhere good to cut, as in an enormous image, cut anyway.
            let cut = cuts.last { let y = $0.y + pages.shift($0.index); return y > top + 1 && y <= limit }.map { $0.y + pages.shift($0.index) } ?? limit
            pages.slices.append(top..<cut)
            top = cut
        }
        pages.slices.append(top..<max(bottom(), top + 1))
        return pages
    }

    /// Lets the page end part of the way down a container. False if none of it would fit, so all of it should go on the next.
    private func split(_ index: Int, at limit: CGFloat, from top: CGFloat, _ pages: inout Pages) -> Bool {
        guard let parts = parts[index] else { return false }
        let start = pages.extent(index, extent(fragments[index])).lowerBound
        var breaks = pages.breaks[index] ?? [:], fits = false
        for (number, part) in parts.enumerated() {
            let moved = (breaks[number] ?? []).reduce(0) { $0 + $1.gap }, y = start + part.origin.y + moved
            if y + part.renderer.end <= limit { fits = true; continue }
            guard let cut = part.renderer.cuts.last(where: { y + $0.y > top + 1 && y + $0.y <= limit })?.y else { continue }
            if cut > 1 { fits = true }
            breaks[number, default: []].append(.init(at: cut, gap: limit - y - cut))
        }
        guard fits else { return false }
        pages.breaks[index] = breaks
        let height = extent(fragments[index]).upperBound - extent(fragments[index]).lowerBound
        let now = parts.enumerated().map { number, part in part.origin.y + part.renderer.end + (breaks[number] ?? []).reduce(0) { $0 + $1.gap } }.max() ?? height
        pages.growth[index] = max(now - height, 0)
        return true
    }

    /// The runs of a container's parts that fall on a page, and where each part's own top left would be for it.
    private func eachPiece(of index: Int, _ pages: Pages, within slice: Range<CGFloat>, _ body: (BlockRenderer, Range<CGFloat>, CGPoint) -> Void) {
        let start = pages.extent(index, extent(fragments[index])).lowerBound
        for (number, part) in (parts[index] ?? []).enumerated() {
            var from: CGFloat = 0, moved: CGFloat = 0
            for next in (pages.breaks[index]?[number] ?? []).map({ $0 as Pages.Break? }) + [nil] {
                let to = next?.at ?? part.renderer.end + 40, y = start + part.origin.y + moved
                let top = max(from, slice.lowerBound - y), bottom = min(to, slice.upperBound - y)
                if top < bottom { body(part.renderer, top..<bottom, CGPoint(x: part.origin.x, y: y)) }
                (from, moved) = (to, moved + (next?.gap ?? 0))
            }
        }
    }

    /// The blocks that embeds lead to, here and in the parts.
    private var targets: Set<UUID> { parts.values.joined().reduce(into: Set(embedLinks().map(\.block))) { $0.formUnion($1.renderer.targets) } }

    /// Where embeds lead to other blocks, such as from a table of contents to its headings.
    private func embedLinks() -> [(index: Int, rect: CGRect, block: UUID)] {
        fragments.enumerated().flatMap { index, fragment -> [(index: Int, rect: CGRect, block: UUID)] in
            guard let info = fragment.info, !info.kind.isText else { return [] }
            let inset = BlockTheme.inset(info.kind, indent: info.indent), width = (manager.textContainer?.size.width ?? 0) - inset
            let top = fragment.layoutFragmentFrame.minY + fragment.textBounds.minY
            return format.embed(info.kind).links(info.block(RichText()), width: width, theme: theme).map { (index, $0.rect.offsetBy(dx: inset, dy: top), $0.block) }
        }
    }

    private func addPlaces(_ slice: Range<CGFloat>, _ pages: Pages, _ targets: Set<UUID>, to output: UIGraphicsPDFRendererContext) {
        guard !targets.isEmpty else { return }
        for index in parts.keys {
            eachPiece(of: index, pages, within: slice) { part, piece, place in
                output.cgContext.saveGState()
                output.cgContext.translateBy(x: place.x, y: place.y)
                part.addPlaces(piece, Pages(), targets, to: output)
                output.cgContext.restoreGState()
            }
        }
        let toPage = output.cgContext.userSpaceToDeviceSpaceTransform
        for (index, rect, block) in embedLinks() {
            let rect = rect.offsetBy(dx: 0, dy: pages.shift(index))
            if slice.contains(rect.midY) { output.setDestinationWithName(block.uuidString, for: rect.applying(toPage)) }
        }
        for (index, fragment) in fragments.enumerated() {
            // A band at the very top starts just above it.
            guard let id = fragment.info?.id, targets.contains(id), case let top = max(pages.extent(index, extent(fragment)).lowerBound, 0), slice.contains(top) else { continue }
            output.addDestination(withName: id.uuidString, at: CGPoint(x: 0, y: max(top - 8, slice.lowerBound)).applying(toPage))
        }
    }

    private func addLinks(_ slice: Range<CGFloat>, _ pages: Pages, to output: UIGraphicsPDFRendererContext) {
        for index in parts.keys {
            eachPiece(of: index, pages, within: slice) { part, piece, place in
                output.cgContext.saveGState()
                output.cgContext.translateBy(x: place.x, y: place.y)
                part.addLinks(piece, Pages(), to: output)
                output.cgContext.restoreGState()
            }
        }
        guard let text = storage.textStorage else { return }
        let toPage = output.cgContext.userSpaceToDeviceSpaceTransform
        for (index, fragment) in fragments.enumerated() {
            guard let info = fragment.info, !info.kind.isText, let url = format.embed(info.kind).address(info.block(RichText())) else { continue }
            let inset = BlockTheme.inset(info.kind, indent: info.indent), extent = pages.extent(index, extent(fragment))
            if slice.contains((extent.lowerBound + extent.upperBound) / 2) {
                output.setURL(url, for: CGRect(x: inset, y: extent.lowerBound, width: (manager.textContainer?.size.width ?? 0) - inset, height: extent.upperBound - extent.lowerBound).applying(toPage))
            }
        }
        text.enumerateAttribute(.target, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let link = value as? String, let url = URL(string: link), let start = manager.location(manager.documentRange.location, offsetBy: range.location),
                  let end = manager.location(start, offsetBy: range.length), let words = NSTextRange(location: start, end: end) else { return }
            let shift = pages.growth.isEmpty ? 0 : pages.shift(fragments.lastIndex { manager.offset(from: manager.documentRange.location, to: $0.rangeInElement.location) <= range.location } ?? 0)
            manager.enumerateTextSegments(in: words, type: .standard, options: []) { _, rect, _, _ in
                let rect = rect.offsetBy(dx: 0, dy: shift)
                if slice.contains(rect.midY) { output.setURL(url, for: rect.applying(toPage)) }
                return true
            }
        }
    }
}

private extension BlockTheme {
    /// What its colours are read against.
    var traits: UITraitCollection { UITraitCollection(userInterfaceStyle: isDark ? .dark : .light) }
}

/// The icon and cover at the top of the first page.
@MainActor
struct PrintedHeader {
    let icon: String?, cover: PageCover?
    /// The bottom of the cover, the top of the icon, and where the words start.
    let bottom: CGFloat, top: CGFloat, words: CGFloat
    private let page: CGFloat, margin: CGFloat, side: CGFloat

    init(icon: String?, cover: PageCover?, page: CGFloat, margin: CGFloat) {
        (self.icon, self.cover, self.page, self.margin) = (icon, cover, page, margin)
        side = (page * 0.08).rounded()
        bottom = cover == nil ? 0 : (page * 0.22).rounded()
        top = cover == nil ? margin : bottom - side / 2
        words = icon != nil ? top + side + 14 : cover != nil ? bottom + 28 : margin
    }

    func draw(in context: CGContext, theme: BlockTheme, image: (String) -> URL?) {
        guard icon != nil || cover != nil else { return }
        theme.traits.performAsCurrent {
            UIGraphicsPushContext(context)
            cover?.draw(in: CGRect(x: 0, y: 0, width: page, height: bottom), context, theme: theme, image: image)
            if let icon { NSAttributedString(string: icon, attributes: [.font: UIFont.systemFont(ofSize: side * 0.82)]).draw(at: CGPoint(x: margin - 2, y: top)) }
            UIGraphicsPopContext()
        }
    }
}
#endif
