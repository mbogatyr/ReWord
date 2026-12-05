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
    #expect(ProviderKind.custom.displayName == L10n.string("Свой (OpenAI-совместимый)"))
}

@Test func settingsDecodeEmptyObjectToDefaults() throws {
    let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(s == AppSettings())
}

@Test func settingsDecodePartialKeepsPresentFields() throws {
    let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"lmIdleMinutes":5}"#.utf8))
    #expect(s.lmIdleMinutes == 5)
    #expect(s.maxTextLength == 20_000)
}

@Test func maxTextLengthIsClampedToTheOfferedRange() throws {
    #expect(AppSettings(maxTextLength: 10).maxTextLength == 1_000)
    #expect(AppSettings(maxTextLength: 5_000_000).maxTextLength == 50_000)
    let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"maxTextLength":200000}"#.utf8))
    #expect(s.maxTextLength == 50_000)
}

@Test func actionDecodesPartialJSONWithDefaults() throws {
    let id = UUID()
    let a = try JSONDecoder().decode(Action.self, from: Data(#"{"id":"\#(id.uuidString)","name":"Мой","instruction":"Do it"}"#.utf8))
    #expect(a.id == id)
    #expect(a.name == "Мой")
    #expect(a.instruction == "Do it")
    #expect(a.provider == .lmStudio)
    #expect(a.model == "google/gemma-4-e4b")
    #expect(a.temperature == nil)
}

@Test func actionWithoutIDOrUnknownProviderStillDecodes() throws {
    let list = try JSONDecoder().decode([Action].self, from: Data(#"[{"name":"A","provider":"future"},{}]"#.utf8))
    #expect(list.count == 2)
    #expect(list[0].name == "A")
    #expect(list[0].provider == .lmStudio)
    #expect(list[1].name == L10n.string("Без названия"))
    #expect(list[0].id != list[1].id)
}

@Test func settingsDefaultModelsRoundTripAndDefaultEmpty() throws {
    #expect(AppSettings().defaultModels.isEmpty)
    let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(old.defaultModels == [:])
    let s = AppSettings(defaultModels: [.gemini: "gemini-flash-latest", .openAI: "gpt-5-mini"])
    let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
    #expect(back.defaultModels == s.defaultModels)
}

@Test func migrationResetsSlashModelsForCloudProvidersOnly() {
    func a(_ p: ProviderKind, _ m: String) -> Action { Action(name: "x", instruction: "", provider: p, model: m) }
    let input = [
        a(.gemini, "google/gemma-4-e4b"), a(.openAI, "org/m"), a(.anthropic, "x/y"),
        a(.gemini, "gemini-2.5-flash"), a(.openAI, ""),
        a(.custom, "meta-llama/llama-3"), a(.lmStudio, "google/gemma-4-e4b"),
    ]
    let (out, changed) = ActionMigration.resetForeignModels(input)
    #expect(changed)
    #expect(out.map(\.model) == ["", "", "", "gemini-2.5-flash", "", "meta-llama/llama-3", "google/gemma-4-e4b"])
    #expect(out.map(\.id) == input.map(\.id))
    let (_, again) = ActionMigration.resetForeignModels(out)
    #expect(!again)
}

@Test func fillDefaultModelOnlyWhenEmpty() {
    var s = AppSettings()
    let first = s.fillDefaultModelIfEmpty("a", for: .gemini)
    #expect(first)
    #expect(s.defaultModels[.gemini] == "a")
    // A default the user set meanwhile is never overwritten.
    let second = s.fillDefaultModelIfEmpty("b", for: .gemini)
    #expect(!second)
    #expect(s.defaultModels[.gemini] == "a")
    s.defaultModels[.openAI] = ""
    let emptyString = s.fillDefaultModelIfEmpty("c", for: .openAI)
    #expect(emptyString)
    #expect(s.defaultModels[.openAI] == "c")
    let emptyModel = s.fillDefaultModelIfEmpty("", for: .anthropic)
    #expect(!emptyModel)
    #expect(s.defaultModels[.anthropic] == nil)
}
