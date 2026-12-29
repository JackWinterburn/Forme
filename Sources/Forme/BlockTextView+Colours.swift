#if canImport(UIKit)
import FormeModel
import UIKit

extension ColorChoice {
    private static let key = "forme.lastColor"

    /// The last colour anyone put on something, on this device. Nil until then.
    @MainActor public internal(set) static var lastUsed: ColorChoice? {
        get { UserDefaults.standard.string(forKey: key).flatMap(ColorChoice.init) }
        set { if let style = newValue?.style { UserDefaults.standard.set(style.rawValue, forKey: key) } }
    }

    /// Text colours, or backgrounds, with the usual one first.
    public static func all(background: Bool) -> [ColorChoice] { ([nil] + BlockColor.allCases.map(Optional.init)).map { background ? .background($0) : .text($0) } }

    /// An A in the colour, or with it behind. One picture for light and one for dark, as menus don't work out colours by themselves.
    @MainActor var image: UIImage {
        let asset = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.displayScale = 3 }
            traits.performAsCurrent {
                let theme = BlockTheme(), area = CGRect(x: 0, y: 0, width: 22, height: 22), settings = UIGraphicsImageRendererFormat()
                settings.scale = 3
                settings.opaque = false
                let picture = UIGraphicsImageRenderer(size: area.size, format: settings).image { _ in
                    let box = UIBezierPath(roundedRect: area.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6)
                    if isBackground, let color { theme.background(color).setFill(); box.fill() }
                    UIColor.separator.setStroke()
                    box.stroke()
                    let letter = NSAttributedString(string: "A", attributes: [.font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: (isBackground ? nil : color).map(theme.color) ?? theme.text])
                    letter.draw(at: CGPoint(x: area.midX - letter.size().width / 2, y: area.midY - letter.size().height / 2))
                }
                asset.register(picture.withRenderingMode(.alwaysOriginal), with: traits)
            }
        }
        return asset.image(with: .current)
    }
}

extension BlockTextView {
    /// Colours the words selected, or the next ones typed. The colour they have already is taken away.
    func color(words choice: ColorChoice) {
        ColorChoice.lastUsed = choice
        guard selectedRange.length > 0 else {
            var styles = stylesAtCaret.styles
            styles.put(choice.color != nil && styles.has(choice) ? choice.cleared : choice)
            return choose(styles)
        }
        let isOn = selectionHas { $0.styles.has(choice) }
        change(words: editable(selectedRange), name: "Colour") { $0.styles.put(isOn ? choice.cleared : choice) }
    }

    /// The same for whole blocks. Blocks that aren't words only have something behind them.
    func color(blocks range: NSRange, _ choice: ColorChoice) {
        ColorChoice.lastUsed = choice
        edit(range, name: "Colour") { blocks in
            func takes(_ block: Block) -> Bool { choice.isBackground || block.kind.takesColor }
            let isOn = blocks.filter(takes).allSatisfy { $0.has(choice) }
            for index in blocks.indices where takes(blocks[index]) { blocks[index].put(isOn ? choice.cleared : choice) }
            return nil
        }
    }

    // MARK: Options

    /// The colours for whole blocks, for the menu beside them.
    func colorMenu() -> UIMenu {
        let state = editor?.state ?? .init()
        func action(_ choice: ColorChoice) -> UIAction {
            let isOn = (choice.isBackground ? state.blockBackground : state.blockColor) == choice.color
            return UIAction(title: choice.title, image: choice.image, state: isOn ? .on : .off) { [weak self] _ in self?.run(.blockColor(choice)) }
        }
        let hasWords = state.kind?.takesColor != false
        var groups = [UIMenu(title: "Background", options: .displayInline, children: ColorChoice.all(background: true).map(action))]
        if hasWords { groups.insert(UIMenu(title: "Text", options: .displayInline, children: ColorChoice.all(background: false).map(action)), at: 0) }
        if let last = ColorChoice.lastUsed, hasWords || last.isBackground { groups.insert(UIMenu(title: "Last used", options: .displayInline, children: [action(last)]), at: 0) }
        return UIMenu(title: "Colour", image: UIImage(systemName: "paintpalette"), children: groups)
    }

    /// The app's own, for the blocks in a range.
    func appActions(_ range: NSRange) -> [UIMenu] {
        guard let editor, !editor.blockActions.isEmpty else { return [] }
        let blocks = BlockText.blocks(in: textStorage.attributedSubstring(from: range))
        return [UIMenu(options: .displayInline, children: editor.blockActions.map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak editor] _ in if let editor { action.action(editor, blocks) } }
        })]
    }

    /// Takes blocks away as one step, wherever they are.
    func remove(_ ids: Set<UUID>, name: String) {
        if !isPart, ids.contains(where: { container(of: $0) != nil }) { return rearrange(name) { $0 = BlockTree.remove(ids, from: $0) } }
        var runs: [NSRange] = []
        BlockText.eachBlock(in: textStorage) { info, range in
            guard ids.contains(info.id) else { return }
            if let last = runs.last, NSMaxRange(last) == range.location { runs[runs.count - 1].length += range.length } else { runs.append(range) }
        }
        history.group(name) { for range in runs.reversed() { delete(blocks: range) } }
    }

    // MARK: Showing a place

    /// Lights up a block for a moment, for someone who has just been brought to it.
    func flash(_ id: UUID) {
        layoutIfNeeded()
        guard let range = range(of: id), let manager = textLayoutManager, let start = manager.location(manager.documentRange.location, offsetBy: range.location),
              let fragment = manager.textLayoutFragment(for: start) as? BlockFragment else { return }
        let words = frame(of: fragment), light = UIView(frame: CGRect(x: textContainerInset.left - 8, y: words.minY - 4, width: textContainer.size.width + 16, height: words.height + 8))
        light.backgroundColor = theme.accent.withAlphaComponent(0.2)
        light.layer.cornerRadius = 8
        light.isUserInteractionEnabled = false
        light.accessibilityIdentifier = "flash"
        addSubview(light)
        UIView.animate(withDuration: 0.5, delay: 1.2, options: .allowUserInteraction) { light.alpha = 0 } completion: { _ in light.removeFromSuperview() }
    }
}

extension Set<TextStyle> {
    func putting(_ style: TextStyle) -> Set<TextStyle> {
        var styles = self
        styles.put(style)
        return styles
    }
}

extension ColorChoice {
    var cleared: ColorChoice { isBackground ? .background(nil) : .text(nil) }
    /// What the shortcut does before any colour has been used.
    static let usualFirst = ColorChoice.text(.red)
}

/// Something of your app's own in the menu beside a block. It's given the blocks chosen, with those indented beneath them.
public struct BlockAction: Sendable {
    public var title: String
    /// A system symbol.
    public var symbol: String
    public var action: @MainActor @Sendable (BlockEditor, [Block]) -> Void

    public init(_ title: String, symbol: String, action: @escaping @MainActor @Sendable (BlockEditor, [Block]) -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }
}
#endif
