import Foundation

public enum AppPaths {
    /// `~/Library/Application Support/ReWord`. Not created on access; `JSONFileStore.save` creates parents.
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ReWord")
    }
}

public struct JSONFileStore<Value: Codable>: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public enum LoadOutcome {
        case loaded(Value)
        case missing
        /// The file couldn't be read or decoded and was renamed to the given URL.
        case quarantined(URL)
        /// The file couldn't be read or decoded, nor renamed out of the way.
        case failed(any Error)
    }

    /// nil only when the file doesn't exist; throws when it exists but can't be read or decoded.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }

    /// Loads the file; an unreadable one is renamed to `<name>.corrupt-<yyyyMMdd-HHmmss>.json`
    /// so the next save can't destroy it.
    public func loadOrQuarantine(now: Date = Date()) -> LoadOutcome {
        do {
            guard let value = try load() else { return .missing }
            return .loaded(value)
        } catch {
            do { return .quarantined(try quarantine(now: now)) } catch { return .failed(error) }
        }
    }

    private func quarantine(now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = "\(url.deletingPathExtension().lastPathComponent).corrupt-\(formatter.string(from: now))"
        let dir = url.deletingLastPathComponent()
        var target = dir.appendingPathComponent("\(stem).json")
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = dir.appendingPathComponent("\(stem)-\(n).json")
            n += 1
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
