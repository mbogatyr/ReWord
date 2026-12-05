import Foundation

/// Picks a sensible default model (fast and recent) from a provider's model list.
public enum DefaultModelPicker {
    public static func pick(for kind: ProviderKind, models: [ModelInfo]) -> String? {
        switch kind {
        case .gemini: pickGemini(models)
        case .anthropic: pickAnthropic(models)
        case .openAI: pickOpenAI(models)
        case .lmStudio, .custom: nil
        }
    }

    // MARK: Gemini

    private static let geminiExcluded = ["lite", "image", "tts", "live", "preview", "exp"]

    private static func pickGemini(_ models: [ModelInfo]) -> String? {
        let ids = models.map(\.id)
        if ids.contains("gemini-flash-latest") { return "gemini-flash-latest" }

        // Stable `gemini-<version>-flash`, highest version first.
        let stable = ids.compactMap { id -> (String, [Int])? in
            guard id.hasPrefix("gemini-"), id.hasSuffix("-flash") else { return nil }
            let middle = id.dropFirst("gemini-".count).dropLast("-flash".count)
            guard let version = parseVersion(String(middle)) else { return nil }
            return (id, version)
        }
        if let best = stable.max(by: { compare($0.1, $1.1) < 0 }) { return best.0 }

        // Last resort: any flash, preferring non-excluded variants and higher versions.
        let flashes = ids.filter { $0.contains("flash") }
        return flashes.max { a, b in
            let ea = geminiExcluded.contains { a.contains($0) }
            let eb = geminiExcluded.contains { b.contains($0) }
            if ea != eb { return ea }  // excluded ranks lower
            let c = compare(embeddedVersion(a), embeddedVersion(b))
            if c != 0 { return c < 0 }
            return a > b
        }
    }

    // MARK: Anthropic

    private static func pickAnthropic(_ models: [ModelInfo]) -> String? {
        let haiku = models.filter { $0.id.contains("haiku") }
        return newest(haiku.isEmpty ? models : haiku)?.id
    }

    // MARK: OpenAI

    private static let openAIExcluded = ["audio", "realtime", "search", "transcribe", "tts", "image", "codex", "deep-research"]

    private static func pickOpenAI(_ models: [ModelInfo]) -> String? {
        let minis = models.filter { m in
            m.id.hasPrefix("gpt-") && m.id.contains("-mini")
                && !openAIExcluded.contains { m.id.contains($0) }
        }
        return newest(minis)?.id
    }

    // MARK: Helpers

    /// Newest by `created` (missing = oldest); ties go to the shorter id (the alias over a dated
    /// snapshot), then alphabetically, so the result is deterministic.
    private static func newest(_ models: [ModelInfo]) -> ModelInfo? {
        models.min { a, b in
            let da = a.created ?? .distantPast
            let db = b.created ?? .distantPast
            if da != db { return da > db }
            if a.id.count != b.id.count { return a.id.count < b.id.count }
            return a.id < b.id
        }
    }

    /// "2.5" -> [2, 5]; nil unless every dot-separated part is numeric.
    private static func parseVersion(_ s: String) -> [Int]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }
    }

    /// First numeric version after "gemini-" in an arbitrary id ("gemini-2.5-flash-preview" -> [2, 5]).
    private static func embeddedVersion(_ id: String) -> [Int] {
        guard id.hasPrefix("gemini-") else { return [] }
        let rest = id.dropFirst("gemini-".count)
        let token = rest.prefix { $0.isNumber || $0 == "." }
        return parseVersion(String(token)) ?? []
    }

    private static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}
