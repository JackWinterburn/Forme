#if canImport(UIKit)
import UIKit

/// One image filling the screen, to look at closely. Esc, a swipe up or down, or the Close button puts it away.
final class ImageViewer: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let url: URL, label: String?
    private weak var editor: BlockEditor?
    let scroll = UIScrollView()
    private let picture = UIImageView()
    private let close = UIButton(type: .custom)
    private let keptAway: Bool
    private var isClosing = false

    init(_ url: URL, showing image: UIImage?, label: String?, _ editor: BlockEditor) {
        (self.url, self.label, self.editor, keptAway) = (url, label, editor, editor.keepsFocusAway)
        super.init(nibName: nil, bundle: nil)
        picture.image = image
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityViewIsModal = true
        scroll.delegate = self
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.maximumZoomScale = 6
        view.addSubview(scroll)
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityTraits = .image
        picture.accessibilityLabel = label
        scroll.addSubview(picture)
        close.setImage((editor?.theme ?? BlockTheme()).image("xmark", size: 19, UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        close.tintColor = .white
        close.backgroundColor = UIColor(white: 0.25, alpha: 0.8)
        close.layer.cornerRadius = 22
        close.accessibilityLabel = "Close"
        close.addAction(UIAction { [weak self] _ in self?.finish() }, for: .primaryActionTriggered)
        close.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(close)
        NSLayoutConstraint.activate([
            close.widthAnchor.constraint(equalToConstant: 44), close.heightAnchor.constraint(equalToConstant: 44),
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])
        let twice = UITapGestureRecognizer(target: self, action: #selector(zoom))
        twice.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(twice)
        let swipe = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
        let url = url
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { ImageBlockView.load(url, pixels: 4096) }.value
            if let self, let image { self.picture.image = image; self.view.setNeedsLayout() }
        }
    }

    // MARK: Keyboard

    /// While the document has the caret, it has the keyboard too, and Esc would never get here.
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Esc can come before it has finished opening. Keeping the keyboard then would leave the text without it for good.
        guard !isClosing else { return }
        editor?.keepsFocusAway = true
        _ = becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // However it goes, the text can have the keyboard again.
        editor?.keepsFocusAway = keptAway
    }

    override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(finish))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    override func accessibilityPerformEscape() -> Bool {
        finish()
        return true
    }

    @objc func finish() {
        isClosing = true
        // Before it goes, or the text would come back without its caret.
        editor?.keepsFocusAway = keptAway
        presentingViewController?.dismiss(animated: true)
    }

    // MARK: Zooming

    private var laidOut = CGSize.zero

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let size = picture.image?.size, size.width > 0, size.height > 0, scroll.bounds.width > 0 else { return }
        if laidOut != scroll.bounds.size {
            laidOut = scroll.bounds.size
            scroll.zoomScale = 1
            let fit = min(laidOut.width / size.width, laidOut.height / size.height)
            picture.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
            scroll.contentSize = picture.frame.size
        }
        centre()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    private func centre() {
        picture.center = CGPoint(x: max(scroll.contentSize.width, scroll.bounds.width) / 2, y: max(scroll.contentSize.height, scroll.bounds.height) / 2)
    }

    @objc private func zoom(_ tap: UITapGestureRecognizer) {
        guard scroll.zoomScale <= 1.01 else { return scroll.setZoomScale(1, animated: true) }
        let point = tap.location(in: picture), size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
        scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }

    // MARK: Swiping away

    /// Zoomed in, a drag looks around instead.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: view)
        return scroll.zoomScale <= 1.01 && abs(speed.y) > abs(speed.x)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { other === scroll.panGestureRecognizer }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let distance = pan.translation(in: view).y
        switch pan.state {
        case .changed:
            scroll.transform = CGAffineTransform(translationX: 0, y: distance)
            view.backgroundColor = UIColor.black.withAlphaComponent(max(1 - abs(distance) / 500, 0.3))
        case .ended where abs(distance) > 110 || abs(pan.velocity(in: view).y) > 900: finish()
        case .ended, .cancelled, .failed:
            UIView.animate(withDuration: 0.2) { self.scroll.transform = .identity; self.view.backgroundColor = .black }
        default: break
        }
    }
}
#endif
