#if canImport(UIKit)
import AVKit
import FormeModel
import UIKit

enum PlayTime {
    /// 3:05, or 1:02:09.
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1e7 else { return "0:00" }
        let whole = Int(seconds.rounded()), minutes = whole / 60 % 60
        let end = whole % 60 < 10 ? "0\(whole % 60)" : "\(whole % 60)"
        return whole >= 3600 ? "\(whole / 3600):\(minutes < 10 ? "0" : "")\(minutes):\(end)" : "\(minutes):\(end)"
    }
}

@MainActor
private enum Sound {
    /// Someone pressed play, so it's heard even if the phone is set to silent.
    static func begin() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Lets music from another app carry on.
    static func end() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

/// Says a time. The system's own slider goes back to saying a fraction whenever it moves.
private final class TimeSlider: UISlider {
    var spoken = ""
    override var accessibilityValue: String? { get { spoken } set {} }
}

/// Keeps the player's wishes to itself. It wants the clock and battery at the top of the screen gone, for the whole app and
/// for as long as it's there, even when it isn't filling the screen.
private final class VideoHolder: UIViewController {
    override var childForStatusBarHidden: UIViewController? { nil }
    override var childForStatusBarStyle: UIViewController? { nil }
    override var childForHomeIndicatorAutoHidden: UIViewController? { nil }
    override var prefersStatusBarHidden: Bool { false }
}

/// Plays a sound with a button and a slider on one line. The system's own player is made for video, and needs far more room.
final class AudioPlayerView: UIView, FileContent, BlockPlayer {
    private let url: URL, name: String
    private weak var editor: BlockEditor?
    private let button = ReachingButton(type: .custom), slider = TimeSlider(), time = UILabel()
    private var length: Double
    private(set) var player: AVPlayer?
    private var ticks: Any?
    private var watches: [NSKeyValueObservation] = []
    private var ending: NSObjectProtocol?

    var isPlaying: Bool { player.map { $0.timeControlStatus != .paused } ?? false }

    init(_ url: URL, _ file: AttachedFile, _ editor: BlockEditor) {
        (self.url, name, self.editor, length) = (url, file.name, editor, file.duration ?? 0)
        super.init(frame: .zero)
        button.tintColor = editor.theme.accent
        button.isPointerInteractionEnabled = true
        button.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .touchUpInside)
        // A Mac’s own slider can’t be coloured, and stops the app if it’s asked to be.
        slider.preferredBehavioralStyle = .pad
        slider.minimumTrackTintColor = editor.theme.accent
        slider.accessibilityLabel = "Position"
        slider.addAction(UIAction { [weak self] _ in self?.scrubbed() }, for: .valueChanged)
        time.font = editor.theme.digits(editor.theme.interfaceFont(CardLook(editor.theme).small.pointSize))
        time.textColor = editor.theme.quiet
        time.textAlignment = .right
        time.isAccessibilityElement = false
        [button, slider, time].forEach(addSubview)
        tick(0)
        update()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ file: AttachedFile) {}

    private func update() {
        let theme = editor?.theme ?? BlockTheme()
        button.setImage(theme.image(isPlaying ? "pause.circle.fill" : "play.circle.fill", size: 32, UIImage.SymbolConfiguration(pointSize: 28)), for: .normal)
        button.accessibilityLabel = isPlaying ? "Pause" : "Play \(name)"
    }

    private func tick(_ seconds: Double) {
        if !slider.isTracking { slider.value = length > 0 ? Float(seconds / length) : 0 }
        time.text = "\(PlayTime.text(seconds)) / \(PlayTime.text(length))"
        slider.spoken = "\(PlayTime.text(seconds)) of \(PlayTime.text(length))"
        setNeedsLayout()
    }

    /// Nothing is opened until it's wanted.
    private func ready() -> AVPlayer {
        if let player { return player }
        let item = AVPlayerItem(url: url), new = AVPlayer(playerItem: item)
        new.allowsExternalPlayback = false
        player = new
        ticks = new.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in MainActor.assumeIsolated { self?.tick(time.seconds) } }
        watches = [
            new.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor in self?.update() } },
            item.observe(\.status) { [weak self] item, _ in
                let failed = item.status == .failed, length = item.duration.seconds
                Task { @MainActor in self?.opened(failed: failed, length: length) }
            },
        ]
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pause()
                self?.player?.seek(to: .zero)
            }
        }
        return new
    }

    private func opened(failed: Bool, length: Double) {
        if length.isFinite, length > 0 { self.length = length }
        guard failed else { return }
        stop()
        editor?.media.tell("“\(name)” can’t be played here", "Open it instead, or share it with an app that can play it.")
    }

    func toggle() {
        if isPlaying { return pause() }
        editor?.media.started(self)
        Sound.begin()
        ready().play()
        update()
    }

    private func scrubbed() {
        let seconds = Double(slider.value) * length
        ready().seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        tick(seconds)
    }

    func pause() {
        guard let player, player.rate > 0 || isPlaying else { return }
        player.pause()
        Sound.end()
        update()
    }

    func stop() {
        pause()
        if let ticks { player?.removeTimeObserver(ticks) }
        if let ending { NotificationCenter.default.removeObserver(ending) }
        (ticks, ending, watches, player) = (nil, nil, [], nil)
        tick(0)
        update()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The document closed, or the block went.
        if window == nil { stop() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = CGRect(x: 6, y: 0, width: 44, height: bounds.height)
        let wide = min(("\(PlayTime.text(length)) / \(PlayTime.text(length))" as NSString).size(withAttributes: [.font: time.font!]).width.rounded(.up) + 2, bounds.width / 2)
        time.frame = CGRect(x: bounds.width - wide - CardLook.padding, y: 0, width: wide, height: bounds.height)
        time.adjustsFontSizeToFitWidth = true
        slider.frame = CGRect(x: button.frame.maxX + 6, y: 0, width: max(time.frame.minX - button.frame.maxX - 18, 0), height: bounds.height)
    }
}

/// A picture from the video until someone presses play, and then the system's player.
final class VideoPlayerView: UIView, FileContent, BlockPlayer, AVPlayerViewControllerDelegate {
    private let url: URL
    private var file: AttachedFile
    private weak var editor: BlockEditor?
    private let poster = UIImageView(), button = ReachingButton(type: .custom)
    private(set) var controller: AVPlayerViewController?
    private var holder: UIViewController?
    /// Filling the screen takes this view out of its window, which mustn't count as closing the document.
    private var isFullScreen = false
    private var watch: NSKeyValueObservation?

    init(_ url: URL, _ file: AttachedFile, _ editor: BlockEditor) {
        (self.url, self.file, self.editor) = (url, file, editor)
        super.init(frame: .zero)
        backgroundColor = .black
        poster.contentMode = .scaleAspectFit
        addSubview(poster)
        button.setImage(editor.theme.image("play.circle.fill", size: 60, UIImage.SymbolConfiguration(pointSize: 52)), for: .normal)
        button.tintColor = .white
        button.layer.shadowOpacity = 0.4
        button.layer.shadowRadius = 6
        button.layer.shadowOffset = .zero
        button.accessibilityLabel = "Play \(file.name)"
        button.addAction(UIAction { [weak self] _ in self?.play() }, for: .touchUpInside)
        addSubview(button)
        guard let picture = file.poster.flatMap(editor.image) else { return }
        Task { [weak self] in self?.poster.image = await Task.detached { ImageBlockView.load(picture, pixels: 1400) }.value }
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    func show(_ file: AttachedFile) { self.file = file }

    func play() {
        guard controller == nil else { controller?.player?.play(); return }
        editor?.media.started(self)
        Sound.begin()
        let item = AVPlayerItem(url: url), player = AVPlayer(playerItem: item), new = AVPlayerViewController()
        new.player = player
        new.delegate = self
        // Playing ends with the document, so it can't go off into a window of its own.
        new.allowsPictureInPicturePlayback = false
        new.updatesNowPlayingInfoCenter = false
        let holder = VideoHolder()
        holder.view.frame = bounds
        new.view.frame = holder.view.bounds
        (controller, self.holder) = (new, holder)
        let parent = sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
        parent?.addChild(holder)
        addSubview(holder.view)
        holder.addChild(new)
        holder.view.addSubview(new.view)
        new.didMove(toParent: holder)
        if let parent { holder.didMove(toParent: parent) }
        button.isHidden = true
        watch = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.failed() }
        }
        player.play()
    }

    private func failed() {
        stop()
        editor?.media.tell("“\(file.name)” can’t be played here", "Open it instead, or share it with an app that can play it.")
    }

    func pause() {
        guard let player = controller?.player, player.rate > 0 else { return }
        player.pause()
        Sound.end()
    }

    func stop() {
        guard let old = controller else { return }
        pause()
        if isFullScreen { old.dismiss(animated: false) }
        (controller, watch, isFullScreen) = (nil, nil, false)
        old.player = nil
        for controller in [old, holder].compactMap(\.self) where controller.parent != nil || controller === holder {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        holder = nil
        button.isHidden = false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, !isFullScreen { stop() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        poster.frame = bounds
        button.bounds.size = CGSize(width: 88, height: 88)
        button.center = CGPoint(x: bounds.midX, y: bounds.midY)
        holder?.view.frame = bounds
        if !isFullScreen { controller?.view.frame = bounds }
    }

    func playerViewController(_ controller: AVPlayerViewController, willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        isFullScreen = true
        coordinator.animate(alongsideTransition: nil) { [weak self] in if $0.isCancelled { self?.isFullScreen = false } }
    }

    func playerViewController(_ controller: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self, !context.isCancelled else { return }
            self.isFullScreen = false
            self.setNeedsLayout()
            if self.window == nil { self.stop() }
        }
    }
}
#endif
