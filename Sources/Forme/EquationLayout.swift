#if canImport(CoreText)
import CoreText
import Foundation
import FormeModel

/// A formula measured and ready to draw, in whatever colour is asked for. Lengths are up from its baseline.
struct EquationBox {
    enum Mark {
        case glyph(CGGlyph, CTFont, CGPoint)
        case words(CTLine, CGPoint)
        case rule(CGRect)
        case frame(CGRect, CGFloat)
    }

    var width: CGFloat = 0
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var marks: [Mark] = []
    var height: CGFloat { ascent + descent }

    /// How far its end leans past its width.
    fileprivate var italic: CGFloat = 0
    /// One character, whose scripts go at set heights and not by how tall it is.
    fileprivate var isCharacter = false
    /// Where the middle of an accent goes.
    fileprivate var accent: CGFloat?

    fileprivate mutating func add(_ other: EquationBox, x: CGFloat, y: CGFloat = 0) {
        for mark in other.marks {
            switch mark {
            case .glyph(let glyph, let font, let point): marks.append(.glyph(glyph, font, CGPoint(x: point.x + x, y: point.y + y)))
            case .words(let line, let point): marks.append(.words(line, CGPoint(x: point.x + x, y: point.y + y)))
            case .rule(let rect): marks.append(.rule(rect.offsetBy(dx: x, dy: y)))
            case .frame(let rect, let width): marks.append(.frame(rect.offsetBy(dx: x, dy: y), width))
            }
        }
        ascent = max(ascent, other.ascent + y)
        descent = max(descent, other.descent - y)
    }

    /// Draws it with the start of its baseline at a point, where down is up the numbers as in UIKit.
    func draw(at point: CGPoint, scale: CGFloat = 1, color: CGColor, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        context.setFillColor(color)
        context.setStrokeColor(color)
        for mark in marks {
            switch mark {
            case .glyph(let glyph, let font, let place):
                // Glyphs go by the text matrix, which words leave moved along.
                context.textMatrix = .identity
                CTFontDrawGlyphs(font, [glyph], [place], 1, context)
            case .words(let line, let place):
                context.textPosition = place
                CTLineDraw(line, context)
            case .rule(let rect): context.fill(rect)
            case .frame(let rect, let width): context.stroke(rect, width: width)
            }
        }
        context.restoreGState()
    }
}

/// Sets a formula, by the rules TeX has for it and the measures in the font.
struct EquationLayout {
    /// How big, and whether powers are kept low because there's something above.
    private struct Style {
        enum Level: Int { case display, text, script, scriptScript }
        var level: Level
        var isCramped = false

        var cramped: Style { Style(level: level, isCramped: true) }
        var above: Style { Style(level: level.rawValue < 2 ? .script : .scriptScript, isCramped: isCramped) }
        var below: Style { above.cramped }
        var numerator: Style { Style(level: level == .display ? .text : level == .text ? .script : .scriptScript, isCramped: isCramped) }
        var isDisplay: Bool { level == .display }
        var isSmall: Bool { level.rawValue > 1 }
    }

    private let math: MathFont
    private let size: CGFloat

    /// - Parameter isDisplay: On a line of its own, with sums and fractions at their full size.
    static func box(_ node: EquationNode, size: CGFloat, isDisplay: Bool, font: MathFont = .standard) -> EquationBox {
        var box = EquationLayout(math: font, size: size).box(node, Style(level: isDisplay ? .display : .text)).usable
        box.width = max(box.width + box.italic, 0)
        return box
    }

    // MARK: Measures

    private func em(_ style: Style) -> CGFloat { size * (style.level == .script ? math.scriptScale : style.level == .scriptScript ? math.scriptScriptScale : 1) }
    private func measure(_ measure: MathFont.Measure, _ style: Style) -> CGFloat { math[measure] * em(style) }
    private func axis(_ style: Style) -> CGFloat { measure(.axisHeight, style) }

    // MARK: Glyphs

    private static func glyph(_ text: String, _ font: CTFont) -> CGGlyph? {
        let units = Array(text.utf16)
        guard units.count <= 2 else { return nil }
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) && glyphs[0] != 0 ? glyphs[0] : nil
    }

    private func box(_ glyph: CGGlyph, _ font: CTFont) -> EquationBox {
        var glyph = glyph, bounds = CGRect.zero, advance = CGSize.zero
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bounds, 1)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        var box = EquationBox(width: advance.width, ascent: max(bounds.maxY, 0), descent: max(-bounds.minY, 0), marks: [.glyph(glyph, font, .zero)])
        // A sign that floats above the line, such as a minus, has nothing below it.
        if bounds.minY > 0 { box.descent = -bounds.minY }
        let size = CTFontGetSize(font)
        box.italic = math.italic(glyph) * size
        box.accent = math.accent(glyph).map { $0 * size }
        box.isCharacter = true
        return box
    }

    private func character(_ text: String, _ style: Style) -> EquationBox {
        let font = math.sized(em(style))
        if let glyph = Self.glyph(text, font) { return box(glyph, font) }
        return words(text, font)
    }

    /// Set by the system, which finds another font for anything this one hasn't got.
    private func words(_ text: String, _ font: CTFont) -> EquationBox {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil), bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !bounds.isNull, bounds.height > 0 else { return EquationBox(width: width) }
        return EquationBox(width: width, ascent: max(bounds.maxY, 0), descent: max(-bounds.minY, 0), marks: [.words(line, .zero)])
    }

    /// A character at least so tall, from the font's taller forms, or built from pieces if none is enough.
    private func tall(_ text: String, _ height: CGFloat, _ style: Style) -> EquationBox {
        let size = em(style), font = math.sized(size)
        guard let glyph = Self.glyph(text, font) else { return words(text, font) }
        guard let stretch = math.taller(glyph) else {
            let plain = box(glyph, font)
            return plain.height >= height || plain.height <= 0 || math.hasTable ? plain : stretched(glyph, plain, size, vertical: height / plain.height)
        }
        if let variant = stretch.variants.first(where: { $0.size * size >= height }) ?? (stretch.parts.isEmpty ? stretch.variants.last : nil) { return box(variant.glyph, font) }
        guard !stretch.parts.isEmpty else { return box(glyph, font) }
        let (parts, length) = assembled(stretch.parts, height / size)
        var result = EquationBox(), y: CGFloat = 0
        for (part, start) in parts {
            var glyph = part.glyph, bounds = CGRect.zero, advance = CGSize.zero
            CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bounds, 1)
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
            y = start * size
            result.marks.append(.glyph(glyph, font, CGPoint(x: 0, y: y - bounds.minY)))
            result.width = max(result.width, advance.width)
        }
        result.ascent = length * size
        return result
    }

    /// The same for something wide, such as a brace over a sum.
    private func wide(_ text: String, _ width: CGFloat, _ style: Style, assembling: Bool = true) -> EquationBox {
        let size = em(style), font = math.sized(size)
        guard let glyph = Self.glyph(text, font) else { return words(text, font) }
        let plain = box(glyph, font)
        guard let stretch = math.wider(glyph) else { return plain.width >= width || plain.width <= 0 || !assembling || math.hasTable ? plain : stretched(glyph, plain, size, horizontal: width / plain.width) }
        if !assembling || stretch.parts.isEmpty { return box((stretch.variants.last { $0.size * size <= width } ?? stretch.variants.first)?.glyph ?? glyph, font) }
        if let variant = stretch.variants.first(where: { $0.size * size >= width }) { return box(variant.glyph, font) }
        let (parts, length) = assembled(stretch.parts, width / size)
        var result = EquationBox(width: length * size, descent: -.greatestFiniteMagnitude)
        for (part, start) in parts {
            var glyph = part.glyph, bounds = CGRect.zero
            CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bounds, 1)
            result.marks.append(.glyph(glyph, font, CGPoint(x: start * size - bounds.minX, y: 0)))
            result.ascent = max(result.ascent, bounds.maxY)
            result.descent = max(result.descent, -bounds.minY)
        }
        return result
    }

    /// Where the pieces of something start so that together they're long enough, in ems, overlapping no less than they must.
    private func assembled(_ parts: [MathFont.Part], _ length: CGFloat) -> (parts: [(MathFont.Part, CGFloat)], length: CGFloat) {
        func laid(_ count: Int) -> [MathFont.Part] { parts.flatMap { Array(repeating: $0, count: $0.repeats ? count : 1) } }
        func most(_ list: [MathFont.Part]) -> CGFloat { list.reduce(0) { $0 + $1.advance } - CGFloat(max(list.count - 1, 0)) * math.overlap }
        var count = 0
        while most(laid(count)) < length, count < 400, parts.contains(where: \.repeats) { count += 1 }
        let list = laid(count)
        guard list.count > 1 else { return (list.map { ($0, 0) }, most(list)) }
        // Spread the slack over the joins, as far as each allows.
        let share = max(most(list) - length, 0) / CGFloat(list.count - 1)
        var result: [(MathFont.Part, CGFloat)] = [], place: CGFloat = 0
        for (index, part) in list.enumerated() {
            if index > 0 { place -= min(math.overlap + share, max(min(list[index - 1].end, part.start), math.overlap)) }
            result.append((part, place))
            place += part.advance
        }
        return (result, place)
    }

    /// For a font without taller forms: the same character drawn out.
    private func stretched(_ glyph: CGGlyph, _ plain: EquationBox, _ size: CGFloat, vertical: CGFloat = 1, horizontal: CGFloat = 1) -> EquationBox {
        var matrix = CGAffineTransform(scaleX: horizontal, y: vertical)
        let font = CTFontCreateCopyWithAttributes(math.sized(size), size, &matrix, nil)
        return EquationBox(width: plain.width * horizontal, ascent: plain.ascent * vertical, descent: plain.descent * vertical, marks: [.glyph(glyph, font, .zero)])
    }

    /// Moved up or down so its middle is on the line that fractions are drawn on.
    private func centered(_ box: EquationBox, _ style: Style) -> EquationBox {
        var result = EquationBox(width: box.width, ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude)
        result.add(box, x: 0, y: axis(style) - (box.ascent - box.descent) / 2)
        (result.italic, result.accent) = (box.italic, box.accent)
        return result
    }

    // MARK: Rows

    private static func role(_ node: EquationNode) -> EquationNode.Role? {
        switch node {
        case .symbol(_, let role, _), .big(_, _, let role), .role(_, let role): role
        case .function, .large: .large
        case .scripts(let base, _, _), .accent(let base, _, _), .hidden(let base): base == .nothing ? .ordinary : role(base)
        case .fenced: .inner
        case .arrow: .relation
        case .space: nil
        case .styled(let node, _): role(node) == .large ? .large : .ordinary
        case .stacked(let node, _, _): role(node)
        case .row(let nodes): nodes.count == 1 ? role(nodes[0]) : .ordinary
        default: .ordinary
        }
    }

    /// In eighteenths of an em. Those that are negative go when it's small.
    private static func space(_ left: EquationNode.Role, _ right: EquationNode.Role) -> CGFloat {
        let kinds: [EquationNode.Role] = [.ordinary, .large, .binary, .relation, .open, .close, .punctuation, .inner]
        let table: [[CGFloat]] = [
            [0, 3, -4, -5, 0, 0, 0, -3],
            [3, 3, 0, -5, 0, 0, 0, -3],
            [-4, -4, 0, 0, -4, 0, 0, -4],
            [-5, -5, 0, 0, -5, 0, 0, -5],
            [0, 0, 0, 0, 0, 0, 0, 0],
            [0, 3, -4, -5, 0, 0, 0, -3],
            [-3, -3, 0, -3, -3, -3, -3, -3],
            [-3, 3, -4, -5, -3, 0, -3, -3],
        ]
        return table[kinds.firstIndex(of: left)!][kinds.firstIndex(of: right)!]
    }

    private func row(_ nodes: [EquationNode], _ style: Style, after: EquationNode.Role? = nil) -> EquationBox {
        // Braces that only hold something together don't come between it and the rest.
        let nodes = nodes.flatMap { node -> [EquationNode] in if case .row(let inner) = node { inner } else { [node] } }
        if nodes.count == 1, after == nil { return box(nodes[0], style) }
        var roles = nodes.map(Self.role)
        // A sign with nothing to join is only a sign, as in -1.
        var last = after
        for index in roles.indices {
            guard let role = roles[index] else { continue }
            if role == .binary, last == nil || [.binary, .large, .relation, .open, .punctuation].contains(last!) { roles[index] = .ordinary }
            if let before = roles[..<index].lastIndex(where: { $0 != nil }), roles[before] == .binary, [.relation, .close, .punctuation].contains(role) { roles[before] = .ordinary }
            last = roles[index]
        }
        if let end = roles.lastIndex(where: { $0 != nil }), roles[end] == .binary { roles[end] = .ordinary }
        var result = EquationBox(ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude), previous = after, x: CGFloat = 0, lean: CGFloat = 0
        for (node, role) in zip(nodes, roles) {
            let part = box(node, style)
            if let role {
                if let previous {
                    let space = Self.space(previous, role)
                    if space > 0 || !style.isSmall { x += abs(space) / 18 * em(style) }
                    // A leaning letter shouldn't touch an upright one or a bracket.
                    if lean > 0, role != .ordinary || part.italic == 0 { x += lean * (space == 0 ? 1 : 0.4) }
                }
                previous = role
                lean = part.italic
            }
            result.add(part, x: x)
            x += part.width
        }
        if nodes.isEmpty { (result.ascent, result.descent) = (0, 0) }
        result.width = max(x, 0)
        result.italic = lean
        return result
    }

    // MARK: Everything else

    private func box(_ node: EquationNode, _ style: Style) -> EquationBox {
        switch node {
        case .row(let nodes): return row(nodes, style)
        case .symbol(let text, _, let font):
            let box = character(font.styled(text), style)
            return box
        case .function(let name, _): return words(name.replacingOccurrences(of: " ", with: "\u{2006}"), math.sized(em(style)))
        case .text(let text, let font): return words(font == .upright ? text : font.styled(text), math.sized(em(style)))
        case .space(let ems): return EquationBox(width: ems * em(style), ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude).usable
        case .large(let sign, _):
            guard style.isDisplay else { return centered(character(sign, style), style) }
            return centered(tall(sign, math.largeHeight * em(style), style), style)
        case .scripts(let base, let below, let above): return scripts(base, below, above, style)
        case .fraction(let top, let bottom, let hasLine): return fraction(top, bottom, hasLine, style)
        case .root(let content, let index): return root(content, index, style)
        case .fenced(let left, let parts, let middles, let right): return fenced(left, parts, middles, right, style)
        case .big(let text, let step, _):
            guard !text.isEmpty else { return EquationBox() }
            return centered(tall(text, [1.2, 1.8, 2.4, 3][min(max(step, 1), 4) - 1] * em(style), style), style)
        case .grid(let rows, let kind, let rules): return grid(rows, kind, rules, style)
        case .accent(let base, let mark, let stretches): return accent(base, mark, stretches, style)
        case .line(let base, let isAbove):
            let inside = box(base, isAbove ? style.cramped : style), thickness = measure(isAbove ? .overbarRuleThickness : .underbarRuleThickness, style)
            var result = inside
            result.isCharacter = false
            if isAbove {
                let y = inside.ascent + measure(.overbarVerticalGap, style)
                result.marks.append(.rule(CGRect(x: 0, y: y, width: inside.width, height: thickness)))
                result.ascent = y + thickness + measure(.overbarExtraAscender, style)
            } else {
                let y = max(inside.descent, 0) + measure(.underbarVerticalGap, style) + thickness
                result.marks.append(.rule(CGRect(x: 0, y: -y, width: inside.width, height: thickness)))
                result.descent = y + measure(.underbarExtraDescender, style)
            }
            return result
        case .brace(let base, let isAbove): return brace(base, isAbove, style)
        case .stacked(let base, let above, let below): return limits(box(base, style), below, above, style)
        case .arrow(let sign, let above, let below):
            let above = above.map { box($0, style.above) }, below = below.map { box($0, style.below) }
            let needed = max(above?.width ?? 0, below?.width ?? 0) + 0.7 * em(style), arrow = wide(sign, max(needed, 1.2 * em(style)), style)
            var result = EquationBox(width: arrow.width, ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude)
            result.add(arrow, x: 0)
            let gap = measure(.stretchStackGapAboveMin, style)
            if let above { result.add(above, x: (arrow.width - above.width) / 2, y: arrow.ascent + gap + max(above.descent, 0)) }
            if let below { result.add(below, x: (arrow.width - below.width) / 2, y: -max(arrow.descent, 0) - gap - below.ascent) }
            return result
        case .styled(let node, let isDisplay): return box(node, Style(level: isDisplay ? .display : .text, isCramped: style.isCramped))
        case .boxed(let node):
            let inside = box(node, style), gap = 0.3 * em(style), thickness = measure(.fractionRuleThickness, style)
            var result = EquationBox(width: inside.width + gap * 2)
            result.add(inside, x: gap)
            result.marks.append(.frame(CGRect(x: thickness / 2, y: -result.descent - gap, width: result.width - thickness, height: result.height + gap * 2), thickness))
            (result.ascent, result.descent) = (result.ascent + gap + thickness / 2, result.descent + gap + thickness / 2)
            return result
        case .hidden(let node):
            var result = box(node, style)
            result.marks = []
            return result
        case .role(let node, _): return box(node, style)
        }
    }

    private func scripts(_ base: EquationNode, _ below: EquationNode?, _ above: EquationNode?, _ style: Style) -> EquationBox {
        var takesLimits = false
        switch base {
        case .large(_, let limits), .function(_, let limits): takesLimits = limits && style.isDisplay
        // On a line of words too, as there's nowhere else for them to go.
        case .brace: takesLimits = true
        case .role(_, .large): takesLimits = style.isDisplay
        default: break
        }
        if takesLimits { return limits(box(base, style), below, above, style, lean: true) }
        var inside = box(base, style)
        // Primes are as big as they're meant to be, and as high.
        var above = above, primes = 0
        if case .row(let nodes)? = above, let rest = nodes.firstIndex(where: { $0 != Self.prime }), rest > 0 { (primes, above) = (rest, .row(Array(nodes[rest...]))) } else if above == Self.prime { (primes, above) = (1, nil) } else if case .row(let nodes)? = above, !nodes.isEmpty, nodes.allSatisfy({ $0 == Self.prime }) { (primes, above) = (nodes.count, nil) }
        let isCharacter = inside.isCharacter
        var result = inside, end = inside.width
        if primes > 0 {
            let mark = character(["′", "″", "‴"][min(primes, 3) - 1], style)
            result.add(mark, x: end + inside.italic * 0.8)
            inside.width = end + inside.italic * 0.8 + mark.width
            inside.italic = 0
            // What's below still goes right beside the letter.
            if below == nil { end = inside.width }
        }
        let small = style.above
        let top = above.map { box($0, small) }, bottom = below.map { box($0, style.below) }
        var up: CGFloat = 0, down: CGFloat = 0
        if let top {
            up = max(measure(style.isCramped ? .superscriptShiftUpCramped : .superscriptShiftUp, style), isCharacter ? 0 : inside.ascent - measure(.superscriptBaselineDropMax, style),
                     max(top.descent, 0) + measure(.superscriptBottomMin, style))
        }
        if let bottom {
            down = max(measure(.subscriptShiftDown, style), isCharacter ? 0 : inside.descent + measure(.subscriptBaselineDropMin, style), bottom.ascent - measure(.subscriptTopMax, style))
        }
        if let top, let bottom {
            let gap = (up - max(top.descent, 0)) - (bottom.ascent - down), least = measure(.subSuperscriptGapMin, style)
            if gap < least {
                let raise = min(max(measure(.superscriptBottomMaxWithSubscript, style) - (up - max(top.descent, 0)), 0), least - gap)
                up += raise
                down += least - gap - raise
            }
        }
        // An integral leans over what's below it, and its width allows for that already.
        var tuck: CGFloat = 0
        if case .large = base { (tuck, inside.italic) = (inside.italic, 0) }
        let after = measure(.spaceAfterScript, style)
        var width = inside.width
        if let top {
            result.add(top, x: inside.width + inside.italic, y: up)
            width = max(width, inside.width + inside.italic + top.width + after)
        }
        if let bottom {
            result.add(bottom, x: end - tuck, y: -down)
            width = max(width, end - tuck + bottom.width + after)
        }
        result.width = width
        (result.italic, result.isCharacter, result.accent) = (0, false, nil)
        return result
    }

    private static let prime = EquationNode.symbol("′", .ordinary, .upright)

    private func limits(_ base: EquationBox, _ below: EquationNode?, _ above: EquationNode?, _ style: Style, lean: Bool = false) -> EquationBox {
        let top = above.map { box($0, style.above) }, bottom = below.map { box($0, style.below) }, italic = lean ? base.italic / 2 : 0
        let middle = max(base.width, (top?.width ?? 0) + italic * 2, (bottom?.width ?? 0) + italic * 2) / 2
        var result = EquationBox(width: middle * 2, ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude)
        result.add(base, x: middle - base.width / 2)
        if let top {
            let y = base.ascent + max(measure(.upperLimitGapMin, style) + max(top.descent, 0), measure(.upperLimitBaselineRiseMin, style))
            result.add(top, x: middle - top.width / 2 + italic, y: y)
        }
        if let bottom {
            let y = max(base.descent, 0) + max(measure(.lowerLimitGapMin, style) + bottom.ascent, measure(.lowerLimitBaselineDropMin, style))
            result.add(bottom, x: middle - bottom.width / 2 - italic, y: -y)
        }
        return result
    }

    private func fraction(_ top: EquationNode, _ bottom: EquationNode, _ hasLine: Bool, _ style: Style) -> EquationBox {
        let top = box(top, style.numerator), bottom = box(bottom, style.numerator.cramped), isDisplay = style.isDisplay
        let thickness = hasLine ? measure(.fractionRuleThickness, style) : 0, axis = axis(style)
        var up = measure(hasLine ? isDisplay ? .fractionNumeratorDisplayStyleShiftUp : .fractionNumeratorShiftUp : isDisplay ? .stackTopDisplayStyleShiftUp : .stackTopShiftUp, style)
        var down = measure(hasLine ? isDisplay ? .fractionDenominatorDisplayStyleShiftDown : .fractionDenominatorShiftDown : isDisplay ? .stackBottomDisplayStyleShiftDown : .stackBottomShiftDown, style)
        let topBottom = max(top.descent, 0)
        if hasLine {
            up = max(up, axis + thickness / 2 + measure(isDisplay ? .fractionNumDisplayStyleGapMin : .fractionNumeratorGapMin, style) + topBottom)
            down = max(down, thickness / 2 - axis + measure(isDisplay ? .fractionDenomDisplayStyleGapMin : .fractionDenominatorGapMin, style) + bottom.ascent)
        } else {
            let gap = (up - topBottom) - (bottom.ascent - down), least = measure(isDisplay ? .stackDisplayStyleGapMin : .stackGapMin, style)
            if gap < least { up += (least - gap) / 2; down += (least - gap) / 2 }
        }
        // A little room at each end, so two fractions side by side stay two.
        let side = hasLine ? 0.1 * em(style) : 0, inner = max(top.width, bottom.width) + side
        var result = EquationBox(width: inner + side * 2)
        result.add(top, x: side + (inner - top.width) / 2, y: up)
        result.add(bottom, x: side + (inner - bottom.width) / 2, y: -down)
        if hasLine { result.marks.append(.rule(CGRect(x: side, y: axis - thickness / 2, width: inner, height: thickness))) }
        return result
    }

    private func root(_ content: EquationNode, _ index: EquationNode?, _ style: Style) -> EquationBox {
        let inside = box(content, style.cramped), thickness = measure(.radicalRuleThickness, style)
        // Never shorter than a letter, so that roots in a row match.
        let ascent = max(inside.ascent, math.xHeight * em(style)), descent = max(inside.descent, 0)
        var gap = measure(style.isDisplay ? .radicalDisplayStyleVerticalGap : .radicalVerticalGap, style)
        let sign = tall("√", ascent + descent + gap + thickness, style)
        // Whatever the sign has to spare goes above and below alike.
        gap += max(sign.height - (ascent + descent + gap + thickness), 0) / 2
        let top = ascent + gap + thickness
        var result = EquationBox()
        var x: CGFloat = 0
        if let index {
            let small = box(index, Style(level: .scriptScript)), before = measure(.radicalKernBeforeDegree, style), after = measure(.radicalKernAfterDegree, style)
            let y = top - sign.height + math.radicalRaise * sign.height + max(small.descent, 0)
            let left = max(before, 0)
            result.add(small, x: left, y: y)
            x = max(left + small.width + after, 0)
        }
        result.add(sign, x: x, y: top - sign.ascent)
        result.marks.append(.rule(CGRect(x: x + sign.width, y: top - thickness, width: inside.width + 0.06 * em(style), height: thickness)))
        result.add(inside, x: x + sign.width)
        result.width = x + sign.width + inside.width + 0.1 * em(style)
        result.ascent = max(result.ascent, top + measure(.radicalExtraAscender, style))
        return result
    }

    private func fenced(_ left: String, _ parts: [EquationNode], _ middles: [String], _ right: String, _ style: Style) -> EquationBox {
        let parts = parts.map { box($0, style) }, axis = axis(style)
        // Tall enough to reach nearly as far as what's inside, both up and down from the middle.
        let reach = max((parts.map(\.ascent).max() ?? 0) - axis, (parts.map(\.descent).max() ?? 0) + axis, 0)
        let height = max(reach * 2 * 0.92, reach * 2 - 0.4 * em(style), 0.9 * em(style))
        func bracket(_ text: String) -> EquationBox { text.isEmpty ? EquationBox(width: 0.12 * em(style)) : centered(tall(text, height, style), style) }
        var result = EquationBox(ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude), x: CGFloat = 0
        func put(_ box: EquationBox) {
            result.add(box, x: x)
            x += box.width
        }
        put(bracket(left))
        for (index, part) in parts.enumerated() {
            if index > 0 { x += 0.17 * em(style); put(bracket(middles[index - 1])); x += 0.17 * em(style) }
            put(part)
            x += part.italic
        }
        put(bracket(right))
        result.width = x
        return result
    }

    private func grid(_ rows: [[EquationNode]], _ kind: EquationNode.GridStyle, _ rules: EquationNode.Rules, _ style: Style) -> EquationBox {
        let em = em(style), columns = rows.map(\.count).max() ?? 0
        guard columns > 0 else { return EquationBox() }
        let inner: Style = switch kind { case .aligned: Style(level: .display, isCramped: style.isCramped); case .small, .stacked: Style(level: style.isSmall ? .scriptScript : .script); default: Style(level: style.isSmall ? style.level : .text) }
        let cells = rows.map { cells in
            cells.enumerated().map { column, cell -> EquationBox in
                // After the point where they meet, a sign has something before it, if in another column.
                guard kind == .aligned, column % 2 == 1 else { return box(cell, inner) }
                return row([cell], inner, after: .ordinary)
            }
        }
        let widths = (0..<columns).map { column in cells.map { $0.indices.contains(column) ? $0[column].width : 0 }.max() ?? 0 }
        let isTight = kind == .small || kind == .stacked, step = self.em(inner)
        let between: CGFloat = kind == .small ? 0.5 * step : em
        func gap(_ column: Int) -> CGFloat { column == 0 ? 0 : kind == .aligned ? column % 2 == 1 ? 0 : em * 2 : between }
        func alignment(_ column: Int) -> EquationNode.Alignment {
            switch kind {
            case .aligned: columns == 1 ? .left : column % 2 == 0 ? .right : .left
            case .cases: .left
            case .table(let columns): columns.indices.contains(column) ? columns[column] : columns.last ?? .center
            case .small, .stacked: .center
            }
        }
        var lefts: [CGFloat] = [], x: CGFloat = 0
        for column in 0..<columns {
            x += gap(column)
            lefts.append(x)
            x += widths[column]
        }
        // Lines as far apart as those of a paragraph, or more if they're tall.
        let least = isTight ? (0.72 * step, 0.22 * step) : (0.84 * em, 0.36 * em), extra = isTight ? 0.12 * step : kind == .aligned ? 0.35 * em : kind == .cases ? 0.18 * em : 0.12 * em
        var baselines: [CGFloat] = [], tops: [CGFloat] = [], bottoms: [CGFloat] = [], y: CGFloat = 0
        for row in cells {
            y += baselines.isEmpty ? 0 : extra
            tops.append(y)
            y += max(row.map(\.ascent).max() ?? 0, least.0)
            baselines.append(y)
            y += max(row.map(\.descent).max() ?? 0, least.1)
            bottoms.append(y)
        }
        var result = EquationBox(width: x)
        let top = y / 2 + axis(style)
        for (row, baseline) in zip(cells, baselines) {
            for (column, cell) in row.enumerated() {
                let spare = widths[column] - cell.width
                result.add(cell, x: lefts[column] + (alignment(column) == .left ? 0 : alignment(column) == .right ? spare : spare / 2), y: top - baseline)
            }
        }
        // Only as tall as what's in it, or a bracket around it would stand out.
        let thickness = measure(.fractionRuleThickness, style), (ascent, descent) = (result.ascent, result.descent)
        let left = rules.columns.contains(0) ? -0.35 * em : 0, right = result.width + (rules.columns.contains(columns) ? 0.35 * em : 0)
        for row in rules.rows {
            // Half way between the bottom of one row and the top of the next.
            let y = row == 0 ? ascent + 0.32 * em : row < tops.count ? top - (tops[row] + bottoms[row - 1]) / 2 : -descent - 0.32 * em
            result.marks.append(.rule(CGRect(x: left, y: y - thickness / 2, width: right - left, height: thickness)))
            (result.ascent, result.descent) = (max(result.ascent, y + thickness / 2), max(result.descent, thickness / 2 - y))
        }
        for column in rules.columns {
            let x = column == 0 ? left : column < columns ? lefts[column] - gap(column) / 2 : right
            result.marks.append(.rule(CGRect(x: x - thickness / 2, y: -result.descent, width: thickness, height: result.height)))
        }
        return rules.columns.contains(0) || rules.columns.contains(columns) ? padded(result, 0.4 * em) : result
    }

    private func padded(_ box: EquationBox, _ side: CGFloat) -> EquationBox {
        var result = EquationBox(width: box.width + side * 2, ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude)
        result.add(box, x: side)
        return result
    }

    private func accent(_ base: EquationNode, _ mark: String, _ stretches: Bool, _ style: Style) -> EquationBox {
        let isLetter: Bool = if case .symbol = base { true } else { false }
        var base = base
        // A letter gives up its dot to an accent.
        if case .symbol(let text, let role, let font) = base, text == "i" || text == "j", !stretches { base = .symbol(text == "i" ? "ı" : "ȷ", role, font) }
        let inside = box(base, style.cramped)
        let sign = stretches ? wide(mark, inside.width, style, assembling: mark == "\u{20D7}" || mark == "\u{20D6}") : character(mark, style)
        var left: CGFloat = 0, right: CGFloat = sign.width, bottom: CGFloat = 0
        for case .glyph(var glyph, let font, let place) in sign.marks {
            var bounds = CGRect.zero
            CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bounds, 1)
            (left, right) = sign.marks.count == 1 ? (bounds.minX, bounds.maxX) : (min(left, place.x + bounds.minX), max(right, place.x + bounds.maxX))
            bottom = bounds.minY
        }
        let middle = isLetter ? inside.accent ?? (inside.width + inside.italic) / 2 : inside.width / 2
        let onMark = !stretches ? sign.accent ?? (left + right) / 2 : (left + right) / 2
        // The marks are drawn to sit over a small letter, so they go up by however much taller this one is.
        let lift = math.hasTable ? inside.ascent - min(inside.ascent, measure(.accentBaseHeight, style)) : inside.ascent - bottom + 0.08 * em(style)
        var result = inside
        let x = middle - onMark
        result.add(sign, x: x, y: lift)
        result.isCharacter = inside.isCharacter
        // Over a narrow letter some reach out on both sides.
        if x + left < 0, stretches || !isLetter {
            var moved = EquationBox(width: inside.width - (x + left), ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude)
            moved.add(result, x: -(x + left))
            return moved
        }
        return result
    }

    private func brace(_ base: EquationNode, _ isAbove: Bool, _ style: Style) -> EquationBox {
        let inside = box(base, style), brace = wide(isAbove ? "⏞" : "⏟", inside.width, style), gap = 0.12 * em(style), width = max(inside.width, brace.width)
        var result = EquationBox(width: width, ascent: -.greatestFiniteMagnitude, descent: -.greatestFiniteMagnitude)
        result.add(inside, x: (width - inside.width) / 2)
        // Its descent is less than nothing when it's drawn up where it would go over a letter.
        result.add(brace, x: (width - brace.width) / 2, y: isAbove ? inside.ascent + gap + brace.descent : -max(inside.descent, 0) - gap - brace.ascent)
        return result
    }
}

private extension EquationBox {
    /// With nothing in it, it's no height at all.
    var usable: EquationBox {
        var box = self
        if ascent == -.greatestFiniteMagnitude { (box.ascent, box.descent) = (0, 0) }
        return box
    }
}
#endif
