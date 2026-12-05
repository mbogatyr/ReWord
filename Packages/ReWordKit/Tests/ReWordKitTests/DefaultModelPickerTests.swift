import Foundation
import Testing
@testable import ReWordKit

private func infos(_ ids: [String]) -> [ModelInfo] { ids.map { ModelInfo(id: $0) } }
private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n) * 86_400) }

@Suite struct DefaultModelPickerTests {
    // MARK: Gemini

    private let geminiList = infos([
        "gemini-2.0-flash", "gemini-2.0-flash-lite", "gemini-2.5-flash", "gemini-2.5-flash-lite",
        "gemini-2.5-flash-image", "gemini-2.5-flash-preview-09-2025", "gemini-2.5-pro",
        "gemini-3-pro-preview", "gemini-2.5-flash-live", "gemma-3-27b-it",
    ])

    @Test func geminiPicksHighestStableFlashAndSkipsVariants() {
        #expect(DefaultModelPicker.pick(for: .gemini, models: geminiList) == "gemini-2.5-flash")
    }

    @Test func geminiLatestAliasWinsWhenPresent() {
        let list = geminiList + infos(["gemini-flash-latest"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: list) == "gemini-flash-latest")
    }

    @Test func geminiOrdersVersionsNumerically() {
        let list = infos(["gemini-2.5-flash", "gemini-3.0-flash", "gemini-2.0-flash"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: list) == "gemini-3.0-flash")
        let tens = infos(["gemini-9-flash", "gemini-10-flash"])
        #expect(DefaultModelPicker.pick(for: .gemini, models: tens) == "gemini-10-flash")
    }

    @Test func geminiFallsBackToAnyFlashPreferringNonExcluded() {
        let list = infos(["gemini-2.5-pro", "gemini-2.5-flash-lite", "gemini-3-flash-preview", "gemini-2.5-flash-image"])
        // No stable flash: lite and image are excluded variants, preview is too, but higher version wins among
        // equally-excluded; the non-excluded set is empty so the best remaining flash is chosen.
        let pick = DefaultModelPicker.pick(for: .gemini, models: list)
        #expect(pick == "gemini-3-flash-preview")
        #expect(DefaultModelPicker.pick(for: .gemini, models: infos(["gemini-2.5-pro"])) == nil)
    }

    // MARK: Anthropic

    @Test func anthropicPicksNewestHaiku() {
        let list = [
            ModelInfo(id: "claude-opus-4-5", created: day(300)),
            ModelInfo(id: "claude-3-5-haiku-20241022", created: day(100)),
            ModelInfo(id: "claude-haiku-4-5-20251001", created: day(250)),
            ModelInfo(id: "claude-sonnet-4-5", created: day(280)),
        ]
        #expect(DefaultModelPicker.pick(for: .anthropic, models: list) == "claude-haiku-4-5-20251001")
    }

    @Test func anthropicWithoutHaikuFallsBackToNewest() {
        let list = [
            ModelInfo(id: "claude-opus-4-5", created: day(300)),
            ModelInfo(id: "claude-sonnet-4-5", created: day(280)),
        ]
        #expect(DefaultModelPicker.pick(for: .anthropic, models: list) == "claude-opus-4-5")
    }

    // MARK: OpenAI

    @Test func openAIPicksNewestMiniExcludingSpecialised() {
        let list = [
            ModelInfo(id: "gpt-4o-mini", created: day(100)),
            ModelInfo(id: "gpt-4o-mini-audio-preview", created: day(900)),
            ModelInfo(id: "gpt-4o-mini-realtime-preview", created: day(900)),
            ModelInfo(id: "gpt-4o-mini-search-preview", created: day(900)),
            ModelInfo(id: "gpt-4o-mini-transcribe", created: day(900)),
            ModelInfo(id: "gpt-4o-mini-tts", created: day(900)),
            ModelInfo(id: "gpt-image-1-mini", created: day(900)),
            ModelInfo(id: "gpt-5.1-codex-mini", created: day(950)),
            ModelInfo(id: "o4-mini-deep-research", created: day(950)),
            ModelInfo(id: "gpt-5-mini-deep-research", created: day(950)),
            ModelInfo(id: "gpt-4.1-mini", created: day(200)),
            ModelInfo(id: "gpt-5-mini", created: day(400)),
            ModelInfo(id: "gpt-5", created: day(500)),
            ModelInfo(id: "text-embedding-3-small", created: day(950)),
        ]
        #expect(DefaultModelPicker.pick(for: .openAI, models: list) == "gpt-5-mini")
    }

    @Test func openAIPrefersAliasOverDatedSnapshotOnTie() {
        let list = [
            ModelInfo(id: "gpt-5-mini-2025-08-07", created: day(400)),
            ModelInfo(id: "gpt-5-mini", created: day(400)),
        ]
        #expect(DefaultModelPicker.pick(for: .openAI, models: list) == "gpt-5-mini")
    }

    @Test func openAIWithoutMiniIsNil() {
        #expect(DefaultModelPicker.pick(for: .openAI, models: [ModelInfo(id: "gpt-5", created: day(1))]) == nil)
    }

    // MARK: Others

    @Test func lmStudioAndCustomNeverPick() {
        let list = infos(["gemini-2.5-flash", "gpt-5-mini"])
        #expect(DefaultModelPicker.pick(for: .lmStudio, models: list) == nil)
        #expect(DefaultModelPicker.pick(for: .custom, models: list) == nil)
    }

    @Test func emptyListsGiveNil() {
        for kind in ProviderKind.allCases {
            #expect(DefaultModelPicker.pick(for: kind, models: []) == nil)
        }
    }
}
