#if canImport(UIKit)
import FormeModel
import UIKit

extension PageCover {
    /// Where a picture goes to fill a band. What doesn't fit is cut off at the sides, or above and below as `position` says.
    static func fill(_ picture: CGSize, _ band: CGRect, position: Double) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return band }
        let scale = max(band.width / picture.width, band.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGRect(x: band.midX - size.width / 2, y: band.minY - (size.height - band.height) * position, width: size.width, height: size.height)
    }

    /// Draws it into a PDF or a picture.
    @MainActor
    func draw(in band: CGRect, _ context: CGContext, theme: BlockTheme, image: (String) -> URL?) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: band)
        switch self {
        case .picture(let source, let position):
            // As much finer as a page is when it's printed.
            guard let url = image(source), let picture = ImageBlockView.load(url, pixels: 1800) else {
                UIColor.secondarySystemFill.setFill()
                return context.fill(band)
            }
            picture.draw(in: Self.fill(picture.size, band, position: position))
        case .colors(let colors):
            let shades = colors.map { theme.background($0).resolvedColor(with: .current).cgColor }
            context.setFillColor(shades[0])
            context.fill(band)
            guard shades.count > 1, let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: shades as CFArray, locations: nil) else { return }
            context.drawLinearGradient(gradient, start: CGPoint(x: band.minX, y: 0), end: CGPoint(x: band.maxX, y: 0), options: [])
        }
    }
}

/// The band itself. Its picture is decoded once, away from the main thread and no larger than needed, so scrolling only moves it.
final class CoverView: UIView {
    var onTap: (() -> Void)?
    /// The picture has been moved up or down.
    var onMove: ((Double) -> Void)?
    /// How much of the top is behind the bars.
    var covered: CGFloat = 0 { didSet { if covered != oldValue { setNeedsLayout() } } }
    /// Dragging moves the picture.
    var isMoving = false { didSet { if isMoving != oldValue { movingChanged() } } }

    /// Carries on from the right side of the band, beyond the page. It's seen only while the page slides along to make room for
    /// something beside it, when it would otherwise stop short of the window.
    let beyond = UIView()
    private let reflection = UIImageView()

    private(set) var cover: PageCover?
    private var theme = BlockTheme()
    private var shown: URL?
    private var loading: Task<Void, Never>?
    private let picture = UIImageView(), gradient = CAGradientLayer(), message = UILabel(), done = ReachingButton(type: .system), hint = PaddedLabel()
    /// Where it is while it's being dragged.
    private var position = 0.5
    private var start = 0.5

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        beyond.clipsToBounds = true
        beyond.isUserInteractionEnabled = false
        beyond.addSubview(reflection)
        reflection.transform = CGAffineTransform(scaleX: -1, y: 1)
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(gradient)
        message.textAlignment = .center
        for view in [picture, message, hint, done] { addSubview(view) }

        var look = UIButton.Configuration.filled()
        look.title = "Done"
        look.cornerStyle = .capsule
        look.buttonSize = .small
        // The same over any picture, light or dark.
        look.baseBackgroundColor = .white
        look.baseForegroundColor = .black
        done.configuration = look
        done.addAction(UIAction { [weak self] _ in self?.isMoving = false }, for: .touchUpInside)
        hint.text = "Drag the picture up or down"
        hint.textColor = .white
        hint.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        hint.textAlignment = .center
        hint.clipsToBounds = true
        hint.layer.cornerRadius = 14
        (done.isHidden, hint.isHidden) = (true, true)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
        gestureRecognizers?.last?.isEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Cover"
        accessibilityIdentifier = "cover"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CoverView, _) in view.colour() }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ cover: PageCover?, url: URL?, theme: BlockTheme) {
        self.theme = theme
        guard cover != self.cover || url != shown else { return }
        self.cover = cover
        dress()
        if case .picture(_, let place)? = cover {
            position = place
            if url != shown {
                shown = url
                picture.image = nil
                load(url)
            }
        } else {
            loading?.cancel()
            (shown, picture.image, message.text, isMoving) = (nil, nil, nil, false)
        }
        colour()
        setNeedsLayout()
    }

    private func dress() {
        message.font = theme.interfaceFont(13, style: .footnote)
        message.textColor = theme.quiet
        hint.font = theme.interfaceFont(13, .medium)
        let font = theme.interfaceFont(15, .medium)
        done.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { words in
            var words = words
            words.font = font
            return words
        }
    }

    private func load(_ url: URL?) {
        loading?.cancel()
        message.text = nil
        guard let url else { return }
        let pixels: CGFloat = bounds.width < 600 ? 1800 : 2400
        loading = Task { [weak self] in
            // One added on another device can take a while to arrive.
            for attempt in 0..<6 {
                let image = await Task.detached(priority: .userInitiated) { ImageBlockView.load(url, pixels: pixels) }.value
                guard let self, !Task.isCancelled else { return }
                if let image {
                    self.picture.image = image
                    self.message.text = nil
                    return self.setNeedsLayout()
                }
                self.message.text = "Waiting for this picture"
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 2))
            }
            self?.message.text = "This picture couldn’t be found."
            // To be looked for again when the page is next moved.
            self?.shown = nil
        }
    }

    private func colour() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard case .colors(let colors)? = cover else {
            gradient.isHidden = true
            backgroundColor = .secondarySystemFill
            return beyond.backgroundColor = backgroundColor
        }
        let shades = colors.map { theme.background($0).resolvedColor(with: traitCollection).cgColor }
        gradient.isHidden = shades.count < 2
        gradient.colors = shades
        backgroundColor = theme.background(colors[0])
        beyond.backgroundColor = theme.background(colors[colors.count - 1])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
        reflection.image = picture.image
        if let image = picture.image {
            picture.frame = PageCover.fill(image.size, bounds, position: position)
            // The same picture turned over, so the two meet without a seam.
            reflection.frame = picture.frame.offsetBy(dx: bounds.width - 2 * picture.frame.minX - picture.frame.width, dy: 0)
        }
        let clear = bounds.inset(by: UIEdgeInsets(top: min(covered, bounds.height), left: 0, bottom: 0, right: 0))
        message.frame = clear.insetBy(dx: 12, dy: 0)
        let size = hint.sizeThatFits(clear.size), button = done.sizeThatFits(clear.size)
        hint.frame = CGRect(x: clear.midX - size.width / 2, y: clear.midY - 14, width: size.width, height: 28)
        done.frame = CGRect(x: clear.maxX - button.width - 16, y: clear.maxY - button.height - 10, width: button.width, height: button.height)
    }

    // MARK: Moving the picture

    /// How far it can go, in points.
    private var room: CGFloat { picture.image.map { PageCover.fill($0.size, bounds, position: 0).height - bounds.height } ?? 0 }

    private func movingChanged() {
        gestureRecognizers?.last?.isEnabled = isMoving
        (done.isHidden, hint.isHidden) = (!isMoving, !isMoving)
        // Its button has to be found as well.
        isAccessibilityElement = !isMoving
        accessibilityElements = isMoving ? [done] : nil
    }

    @objc private func tapped() { if !isMoving { onTap?() } }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began: beginMoving()
        case .changed: move(by: pan.translation(in: self).y)
        case .ended: endMoving()
        case .cancelled, .failed:
            position = start
            setNeedsLayout()
        default: break
        }
    }

    func beginMoving() {
        start = position
        hint.isHidden = true
    }

    func move(by distance: CGFloat) {
        guard room > 1 else { return }
        position = min(max(start - distance / room, 0), 1)
        setNeedsLayout()
    }

    /// Each drag is one step to undo.
    func endMoving() { if position != start { onMove?((position * 1000).rounded() / 1000) } }

    // MARK: VoiceOver

    override var accessibilityTraits: UIAccessibilityTraits { get { cover?.source == nil ? .button : [.button, .adjustable] } set {} }
    override var accessibilityHint: String? { get { cover?.source == nil ? "Changes or removes the cover" : "Changes or removes the cover. Swipe up or down to move the picture" } set {} }
    override var accessibilityValue: String? { get { cover.map { $0.source == nil ? $0.title : "Picture, \(Int((position * 100).rounded())) per cent of the way down" } } set {} }
    override func accessibilityActivate() -> Bool { onTap?(); return true }
    override func accessibilityIncrement() { step(-0.1) }
    override func accessibilityDecrement() { step(0.1) }

    private func step(_ step: Double) {
        guard cover?.source != nil else { return }
        onMove?((min(max(position + step, 0), 1) * 1000).rounded() / 1000)
    }
}

private final class PaddedLabel: UILabel {
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let words = super.sizeThatFits(size)
        return CGSize(width: words.width + 24, height: words.height)
    }
}
#endif
