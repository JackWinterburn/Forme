#if canImport(UIKit)
import FormeModel
import UIKit

extension NSAttributedString.Key {
    /// A `BlockJoins`, on every character of a block with a colour behind it that its neighbour has too.
    static let joins = NSAttributedString.Key("forme.joins")
}

/// The blocks above and below that have the same colour behind them, so the bands are drawn as one. It's kept in the text so
/// that a block is drawn afresh when it's a neighbour that has changed.
struct BlockJoins: Hashable {
    var above: UUID?
    var below: UUID?
}

extension BlockInfo {
    var color: BlockColor? { props["color"]?.string.flatMap(BlockColor.init) }
    var background: BlockColor? { props["background"]?.string.flatMap(BlockColor.init) }
    var icon: CalloutIcon { CalloutIcon(props["icon"]?.string) }

    /// The colour drawn in a band behind the block. Boxes have a panel already, which takes the colour instead.
    var band: BlockColor? { kind == .code || kind == .callout ? nil : background }
}

extension BlockText {
    /// The blocks that no longer say rightly what they join up with, and what they should say.
    static func misjoined(_ text: NSAttributedString) -> [(NSRange, BlockJoins?)] {
        var result: [(NSRange, BlockJoins?)] = [], last: (info: BlockInfo, range: NSRange, above: UUID?)?
        func settle(_ below: BlockInfo?) {
            guard let last else { return }
            let next = last.info.band != nil && below?.band == last.info.band ? below?.id : nil
            let joins = last.above == nil && next == nil ? nil : BlockJoins(above: last.above, below: next)
            var covered = NSRange()
            let current = text.attribute(.joins, at: last.range.location, longestEffectiveRange: &covered, in: last.range) as? BlockJoins
            if current != joins || covered != last.range { result.append((last.range, joins)) }
        }
        eachBlock(in: text) { info, range in
            settle(info)
            last = (info, range, info.band != nil && last?.info.band == info.band ? last?.info.id : nil)
        }
        settle(nil)
        return result
    }

    static func rejoin(_ text: NSMutableAttributedString) {
        for (range, joins) in misjoined(text) {
            if let joins { text.addAttribute(.joins, value: joins, range: range) } else { text.removeAttribute(.joins, range: range) }
        }
    }
}

extension BlockTheme {
    /// How far a band goes past the words: out into the margin on either side, and into the space above and below.
    static let bandMargin: CGFloat = 8, bandTop: CGFloat = 1, bandBottom: CGFloat = 4

    /// As for the kind, but a callout without an icon keeps no room for one.
    func paragraphStyle(_ info: BlockInfo) -> NSParagraphStyle {
        let usual = paragraphStyle(info.kind, indent: info.indent)
        guard info.kind == .callout, info.icon == .none, let style = usual.mutableCopy() as? NSMutableParagraphStyle else { return usual }
        style.firstLineHeadIndent -= Self.calloutIcon
        style.headIndent -= Self.calloutIcon
        return style
    }
}

extension BlockFragment {
    /// Behind the whole width of the column, in the fragment's own coordinates.
    func band(_ info: BlockInfo) -> (rect: CGRect, corners: UIRectCorner)? {
        guard info.band != nil else { return nil }
        let words = textBounds, joins = attributes[.joins] as? BlockJoins
        let above = joins?.above.map { !isHidden($0) } ?? false, below = joins?.below.map { !isHidden($0) } ?? false
        // Joined bands meet where one block's space ends and the next begins. A point of overlap hides the seam between them.
        let top = above ? 0 : words.minY - BlockTheme.bandTop, bottom = below ? layoutFragmentFrame.height + 1 : words.maxY + BlockTheme.bandBottom
        let rect = CGRect(x: -layoutFragmentFrame.minX - BlockTheme.bandMargin, y: top, width: columnWidth + BlockTheme.bandMargin * 2, height: bottom - top)
        var corners: UIRectCorner = []
        if !above { corners.formUnion([.topLeft, .topRight]) }
        if !below { corners.formUnion([.bottomLeft, .bottomRight]) }
        return (rect, corners)
    }

    func drawBand(_ info: BlockInfo, at point: CGPoint) {
        guard let color = info.band, let (rect, corners) = band(info) else { return }
        theme.background(color).setFill()
        UIBezierPath(roundedRect: rect.offsetBy(dx: point.x, dy: point.y), byRoundingCorners: corners, cornerRadii: CGSize(width: 6, height: 6)).fill()
    }

    /// An emoji or a symbol. Emoji are drawn by way of a picture, like symbols, as a PDF can't be relied on to have the font.
    func drawIcon(_ info: BlockInfo, at point: CGPoint, size: CGFloat) {
        switch info.icon {
        case .none: break
        case .symbol(let name):
            let tint = (info.color ?? info.background).map(theme.color) ?? theme.quiet
            symbol(UIImage(systemName: name) == nil ? "lightbulb" : name, at: point, size: size, tint)
        case .emoji(let emoji):
            guard let rect = markerRect()?.offsetBy(dx: point.x, dy: point.y) else { return }
            let words = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: size)]), area = words.size()
            let settings = UIGraphicsImageRendererFormat()
            settings.scale = flattensSymbols ? 6 : 3
            settings.opaque = false
            UIGraphicsImageRenderer(size: area, format: settings).image { _ in words.draw(at: .zero) }.draw(at: CGPoint(x: rect.minX - 1, y: rect.midY - area.height / 2))
        }
    }
}
#endif
