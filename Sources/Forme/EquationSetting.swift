#if canImport(UIKit)
import FormeModel
import UIKit

/// A formula set to go with some words. They're asked for with every layout, so the last few hundred are kept.
struct EquationSetting {
    let equation: Equation
    /// Nil if the source can't be read, which is then shown instead.
    let box: EquationBox?

    private struct Key: Hashable {
        var source: String
        var size: CGFloat
        var isDisplay: Bool
    }
    @MainActor private static var known: [Key: EquationSetting] = [:]

    /// - Parameter font: That of the words around it. Its small letters and the formula's are made as tall as each other.
    @MainActor static func of(_ source: String, with font: UIFont, isDisplay: Bool) -> EquationSetting {
        let math = MathFont.standard, ratio = math.xHeight > 0 && font.xHeight > 0 ? font.xHeight / font.pointSize / math.xHeight : 1
        let key = Key(source: source, size: (font.pointSize * min(max(ratio, 0.9), 1.2) * 4).rounded() / 4, isDisplay: isDisplay)
        if let setting = known[key] { return setting }
        if known.count > 400 { known = [:] }
        let equation = Equation(source)
        let setting = EquationSetting(equation: equation, box: equation.content.map { EquationLayout.box($0, size: key.size, isDisplay: isDisplay) })
        known[key] = setting
        return setting
    }

    /// The source, for one that can't be shown.
    static func plain(_ source: String, with font: UIFont, color: UIColor) -> [NSAttributedString.Key: Any] {
        [.font: UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.88, weight: .regular), .foregroundColor: color, .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue, .underlineColor: UIColor.systemRed]
    }
}

// MARK: - Within a line

/// Holds a formula's place in a line, and says how big it is.
final class InlineEquationAttachment: NSTextAttachment {
    static let side: CGFloat = 1
    let box: EquationBox

    init(_ box: EquationBox) {
        self.box = box
        super.init(data: nil, ofType: nil)
        // Without a picture of its own the system draws a file icon. `BlockFragment` draws the formula.
        image = UIImage()
    }

    required init?(coder: NSCoder) {
        box = EquationBox()
        super.init(coder: coder)
    }

    /// One too wide for the column is made to fit, as a line can't be scrolled.
    func scale(_ style: NSParagraphStyle?, column: CGFloat) -> CGFloat {
        let room = column - (style?.headIndent ?? 0) + min(style?.tailIndent ?? 0, 0) - Self.side * 2
        return room > 20 && box.width > room ? room / box.width : 1
    }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?,
                                   proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let scale = scale(attributes[.paragraphStyle] as? NSParagraphStyle, column: textContainer?.size.width ?? proposedLineFragment.width)
        return CGRect(x: 0, y: -box.descent * scale, width: box.width * scale + Self.side * 2, height: max(box.height, 1) * scale)
    }
}

/// Shows formulas where the text has their source.
///
/// The text itself isn't touched, so copying, searching, undoing and merging all go on working with the source. Only the
/// paragraph that's laid out is different: a picture's place, then as many characters that take up no room as it takes to
/// come out as long. Those join on to what's before them, as in an emoji made of several, so to the system the whole
/// formula is one character, and the caret goes past it in one step.
@MainActor
enum InlineEquations {
    /// A zero width joiner. Others that take up no room, such as variation selectors, make iOS 18 forget how tall the
    /// formula is, and lines run into each other.
    private static let filler = "\u{200D}"

    static func paragraph(_ text: NSAttributedString, _ range: NSRange) -> NSTextParagraph? {
        var shown: NSMutableAttributedString?
        guard range.length > 1 else { return nil }
        eachRun(in: text, range) { run, pieces, attributes in
            guard (attributes[.block] as? BlockInfo)?.kind != .code else { return }
            let font = attributes[.font] as? UIFont ?? .preferredFont(forTextStyle: .body), color = attributes[.foregroundColor] as? UIColor ?? .label
            let copy = shown ?? NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
            for piece in pieces {
                let place = NSRange(location: run.location - range.location + piece.range.location, length: piece.range.length), setting = EquationSetting.of(piece.source, with: font, isDisplay: false)
                guard let box = setting.box else { copy.addAttributes(EquationSetting.plain(piece.source, with: font, color: color), range: place); continue }
                copy.replaceCharacters(in: place, with: BlockText.object + String(repeating: filler, count: place.length - 1))
                // Under a fraction it would be in the way.
                copy.removeAttribute(.underlineStyle, range: place)
                copy.addAttribute(.attachment, value: InlineEquationAttachment(box), range: NSRange(location: place.location, length: 1))
            }
            shown = copy
        }
        return shown.map(NSTextParagraph.init(attributedString:))
    }

    /// The runs that are whole formulas, each with where they are in it.
    private static func eachRun(in text: NSAttributedString, _ range: NSRange, _ body: (NSRange, [(range: NSRange, source: String)], [NSAttributedString.Key: Any]) -> Void) {
        text.enumerateAttribute(.styles, in: range) { value, run, _ in
            guard (value as? Set<TextStyle>)?.contains(.equation) == true, let pieces = InlineEquation.pieces(in: (text.string as NSString).substring(with: run)) else { return }
            body(run, pieces, text.attributes(at: run.location, effectiveRange: nil))
        }
    }

    /// Where the formulas in a stretch of the text are, dollar signs included.
    static func places(in text: NSAttributedString, _ range: NSRange) -> [(range: NSRange, source: String)] {
        var places: [(NSRange, String)] = []
        eachRun(in: text, range) { run, pieces, _ in places += pieces.map { (NSRange(location: run.location + $0.range.location, length: $0.range.length), $0.source) } }
        return places
    }
}

extension BlockFragment {
    func drawEquations(at point: CGPoint, in context: CGContext) {
        for line in textLineFragments {
            let text = line.attributedString
            text.enumerateAttribute(.attachment, in: NSIntersectionRange(line.characterRange, NSRange(location: 0, length: text.length))) { value, range, _ in
                guard let attachment = value as? InlineEquationAttachment else { return }
                let place = line.locationForCharacter(at: range.location), scale = attachment.scale(text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle, column: columnWidth)
                let color = text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor ?? theme.text
                attachment.box.draw(at: CGPoint(x: point.x + line.typographicBounds.minX + place.x + InlineEquationAttachment.side, y: point.y + line.typographicBounds.minY + place.y), scale: scale, color: color.cgColor, in: context)
            }
        }
    }
}
#endif
