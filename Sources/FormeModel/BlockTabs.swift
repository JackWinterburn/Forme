import Foundation

extension BlockKind {
    /// Named tabs that each hold blocks, one on show at a time. Which one that is isn't part of the document.
    public static let tabs = BlockKind("tabs")
}

extension BlockPart {
    /// What a tab is called.
    public var name: String {
        get { props["name"]?.string ?? "" }
        set { props["name"] = newValue.isEmpty ? nil : .string(newValue) }
    }

    /// How often it's been renamed. All the names are in one block, so this is how merging tells whose is the newer.
    fileprivate var renamed: Double {
        get { props["renamed"]?.number ?? 0 }
        set { props["renamed"] = .number(newValue) }
    }

    /// The names from both copies, when tabs were changed on two devices.
    mutating func takeName(from other: BlockPart) {
        guard name != other.name, renamed <= other.renamed else { return }
        if renamed < other.renamed { return (name, renamed) = (other.name, other.renamed) }
        // Each named it afresh, so it's called both, the same way round on every device.
        if !name.contains(other.name) { name = other.name.contains(name) ? other.name : [name, other.name].sorted().joined(separator: " / ") }
        renamed += 1
    }
}

extension Block {
    /// Tabs with nothing in them yet.
    public static func tabs(_ names: [String]) -> Block {
        var block = Block(.tabs)
        block.parts = names.map { name in
            var part = BlockPart()
            part.name = name
            return part
        }
        for part in block.parts { block.setContents([Block()], of: part.id) }
        return block
    }

    /// What to call a tab, which is its place if it has no name.
    public func tabTitle(_ part: String) -> String {
        guard let index = parts.firstIndex(where: { $0.id == part }) else { return "" }
        return parts[index].name.isEmpty ? "Tab \(index + 1)" : parts[index].name
    }

    public mutating func renameTab(_ part: String, to name: String) {
        var parts = parts
        guard let index = parts.firstIndex(where: { $0.id == part }), parts[index].name != name else { return }
        parts[index].name = name
        parts[index].renamed += 1
        self.parts = parts
    }

    /// A name for another tab.
    public var nextTabName: String {
        let taken = Set(parts.map(\.name))
        return (parts.count + 1..<Int.max).lazy.map { "Tab \($0)" }.first { !taken.contains($0) } ?? ""
    }

    /// Puts a part somewhere else among the others, with what's in it.
    public mutating func movePart(_ part: String, to index: Int) {
        var parts = parts
        guard let from = parts.firstIndex(where: { $0.id == part }), parts.indices.contains(index) else { return }
        parts.insert(parts.remove(at: from), at: index)
        self.parts = parts
        setContents(contents(of: part), of: part)
    }

    /// What a container is where its parts can only follow one another, as on paper: each tab under its name.
    public var writtenOut: [Block] {
        parts.flatMap { part in (kind == .tabs ? [Block(.heading3, RichText(tabTitle(part.id)))] : []) + contents(of: part.id) }
    }
}
