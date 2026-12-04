import Foundation

public struct HistoryLog: Codable, Equatable, Sendable {
    public static let maxEntries = 50

    /// Newest first.
    public private(set) var entries: [HistoryEntry]

    public init(entries: [HistoryEntry] = []) {
        self.entries = Array(entries.prefix(Self.maxEntries))
    }

    public mutating func append(_ entry: HistoryEntry) {
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
    }
}
