import Testing
import Foundation
import Security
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

@Test func factoryUsesLongTimeoutForCloud() async throws {
    let body = Data(#"{"choices":[{"message":{"content":"ok"}}]}"#.utf8)
    let http = MockHTTPClient(responses: [(200, body)])
    let f = ProviderFactory(settings: AppSettings(), secrets: InMemorySecretStore(keys: [.openAI: "k"]), http: http)
    _ = try await f.make(.openAI).complete(CompletionRequest(system: "s", user: "u", model: "m"))
    #expect(http.requests.first?.timeoutInterval == 180)
    #expect(ProviderFactory.timeout(for: .openAI) == 180)
    #expect(ProviderFactory.timeout(for: .lmStudio) == 300)
}

@Test func deniedKeychainReadIsNotMissingKey() {
    let secrets = InMemorySecretStore(keys: [.openAI: "k"], readError: KeychainError(status: errSecUserCanceled))
    let f = ProviderFactory(settings: AppSettings(), secrets: secrets, http: MockHTTPClient())
    #expect(throws: LLMError.keychainAccessDenied) { try f.make(.openAI) }
    #expect(throws: Never.self) { _ = try f.make(.lmStudio) } // LM Studio never reads the keychain
}

/// Records whether the key was read on the main thread.
private final class ThreadSpySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var _readOnMain: [Bool] = []
    var readOnMain: [Bool] { lock.withLock { _readOnMain } }
    func apiKey(for kind: ProviderKind) throws -> String? {
        let main = Thread.isMainThread
        lock.withLock { _readOnMain.append(main) }
        return "k"
    }
    func setAPIKey(_ key: String?, for kind: ProviderKind) throws {}
}

@MainActor @Test func backgroundMakeReadsKeychainOffMainThread() async throws {
    let spy = ThreadSpySecretStore()
    let f = ProviderFactory(settings: AppSettings(), secrets: spy, http: MockHTTPClient())
    _ = try await f.makeInBackground(.openAI)
    #expect(spy.readOnMain == [false])
    let denied = ProviderFactory(settings: AppSettings(),
                                 secrets: InMemorySecretStore(readError: KeychainError(status: errSecAuthFailed)),
                                 http: MockHTTPClient())
    await #expect(throws: LLMError.keychainAccessDenied) { try await denied.makeInBackground(.gemini) }
}
