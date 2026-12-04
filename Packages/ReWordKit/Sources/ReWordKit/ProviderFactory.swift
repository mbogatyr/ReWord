import Foundation

public struct ProviderFactory: Sendable {
    private let settings: AppSettings
    private let secrets: SecretStore
    private let http: HTTPClient

    public init(settings: AppSettings, secrets: SecretStore, http: HTTPClient) {
        self.settings = settings
        self.secrets = secrets
        self.http = http
    }

    public func make(_ kind: ProviderKind) throws -> any LLMProvider {
        guard let baseURL = settings.baseURL(for: kind) else { throw LLMError.missingBaseURL }
        let key = secrets.apiKey(for: kind)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyKey = (key?.isEmpty == false) ? key : nil
        switch kind {
        case .openAI:
            guard let nonEmptyKey else { throw LLMError.missingAPIKey }
            return OpenAICompatibleProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: 60, http: http)
        case .anthropic:
            guard let nonEmptyKey else { throw LLMError.missingAPIKey }
            return AnthropicProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: 60, http: http)
        case .gemini:
            guard let nonEmptyKey else { throw LLMError.missingAPIKey }
            return GeminiProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: 60, http: http)
        case .lmStudio:
            return OpenAICompatibleProvider(baseURL: baseURL, apiKey: nil, timeout: 300, http: http)
        case .custom:
            return OpenAICompatibleProvider(baseURL: baseURL, apiKey: nonEmptyKey, timeout: 300, http: http)
        }
    }
}
