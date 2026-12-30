#if canImport(UIKit)
import FormeModel
import SwiftUI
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
    /// Behind menus and pickers.
    public var card = UIColor.secondarySystemBackground
    /// Around things that stand on their own, such as a synced block or a to-do box.
    public var edge = UIColor.opaqueSeparator
    /// Lines between things.
    public var hairline = UIColor.separator
    /// Behind the row or choice that's picked.
    public var selected = UIColor.tertiarySystemFill
    /// Words and icons on the accent.
    public var onAccent = UIColor.white
    /// For things that delete or have gone wrong.
    public var danger = UIColor.systemRed
    /// The caret and the selection.
    public var caret = UIColor.tintColor
    /// Behind a callout nobody has coloured.
    public var callout = UIColor.tertiarySystemFill
    /// The app's own typefaces, if it has any. Bold and italic have to come back as such, as pasted words are read by them.
    public var fonts: ((_ font: DocumentFont, _ isInterface: Bool, _ size: CGFloat, _ weight: UIFont.Weight, _ isItalic: Bool) -> UIFont?)?
    /// The app's own drawings for symbol names. A name it has none for should come back as the system's symbol, or nil.
    public var icon: ((_ symbol: String, _ size: CGFloat) -> UIImage?)?
    /// The height of a line of ordinary words, as a multiple. Code and monospaced pages are never looser than the usual.
    public var lineHeight: CGFloat = 1.15
    /// The size of ordinary words, before the reader's own text size setting.
    public var size: CGFloat = 17
    /// Of everything but code.
    public var typeface = DocumentFont.standard
    /// Off when printing, so a PDF looks the same whoever makes it.
    public var followsTextSize = true
    /// For a picture that's to look as a dark screen shows the document. Pages and PDFs leave it off.
    public var isDark = false
    /// The widest a line gets, so long ones stay easy to read.
    public var columnWidth: CGFloat = 720

    /// Whether there are buttons around the blocks, which there aren't on paper.
    var hasControls = true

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

    /// For words.
    public func color(_ color: BlockColor) -> UIColor { Self.dynamic(color.text) }

    /// For behind words.
    public func background(_ color: BlockColor) -> UIColor { Self.dynamic(color.backgroundShades) }

    /// This theme with words in a colour, for a cell that has one.
    func toned(_ color: BlockColor?) -> BlockTheme {
        guard let color else { return self }
        var theme = self
        theme.text = self.color(color)
        return theme
    }

    private static func dynamic(_ shades: BlockColor.Shades) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? shades.dark : shades.light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    static let indentStep: CGFloat = 26
    static let boxPadding: CGFloat = 12
    static let calloutIcon: CGFloat = 28

    func font(_ kind: BlockKind, _ styles: Set<TextStyle> = [], atLeast: UIFont.Weight? = nil) -> UIFont {
        let (points, weight, textStyle): (CGFloat, UIFont.Weight, UIFont.TextStyle) = switch kind {
        case .heading1: (size * 1.76, .bold, .title1)
        case .heading2: (size * 1.41, .bold, .title2)
        case .heading3: (size * 1.18, .semibold, .title3)
        case .heading4: (size, .semibold, .body)
        default: (size, .regular, .body)
        }
        let isMono = kind == .code || styles.contains(.code) || typeface == .mono
        var heavy = styles.contains(.bold) ? (kind.isHeading ? UIFont.Weight.heavy : .bold) : weight
        if let atLeast, atLeast.rawValue > heavy.rawValue { heavy = atLeast }
        let isItalic = styles.contains(.italic)
        let font = fonts?(isMono ? .mono : typeface, false, isMono ? points * 0.9 : points, heavy, isItalic)
            ?? systemFont(points, heavy, isMono: isMono, isItalic: isItalic)
        return followsTextSize ? UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font) : font
    }

    private func systemFont(_ points: CGFloat, _ weight: UIFont.Weight, isMono: Bool, isItalic: Bool) -> UIFont {
        var font = isMono ? UIFont.monospacedSystemFont(ofSize: points * 0.9, weight: weight) : UIFont.systemFont(ofSize: points, weight: weight)
        if !isMono, typeface == .serif, let serif = font.fontDescriptor.withDesign(.serif) { font = UIFont(descriptor: serif, size: font.pointSize) }
        if isItalic, let slanted = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: slanted, size: font.pointSize)
        }
        return font
    }

    // MARK: Interface

    /// For words that aren't the document's, such as a button's. With the app's own typeface none is smaller than 13 points.
    /// Given a text style, it grows with the reader's text size.
    func interfaceFont(_ size: CGFloat, _ weight: UIFont.Weight = .regular, style: UIFont.TextStyle? = nil, isMono: Bool = false,
                       traits: UITraitCollection? = nil) -> UIFont {
        if let font = fonts?(isMono ? .mono : .standard, true, max(size, 13), weight, false) {
            return style.map { UIFontMetrics(forTextStyle: $0).scaledFont(for: font, compatibleWith: traits) } ?? font
        }
        let font = isMono ? UIFont.monospacedSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        guard let style else { return font }
        if !isMono, weight == .regular { return .preferredFont(forTextStyle: style, compatibleWith: traits) }
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font, compatibleWith: traits)
    }

    /// The same for SwiftUI.
    func face(_ size: CGFloat, _ weight: UIFont.Weight = .regular, style: UIFont.TextStyle? = .body) -> Font {
        Font(interfaceFont(size, weight, style: style) as CTFont)
    }

    /// The drawing for a symbol's name: the app's own, or else the system's, set up as asked.
    func image(_ symbol: String, size: CGFloat? = nil, _ configuration: UIImage.SymbolConfiguration? = nil) -> UIImage? {
        if let image = icon?(symbol, size ?? 19) { return image }
        let configuration = configuration ?? size.map { UIImage.SymbolConfiguration(pointSize: $0) }
        return UIImage(systemName: symbol, withConfiguration: configuration)
    }

    /// The same for SwiftUI, as a picture that takes the words' colour. Without a size it's the system's own.
    func picture(_ symbol: String, size: CGFloat = 19) -> Image {
        icon?(symbol, size).map { Image(uiImage: $0).renderingMode(.template) } ?? Image(systemName: symbol)
    }

    /// For the numbers of a list, which line up when their digits are all as wide.
    func digits(_ font: UIFont) -> UIFont {
        guard typeface != .standard || fonts != nil else { return .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular) }
        let feature: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]
        return UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: font.pointSize)
    }

    /// Where a block's words start, from the left of the column.
    static func inset(_ kind: BlockKind, indent: Int) -> CGFloat {
        CGFloat(indent) * indentStep + {
            switch kind {
            case .bullet, .numbered, .todo, .toggle: indentStep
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
        style.lineHeightMultiple = kind.isHeading ? 1.05 : kind == .code || typeface == .mono ? min(lineHeight, 1.15) : lineHeight
        style.paragraphSpacing = 9
        switch kind {
        case .heading1: style.paragraphSpacingBefore = 18
        case .heading2: style.paragraphSpacingBefore = 14
        case .heading3: style.paragraphSpacingBefore = 9
        case .heading4: style.paragraphSpacingBefore = 6
        case .bullet, .numbered, .todo, .toggle: style.paragraphSpacing = 5
        case .code, .callout:
            style.tailIndent = -Self.boxPadding
            style.paragraphSpacingBefore = Self.boxPadding + (kind == .code ? codeHeader : 0)
            style.paragraphSpacing = Self.boxPadding + 10
        case _ where !kind.isText: style.lineHeightMultiple = 1
        default: break
        }
        return style
    }
}
#endif
