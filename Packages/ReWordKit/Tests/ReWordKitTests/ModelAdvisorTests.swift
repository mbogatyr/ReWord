import Foundation
import Testing
@testable import ReWordKit

/// Replies from a script, recording each question.
final class AdvisorProvider: LLMProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<String, Error>]
    private var _asked: [CompletionRequest] = []
    var asked: [CompletionRequest] { lock.withLock { _asked } }
    init(_ script: [Result<String, Error>]) { self.script = script }
    func complete(_ request: CompletionRequest) async throws -> String {
        let next: Result<String, Error> = lock.withLock {
            _asked.append(request)
            return script.isEmpty ? .failure(LLMError.emptyResponse()) : script.removeFirst()
        }
        return try next.get()
    }
    func listModels() async throws -> [ModelInfo] { [] }
}

/// Never answers (until cancelled).
struct SilentProvider: LLMProvider {
    func complete(_ request: CompletionRequest) async throws -> String {
        try await Task.sleep(for: .seconds(600))
        return "gpt-6.2-luna"
    }
    func listModels() async throws -> [ModelInfo] { [] }
}

private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(n) * 86_400) }

@Suite struct ModelAdvisorTests {
    // A line-up whose tier names the rule doesn't know.
    private let openAI = [ModelInfo(id: "gpt-6.2-sol", created: day(50)), ModelInfo(id: "gpt-6.2-terra", created: day(50)),
                          ModelInfo(id: "gpt-6.2-luna", created: day(50)), ModelInfo(id: "gpt-6.3-sol-preview", created: day(60)),
                          ModelInfo(id: "gpt-realtime", created: day(61))]

    @Test func asksTheNewestStableModelOnceAndUsesItsChoice() async throws {
        let provider = AdvisorProvider([.success("gpt-6.2-luna")])
        let choice = try await ModelAdvisor.chooseDefault(for: .openAI, models: openAI, provider: provider)
        #expect(choice == "gpt-6.2-luna")
        #expect(provider.asked.count == 1)
        let q = try #require(provider.asked.first)
        #expect(q.model == "gpt-6.2-sol")          // newest stable (the preview and realtime are not offered)
        #expect(q.temperature == nil)
        #expect(q.user.contains("- gpt-6.2-terra") && q.user.contains("- gpt-6.2-luna"))
        #expect(!q.user.contains("preview") && !q.user.contains("realtime"))
    }

    @Test func unlistedOrChattyReplyFallsBackToTheRule() async throws {
        for reply in ["gpt-7-mini", "I suggest gpt-6.2-luna because it is cheap."] {
            let provider = AdvisorProvider([.success(reply)])
            let choice = try await ModelAdvisor.chooseDefault(for: .openAI, models: openAI, provider: provider)
            #expect(choice == DefaultModelPicker.pick(for: .openAI, models: openAI))
        }
    }

    @Test func errorFallsBackToTheRule() async throws {
        let provider = AdvisorProvider([.failure(LLMError.rateLimited())])
        let choice = try await ModelAdvisor.chooseDefault(for: .openAI, models: openAI, provider: provider)
        #expect(choice == DefaultModelPicker.pick(for: .openAI, models: openAI))
        #expect(provider.asked.count == 1)
    }

    @Test func slowAnswerFallsBackToTheRuleInTime() async throws {
        let provider = SilentProvider()
        let started = ContinuousClock.now
        let choice = try await ModelAdvisor.chooseDefault(for: .openAI, models: openAI, provider: provider,
                                                          budget: .milliseconds(100))
        #expect(choice == DefaultModelPicker.pick(for: .openAI, models: openAI))
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func parseChoiceToleratesFormatting() {
        let c = [ModelInfo(id: "gemini-3.0-flash")]
        #expect(ModelAdvisor.parseChoice("  `Gemini-3.0-Flash`\n", candidates: c) == "gemini-3.0-flash")
        #expect(ModelAdvisor.parseChoice("\"models/gemini-3.0-flash\"", candidates: c) == "gemini-3.0-flash")
        #expect(ModelAdvisor.parseChoice("gemini-3.0", candidates: c) == nil)
    }

    @Test func excludedModelIsNotOffered() async throws {
        let provider = AdvisorProvider([.success("gpt-6.2-luna")])
        let choice = try await ModelAdvisor.chooseDefault(for: .openAI, models: openAI, provider: provider,
                                                          excluding: ["gpt-6.2-luna"])
        #expect(choice != "gpt-6.2-luna")
        #expect(!(provider.asked.first?.user.contains("- gpt-6.2-luna") ?? true))
    }

    @Test func nothingToOfferGivesNilWithoutAsking() async throws {
        let provider = AdvisorProvider([.success("x")])
        #expect(try await ModelAdvisor.chooseDefault(for: .openAI, models: [ModelInfo(id: "whisper-1")], provider: provider) == nil)
        #expect(provider.asked.isEmpty)
    }

    @Test func cancellationPropagates() async {
        let provider = AdvisorProvider([.failure(CancellationError())])
        await #expect(throws: CancellationError.self) {
            _ = try await ModelAdvisor.chooseDefault(for: .openAI, models: openAI, provider: provider)
        }
    }
}
