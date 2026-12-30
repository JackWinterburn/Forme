#if canImport(UIKit)
import UIKit

/// Something to ask or tell: a title, perhaps a message and fields to fill in, and the buttons that answer it.
public struct BlockPrompt {
    public struct Field {
        public var placeholder: String
        public var text: String
        public var keyboard: UIKeyboardType = .default
        public var capitalization: UITextAutocapitalizationType = .sentences
        public var correction: UITextAutocorrectionType = .default
        /// Whether there's a button in it that empties it.
        public var clears = false

        public init(_ placeholder: String, text: String = "", keyboard: UIKeyboardType = .default, capitalization: UITextAutocapitalizationType = .sentences,
                    correction: UITextAutocorrectionType = .default, clears: Bool = false) {
            (self.placeholder, self.text, self.keyboard, self.capitalization) = (placeholder, text, keyboard, capitalization)
            (self.correction, self.clears) = (correction, clears)
        }
    }

    public enum Role: Sendable {
        /// What Return does.
        case main
        case plain
        case cancel
        /// Takes something away.
        case delete
    }

    public struct Button {
        public var title: String
        public var role: Role
        /// Given what's in the fields, in their order.
        public var choose: @MainActor (_ typed: [String]) -> Void

        public init(_ title: String, role: Role = .plain, choose: @escaping @MainActor ([String]) -> Void = { _ in }) {
            (self.title, self.role, self.choose) = (title, role, choose)
        }
    }

    public var title: String
    public var message: String?
    public var fields: [Field]
    public var buttons: [Button]

    public init(_ title: String, message: String? = nil, fields: [Field] = [], buttons: [Button]) {
        (self.title, self.message, self.fields, self.buttons) = (title, message, fields, buttons)
    }
}

/// An app's own way of asking. Show the prompt, then call `choose` on the button picked, with what's in the fields.
@MainActor
public protocol BlockPrompts: AnyObject {
    func ask(_ prompt: BlockPrompt)
}

extension BlockEditor {
    /// Asks through the app's own prompts if it has them, or else with an alert.
    func ask(_ prompt: BlockPrompt) {
        if let prompts { prompts.ask(prompt) } else { view.present(Self.alert(prompt)) }
    }

    private static func alert(_ prompt: BlockPrompt) -> UIAlertController {
        let alert = UIAlertController(title: prompt.title, message: prompt.message, preferredStyle: .alert)
        for field in prompt.fields {
            alert.addTextField { input in
                input.placeholder = field.placeholder
                input.text = field.text
                input.keyboardType = field.keyboard
                input.autocapitalizationType = field.capitalization
                input.autocorrectionType = field.correction
                if field.clears { input.clearButtonMode = .whileEditing }
            }
        }
        for button in prompt.buttons {
            let style: UIAlertAction.Style = switch button.role {
            case .cancel: .cancel
            case .delete: .destructive
            case .main, .plain: .default
            }
            let action = UIAlertAction(title: button.title, style: style) { [weak alert] _ in
                button.choose(alert?.textFields?.map { $0.text ?? "" } ?? [])
            }
            alert.addAction(action)
            if button.role == .main, !prompt.fields.isEmpty { alert.preferredAction = action }
        }
        return alert
    }
}
#endif
