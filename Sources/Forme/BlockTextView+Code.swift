#if canImport(UIKit)
import FormeModel
import UIKit

extension BlockTheme {
    /// For a piece of code, in shades that can be read in light and dark.
    func color(_ token: CodeToken.Kind) -> UIColor {
        switch token {
        case .comment: color(BlockColor.gray)
        case .string: color(BlockColor.green)
        case .number: color(BlockColor.orange)
        case .keyword: color(BlockColor.purple)
        case .type: color(BlockColor.blue)
        }
    }

    /// Room above the code for its buttons. There are none on paper.
    var codeHeader: CGFloat { hasControls ? (interfaceFont(12, style: .caption1).lineHeight + 12).rounded() : 0 }
}

/// Remembers how each block of code was read, so only one that has changed is read again.
final class CodePainter {
    private var known: [UUID: (source: String, language: CodeLanguage, tokens: [CodeToken])] = [:]

    func tokens(_ info: BlockInfo, _ source: String) -> [CodeToken]? {
        guard info.kind == .code, let language = info.props["language"]?.string.flatMap(CodeLanguage.init(named:)) else { return nil }
        if let known = known[info.id], known.language == language, known.source == source { return known.tokens }
        let tokens = language.tokens(in: source)
        if known.count > 40 { known = [:] }
        known[info.id] = (source, language, tokens)
        return tokens
    }
}

/// Code is coloured only as it's drawn. The text doesn't know, so the colours aren't stored, undone or copied, and laying out a long
/// block takes no longer than without them, which it would many times over with a run for every word.
extension BlockFragment {
    var codeTokens: [CodeToken]? {
        guard let info, info.kind == .code, let text = (textElement as? NSTextParagraph)?.attributedString else { return nil }
        return painter?.tokens(info, text.string)
    }

    /// A line's words in their colours.
    func paint(_ line: NSTextLineFragment, _ tokens: [CodeToken]) -> NSAttributedString {
        guard let text = (textElement as? NSTextParagraph)?.attributedString, NSMaxRange(line.characterRange) <= text.length else { return NSAttributedString() }
        let range = line.characterRange, result = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        // The first that reaches into the line.
        var low = 0, high = tokens.count
        while low < high {
            let middle = (low + high) / 2
            if tokens[middle].range.upperBound <= range.location { low = middle + 1 } else { high = middle }
        }
        for token in tokens[low...].prefix(while: { $0.range.lowerBound < NSMaxRange(range) }) {
            let part = NSIntersectionRange(NSRange(token.range), range)
            result.addAttribute(.foregroundColor, value: theme.color(token.kind), range: NSRange(location: part.location - range.location, length: part.length))
        }
        return result
    }

    /// Words the find bar has marked. The text system would draw them, but not when the code is drawn here.
    private var marks: [(range: NSRange, look: [NSAttributedString.Key: Any])] {
        guard let manager = textLayoutManager, let whole = textElement?.elementRange else { return [] }
        var result: [(range: NSRange, look: [NSAttributedString.Key: Any])] = []
        manager.enumerateRenderingAttributes(from: whole.location, reverse: false) { _, look, place in
            guard place.location.compare(whole.endLocation) == .orderedAscending else { return false }
            if look[.backgroundColor] != nil, let part = place.intersection(whole) {
                result.append((NSRange(location: manager.offset(from: whole.location, to: part.location), length: manager.offset(from: part.location, to: part.endLocation)), look))
            }
            return true
        }
        return result
    }

    /// False if there are no colours to draw.
    func drawCode(at point: CGPoint, in context: CGContext) -> Bool {
        guard let tokens = codeTokens, !tokens.isEmpty else { return false }
        let clip = context.boundingBoxOfClipPath
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let marks = marks
        for line in writtenLines {
            let place = line.typographicBounds.offsetBy(dx: point.x, dy: point.y)
            guard place.minY < clip.maxY + place.height, place.maxY > clip.minY - place.height else { continue }
            let words = NSMutableAttributedString(attributedString: paint(line, tokens)), string = words.string as NSString
            for (range, look) in marks {
                let part = NSIntersectionRange(range, line.characterRange)
                guard part.length > 0, let color = look[.backgroundColor] as? UIColor else { continue }
                let left = line.locationForCharacter(at: part.location).x, right = line.locationForCharacter(at: NSMaxRange(part)).x
                context.setFillColor(color.resolvedColor(with: .current).cgColor)
                context.fill(CGRect(x: place.minX + left, y: place.minY, width: right - left, height: place.height))
                if let color = look[.foregroundColor] { words.addAttribute(.foregroundColor, value: color, range: NSRange(location: part.location - line.characterRange.location, length: part.length)) }
            }
            words.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: words.length)) { color, range, _ in
                if let color = color as? UIColor { words.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: color.resolvedColor(with: .current).cgColor, range: range) }
            }
            // From one tab to the next, as only the layout knows how wide they are.
            var start = 0
            while start < string.length {
                let tab = string.range(of: "\t", range: NSRange(location: start, length: string.length - start)), end = tab.location == NSNotFound ? string.length : tab.location
                if end > start {
                    context.textPosition = CGPoint(x: place.minX + line.locationForCharacter(at: line.characterRange.location + start).x, y: place.minY + line.glyphOrigin.y)
                    CTLineDraw(CTLineCreateWithAttributedString(words.attributedSubstring(from: NSRange(location: start, length: end - start))), context)
                }
                start = end + 1
            }
        }
        return true
    }
}

extension BlockTextView {
    // MARK: Buttons

    func layoutCode(_ visible: [(info: BlockInfo, fragment: BlockFragment, location: Int)]) {
        var kept: Set<UUID> = []
        for (info, fragment, _) in visible where info.kind == .code {
            kept.insert(info.id)
            let bar = codeBars[info.id] ?? makeBar(info.id), language = info.props["language"]?.string
            if !bar.shows(language) { bar.show(language, menu: languageMenu(info.id, language)) }
            let origin = fragment.layoutFragmentFrame.origin
            let panel = fragment.panel(info).offsetBy(dx: origin.x + textContainerInset.left, dy: origin.y + textContainerInset.top)
            let width = min(bar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, panel.width - 8)
            bar.frame = CGRect(x: panel.maxX - width - 4, y: panel.minY + 2, width: width, height: theme.codeHeader + 4)
        }
        for (id, bar) in codeBars where !kept.contains(id) {
            bar.removeFromSuperview()
            codeBars[id] = nil
        }
    }

    private func makeBar(_ id: UUID) -> CodeBar {
        let bar = CodeBar(theme) { [weak self] in self?.copyCode(id) }
        addSubview(bar)
        codeBars[id] = bar
        return bar
    }

    func languageMenu(_ id: UUID, _ now: String?) -> UIMenu {
        func action(_ title: String, _ name: String?) -> UIAction { UIAction(title: title, state: name == now ? .on : .off) { [weak self] _ in self?.setLanguage(name, on: id) } }
        // One this version can't colour is still what the code is in.
        let other = now.flatMap { name in CodeLanguage(named: name) == nil ? [action(name.capitalized, name)] : nil } ?? []
        return UIMenu(title: "Language", image: format.theme.image("chevron.left.forwardslash.chevron.right"),
                      children: [action(CodeLanguage.plainTitle, nil)] + other + CodeLanguage.allCases.map { action($0.title, $0.rawValue) })
    }

    func setLanguage(_ name: String?, on id: UUID) { change(id, name: "Language", joining: nil) { $0.language = name } }

    func copyCode(_ id: UUID) {
        guard let block = block(id) else { return }
        UIPasteboard.general.string = block.text.plain
        codeBars[id]?.showCopied()
        UIAccessibility.post(notification: .announcement, argument: "Copied")
    }

    // MARK: Writing

    /// Return after ``` and the name of a language, which is then the block's and not its first line.
    func nameLanguage(_ caret: Int) -> Bool {
        let info = info(at: caret), paragraph = paragraph(at: caret)
        guard info.kind == .code, fenced == info.id else { return false }
        fenced = nil
        let word = string.substring(with: NSRange(location: paragraph.location, length: paragraph.length - 1)).lowercased()
        guard caret == NSMaxRange(paragraph) - 1, CodeLanguage(named: word) != nil || ["text", "plain"].contains(word) else { return false }
        edit(paragraph, name: "Language") { blocks in
            blocks[0].language = word
            blocks[0].text = RichText()
            return Selection(blocks[0].id, 0)
        }
        return true
    }
}

/// The language of some code and a button to copy it, in the corner above it.
final class CodeBar: UIView {
    let language = ReachingButton(configuration: .plain()), copy = ReachingButton(configuration: .plain())
    private let theme: BlockTheme
    private var shown: String??
    private var copied = 0

    init(_ theme: BlockTheme, onCopy: @escaping () -> Void) {
        self.theme = theme
        super.init(frame: .zero)
        let row = UIStackView(arrangedSubviews: [language, copy])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
        for button in [language, copy] {
            button.configuration?.baseForegroundColor = theme.quiet
            button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7)
            button.isPointerInteractionEnabled = true
        }
        // Asked for each time, or it keeps the size the words were when the bar was made.
        language.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { words in
            var words = words
            words.font = theme.interfaceFont(12, style: .caption1)
            return words
        }
        language.configuration?.titleLineBreakMode = .byTruncatingTail
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (bar: CodeBar, _) in bar.language.setNeedsUpdateConfiguration() }
        language.showsMenuAsPrimaryAction = true
        language.accessibilityLabel = "Language"
        language.accessibilityIdentifier = "codeLanguage"
        copy.addAction(UIAction { _ in onCopy() }, for: .touchUpInside)
        copy.accessibilityLabel = "Copy code"
        copy.accessibilityIdentifier = "copyCode"
        copy.setContentCompressionResistancePriority(.required, for: .horizontal)
        setCopy("doc.on.doc")
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func shows(_ name: String?) -> Bool { shown == .some(name) }

    func show(_ name: String?, menu: UIMenu) {
        shown = .some(name)
        let title = name.map { CodeLanguage(named: $0)?.title ?? $0.capitalized } ?? CodeLanguage.plainTitle
        language.configuration?.title = title
        language.accessibilityValue = title
        language.menu = menu
    }

    /// The buttons reach above and below the bar, so that a finger can press them.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !isHidden, alpha > 0.01, isUserInteractionEnabled,
           let button = [copy, language].first(where: { !$0.isHidden && $0.point(inside: convert(point, to: $0), with: event) }) { return button }
        return super.hitTest(point, with: event)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: min((bounds.height - 44) / 2, 0)).contains(point)
    }

    private func setCopy(_ symbol: String) {
        copy.configuration?.image = theme.image(symbol, size: 17, UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
    }

    func showCopied() {
        copied += 1
        let turn = copied
        setCopy("checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in if self?.copied == turn { self?.setCopy("doc.on.doc") } }
    }
}
#endif
