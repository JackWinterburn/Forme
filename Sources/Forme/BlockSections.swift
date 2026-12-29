#if canImport(UIKit)
import FormeModel
import UIKit

/// The headings and toggles a block comes under, worked out by going through the blocks in order.
///
/// A heading has everything down to the next as big, and a toggle has what's indented further than it is. What's in a toggle
/// stays in it: a heading in one ends with it, and doesn't end the section that the toggle is in.
struct BlockSections {
    /// A toggle has no level.
    typealias Section = (id: UUID, level: Int?, indent: Int)
    private(set) var open: [Section] = []

    /// Closes the sections that end before a block.
    mutating func arrive(at info: BlockInfo) {
        if let index = open.firstIndex(where: { $0.level == nil && $0.indent >= info.indent }) { open.removeSubrange(index...) }
        guard let level = info.kind.headingLevel else { return }
        while let last = open.last?.level, last >= level { open.removeLast() }
    }

    /// Opens the block's own, if it has one.
    mutating func enter(_ info: BlockInfo) { if info.kind.hasSection { open.append((info.id, info.kind.headingLevel, info.indent)) } }
}

extension BlockKind {
    /// Whether what comes under it can be folded away.
    var hasSection: Bool { isHeading || self == .toggle }
}
#endif
