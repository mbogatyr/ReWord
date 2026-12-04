import Testing
import Foundation
@testable import ReWordKit

@Test func keychainRoundTrip() throws {
    let store = KeychainSecretStore(service: "com.reword.tests.\(UUID())")
    defer { try? store.setAPIKey(nil, for: .openAI); try? store.setAPIKey(nil, for: .gemini) }
    #expect(store.apiKey(for: .openAI) == nil)
    try store.setAPIKey("  sk-1\n", for: .openAI)
    #expect(store.apiKey(for: .openAI) == "sk-1")
    try store.setAPIKey("sk-2", for: .openAI)
    #expect(store.apiKey(for: .openAI) == "sk-2")
    try store.setAPIKey("g", for: .gemini)
    try store.setAPIKey("", for: .openAI)
    #expect(store.apiKey(for: .openAI) == nil)
    #expect(store.apiKey(for: .gemini) == "g")
    try store.setAPIKey(nil, for: .openAI) // deleting a missing item is not an error
}

@Test func inMemoryStoreTrimsAndDeletes() throws {
    let s = InMemorySecretStore()
    try s.setAPIKey(" k ", for: .anthropic)
    #expect(s.apiKey(for: .anthropic) == "k")
    try s.setAPIKey(nil, for: .anthropic)
    #expect(s.apiKey(for: .anthropic) == nil)
}
