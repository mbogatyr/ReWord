import Foundation
import Testing
@testable import ReWordKit

/// Opt-in: runs against a real LM Studio. Enable with `REWORD_LMSTUDIO_IT=1`.
/// The test unloads the model it loaded and stops the server afterwards.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["REWORD_LMSTUDIO_IT"] == "1"))
struct LMStudioIntegrationTests {
    static let model = "google/gemma-4-e4b"
    static let baseURL = URL(string: "http://localhost:1234/v1")!

    private func run(_ name: String, _ text: String, provider: OpenAICompatibleProvider) async throws -> String {
        let template = try #require(ActionTemplates.all.first { $0.name == name })
        let raw = try await provider.complete(CompletionRequest(
            system: PromptBuilder.system(for: template), user: text, model: Self.model, temperature: template.temperature))
        let cleaned = ResponseCleaner.clean(raw, original: text)
        print("IT [\(name)] input=\(text.debugDescription) raw=\(raw.debugDescription) cleaned=\(cleaned.debugDescription)")
        return cleaned
    }

    private static func hasCyrillic(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    @Test func realModelEndToEnd() async throws {
        let http = URLSessionHTTPClient()
        let manager = LMStudioManager(lmsPath: "~/.lmstudio/bin/lms", baseURL: Self.baseURL, idleMinutes: 15,
                                      runner: ProcessCommandRunner(), http: http)
        do {
            try await manager.prepare(model: Self.model, onLoadingStarted: {})
            let loaded = try await manager.loadedModels()
            #expect(loaded.contains { $0.modelKey == Self.model })

            let provider = OpenAICompatibleProvider(baseURL: Self.baseURL, apiKey: nil, timeout: 300, http: http)

            let translated = try await run("Перевести RU↔EN", "What is 2+2?", provider: provider)
            #expect(Self.hasCyrillic(translated))
            #expect(translated.trimmingCharacters(in: .whitespacesAndNewlines) != "4")

            let fixed = try await run("Исправить ошибки", "Превет, как дила?", provider: provider)
            #expect(fixed.contains("Привет"))

            let rephrased = try await run("Перефразировать", "Завтра мы обязательно встретимся в офисе и обсудим все детали проекта.", provider: provider)
            #expect(!rephrased.isEmpty)
            #expect(Self.hasCyrillic(rephrased))
            let firstLine = rephrased.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
            #expect(!firstLine.hasSuffix(":"))
        } catch {
            try? await cleanup(manager)
            throw error
        }
        try await cleanup(manager)
    }

    private func cleanup(_ manager: LMStudioManager) async throws {
        for item in try await manager.loadedModels() { try await manager.unload(item.identifier) }
        try await manager.stopServer()
    }
}
