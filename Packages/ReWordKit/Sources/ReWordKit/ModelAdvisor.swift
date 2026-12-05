import Foundation

/// Model names change (sol/terra/luna, fable/opus/haiku…); a provider's own newest model knows its
/// line-up. So the default is chosen by asking it, once, which listed model is the cheap fast one
/// for simple text editing. Its answer counts only if it is exactly a listed id; otherwise (or on any
/// error, or if it doesn't answer within `budget`) `DefaultModelPicker`'s rule decides.
public enum ModelAdvisor {
    /// How long the question may take. A cloud request can run for minutes (`ProviderFactory.timeout`),
    /// and this one is only a refinement of the rule, so it must not hold up the user's first run.
    public static let defaultBudget: Duration = .seconds(15)

    public static func chooseDefault(for kind: ProviderKind, models: [ModelInfo], provider: any LLMProvider,
                                     excluding excluded: Set<String> = [],
                                     budget: Duration = defaultBudget) async throws -> String? {
        let all = ModelCatalog.candidates(models, for: kind).filter { !excluded.contains($0.id) }
        let stable = all.filter { !ModelCatalog.isPreview($0.id) }
        let pool = ModelCatalog.newestFirst(stable.isEmpty ? all : stable)
        guard let asker = pool.first else { return nil }
        try Task.checkCancellation()
        do {
            // The provider's default temperature: reasoning models reject anything else.
            let request = CompletionRequest(system: system, user: question(pool), model: asker.id, temperature: nil)
            if let reply = try await ask(provider, request, within: budget),
               let choice = parseChoice(reply, candidates: pool) { return choice }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Can't ask (rate limit, no access…): the rule decides.
        }
        try Task.checkCancellation()
        return DefaultModelPicker.pick(for: kind, models: models, excluding: excluded)
    }

    /// The reply, or nil if `budget` ran out first (the request is then cancelled).
    static func ask(_ provider: any LLMProvider, _ request: CompletionRequest, within budget: Duration) async throws -> String? {
        try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { try await provider.complete(request) }
            group.addTask {
                try await Task.sleep(for: budget)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    static let system = "You help a text-editing app choose which AI model to call. Answer with a model id only."

    static func question(_ pool: [ModelInfo]) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let list = pool.map { m in m.created.map { "- \(m.id) (released \(day.string(from: $0)))" } ?? "- \(m.id)" }
            .joined(separator: "\n")
        return """
        These models are available now, newest first:
        \(list)

        Which one is the cheapest, fastest general-purpose model of the newest generation that is still good \
        for simple text editing: fixing typos and grammar, rephrasing, short translations? \
        Reply with the exact model id from the list and nothing else.
        """
    }

    /// The reply must be exactly one listed id (quotes, backticks and a "models/" prefix are ignored).
    public static func parseChoice(_ reply: String, candidates: [ModelInfo]) -> String? {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "`\"'*. \n"))
        if text.lowercased().hasPrefix("models/") { text = String(text.dropFirst("models/".count)) }
        return candidates.first { $0.id.caseInsensitiveCompare(text) == .orderedSame }?.id
    }
}
