import Foundation

/// Provider-independent views of a model list: which models are general text chat models of the
/// provider's own family, and how fresh they are (release date when given, else the id's version).
public enum ModelCatalog {
    /// Substrings that mark models built for something other than general text chat.
    static let specialtyMarkers = [
        "image", "imagen", "veo", "tts", "audio", "speech", "transcribe", "whisper", "embedding",
        "embed", "realtime", "live", "search", "codex", "computer-use", "robotics", "moderation",
        "dall-e", "aqa", "guard", "sora", "deep-research", "instruct", "banana",
    ]
    static let previewMarkers = ["preview", "exp", "experimental", "beta", "alpha"]

    /// General text chat models of the provider's own family (the Gemini API also serves Gemma; OpenAI
    /// lists sora, babbage, …). Floating aliases (`…-latest`) are dropped so a concrete model is stored.
    /// OpenAI `-pro` models answer only on the Responses API.
    public static func candidates(_ models: [ModelInfo], for kind: ProviderKind) -> [ModelInfo] {
        models.filter { m in
            let id = m.id.lowercased()
            guard isOwnFamily(id, kind), !id.hasSuffix("-latest"),
                  !specialtyMarkers.contains(where: { id.contains($0) }) else { return false }
            if kind == .openAI, id.split(separator: "-").contains("pro") { return false }
            return true
        }
    }

    static func isOwnFamily(_ id: String, _ kind: ProviderKind) -> Bool {
        switch kind {
        case .gemini: return id.hasPrefix("gemini-")
        case .anthropic: return id.hasPrefix("claude-")
        case .openAI:
            if id.hasPrefix("gpt-") || id.hasPrefix("chatgpt-") { return true }
            return id.count > 1 && id.first == "o" && id.dropFirst().first?.isNumber == true  // o3, o4-mini
        case .lmStudio, .custom: return true
        }
    }

    public static func isPreview(_ id: String) -> Bool {
        id.lowercased().split(separator: "-").contains { p in previewMarkers.contains { p.hasPrefix($0) } }
    }

    /// Newest first: by release date when known (undated ones last), otherwise by the version in
    /// the id. Equal freshness: stable before preview, then the shorter id, then alphabetical.
    public static func newestFirst(_ models: [ModelInfo]) -> [ModelInfo] {
        models.sorted { a, b in
            switch (a.created, b.created) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: break
            }
            let c = compare(version(of: a.id), version(of: b.id))
            if c != 0 { return c > 0 }
            let pa = isPreview(a.id), pb = isPreview(b.id)
            if pa != pb { return !pa }
            if a.id.count != b.id.count { return a.id.count < b.id.count }
            return a.id < b.id
        }
    }

    /// The first version-like token in an id: "gpt-5.4-mini" → [5, 4], "claude-haiku-5-5-20251001" →
    /// [5, 5], "gpt-4o-mini" → [4]. A date (a digit run longer than 3) ends the search, so
    /// "o1-2024-12-17" → [] rather than [12, 17]. [] if none.
    public static func version(of id: String) -> [Int] {
        var result: [Int] = []
        for token in id.lowercased().split(separator: "-").map(String.init) {
            if result.isEmpty {
                guard let first = token.first, first.isNumber else { continue }
                let numeric = token.prefix { $0.isNumber || $0 == "." }
                let pieces = numeric.split(separator: ".")
                if pieces.contains(where: { $0.count > 3 }) { break }  // a date, not a version
                let parts = pieces.compactMap { Int($0) }
                guard !parts.isEmpty, parts.count == pieces.count else { continue }
                result = parts
                if numeric.count != token.count { break }  // "4o": the rest of the token isn't a number
            } else if token.count <= 2, let n = Int(token) {
                result.append(n)  // dash-separated minor version ("5-5")
            } else {
                break
            }
        }
        return result
    }

    static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}

extension LLMError {
    /// The provider says the requested model doesn't exist (any more) or isn't available.
    public var isModelNotFound: Bool {
        guard case let .http(status, message) = self else { return false }
        if status == 404 { return true }
        let m = message.lowercased()
        return status == 400 && m.contains("model")
            && (m.contains("not found") || m.contains("does not exist") || m.contains("not supported"))
    }
}
