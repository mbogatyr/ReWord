import Foundation
import os

public struct ProviderFactory: Sendable {
    private let settings: AppSettings
    private let secrets: SecretStore
    private let http: HTTPClient

    public init(settings: AppSettings, secrets: SecretStore, http: HTTPClient) {
        self.settings = settings
        self.secrets = secrets
        self.http = http
    }

    /// Request timeout per provider, in seconds. Local servers may need to load a model first.
    public static func timeout(for kind: ProviderKind) -> TimeInterval {
        switch kind {
        case .openAI, .anthropic, .gemini: 180
        case .lmStudio, .custom: 300
        }
    }

    /// `make` on a background thread: the Keychain read may block on a system access prompt,
    /// which must never freeze the main actor (menu, status icon, cancel hotkey).
    public func makeInBackground(_ kind: ProviderKind) async throws -> any LLMProvider {
        try await Task.detached(priority: .userInitiated) { try self.make(kind) }.value
    }

    /// Reads the API key synchronously; prefer `makeInBackground` from the main actor.
    public func make(_ kind: ProviderKind) throws -> any LLMProvider {
        guard let baseURL = settings.baseURL(for: kind) else { throw LLMError.missingBaseURL }
        let timeout = Self.timeout(for: kind)
        if kind == .lmStudio {
            return OpenAICompatibleProvider(baseURL: baseURL, apiKey: nil, timeout: timeout, http: http)
        }
        let key = try readKey(kind)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyKey = (key?.isEmpty == false) ? key : nil
        switch kind {
        case .openAI:
            guard let nonEmptyKey else { throw LLMError.missingAPIKey }
            return OpenAICompatibleProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: timeout, http: http)
        case .anthropic:
            guard let nonEmptyKey else { throw LLMError.missingAPIKey }
            return AnthropicProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: timeout, http: http)
        case .gemini:
            guard let nonEmptyKey else { throw LLMError.missingAPIKey }
            return GeminiProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: timeout, http: http)
        case .custom, .lmStudio:
            return OpenAICompatibleProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: timeout, http: http)
        }
    }

    /// Never logs key material: only the provider, the duration and the outcome.
    private func readKey(_ kind: ProviderKind) throws -> String? {
        let log = Logger(subsystem: "com.reword.app", category: "run")
        let start = ContinuousClock.now
        func ms() -> Int { Int((ContinuousClock.now - start) / .milliseconds(1)) }
        do {
            let key = try secrets.apiKey(for: kind)
            log.notice("keychain read \(ms(), privacy: .public) ms: provider=\(kind.rawValue, privacy: .public) found=\(key != nil, privacy: .public)")
            return key
        } catch {
            let status = (error as? KeychainError).map { String($0.status) } ?? String(describing: type(of: error))
            log.error("keychain read failed after \(ms(), privacy: .public) ms: provider=\(kind.rawValue, privacy: .public) status=\(status, privacy: .public)")
            throw LLMError.keychainAccessDenied
        }
    }
}
