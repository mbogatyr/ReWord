import Foundation
import Security

public protocol SecretStore: Sendable {
    /// nil when no key is stored. Throws `KeychainError` when the key exists but can't be read
    /// (access denied, prompt cancelled, interaction not allowed, …), so that never looks like "not set".
    /// May block on a system prompt: call it off the main actor when a run is waiting on it.
    func apiKey(for kind: ProviderKind) throws -> String?
    /// nil or empty (after trimming) deletes the key; otherwise overwrites.
    func setAPIKey(_ key: String?, for kind: ProviderKind) throws
    /// Whether a key is stored, without reading it (so it never asks for Keychain access).
    func hasAPIKey(for kind: ProviderKind) -> Bool
}

extension SecretStore {
    public func hasAPIKey(for kind: ProviderKind) -> Bool {
        ((try? apiKey(for: kind)) ?? nil) != nil
    }
}

public struct KeychainError: Error, Equatable, Sendable {
    public let status: OSStatus
    public init(status: OSStatus) { self.status = status }
}

public struct KeychainSecretStore: SecretStore {
    public let service: String

    public init(service: String = "com.reword.app.apikeys") { self.service = service }

    private func query(_ kind: ProviderKind) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.rawValue,
        ]
    }

    public func apiKey(for kind: ProviderKind) throws -> String? {
        var q = query(kind)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return try Self.readResult(status: status, data: out as? Data)
    }

    /// Asks for the item's attributes only: unlike its data, they don't need the item's access
    /// control, so this never shows a Keychain prompt. Anything but "not found" counts as present.
    public func hasAPIKey(for kind: ProviderKind) -> Bool {
        var q = query(kind)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) != errSecItemNotFound
    }

    /// Maps a `SecItemCopyMatching` result: not found → nil; success → the text; anything else throws.
    static func readResult(status: OSStatus, data: Data?) throws -> String? {
        switch status {
        case errSecSuccess: return data.flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    public func setAPIKey(_ key: String?, for kind: ProviderKind) throws {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            let status = SecItemDelete(query(kind) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = Data(trimmed.utf8)
        let update = SecItemUpdate(query(kind) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var add = query(kind)
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [ProviderKind: String]
    private let readError: Error?

    /// `readError`: thrown by every read (simulates a denied Keychain access).
    public init(keys: [ProviderKind: String] = [:], readError: Error? = nil) {
        self.keys = keys
        self.readError = readError
    }

    public func apiKey(for kind: ProviderKind) throws -> String? {
        if let readError { throw readError }
        return lock.withLock { keys[kind] }
    }

    public func setAPIKey(_ key: String?, for kind: ProviderKind) throws {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lock.withLock { keys[kind] = trimmed.isEmpty ? nil : trimmed }
    }
}
