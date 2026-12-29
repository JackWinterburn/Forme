#if canImport(UIKit)
import UIKit

/// Undo for the whole document.
///
/// The text system's own undo remembers positions, and loses track of them when blocks change around it. So this ignores
/// what the system offers and records every change to the text instead, whoever made it. The system still finds it as the
/// view's undo manager, so shake, the three-finger gestures and the Edit menu work as usual.
@MainActor
final class History: UndoManager, @unchecked Sendable {
    private struct Change {
        var location: Int
        var old: NSAttributedString
        var new: NSAttributedString
    }

    private final class Step {
        var changes: [Change] = []
        var name = ""
        let before: NSRange
        var after: NSRange
        /// Whether typing can still add to it.
        var isOpen = true
        var lastChange = Date.now
        /// What it can be joined to, for changes that come one after another but aren't typing in the text.
        var key: String?
        /// For something that isn't in the text at all.
        var action: (undo: () -> Void, redo: () -> Void)?

        init(_ selection: NSRange) { (before, after) = (selection, selection) }
    }

    /// The text as of the last change, to know what each one replaced.
    private let shadow = NSMutableAttributedString()
    private var undos: [Step] = []
    private var redos: [Step] = []
    private var depth = 0
    private var isPaused = false
    /// The selection before the change being made.
    var selection = NSRange()
    /// Puts the text back as it was: what to replace with what, in order, then what to select.
    var restore: (([(range: NSRange, text: NSAttributedString)], NSRange) -> Void)?
    /// Told of every change to the text, undoable or not: where, and what was replaced with what.
    var onReplace: ((_ location: Int, _ old: NSAttributedString, _ new: NSAttributedString) -> Void)?

    override init() {
        super.init()
        super.disableUndoRegistration()
    }

    // MARK: Recording

    /// Call after every edit to the storage.
    func record(_ storage: NSTextStorage, isComposing: Bool) {
        let range = storage.editedRange, oldRange = NSRange(location: range.location, length: range.length - storage.changeInLength)
        guard range.location != NSNotFound, NSMaxRange(oldRange) <= shadow.length else { return reset(storage) }
        let new = storage.attributedSubstring(from: range), old = shadow.attributedSubstring(from: oldRange)
        shadow.replaceCharacters(in: oldRange, with: new)
        onReplace?(range.location, old, new)
        guard !isPaused, !isSame(old, new) else { return }
        redos = []
        if depth == 0 {
            let goesOn = undos.last.map { step in
                step.isOpen && (isComposing || (step.after == selection && step.lastChange.timeIntervalSinceNow > -2 && !startsWord(new.string, after: step)))
            } ?? false
            if !goesOn { undos.append(Step(selection)) }
        }
        undos.last?.changes.append(Change(location: range.location, old: old, new: new))
        undos.last?.lastChange = .now
        if undos.count > 500 { undos.removeFirst() }
    }

    /// Whether the document would be the same with either. The system touches up fonts and the like by itself, and those come
    /// from the kind of block anyway.
    private func isSame(_ a: NSAttributedString, _ b: NSAttributedString) -> Bool {
        guard a.string == b.string else { return false }
        func kept(_ text: NSAttributedString) -> NSAttributedString {
            let result = NSMutableAttributedString(string: text.string)
            for key in [NSAttributedString.Key.block, .styles, .target, .number, .joins, .attachment] {
                text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                    if let value { result.addAttribute(key, value: value, range: range) }
                }
            }
            return result
        }
        return kept(a).isEqual(to: kept(b))
    }

    /// Undoing takes back a few words at a time, not a whole paragraph.
    private func startsWord(_ text: String, after step: Step) -> Bool {
        step.changes.count > 24 && step.changes.last?.new.string.last == " "
    }

    /// The change is complete, and the caret has settled.
    func settle(_ selection: NSRange) {
        self.selection = selection
        if depth == 0, !isPaused { undos.last?.after = selection }
    }

    /// The caret moved without anything changing, so what's typed next is a step of its own.
    func moved(_ selection: NSRange) { self.selection = selection }

    /// Makes one step of everything done inside.
    func group(_ name: String? = nil, joiningTyping: Bool = false, _ body: () -> Void) {
        if isPaused { return body() }
        if depth == 0, !(joiningTyping && undos.last?.isOpen == true) { undos.append(Step(selection)) }
        depth += 1
        body()
        depth -= 1
        guard depth == 0, let step = undos.last else { return }
        if step.changes.isEmpty { undos.removeLast(); return }
        if let name { step.name = name }
        if !joiningTyping { step.isOpen = false }
    }

    /// As `group`, but adds to the last step if that was the same kind of change a moment ago.
    func group(_ name: String?, key: String?, _ body: () -> Void) {
        guard depth == 0, let key, let last = undos.last, last.key == key, last.lastChange.timeIntervalSinceNow > -2, last.changes.count < 24 else {
            let count = undos.count
            group(name, body)
            if undos.count > count { undos.last?.key = key }
            return
        }
        depth += 1
        body()
        depth -= 1
    }

    /// A step for something kept outside the text.
    func record(_ name: String, undo: @escaping () -> Void, redo: @escaping () -> Void) {
        undos.last?.isOpen = false
        let step = Step(selection)
        (step.name, step.isOpen, step.action) = (name, false, (undo, redo))
        undos.append(step)
        redos = []
    }

    /// Changes that aren't to be undone.
    func pause(_ body: () -> Void) {
        let was = isPaused
        isPaused = true
        body()
        isPaused = was
    }

    private func reset(_ storage: NSTextStorage) {
        onReplace?(0, NSAttributedString(attributedString: shadow), storage)
        shadow.setAttributedString(storage)
        removeAllActions()
    }

    // MARK: What the system asks for

    override var canUndo: Bool { !undos.isEmpty }
    override var canRedo: Bool { !redos.isEmpty }
    override var undoActionName: String { undos.last?.name ?? "" }
    override var redoActionName: String { redos.last?.name ?? "" }
    override var undoMenuItemTitle: String { undoMenuTitle(forUndoActionName: undoActionName) }
    override var redoMenuItemTitle: String { redoMenuTitle(forUndoActionName: redoActionName) }

    override func undo() {
        guard depth == 0, let step = undos.popLast() else { return }
        step.isOpen = false
        redos.append(step)
        defer { undos.last?.isOpen = false }
        if let action = step.action { return action.undo() }
        pause { restore?(step.changes.reversed().map { (NSRange(location: $0.location, length: $0.new.length), $0.old) }, step.before) }
    }

    override func redo() {
        guard depth == 0, let step = redos.popLast() else { return }
        undos.append(step)
        if let action = step.action { return action.redo() }
        pause { restore?(step.changes.map { (NSRange(location: $0.location, length: $0.old.length), $0.new) }, step.after) }
    }

    override func undoNestedGroup() { undo() }
    override func removeAllActions() { (undos, redos) = ([], []) }
    override func removeAllActions(withTarget target: Any) {}
    override func beginUndoGrouping() {}
    override func endUndoGrouping() {}
    override func enableUndoRegistration() {}
    override func disableUndoRegistration() {}
    override func setActionName(_ name: String) {}
}
#endif
