#if canImport(UIKit)
import FormeModel
import UIKit

/// Where a formula is written: how it looks above, its LaTeX beneath, and buttons for what's hard to reach on a phone's
/// keyboard. Return and Done keep it, as does touching elsewhere. Esc leaves things as they were.
final class EquationEditor: UIViewController, UITextViewDelegate, UIPopoverPresentationControllerDelegate, UISheetPresentationControllerDelegate {
    private let theme: BlockTheme
    private let onFinish: (String?) -> Void
    private var isFinished = false

    let field = Field(), preview = EquationView(), message = UILabel()
    private let symbols = UIScrollView(), done = ReachingButton(configuration: .filled())
    private var previewHeight: NSLayoutConstraint!, fieldHeight: NSLayoutConstraint!

    /// What the buttons put in, with the caret left at the bar. Words selected go there instead.
    private static let snippets: [(title: String, name: String, text: String)] = [
        ("\\", "Backslash", "\\|"), ("x²", "Power", "^{|}"), ("x₂", "Subscript", "_{|}"), ("a⁄b", "Fraction", "\\frac{|}{}"), ("√", "Square root", "\\sqrt{|}"), ("{ }", "Braces", "{|}"),
        ("( )", "Brackets", "\\left(|\\right)"), ("∑", "Sum", "\\sum_{|}^{}"), ("∫", "Integral", "\\int_{|}^{}"), ("lim", "Limit", "\\lim_{| \\to }"), ("π", "Pi", "\\pi |"), ("θ", "Theta", "\\theta |"),
        ("≤", "At most", "\\le |"), ("≥", "At least", "\\ge |"), ("≠", "Not equal", "\\ne |"), ("×", "Times", "\\times |"), ("→", "Arrow", "\\to |"), ("∞", "Infinity", "\\infty |"),
        ("[ ]", "Matrix", "\\begin{pmatrix} | & \\\\ & \\end{pmatrix}"), ("abc", "Words", "\\text{|}"),
    ]

    /// - Parameter onFinish: Given the LaTeX, or nil to leave everything as it was.
    init(_ source: String, theme: BlockTheme, onFinish: @escaping (String?) -> Void) {
        (self.theme, self.onFinish) = (theme, onFinish)
        super.init(nibName: nil, bundle: nil)
        field.text = source
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    var source: String { field.text ?? "" }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.background
        view.tintColor = theme.accent

        preview.accessibilityIdentifier = "equationPreview"
        preview.isAccessibilityElement = true
        preview.accessibilityTraits = .updatesFrequently

        field.delegate = self
        field.onReturn = { [weak self] in self?.finish() }
        field.onEscape = { [weak self] in self?.cancel() }
        field.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: theme.interfaceFont(16, isMono: true), maximumPointSize: 28)
        field.tintColor = theme.caret
        field.backgroundColor = theme.fill
        field.layer.cornerRadius = 10
        field.textContainerInset = UIEdgeInsets(top: 10, left: 7, bottom: 10, right: 7)
        field.accessibilityLabel = "LaTeX"
        field.accessibilityIdentifier = "equationField"

        message.font = theme.interfaceFont(13, style: .footnote)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = theme.quiet
        message.numberOfLines = 2
        message.accessibilityIdentifier = "equationProblem"

        done.setTitle("Done", for: .normal)
        done.configuration?.baseForegroundColor = theme.onAccent
        done.configuration?.baseBackgroundColor = theme.accent
        let doneFont = theme.interfaceFont(17)
        done.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var look = $0; look.font = doneFont; return look }
        done.addAction(UIAction { [weak self] _ in self?.finish() }, for: .primaryActionTriggered)
        done.setContentCompressionResistancePriority(.required, for: .horizontal)
        done.setContentHuggingPriority(.required, for: .horizontal)

        let snippetFont = theme.interfaceFont(16, .medium)
        let buttons = UIStackView(arrangedSubviews: Self.snippets.map { snippet in
            var look = UIButton.Configuration.gray()
            look.title = snippet.title
            look.baseForegroundColor = theme.text
            look.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 11, bottom: 7, trailing: 11)
            look.titleTextAttributesTransformer = .init { var look = $0; look.font = snippetFont; return look }
            let button = ReachingButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.field.put(snippet.text) })
            button.accessibilityLabel = snippet.name
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            return button
        })
        buttons.spacing = 6
        symbols.showsHorizontalScrollIndicator = false
        symbols.addSubview(buttons)
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let bottom = UIStackView(arrangedSubviews: [symbols, done])
        bottom.spacing = 10
        let all = UIStackView(arrangedSubviews: [preview, field, message, bottom])
        all.axis = .vertical
        all.spacing = 10
        all.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(all)
        previewHeight = preview.heightAnchor.constraint(equalToConstant: 60)
        fieldHeight = field.heightAnchor.constraint(equalToConstant: 44)
        let area = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: area.topAnchor, constant: 14), all.leadingAnchor.constraint(equalTo: area.leadingAnchor, constant: 14), all.trailingAnchor.constraint(equalTo: area.trailingAnchor, constant: -14),
            previewHeight, fieldHeight, bottom.heightAnchor.constraint(equalToConstant: 44),
            buttons.leadingAnchor.constraint(equalTo: symbols.contentLayoutGuide.leadingAnchor), buttons.trailingAnchor.constraint(equalTo: symbols.contentLayoutGuide.trailingAnchor),
            buttons.topAnchor.constraint(equalTo: symbols.contentLayoutGuide.topAnchor), buttons.bottomAnchor.constraint(equalTo: symbols.contentLayoutGuide.bottomAnchor),
            buttons.heightAnchor.constraint(equalTo: symbols.frameLayoutGuide.heightAnchor),
        ])
        show()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        _ = field.becomeFirstResponder()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fit()
    }

    // MARK: Showing

    private func show() {
        let equation = Equation(source)
        // While it's half written it often can't be read. The last that could stays, so it doesn't flicker.
        if equation.isEmpty || equation.content != nil || preview.picture == nil { preview.show(EquationPicture(equation.content == nil ? "" : source, theme)) }
        preview.alpha = equation.problem == nil && !equation.isEmpty ? 1 : 0.4
        preview.accessibilityLabel = equation.isEmpty ? "Preview" : "Preview: \(equation.spoken)"
        message.text = equation.isEmpty ? "Write LaTeX, such as x^2 or \\frac{a}{b}" : equation.problem?.message ?? " "
        fit()
    }

    /// As tall as what's in it, within reason.
    private func fit() {
        guard isViewLoaded, view.bounds.width > 0 else { return }
        let width = view.bounds.width - 28
        let tall = min(max(preview.picture?.size(width: width).height ?? 0, 60), 220).rounded(.up), lines = min(max(field.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height, 44), 130).rounded(.up)
        if previewHeight.constant != tall { previewHeight.constant = tall }
        if fieldHeight.constant != lines { fieldHeight.constant = lines }
        field.isScrollEnabled = lines >= 130
        let height = 14 + tall + 10 + lines + 10 + max(message.sizeThatFits(CGSize(width: width, height: 200)).height, 16).rounded(.up) + 10 + 44 + 14
        guard abs(preferredContentSize.height - height) > 0.5 else { return }
        preferredContentSize = CGSize(width: Self.width, height: height)
        sheetPresentationController?.animateChanges { sheetPresentationController?.invalidateDetents() }
    }

    static let width: CGFloat = 440

    func textViewDidChange(_ textView: UITextView) { show() }

    // MARK: Opening and closing

    /// Beside the formula where there's room, and over the keyboard on a phone.
    func open(from presenter: UIViewController, over source: UIView, at rect: CGRect) {
        // The window's, as the text can be a narrow column in a wide one.
        let width = source.window?.bounds.width ?? source.bounds.width
        if width < 560 {
            modalPresentationStyle = .pageSheet
            sheetPresentationController?.detents = [.custom { [weak self] _ in self.map { max($0.preferredContentSize.height, 180) } }]
            sheetPresentationController?.preferredCornerRadius = 20
            sheetPresentationController?.delegate = self
            // On a sheet it's the width of the screen, whatever it would rather be.
            view.frame.size.width = width
        } else {
            modalPresentationStyle = .popover
            view.frame.size.width = Self.width
            popoverPresentationController?.sourceView = source
            popoverPresentationController?.sourceRect = rect
            popoverPresentationController?.permittedArrowDirections = [.up, .down]
            popoverPresentationController?.delegate = self
        }
        fit()
        presenter.present(self, animated: true)
    }

    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { modalPresentationStyle == .popover ? .none : modalPresentationStyle }

    /// Closed by touching elsewhere, which isn't asking for what was written to be lost.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { end(source) }

    func finish() { close(source) }
    func cancel() { close(nil) }

    private func close(_ source: String?) {
        guard !isFinished else { return }
        guard presentingViewController != nil else { return end(source) }
        // Once it's gone, or the document can't have the keyboard back.
        dismiss(animated: true) { self.end(source) }
    }

    private func end(_ source: String?) {
        guard !isFinished else { return }
        isFinished = true
        onFinish(source)
    }

    // MARK: Field

    final class Field: UITextView {
        var onReturn: (() -> Void)?
        var onEscape: (() -> Void)?

        init() {
            super.init(frame: .zero, textContainer: nil)
            autocorrectionType = .no
            autocapitalizationType = .none
            spellCheckingType = .no
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            inlinePredictionType = .no
            returnKeyType = .done
            keyboardType = .asciiCapable
            isScrollEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        override func insertText(_ text: String) { if text == "\n" { onReturn?() } else { super.insertText(text) } }

        /// Puts in LaTeX with the caret, or what was selected, at the bar.
        func put(_ snippet: String) {
            let parts = snippet.components(separatedBy: "|"), chosen = selectedTextRange.flatMap { text(in: $0) } ?? "", start = selectedRange.location
            insertText(parts[0] + chosen + parts[1])
            let inside = start + (parts[0] as NSString).length + (chosen as NSString).length
            // With something in the first place, on to the next.
            let next = chosen.isEmpty ? nil : (parts[1] as NSString).range(of: "{}")
            selectedRange = NSRange(location: next.map { $0.location == NSNotFound ? inside + (parts[1] as NSString).length : inside + $0.location + 1 } ?? inside, length: 0)
        }

        override var keyCommands: [UIKeyCommand]? {
            func key(_ input: String, _ modifiers: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
                let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
            return [key(UIKeyCommand.inputEscape, [], #selector(escapePressed)), key("\r", .command, #selector(donePressed)), key("\r", .shift, #selector(breakLine)), key("\t", [], #selector(nextPlace))] + (super.keyCommands ?? [])
        }

        @objc private func escapePressed() { onEscape?() }
        @objc private func donePressed() { onReturn?() }
        @objc private func breakLine() { super.insertText("\n") }

        /// To the next empty braces, as after the top of a fraction.
        @objc func nextPlace() {
            let text = self.text as NSString, from = min(NSMaxRange(selectedRange), text.length)
            let next = text.range(of: "{}", range: NSRange(location: from, length: text.length - from))
            if next.location != NSNotFound { selectedRange = NSRange(location: next.location + 1, length: 0) } else if from < text.length, text.character(at: from) == 125 { selectedRange = NSRange(location: from + 1, length: 0) }
        }
    }
}
#endif
