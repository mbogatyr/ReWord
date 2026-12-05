import Foundation

public enum ProviderKind: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable {
    case openAI, anthropic, gemini, lmStudio, custom

    public var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Claude"
        case .gemini: "Gemini"
        case .lmStudio: "LM Studio"
        case .custom: L10n.string("Свой (OpenAI-совместимый)")
        }
    }

    public var defaultBaseURL: URL? {
        switch self {
        case .openAI: URL(string: "https://api.openai.com/v1")
        case .anthropic: URL(string: "https://api.anthropic.com/v1")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta")
        case .lmStudio: URL(string: "http://localhost:1234/v1")
        case .custom: nil
        }
    }

    public var needsAPIKey: Bool {
        switch self {
        case .lmStudio, .custom: false
        case .openAI, .anthropic, .gemini: true
        }
    }
}

public struct Action: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var instruction: String
    public var provider: ProviderKind
    public var model: String
    public var temperature: Double?

    public init(id: UUID = UUID(), name: String, instruction: String, provider: ProviderKind, model: String, temperature: Double? = nil) {
        self.id = id
        self.name = name
        self.instruction = instruction
        self.provider = provider
        self.model = model
        self.temperature = temperature
    }

    /// Lenient: missing or unreadable fields fall back to defaults (a missing id gets a new one),
    /// so an old or hand-edited actions.json never loses every action.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? L10n.string("Без названия")
        instruction = (try? c.decodeIfPresent(String.self, forKey: .instruction)) ?? ""
        provider = (try? c.decodeIfPresent(ProviderKind.self, forKey: .provider)) ?? .lmStudio
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? "google/gemma-4-e4b"
        temperature = (try? c.decodeIfPresent(Double.self, forKey: .temperature)) ?? nil
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var baseURLs: [ProviderKind: URL]
    public var longTextThreshold: Int
    public var lmsPath: String
    public var lmIdleMinutes: Int
    public var soundsEnabled: Bool
    /// How many history entries to keep; one of `HistoryLog.limitOptions` (0 = don't keep).
    public var historyLimit: Int

    public init(baseURLs: [ProviderKind: URL] = [:], longTextThreshold: Int = 20_000, lmsPath: String = "~/.lmstudio/bin/lms", lmIdleMinutes: Int = 15, soundsEnabled: Bool = true, historyLimit: Int = HistoryLog.defaultLimit) {
        self.baseURLs = baseURLs
        self.longTextThreshold = longTextThreshold
        self.lmsPath = lmsPath
        self.lmIdleMinutes = lmIdleMinutes
        self.soundsEnabled = soundsEnabled
        self.historyLimit = HistoryLog.sanitized(historyLimit)
    }

    /// Lenient: any missing field falls back to its default, so adding a field never invalidates an old settings.json.
    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseURLs = try c.decodeIfPresent([ProviderKind: URL].self, forKey: .baseURLs) ?? d.baseURLs
        longTextThreshold = try c.decodeIfPresent(Int.self, forKey: .longTextThreshold) ?? d.longTextThreshold
        lmsPath = try c.decodeIfPresent(String.self, forKey: .lmsPath) ?? d.lmsPath
        lmIdleMinutes = try c.decodeIfPresent(Int.self, forKey: .lmIdleMinutes) ?? d.lmIdleMinutes
        soundsEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundsEnabled) ?? d.soundsEnabled
        historyLimit = HistoryLog.sanitized(try c.decodeIfPresent(Int.self, forKey: .historyLimit) ?? d.historyLimit)
    }

    public func baseURL(for kind: ProviderKind) -> URL? {
        baseURLs[kind] ?? kind.defaultBaseURL
    }
}

public enum Outcome: String, Codable, Sendable {
    case replaced, savedOnly, copiedToClipboard
}

public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var actionName: String
    public var original: String
    public var result: String
    public var outcome: Outcome

    public init(id: UUID = UUID(), date: Date = Date(), actionName: String, original: String, result: String, outcome: Outcome) {
        self.id = id
        self.date = date
        self.actionName = actionName
        self.original = original
        self.result = result
        self.outcome = outcome
    }
}
