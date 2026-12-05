import Foundation
import Testing
@testable import ReWordKit

private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(n) * 86_400) }
private func ids(_ list: [String]) -> [ModelInfo] { list.map { ModelInfo(id: $0) } }

@Suite struct ModelCatalogTests {
    @Test func geminiCandidatesKeepOnlyGeneralGeminiModels() {
        let list = ids(["gemini-3.1-flash", "gemini-flash-latest", "gemini-3.1-flash-image", "gemini-3.1-flash-tts",
                        "gemini-embedding-001", "gemini-live-3.1", "imagen-4.0", "veo-3.0", "gemma-4-27b-it",
                        "nano-banana-pro-preview", "aqa", "gemini-3.1-pro-preview"])
        #expect(ModelCatalog.candidates(list, for: .gemini).map(\.id) == ["gemini-3.1-flash", "gemini-3.1-pro-preview"])
    }

    @Test func openAICandidatesKeepOnlyChatModels() {
        let list = ids(["gpt-5-mini", "gpt-realtime", "gpt-5-codex", "whisper-1", "text-embedding-3-small",
                        "omni-moderation-latest", "gpt-4o-mini-transcribe", "gpt-4o-search-preview", "sora-2",
                        "gpt-5-pro", "gpt-3.5-turbo-instruct", "babbage-002", "o4-mini", "o3", "chatgpt-4o-latest",
                        "o4-mini-deep-research", "dall-e-3", "gpt-5.4-mini"])
        #expect(ModelCatalog.candidates(list, for: .openAI).map(\.id) == ["gpt-5-mini", "o4-mini", "o3", "gpt-5.4-mini"])
    }

    @Test func newestFirstUsesDatesWhenPresent() {
        let models = [ModelInfo(id: "a", created: day(1)), ModelInfo(id: "b", created: day(3)), ModelInfo(id: "c", created: day(2))]
        #expect(ModelCatalog.newestFirst(models).map(\.id) == ["b", "c", "a"])
    }

    @Test func newestFirstUsesVersionNumbersWithoutDates() {
        let list = ids(["gemini-2.5-flash", "gemini-3.1-pro", "gemini-3-flash", "gemini-10-flash", "gemini-3.1-flash-preview"])
        #expect(ModelCatalog.newestFirst(list).map(\.id)
                == ["gemini-10-flash", "gemini-3.1-pro", "gemini-3.1-flash-preview", "gemini-3-flash", "gemini-2.5-flash"])
    }

    @Test func versionParsingHandlesRealIds() {
        #expect(ModelCatalog.version(of: "claude-haiku-5-5-20251001") == [5, 5])
        #expect(ModelCatalog.version(of: "claude-3-5-haiku-20241022") == [3, 5])
        #expect(ModelCatalog.version(of: "gpt-5.4-mini") == [5, 4])
        #expect(ModelCatalog.version(of: "gpt-5-mini-2025-08-07") == [5])
        #expect(ModelCatalog.version(of: "gpt-4o-mini") == [4])
        #expect(ModelCatalog.version(of: "o1-2024-12-17") == [])
        #expect(ModelCatalog.version(of: "gemini-3.1-flash") == [3, 1])
        #expect(ModelCatalog.version(of: "mystery") == [])
    }

    @Test func modelNotFoundDetection() {
        #expect(LLMError.http(status: 404, message: "models/x is not found").isModelNotFound)
        #expect(LLMError.http(status: 400, message: "The model `x` does not exist").isModelNotFound)
        #expect(!LLMError.http(status: 400, message: "bad request").isModelNotFound)
        #expect(!LLMError.unauthorized().isModelNotFound)
    }
}

@Suite struct DefaultModelPickerTests {
    @Test func geminiTakesTheFastModelOfTheNewestStableGeneration() {
        let list = ids(["gemini-2.5-flash", "gemini-2.5-pro", "gemini-3.0-flash", "gemini-3.0-pro", "gemini-3.0-flash-lite",
                        "gemini-3.1-pro-preview", "gemini-flash-latest", "gemma-4-27b-it"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: list) == "gemini-3.0-flash")
    }

    @Test func worksWithUnknownFutureNames() {
        // A renamed line-up: no "flash"/"mini" words at all. The freshest non-heavy model wins.
        let list = ids(["gemini-5-swift", "gemini-5-ultra", "gemini-4-swift"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: list) == "gemini-5-swift")
    }

    @Test func skipsAGenerationThatHasOnlyHeavyModels() {
        let list = ids(["gemini-4.0-pro", "gemini-3.0-flash", "gemini-3.0-pro"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: list) == "gemini-3.0-flash")
    }

    @Test func onlyHeavyModelsStillGiveTheNewest() {
        #expect(DefaultModelPicker.pick(for: .gemini, models: ids(["gemini-3.0-pro", "gemini-4.0-pro"])) == "gemini-4.0-pro")
    }

    @Test func previewsOnlyWhenNothingStableExists() {
        #expect(DefaultModelPicker.pick(for: .gemini, models: ids(["gemini-4.0-flash-preview"])) == "gemini-4.0-flash-preview")
    }

    @Test func anthropicTakesHaikuOfTheNewestGeneration() {
        let list = [ModelInfo(id: "claude-opus-5-5", created: day(30)), ModelInfo(id: "claude-sonnet-5-5", created: day(29)),
                    ModelInfo(id: "claude-haiku-5-5", created: day(28)), ModelInfo(id: "claude-haiku-4-5", created: day(10))]
        #expect(DefaultModelPicker.pick(for: .anthropic, models: list) == "claude-haiku-5-5")
    }

    @Test func openAITakesMiniOfTheNewestGenerationAndPrefersTheAlias() {
        let list = [ModelInfo(id: "gpt-5.4", created: day(40)), ModelInfo(id: "gpt-5.4-mini", created: day(40)),
                    ModelInfo(id: "gpt-5.4-mini-2026-03-01", created: day(40)), ModelInfo(id: "gpt-5.4-nano", created: day(40)),
                    ModelInfo(id: "gpt-5-mini", created: day(20)), ModelInfo(id: "gpt-5.4-codex-mini", created: day(41)),
                    ModelInfo(id: "gpt-5.4-pro", created: day(41))]
        #expect(DefaultModelPicker.pick(for: .openAI, models: list) == "gpt-5.4-mini")
    }

    @Test func excludedModelIsSkipped() {
        let list = ids(["gemini-3.0-flash", "gemini-2.5-flash"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: list, excluding: ["gemini-3.0-flash"]) == "gemini-2.5-flash")
    }

    @Test func lmStudioCustomAndEmptyListsGiveNil() {
        #expect(DefaultModelPicker.pick(for: .lmStudio, models: ids(["a"])) == nil)
        #expect(DefaultModelPicker.pick(for: .custom, models: ids(["a"])) == nil)
        #expect(DefaultModelPicker.pick(for: .openAI, models: []) == nil)
        #expect(DefaultModelPicker.pick(for: .openAI, models: ids(["whisper-1"])) == nil)
    }

    @Test func onlyTheOldGeminiAliasIsDropped() {
        let cleaned = ActionMigration.dropAliasDefaults([.gemini: "gemini-flash-latest", .openAI: "gpt-5.4-mini"])
        #expect(cleaned.models == [.openAI: "gpt-5.4-mini"])
        #expect(cleaned.changed)
        #expect(!ActionMigration.dropAliasDefaults([.custom: "mistral-small-latest"]).changed)
    }

    @Test func aliasMigrationRunsOnlyOnce() throws {
        var s = AppSettings(defaultModels: [.gemini: "gemini-flash-latest"])
        #expect(ActionMigration.migrateAliasDefaultsOnce(&s))
        #expect(s.defaultModels[.gemini] == nil)
        // The user picks the alias on purpose afterwards; it survives relaunches (and a save/load).
        s.defaultModels[.gemini] = "gemini-flash-latest"
        var reloaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(!ActionMigration.migrateAliasDefaultsOnce(&reloaded))
        #expect(reloaded.defaultModels[.gemini] == "gemini-flash-latest")
    }

    @Test func oldSettingsFileStillGetsTheAliasMigration() throws {
        let old = Data(#"{"defaultModels":["gemini","gemini-flash-latest"]}"#.utf8)
        var s = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(!s.aliasDefaultsMigrated)
        #expect(ActionMigration.migrateAliasDefaultsOnce(&s))
        #expect(s.defaultModels[.gemini] == nil)
    }

    @Test func setDefaultModelReplacesOnlyTheExpectedModel() {
        var s = AppSettings(defaultModels: [.anthropic: "old"])
        let replaced = s.setDefaultModel("new", for: .anthropic, replacing: "old")
        #expect(replaced)
        #expect(s.defaultModels[.anthropic] == "new")
        let overwrote = s.setDefaultModel("newer", for: .anthropic, replacing: "old")  // user changed it meanwhile
        #expect(!overwrote)
        #expect(s.defaultModels[.anthropic] == "new")
        let filled = s.setDefaultModel("g", for: .gemini, replacing: nil)
        #expect(filled)
        let refilled = s.setDefaultModel("h", for: .gemini, replacing: nil)
        #expect(!refilled)
    }
}
