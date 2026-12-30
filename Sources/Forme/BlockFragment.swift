#if canImport(UIKit)
import FormeModel
import UIKit

/// Draws one block: its words, and what goes with its kind, such as a bullet, a tick box or the panel behind code.
final class BlockFragment: NSTextLayoutFragment {
    var theme = BlockTheme()
    /// Draws symbols as plain pictures. A tinted symbol is drawn through a mask, which comes out as a solid box in a PDF.
    var flattensSymbols = false
    var painter: CodePainter?
    /// Whether a block is folded away.
    var isHidden: (UUID) -> Bool = { _ in false }

    var attributes: [NSAttributedString.Key: Any] {
        guard let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0 else { return [:] }
        return text.attributes(at: 0, effectiveRange: nil)
    }

    var info: BlockInfo? { attributes[.block] as? BlockInfo }

    /// The lines with words on. After the last newline of all the system adds one more: empty, or the last line again with no width
    /// if the paragraph has several, before or after the real one.
    var writtenLines: [NSTextLineFragment] {
        var lines: [NSTextLineFragment] = []
        for line in textLineFragments where line.characterRange.length > 0 {
            if let last = lines.last, last.characterRange == line.characterRange {
                if line.typographicBounds.width > last.typographicBounds.width { lines[lines.count - 1] = line }
            } else {
                lines.append(line)
            }
        }
        return lines.isEmpty ? Array(textLineFragments.prefix(1)) : lines
    }

    /// Around the words, in the fragment's own coordinates.
    var textBounds: CGRect {
        let lines = writtenLines.map(\.typographicBounds)
        return lines.dropFirst().reduce(lines.first ?? .zero) { $0.union($1) }
    }

    var columnWidth: CGFloat { textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width }

    /// Where a list item's mark goes: a column the width of an indent, on the first line.
    func markerRect() -> CGRect? {
        guard let info, info.kind.isList || info.kind == .toggle || (info.kind == .callout && info.icon != .none), let line = writtenLines.first else { return nil }
        let left = BlockTheme.inset(info.kind, indent: info.indent) - (info.kind == .callout ? BlockTheme.calloutIcon : BlockTheme.indentStep) - layoutFragmentFrame.minX
        let font = theme.font(info.kind)
        let middle = line.typographicBounds.minY + line.glyphOrigin.y - font.capHeight / 2
        return CGRect(x: left, y: middle - font.lineHeight / 2, width: BlockTheme.indentStep, height: font.lineHeight)
    }

    func panel(_ info: BlockInfo) -> CGRect {
        let left = CGFloat(info.indent) * BlockTheme.indentStep - layoutFragmentFrame.minX, words = textBounds, header = info.kind == .code ? theme.codeHeader : 0
        return CGRect(x: left, y: words.minY - BlockTheme.boxPadding - header, width: columnWidth - CGFloat(info.indent) * BlockTheme.indentStep,
                      height: words.height + BlockTheme.boxPadding * 2 + header)
    }

    override var renderingSurfaceBounds: CGRect {
        guard let info else { return super.renderingSurfaceBounds }
        let whole = CGRect(x: -layoutFragmentFrame.minX, y: 0, width: columnWidth, height: layoutFragmentFrame.height)
        let surface = super.renderingSurfaceBounds.union(whole).union(panel(info))
        return band(info).map { surface.union($0.rect) } ?? surface
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        UIGraphicsPushContext(context)
        drawDecoration(at: point)
        UIGraphicsPopContext()
        if !drawCode(at: point, in: context) { super.draw(at: point, in: context) }
        drawEquations(at: point, in: context)
    }

    private func drawDecoration(at point: CGPoint) {
        let attributes = attributes
        guard let info = attributes[.block] as? BlockInfo else { return }
        let font = theme.font(info.kind), tint = info.color.map(theme.color)
        drawBand(info, at: point)
        switch info.kind {
        case .quote:
            let words = textBounds
            // Paper keeps the drawing it had, so what's printed doesn't change.
            (tint ?? (theme.hasControls ? theme.accent : theme.faint)).setFill()
            let left = CGFloat(info.indent) * BlockTheme.indentStep - layoutFragmentFrame.minX
            UIBezierPath(roundedRect: CGRect(x: point.x + left, y: point.y + words.minY, width: 3, height: words.height), cornerRadius: 1.5).fill()
        case .code, .callout:
            (info.background.map { theme.background($0) } ?? (info.kind == .callout ? theme.callout : theme.fill)).setFill()
            UIBezierPath(roundedRect: panel(info).offsetBy(dx: point.x, dy: point.y), cornerRadius: theme.hasControls ? 12 : 10).fill()
            // The words start no further in when they're large, so the icon stops growing before it reaches them.
            if info.kind == .callout { drawIcon(info, at: point, size: min(font.pointSize, BlockTheme.calloutIcon - 4)) }
        case .bullet:
            guard let rect = markerRect()?.offsetBy(dx: point.x, dy: point.y) else { return }
            let size = font.pointSize * 0.36
            let dot = CGRect(x: rect.maxX - 11 - size, y: rect.midY - size / 2 + font.capHeight * 0.08, width: size, height: size)
            (tint ?? theme.text).setFill()
            (tint ?? theme.text).setStroke()
            switch info.indent % 3 {
            case 0: UIBezierPath(ovalIn: dot).fill()
            case 1: UIBezierPath(ovalIn: dot.insetBy(dx: 0.6, dy: 0.6)).stroke()
            default: UIBezierPath(rect: dot.insetBy(dx: 0.5, dy: 0.5)).fill()
            }
        case .numbered:
            guard let rect = markerRect()?.offsetBy(dx: point.x, dy: point.y), let line = writtenLines.first else { return }
            let text = "\(attributes[.number] as? Int ?? 1)." as NSString
            let digits = theme.digits(font)
            let look: [NSAttributedString.Key: Any] = [.font: digits, .foregroundColor: tint ?? theme.text]
            let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y
            text.draw(at: CGPoint(x: rect.maxX - 6 - text.size(withAttributes: look).width, y: baseline - digits.ascender), withAttributes: look)
        case .toggle:
            // On screen it's a button, which turns. On paper everything is open.
            guard flattensSymbols, let rect = markerRect()?.offsetBy(dx: point.x, dy: point.y) else { return }
            let size = font.pointSize * 0.5, triangle = UIBezierPath()
            triangle.move(to: CGPoint(x: rect.minX + 3, y: rect.midY - size * 0.4))
            triangle.addLine(to: CGPoint(x: rect.minX + 3 + size, y: rect.midY - size * 0.4))
            triangle.addLine(to: CGPoint(x: rect.minX + 3 + size / 2, y: rect.midY + size * 0.4))
            triangle.close()
            (tint ?? theme.quiet).setFill()
            triangle.fill()
        case .todo:
            let isDone = info.props["done"]?.bool == true
            if theme.hasControls { return drawBox(isDone, at: point, tint: tint) }
            // The words start no further in when they're large.
            symbol(isDone ? "checkmark.square.fill" : "square", at: point, size: min(font.pointSize * 1.05, BlockTheme.indentStep * 0.8), tint ?? (isDone ? theme.accent : theme.quiet))
        default: break
        }
    }

    /// A to-do's box, ticked when it's done.
    private func drawBox(_ isDone: Bool, at point: CGPoint, tint: UIColor?) {
        guard let rect = markerRect()?.offsetBy(dx: point.x, dy: point.y) else { return }
        let box = CGRect(x: rect.minX, y: rect.midY - 11, width: 22, height: 22)
        guard isDone else {
            (tint ?? theme.edge).setStroke()
            let outline = UIBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), cornerRadius: 5)
            outline.lineWidth = 2
            return outline.stroke()
        }
        (tint ?? theme.accent).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: 6).fill()
        let tick = UIBezierPath()
        tick.move(to: CGPoint(x: box.minX + 5.5, y: box.minY + 11.5))
        tick.addLine(to: CGPoint(x: box.minX + 9.5, y: box.minY + 15.5))
        tick.addLine(to: CGPoint(x: box.minX + 16.5, y: box.minY + 7))
        tick.lineWidth = 2.5
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        theme.onAccent.setStroke()
        tick.stroke()
    }

    func symbol(_ name: String, at point: CGPoint, size: CGFloat, _ color: UIColor) {
        guard let rect = markerRect()?.offsetBy(dx: point.x, dy: point.y),
              let image = theme.image(name, size: size)?.withTintColor(color, renderingMode: .alwaysOriginal)
        else { return }
        let place = CGPoint(x: rect.minX, y: rect.midY - image.size.height / 2)
        guard flattensSymbols else { return image.draw(at: place) }
        let settings = UIGraphicsImageRendererFormat()
        settings.scale = 6
        settings.opaque = false
        UIGraphicsImageRenderer(size: image.size, format: settings).image { _ in image.draw(at: .zero) }.draw(at: place)
    }
}
#endif
