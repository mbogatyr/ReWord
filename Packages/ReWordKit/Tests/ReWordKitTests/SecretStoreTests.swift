import Testing
import Foundation
import Security
@testable import ReWordKit

@Test func keychainRoundTrip() throws {
    let store = KeychainSecretStore(service: "com.reword.tests.\(UUID())")
    defer { try? store.setAPIKey(nil, for: .openAI); try? store.setAPIKey(nil, for: .gemini) }
    #expect(try store.apiKey(for: .openAI) == nil) // missing item is nil, not an error
    #expect(!store.hasAPIKey(for: .openAI))
    try store.setAPIKey("  sk-1\n", for: .openAI)
    #expect(try store.apiKey(for: .openAI) == "sk-1")
    #expect(store.hasAPIKey(for: .openAI))
    try store.setAPIKey("sk-2", for: .openAI)
    #expect(try store.apiKey(for: .openAI) == "sk-2")
    try store.setAPIKey("g", for: .gemini)
    try store.setAPIKey("", for: .openAI)
    #expect(try store.apiKey(for: .openAI) == nil)
    #expect(!store.hasAPIKey(for: .openAI))
    #expect(try store.apiKey(for: .gemini) == "g")
    try store.setAPIKey(nil, for: .openAI) // deleting a missing item is not an error
}

@Test func inMemoryStoreTrimsAndDeletes() throws {
    let s = InMemorySecretStore()
    try s.setAPIKey(" k ", for: .anthropic)
    #expect(try s.apiKey(for: .anthropic) == "k")
    try s.setAPIKey(nil, for: .anthropic)
    #expect(try s.apiKey(for: .anthropic) == nil)
}

@Test func keychainReadStatusMapping() throws {
    #expect(try KeychainSecretStore.readResult(status: errSecItemNotFound, data: nil) == nil)
    #expect(try KeychainSecretStore.readResult(status: errSecSuccess, data: Data("k".utf8)) == "k")
    for status in [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed] {
        #expect(throws: KeychainError(status: status)) {
            try KeychainSecretStore.readResult(status: status, data: nil)
        }
    }
}

@Test func inMemoryStoreCanSimulateDeniedRead() {
    let s = InMemorySecretStore(keys: [.openAI: "k"], readError: KeychainError(status: errSecAuthFailed))
    #expect(throws: KeychainError(status: errSecAuthFailed)) { try s.apiKey(for: .openAI) }
}
