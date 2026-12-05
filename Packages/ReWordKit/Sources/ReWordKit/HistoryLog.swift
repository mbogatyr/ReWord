import Foundation

public struct HistoryLog: Codable, Equatable, Sendable {
    /// Choices offered in Settings; 0 means "don't keep history".
    public static let limitOptions = [0, 5, 10, 25, 50]
    public static let defaultLimit = 10

    /// Any value outside `limitOptions` falls back to the default.
    public static func sanitized(_ limit: Int) -> Int {
        limitOptions.contains(limit) ? limit : defaultLimit
    }

    /// Newest first.
    public private(set) var entries: [HistoryEntry]

    public init(entries: [HistoryEntry] = []) {
        self.entries = entries
    }

    public mutating func append(_ entry: HistoryEntry, limit: Int) {
        entries.insert(entry, at: 0)
        trim(to: limit)
    }

    /// Drops the oldest entries beyond `limit`.
    public mutating func trim(to limit: Int) {
        let keep = max(0, limit)
        if entries.count > keep { entries.removeLast(entries.count - keep) }
    }
}
