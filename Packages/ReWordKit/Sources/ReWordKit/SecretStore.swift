import Foundation
import Security

public protocol SecretStore: Sendable {
    func apiKey(for kind: ProviderKind) -> String?
    /// nil or empty (after trimming) deletes the key; otherwise overwrites.
    func setAPIKey(_ key: String?, for kind: ProviderKind) throws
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

    public func apiKey(for kind: ProviderKind) -> String? {
        var q = query(kind)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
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

    public init(keys: [ProviderKind: String] = [:]) { self.keys = keys }

    public func apiKey(for kind: ProviderKind) -> String? { lock.withLock { keys[kind] } }

    public func setAPIKey(_ key: String?, for kind: ProviderKind) throws {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lock.withLock { keys[kind] = trimmed.isEmpty ? nil : trimmed }
    }
}
