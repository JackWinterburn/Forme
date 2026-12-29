import Foundation

public enum ImageAlignment: String, CaseIterable, Codable, Hashable, Sendable {
    case left, center, right

    public var title: String { self == .left ? "Left" : self == .center ? "Centre" : "Right" }
    public var symbol: String { self == .left ? "align.horizontal.left" : self == .center ? "align.horizontal.center" : "align.horizontal.right" }
}

extension Block {
    /// How much of the column's width an image takes up, from 0.1 to 1, so it looks the same on every device. Nil is its own
    /// size, or as much of it as fits.
    public var imageScale: Double? {
        get { props["scale"]?.number.map { min(max($0, 0.1), 1) } }
        set { props["scale"] = newValue.map { .number(min(max(($0 * 100).rounded() / 100, 0.1), 1)) } }
    }

    public var imageAlignment: ImageAlignment {
        get { props["align"]?.string.flatMap(ImageAlignment.init) ?? .left }
        set { props["align"] = newValue == .left ? nil : .string(newValue.rawValue) }
    }

    /// The words under an image, for everyone. What the image shows, for people who can't see it, is the block's `text`: the
    /// two are rarely the same, and plenty of documents have a description that was never meant to be on the page.
    ///
    /// Empty while one is being written, and nil when there isn't one.
    public var caption: RichText? {
        get { props["caption"].map(RichText.init(json:)) }
        set { props["caption"] = newValue?.json }
    }
}
