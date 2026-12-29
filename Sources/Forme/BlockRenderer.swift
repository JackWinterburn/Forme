#if canImport(UIKit)
import FormeModel
import UIKit

/// Draws a document into a PDF or a picture, with the same layout and drawing as the editor. Always dark words on white.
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
    private let icon: String?, cover: PageCover?

    /// - Parameter width: The width of the words, without margins.
    public init(_ document: BlockDocument, width: CGFloat, theme: BlockTheme = BlockTheme(), embeds: [BlockKind: BlockEmbed] = [:], image: @escaping (String) -> URL?) {
        var theme = theme.applying(document.settings)
        theme.followsTextSize = false
        self.theme = theme
        self.image = image
        (icon, cover) = (document.settings.icon, document.settings.cover)
        format = BlockText(theme: theme, embeds: BlockText.builtIn.merging(embeds) { $1 })
        supplier = FragmentSupplier(theme: theme)
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        manager.delegate = supplier
        storage.addTextLayoutManager(manager)
        let text = format.attributed(document.blocks)
        BlockText.renumber(text)
        format.outline.read(text, readers: format.outlineReaders)
        storage.textStorage?.setAttributedString(text)
        manager.ensureLayout(for: manager.documentRange)
        var fragments: [BlockFragment] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? BlockFragment, fragment.info != nil { fragments.append(fragment) }
            return true
        }
        self.fragments = fragments
    }

    private final class FragmentSupplier: NSObject, NSTextLayoutManagerDelegate {
        let theme: BlockTheme
        init(theme: BlockTheme) { self.theme = theme }

        func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in element: NSTextElement) -> NSTextLayoutFragment {
            let fragment = BlockFragment(textElement: element, range: element.elementRange)
            fragment.theme = theme
            fragment.flattensSymbols = true
            return fragment
        }
    }

    // MARK: Output

    public func pdf(title: String, page: CGSize = BlockRenderer.a4) -> Data {
        let width = manager.textContainer?.size.width ?? page.width, margin = (page.width - width) / 2
        let settings = UIGraphicsPDFRendererFormat()
        settings.documentInfo = [kCGPDFContextTitle as String: title]
        // Only headings that something leads to are given a name.
        let targets = Set(embedLinks().map(\.block))
        let header = PrintedHeader(icon: icon, cover: cover, page: page.width, margin: margin)
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page), format: settings).pdfData { output in
            for slice in slices(height: page.height - margin * 2, first: page.height - margin - header.words) {
                output.beginPage()
                let context = output.cgContext
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: page))
                if slice.lowerBound == 0 { header.draw(in: context, theme: theme, image: image) }
                context.saveGState()
                context.translateBy(x: margin, y: (slice.lowerBound == 0 ? header.words : margin) - slice.lowerBound)
                draw(slice, in: context)
                addLinks(slice, to: output)
                addPlaces(slice, targets, to: output)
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
            UIColor.white.setFill()
            output.fill(CGRect(origin: .zero, size: size))
            let header = PrintedHeader(icon: icon, cover: cover, page: size.width, margin: margin)
            header.draw(in: output.cgContext, theme: theme, image: image)
            output.cgContext.translateBy(x: margin, y: header.words)
            draw(0..<size.height, in: output.cgContext)
        }
    }

    private func draw(_ slice: Range<CGFloat>, in context: CGContext) {
        let width = manager.textContainer?.size.width ?? 0
        context.saveGState()
        context.clip(to: CGRect(x: -40, y: slice.lowerBound - (slice.lowerBound == 0 ? 20 : 0), width: width + 80, height: slice.upperBound - slice.lowerBound + (slice.lowerBound == 0 ? 20 : 0)))
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            for fragment in fragments where extent(fragment).overlaps(slice) {
                let origin = fragment.layoutFragmentFrame.origin
                fragment.draw(at: origin, in: context)
                guard let info = fragment.info, !info.kind.isText else { continue }
                let inset = BlockTheme.inset(info.kind, indent: info.indent), block = info.block(RichText()), embed = format.embed(info.kind)
                let rect = CGRect(x: inset, y: origin.y + fragment.textBounds.minY, width: width - inset, height: embed.height(block, width: width - inset, theme: theme))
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

    /// Cuts the document into pages: between blocks if possible, never just under a heading, and never so that a single line
    /// is left on its own.
    /// - Parameter first: The room on the first page, if the icon or cover leaves it less.
    func slices(height: CGFloat, first: CGFloat? = nil) -> [Range<CGFloat>] {
        let first = first ?? height
        guard let last = fragments.last else { return [0..<first] }
        var cuts: [CGFloat] = []
        var afterHeading = false
        for fragment in fragments {
            let extent = extent(fragment)
            if !afterHeading { cuts.append(extent.lowerBound) }
            afterHeading = fragment.info?.kind.isHeading == true
            if let info = fragment.info, !info.kind.isText {
                let width = (manager.textContainer?.size.width ?? 0) - BlockTheme.inset(info.kind, indent: info.indent)
                cuts += format.embed(info.kind).cuts(info.block(RichText()), width: width, theme: theme).map { extent.lowerBound + $0 }
                continue
            }
            let lines = fragment.writtenLines
            guard lines.count > 3 else { continue }
            for line in lines[2..<(lines.count - 1)] { cuts.append(fragment.layoutFragmentFrame.minY + line.typographicBounds.minY) }
        }
        let end = extent(last).upperBound
        var result: [Range<CGFloat>] = []
        var top: CGFloat = 0
        while case let height = top == 0 ? first : height, end - top > height {
            // With nowhere good to cut, as in an enormous image, cut anyway.
            let cut = cuts.last { $0 > top + 1 && $0 <= top + height } ?? top + height
            result.append(top..<cut)
            top = cut
        }
        result.append(top..<max(end, top + 1))
        return result
    }

    /// Where embeds lead to other blocks, such as from a table of contents to its headings.
    private func embedLinks() -> [(rect: CGRect, block: UUID)] {
        fragments.flatMap { fragment -> [(rect: CGRect, block: UUID)] in
            guard let info = fragment.info, !info.kind.isText else { return [] }
            let inset = BlockTheme.inset(info.kind, indent: info.indent), width = (manager.textContainer?.size.width ?? 0) - inset
            let top = fragment.layoutFragmentFrame.minY + fragment.textBounds.minY
            return format.embed(info.kind).links(info.block(RichText()), width: width, theme: theme).map { ($0.rect.offsetBy(dx: inset, dy: top), $0.block) }
        }
    }

    private func addPlaces(_ slice: Range<CGFloat>, _ targets: Set<UUID>, to output: UIGraphicsPDFRendererContext) {
        guard !targets.isEmpty else { return }
        let toPage = output.cgContext.userSpaceToDeviceSpaceTransform
        for (rect, block) in embedLinks() where slice.contains(rect.midY) { output.setDestinationWithName(block.uuidString, for: rect.applying(toPage)) }
        for fragment in fragments {
            guard let id = fragment.info?.id, targets.contains(id), case let top = extent(fragment).lowerBound, slice.contains(top) else { continue }
            output.addDestination(withName: id.uuidString, at: CGPoint(x: 0, y: max(top - 8, slice.lowerBound)).applying(toPage))
        }
    }

    private func addLinks(_ slice: Range<CGFloat>, to output: UIGraphicsPDFRendererContext) {
        guard let text = storage.textStorage else { return }
        let toPage = output.cgContext.userSpaceToDeviceSpaceTransform
        text.enumerateAttribute(.target, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let link = value as? String, let url = URL(string: link), let start = manager.location(manager.documentRange.location, offsetBy: range.location),
                  let end = manager.location(start, offsetBy: range.length), let words = NSTextRange(location: start, end: end) else { return }
            manager.enumerateTextSegments(in: words, type: .standard, options: []) { _, rect, _, _ in
                if slice.contains(rect.midY) { output.setURL(url, for: rect.applying(toPage)) }
                return true
            }
        }
    }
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
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            UIGraphicsPushContext(context)
            cover?.draw(in: CGRect(x: 0, y: 0, width: page, height: bottom), context, theme: theme, image: image)
            if let icon { NSAttributedString(string: icon, attributes: [.font: UIFont.systemFont(ofSize: side * 0.82)]).draw(at: CGPoint(x: margin - 2, y: top)) }
            UIGraphicsPopContext()
        }
    }
}
#endif
