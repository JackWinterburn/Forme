import Foundation

/// How many times each device has changed something. Comparing two tells whether one came after the other, or whether they
/// were changed apart, without trusting any clock.
public struct Version: Hashable, Codable, Sendable {
    public enum Order { case same, older, newer, apart }

    public private(set) var counts: [String: Int]

    public init(_ counts: [String: Int] = [:]) { self.counts = counts }

    public var isEmpty: Bool { counts.isEmpty }

    public mutating func bump(_ device: String) { counts[device, default: 0] += 1 }

    /// How this version stands to another.
    public func compared(to other: Version) -> Order {
        var ahead = false, behind = false
        for device in Set(counts.keys).union(other.counts.keys) {
            let mine = counts[device] ?? 0, theirs = other.counts[device] ?? 0
            if mine > theirs { ahead = true }
            if mine < theirs { behind = true }
        }
        return ahead && behind ? .apart : ahead ? .newer : behind ? .older : .same
    }

    public func merged(with other: Version) -> Version { Version(counts.merging(other.counts, uniquingKeysWith: max)) }

    /// The same on every device, so they all settle ties the same way.
    var tieBreaker: String { counts.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",") }

    public init(from decoder: Decoder) throws { counts = try decoder.singleValueContainer().decode([String: Int].self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(counts)
    }
}
