import Testing
import Foundation
@testable import ReWordKit

private func factory(settings: AppSettings = AppSettings(), keys: [ProviderKind: String] = [:]) -> ProviderFactory {
    ProviderFactory(settings: settings, secrets: InMemorySecretStore(keys: keys), http: MockHTTPClient())
}

@Test func factoryRequiresKeyForCloud() {
    for kind in [ProviderKind.openAI, .anthropic, .gemini] {
        #expect(throws: LLMError.missingAPIKey) { try factory().make(kind) }
        #expect(throws: LLMError.missingAPIKey) { try factory(keys: [kind: "   "]).make(kind) }
        #expect(throws: Never.self) { _ = try factory(keys: [kind: "k"]).make(kind) }
    }
    #expect(throws: Never.self) { _ = try factory().make(.lmStudio) }
}

@Test func factoryRequiresURLForCustom() throws {
    #expect(throws: LLMError.missingBaseURL) { try factory().make(.custom) }
    var s = AppSettings()
    s.baseURLs[.custom] = URL(string: "http://example.com/v1")
    #expect(throws: Never.self) { _ = try factory(settings: s).make(.custom) }
    #expect(throws: Never.self) { _ = try factory(settings: s, keys: [.custom: "k"]).make(.custom) }
}

@Test func factorySendsKeyToCustomOnlyWhenPresent() async throws {
    var s = AppSettings()
    s.baseURLs[.custom] = URL(string: "http://example.com/v1")
    let body = Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8)
    for (key, expected) in [("secret", "Bearer secret"), (nil, nil)] as [(String?, String?)] {
        let http = MockHTTPClient(responses: [(200, body)])
        let keys: [ProviderKind: String] = key.map { [.custom: $0] } ?? [:]
        let f = ProviderFactory(settings: s, secrets: InMemorySecretStore(keys: keys), http: http)
        _ = try await f.make(.custom).complete(CompletionRequest(system: "s", user: "u", model: "m"))
        #expect(http.requests.first?.value(forHTTPHeaderField: "Authorization") == expected)
        #expect(http.requests.first?.timeoutInterval == 300)
    }
}

@Test func factoryUsesSixtySecondTimeoutForCloud() async throws {
    let body = Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8)
    let http = MockHTTPClient(responses: [(200, body)])
    let f = ProviderFactory(settings: AppSettings(), secrets: InMemorySecretStore(keys: [.openAI: "k"]), http: http)
    _ = try await f.make(.openAI).complete(CompletionRequest(system: "s", user: "u", model: "m"))
    #expect(http.requests.first?.timeoutInterval == 60)
}
