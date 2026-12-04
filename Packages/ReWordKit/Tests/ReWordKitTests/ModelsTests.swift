import Testing
import Foundation
@testable import ReWordKit

@Test func actionRoundTripsThroughJSON() throws {
    let a = Action(id: UUID(), name: "Тест", instruction: "x", provider: .anthropic, model: "m", temperature: 0.3)
    #expect(try JSONDecoder().decode(Action.self, from: JSONEncoder().encode(a)) == a)
}

@Test func settingsFallBackToDefaultBaseURL() {
    var s = AppSettings(baseURLs: [:])
    #expect(s.baseURL(for: .lmStudio) == URL(string: "http://localhost:1234/v1"))
    s.baseURLs[.lmStudio] = URL(string: "http://127.0.0.1:9999/v1")
    #expect(s.baseURL(for: .lmStudio)?.port == 9999)
    #expect(s.baseURL(for: .custom) == nil)
}

@Test func settingsRoundTripThroughJSON() throws {
    var s = AppSettings(baseURLs: [:])
    s.baseURLs[.custom] = URL(string: "http://example.com/v1")
    #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)) == s)
}

@Test func providerKindMetadata() {
    #expect(ProviderKind.lmStudio.needsAPIKey == false)
    #expect(ProviderKind.custom.needsAPIKey == false)
    #expect(ProviderKind.openAI.needsAPIKey == true)
    #expect(ProviderKind.custom.displayName == "Свой (OpenAI-совместимый)")
}

@Test func settingsDecodeEmptyObjectToDefaults() throws {
    let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(s == AppSettings())
}

@Test func settingsDecodePartialKeepsPresentFields() throws {
    let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"lmIdleMinutes":5}"#.utf8))
    #expect(s.lmIdleMinutes == 5)
    #expect(s.longTextThreshold == 20_000)
}
