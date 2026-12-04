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

    /// nil when the file is missing or cannot be decoded.
    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
