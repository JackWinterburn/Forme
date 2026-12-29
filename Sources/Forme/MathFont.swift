#if canImport(CoreText)
import CoreText
import Foundation

/// A font for formulas, with what its MATH table says about how to set them: how far up a power goes, how thick a line is,
/// and the taller forms of a bracket. STIX Two Math comes with iOS, iPadOS and macOS.
///
/// If it's ever missing, or for another font without the table, sensible measures and stretched brackets stand in.
final class MathFont: @unchecked Sendable {
    static let standard = MathFont("STIXTwoMath-Regular") ?? MathFont("STIXGeneral-Regular") ?? MathFont(CTFontCreateWithName("TimesNewRomanPSMT" as CFString, 1000, nil))

    /// Its measures, all as parts of an em.
    enum Measure: Int {
        case axisHeight = 1, accentBaseHeight, flattenedAccentBaseHeight, subscriptShiftDown, subscriptTopMax, subscriptBaselineDropMin, superscriptShiftUp, superscriptShiftUpCramped
        case superscriptBottomMin, superscriptBaselineDropMax, subSuperscriptGapMin, superscriptBottomMaxWithSubscript, spaceAfterScript, upperLimitGapMin, upperLimitBaselineRiseMin
        case lowerLimitGapMin, lowerLimitBaselineDropMin, stackTopShiftUp, stackTopDisplayStyleShiftUp, stackBottomShiftDown, stackBottomDisplayStyleShiftDown, stackGapMin
        case stackDisplayStyleGapMin, stretchStackTopShiftUp, stretchStackBottomShiftDown, stretchStackGapAboveMin, stretchStackGapBelowMin, fractionNumeratorShiftUp
        case fractionNumeratorDisplayStyleShiftUp, fractionDenominatorShiftDown, fractionDenominatorDisplayStyleShiftDown, fractionNumeratorGapMin, fractionNumDisplayStyleGapMin
        case fractionRuleThickness, fractionDenominatorGapMin, fractionDenomDisplayStyleGapMin, skewedFractionHorizontalGap, skewedFractionVerticalGap, overbarVerticalGap
        case overbarRuleThickness, overbarExtraAscender, underbarVerticalGap, underbarRuleThickness, underbarExtraDescender, radicalVerticalGap, radicalDisplayStyleVerticalGap
        case radicalRuleThickness, radicalExtraAscender, radicalKernBeforeDegree, radicalKernAfterDegree
    }

    struct Part {
        var glyph: CGGlyph
        var start: CGFloat, end: CGFloat, advance: CGFloat
        /// Can be left out, or used as often as needed.
        var repeats: Bool
    }

    struct Stretch {
        var variants: [(glyph: CGGlyph, size: CGFloat)] = []
        var parts: [Part] = []
    }

    let name: String
    let hasTable: Bool
    private let font: CTFont
    private let unitsPerEm: CGFloat
    private var measures: [CGFloat] = []
    private(set) var scriptScale: CGFloat = 0.7, scriptScriptScale: CGFloat = 0.55
    /// How tall a sum is on a line of its own.
    private(set) var largeHeight: CGFloat = 1.3
    private(set) var radicalRaise: CGFloat = 0.6
    private(set) var overlap: CGFloat = 0.02
    private var italics: [CGGlyph: CGFloat] = [:], accents: [CGGlyph: CGFloat] = [:]
    private var tall: [CGGlyph: Stretch] = [:], wide: [CGGlyph: Stretch] = [:]
    /// The height of an x and a capital, for matching the words around it.
    let xHeight: CGFloat

    convenience init?(_ name: String) {
        let font = CTFontCreateWithName(name as CFString, 1000, nil)
        guard CTFontCopyPostScriptName(font) as String == name else { return nil }
        self.init(font)
    }

    init(_ font: CTFont) {
        self.font = font
        name = CTFontCopyPostScriptName(font) as String
        let units = max(CGFloat(CTFontGetUnitsPerEm(font)), 1)
        unitsPerEm = units
        xHeight = CTFontGetXHeight(font) / CTFontGetSize(font)
        let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableMATH), []).map { Reader(data: $0 as Data, unitsPerEm: units) }
        hasTable = table != nil
        if let table { read(table) }
    }

    // MARK: Asking

    subscript(_ measure: Measure) -> CGFloat { measures.indices.contains(measure.rawValue) ? measures[measure.rawValue] : Self.usual[measure] ?? 0.1 }

    /// From how TeX sets its own fonts.
    private static let usual: [Measure: CGFloat] = [
        .axisHeight: 0.25, .accentBaseHeight: 0.45, .subscriptShiftDown: 0.2, .subscriptTopMax: 0.36, .subscriptBaselineDropMin: 0.1, .superscriptShiftUp: 0.38, .superscriptShiftUpCramped: 0.29,
        .superscriptBottomMin: 0.11, .superscriptBaselineDropMax: 0.25, .subSuperscriptGapMin: 0.2, .superscriptBottomMaxWithSubscript: 0.36, .spaceAfterScript: 0.05, .upperLimitGapMin: 0.13,
        .upperLimitBaselineRiseMin: 0.2, .lowerLimitGapMin: 0.13, .lowerLimitBaselineDropMin: 0.6, .stackTopShiftUp: 0.44, .stackTopDisplayStyleShiftUp: 0.68, .stackBottomShiftDown: 0.35,
        .stackBottomDisplayStyleShiftDown: 0.69, .stackGapMin: 0.12, .stackDisplayStyleGapMin: 0.28, .stretchStackGapAboveMin: 0.13, .stretchStackGapBelowMin: 0.13, .fractionNumeratorShiftUp: 0.39,
        .fractionNumeratorDisplayStyleShiftUp: 0.68, .fractionDenominatorShiftDown: 0.35, .fractionDenominatorDisplayStyleShiftDown: 0.69, .fractionNumeratorGapMin: 0.05, .fractionNumDisplayStyleGapMin: 0.12,
        .fractionRuleThickness: 0.05, .fractionDenominatorGapMin: 0.05, .fractionDenomDisplayStyleGapMin: 0.12, .overbarVerticalGap: 0.12, .overbarRuleThickness: 0.05, .overbarExtraAscender: 0.05,
        .underbarVerticalGap: 0.12, .underbarRuleThickness: 0.05, .underbarExtraDescender: 0.05, .radicalVerticalGap: 0.06, .radicalDisplayStyleVerticalGap: 0.14, .radicalRuleThickness: 0.05,
        .radicalExtraAscender: 0.05, .radicalKernBeforeDegree: 0.27, .radicalKernAfterDegree: -0.55,
    ]

    /// How far a glyph leans out past its width, as an f does.
    func italic(_ glyph: CGGlyph) -> CGFloat { italics[glyph] ?? 0 }
    /// Where the middle of an accent goes.
    func accent(_ glyph: CGGlyph) -> CGFloat? { accents[glyph] }
    func taller(_ glyph: CGGlyph) -> Stretch? { tall[glyph] }
    func wider(_ glyph: CGGlyph) -> Stretch? { wide[glyph] }

    private let lock = NSLock()
    private var sizes: [CGFloat: CTFont] = [:]

    func sized(_ size: CGFloat) -> CTFont {
        lock.withLock {
            if let font = sizes[size] { return font }
            if sizes.count > 60 { sizes = [:] }
            let font = CTFontCreateCopyWithAttributes(font, size, nil, nil)
            sizes[size] = font
            return font
        }
    }

    // MARK: Reading the table

    /// Big-endian numbers from the table. Anything outside it reads as nothing, so a damaged font does no harm.
    private struct Reader {
        let data: Data, unitsPerEm: CGFloat
        func word(_ at: Int) -> Int { at >= 0 && at + 1 < data.count ? Int(data[data.startIndex + at]) << 8 | Int(data[data.startIndex + at + 1]) : 0 }
        func signed(_ at: Int) -> Int { Int(Int16(truncatingIfNeeded: word(at))) }
        func ems(_ at: Int) -> CGFloat { CGFloat(signed(at)) / unitsPerEm }

        func coverage(_ at: Int) -> [CGGlyph] {
            let count = word(at + 2)
            if word(at) == 1 { return (0..<count).map { CGGlyph(word(at + 4 + $0 * 2)) } }
            return (0..<count).flatMap { index -> [CGGlyph] in
                let start = word(at + 4 + index * 6), end = word(at + 6 + index * 6)
                return start <= end ? (start...end).map { CGGlyph($0) } : []
            }
        }

        /// Glyphs with a number each.
        func values(_ at: Int) -> [CGGlyph: CGFloat] {
            Dictionary(zip(coverage(at + word(at)), 0..<word(at + 2)).map { ($0, ems(at + 4 + $1 * 4)) }) { first, _ in first }
        }

        func stretch(_ at: Int) -> Stretch {
            var stretch = Stretch()
            stretch.variants = (0..<min(word(at + 2), 40)).map { (CGGlyph(word(at + 4 + $0 * 4)), CGFloat(word(at + 6 + $0 * 4)) / unitsPerEm) }
            guard word(at) != 0 else { return stretch }
            let assembly = at + word(at)
            stretch.parts = (0..<min(word(assembly + 4), 20)).map { index in
                let part = assembly + 6 + index * 10
                return Part(glyph: CGGlyph(word(part)), start: CGFloat(word(part + 2)) / unitsPerEm, end: CGFloat(word(part + 4)) / unitsPerEm, advance: CGFloat(word(part + 6)) / unitsPerEm, repeats: word(part + 8) & 1 == 1)
            }
            return stretch
        }
    }

    private func read(_ table: Reader) {
        let constants = table.word(4), info = table.word(6), variants = table.word(8)
        if constants != 0 {
            scriptScale = CGFloat(table.signed(constants)) / 100
            scriptScriptScale = CGFloat(table.signed(constants + 2)) / 100
            largeHeight = CGFloat(table.word(constants + 6)) / unitsPerEm
            measures = (0...Measure.radicalKernAfterDegree.rawValue).map { table.ems(constants + 8 + $0 * 4) }
            radicalRaise = CGFloat(table.signed(constants + 8 + measures.count * 4)) / 100
        }
        if info != 0 {
            if table.word(info) != 0 { italics = table.values(info + table.word(info)) }
            if table.word(info + 2) != 0 { accents = table.values(info + table.word(info + 2)) }
        }
        if variants != 0 {
            overlap = CGFloat(table.word(variants)) / unitsPerEm
            let vertical = table.word(variants + 6), horizontal = table.word(variants + 8)
            func read(_ coverage: Int, _ count: Int, _ first: Int) -> [CGGlyph: Stretch] {
                guard coverage != 0 else { return [:] }
                return Dictionary(zip(table.coverage(variants + coverage), 0..<count).map { ($0, table.stretch(variants + table.word(first + $1 * 2))) }) { first, _ in first }
            }
            tall = read(table.word(variants + 2), vertical, variants + 10)
            wide = read(table.word(variants + 4), horizontal, variants + 10 + vertical * 2)
        }
    }
}
#endif
