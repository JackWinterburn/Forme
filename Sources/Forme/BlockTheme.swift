#if canImport(UIKit)
import FormeModel
import UIKit

/// How a document looks. Colours are dynamic, so one theme covers light and dark.
public struct BlockTheme {
    public var accent = UIColor.tintColor
    public var text = UIColor.label
    public var quiet = UIColor.secondaryLabel
    public var faint = UIColor.tertiaryLabel
    public var background = UIColor.systemBackground
    /// Behind code and callouts.
    public var fill = UIColor.tertiarySystemFill
    public var highlight = UIColor.systemYellow.withAlphaComponent(0.35)
    /// The size of ordinary words, before the reader's own text size setting.
    public var size: CGFloat = 17
    /// Of everything but code.
    public var typeface = DocumentFont.standard
    /// Off when printing, so a PDF looks the same whoever makes it.
    public var followsTextSize = true
    /// The widest a line gets, so long ones stay easy to read.
    public var columnWidth: CGFloat = 720

    public init() {}

    /// This theme with a document's own settings on top.
    func applying(_ settings: DocumentSettings) -> BlockTheme {
        let style = PageStyle(settings)
        var theme = self
        if style.font != .standard { theme.typeface = style.font }
        // 20 becomes 17, 17 becomes 15 and 15 becomes 13.
        if style.isSmall { theme.size = (size * 0.87).rounded() }
        if style.isWide { theme.columnWidth = .infinity }
        return theme
    }

    // MARK: Colours

    /// For words. Dark enough to read on the page, and light enough in the dark.
    public func color(_ color: BlockColor) -> UIColor {
        let (light, dark): (Int, Int) = switch color {
        case .gray: (0x6F6E69, 0x9B9A97)
        case .brown: (0x8A5A3C, 0xC09A80)
        case .orange: (0xB85C00, 0xE8935A)
        case .yellow: (0x8F6A00, 0xDDB13F)
        case .green: (0x2F7D4F, 0x62B585)
        case .blue: (0x2468A8, 0x6AAEE8)
        case .purple: (0x7748A8, 0xB48AE0)
        case .pink: (0xB03A78, 0xE284B4)
        case .red: (0xC23B34, 0xEE827C)
        }
        return Self.dynamic(light, dark)
    }

    /// For behind words, which stay readable on it in their usual colour.
    public func background(_ color: BlockColor) -> UIColor {
        let (light, dark): (Int, Int) = switch color {
        case .gray: (0xEDEDEB, 0x343434)
        case .brown: (0xF2E8E1, 0x43352C)
        case .orange: (0xFBE6D3, 0x553520)
        case .yellow: (0xFBF0C4, 0x4C401B)
        case .green: (0xDFF0E5, 0x243D30)
        case .blue: (0xDCEBF8, 0x1F3A52)
        case .purple: (0xECE2F6, 0x3C2D50)
        case .pink: (0xF8E0EC, 0x4E2A3D)
        case .red: (0xFBE1DF, 0x552B29)
        }
        return Self.dynamic(light, dark)
    }

    private static func dynamic(_ light: Int, _ dark: Int) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    static let indentStep: CGFloat = 26
    static let boxPadding: CGFloat = 12
    static let calloutIcon: CGFloat = 28

    func font(_ kind: BlockKind, _ styles: Set<TextStyle> = []) -> UIFont {
        let (points, weight, textStyle): (CGFloat, UIFont.Weight, UIFont.TextStyle) = switch kind {
        case .heading1: (size * 1.76, .bold, .title1)
        case .heading2: (size * 1.41, .bold, .title2)
        case .heading3: (size * 1.18, .semibold, .title3)
        case .heading4: (size, .semibold, .body)
        default: (size, .regular, .body)
        }
        let isMono = kind == .code || styles.contains(.code) || typeface == .mono
        let heavy = styles.contains(.bold) ? (kind.isHeading ? UIFont.Weight.heavy : .bold) : weight
        var font = isMono ? UIFont.monospacedSystemFont(ofSize: points * 0.9, weight: heavy) : UIFont.systemFont(ofSize: points, weight: heavy)
        if !isMono, typeface == .serif, let serif = font.fontDescriptor.withDesign(.serif) { font = UIFont(descriptor: serif, size: font.pointSize) }
        if styles.contains(.italic), let slanted = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: slanted, size: font.pointSize)
        }
        return followsTextSize ? UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font) : font
    }

    /// For the numbers of a list, which line up when their digits are all as wide.
    func digits(_ font: UIFont) -> UIFont {
        guard typeface != .standard else { return .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular) }
        let feature: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]
        return UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: font.pointSize)
    }

    /// Where a block's words start, from the left of the column.
    static func inset(_ kind: BlockKind, indent: Int) -> CGFloat {
        CGFloat(indent) * indentStep + {
            switch kind {
            case .bullet, .numbered, .todo: indentStep
            case .quote: 16
            case .code: boxPadding
            case .callout: boxPadding + calloutIcon
            default: 0
            }
        }()
    }

    func paragraphStyle(_ kind: BlockKind, indent: Int) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let inset = Self.inset(kind, indent: indent)
        style.firstLineHeadIndent = inset
        style.headIndent = inset
        style.lineHeightMultiple = kind.isHeading ? 1.05 : 1.15
        style.paragraphSpacing = 9
        switch kind {
        case .heading1: style.paragraphSpacingBefore = 18
        case .heading2: style.paragraphSpacingBefore = 14
        case .heading3: style.paragraphSpacingBefore = 9
        case .heading4: style.paragraphSpacingBefore = 6
        case .bullet, .numbered, .todo: style.paragraphSpacing = 5
        case .code, .callout:
            style.tailIndent = -Self.boxPadding
            style.paragraphSpacingBefore = Self.boxPadding
            style.paragraphSpacing = Self.boxPadding + 10
        case _ where !kind.isText: style.lineHeightMultiple = 1
        default: break
        }
        return style
    }
}
#endif
