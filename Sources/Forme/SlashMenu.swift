#if canImport(UIKit)
import UIKit

/// The list of blocks that opens at the caret and narrows as you type.
final class SlashMenu: PickMenu {
    private let onPick: (BlockCommand) -> Void
    private let everything: [BlockCommand]
    private(set) var shown: [BlockCommand]

    /// `wasTyped` if it was opened by typing "/", so there's a slash to take away again.
    init(wasTyped: Bool, theme: BlockTheme, canAddImages: Bool, isPart: Bool = false, allowsSynced: Bool = true, inserts: [BlockInsert], onPick: @escaping (BlockCommand) -> Void) {
        self.onPick = onPick
        everything = BlockCommand.insertable.filter { ($0 != .addImage || canAddImages) && !(isPart && $0.makesContainer) && ($0 != .synced || allowsSynced) } + inserts.map(BlockCommand.insert)
        shown = everything
        super.init(trigger: wasTyped ? "/" : "", theme: theme, name: "slashMenu")
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// False when nothing matches, and the slash was meant as a slash.
    override func filter(_ typed: String) -> Bool {
        let typed = typed.lowercased()
        let next = typed.isEmpty ? everything : everything.filter { command in
            command.title.lowercased().contains(typed) || command.aliases.contains { $0.hasPrefix(typed) }
        }
        // What's called that comes before what might also be meant.
        func isCalled(_ command: BlockCommand) -> Bool { command.title.lowercased().split(separator: " ").contains { $0.hasPrefix(typed) } }
        let shown = Self.colors(typed, among: typed.isEmpty ? next : next.filter(isCalled) + next.filter { !isCalled($0) })
        guard !shown.isEmpty, !typed.hasPrefix(" ") else { return false }
        if shown != self.shown {
            self.shown = shown
            rebuild()
        }
        return true
    }

    /// Adds the colours that are being typed. They come first unless what's typed is the start of something else's name, as
    /// "red" isn't, though it's in "Numbered".
    private static func colors(_ typed: String, among others: [BlockCommand]) -> [BlockCommand] {
        let colors = typed.count < 2 ? [] : BlockCommand.colors.filter { command in
            guard case .blockColor(let choice) = command else { return false }
            let names = [choice.title.lowercased(), choice.title.lowercased().replacing("grey", with: "gray").replacing("colour", with: "color")]
            let groups = choice.isBackground ? ["background"] : ["colour", "color"]
            return names.contains { $0.hasPrefix(typed) } || (typed.count > 3 && groups.contains { $0.hasPrefix(typed) })
        }
        let isNamed = others.contains { command in command.title.lowercased().split(separator: " ").contains { $0.hasPrefix(typed) } || command.aliases.contains { $0.hasPrefix(typed) } }
        return isNamed ? others + colors : colors + others
    }

    override func picked(_ index: Int) { onPick(shown[index]) }

    private func rebuild() { offer(shown.map { Item(title: $0.title, detail: $0.typed, isTyped: true, image: $0.icon(in: theme)) }) }
}
#endif
