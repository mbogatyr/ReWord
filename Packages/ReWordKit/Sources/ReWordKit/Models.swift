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

    /// OpenAI, Claude and Gemini: model lists we can choose a default from.
    public var isCloud: Bool { needsAPIKey }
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
    /// Longest selection (in characters) that is sent to a model; a longer one is refused.
    public var maxTextLength: Int
    public var lmsPath: String
    /// Minutes of inactivity before LM Studio unloads ReWord's model; 0 = never.
    public var lmIdleMinutes: Int
    public var soundsEnabled: Bool
    /// How many history entries to keep; one of `HistoryLog.limitOptions` (0 = don't keep).
    public var historyLimit: Int
    /// Model used when an action leaves its model empty, per provider.
    public var defaultModels: [ProviderKind: String]
    /// The user's own shared rules sent before every action's instruction; nil = `PromptBuilder.defaultSystem`.
    public var systemPrompt: String?
    /// The one-time cleanup of the old Gemini alias (`ActionMigration.migrateAliasDefaultsOnce`) has run;
    /// after that, the alias is a user's own choice and is kept.
    public var aliasDefaultsMigrated: Bool

    public init(baseURLs: [ProviderKind: URL] = [:], maxTextLength: Int = AppSettings.defaultMaxTextLength, lmsPath: String = "~/.lmstudio/bin/lms", lmIdleMinutes: Int = 15, soundsEnabled: Bool = true, historyLimit: Int = HistoryLog.defaultLimit, defaultModels: [ProviderKind: String] = [:]) {
        self.baseURLs = baseURLs
        self.maxTextLength = Self.sanitizedTextLength(maxTextLength)
        self.lmsPath = lmsPath
        self.lmIdleMinutes = lmIdleMinutes
        self.soundsEnabled = soundsEnabled
        self.historyLimit = HistoryLog.sanitized(historyLimit)
        self.defaultModels = defaultModels
        self.aliasDefaultsMigrated = false
        self.systemPrompt = nil
    }

    /// Lenient: any missing field falls back to its default, so adding a field never invalidates an old settings.json.
    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseURLs = try c.decodeIfPresent([ProviderKind: URL].self, forKey: .baseURLs) ?? d.baseURLs
        maxTextLength = Self.sanitizedTextLength((try? c.decodeIfPresent(Int.self, forKey: .maxTextLength)) ?? d.maxTextLength)
        lmsPath = try c.decodeIfPresent(String.self, forKey: .lmsPath) ?? d.lmsPath
        lmIdleMinutes = try c.decodeIfPresent(Int.self, forKey: .lmIdleMinutes) ?? d.lmIdleMinutes
        soundsEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundsEnabled) ?? d.soundsEnabled
        historyLimit = HistoryLog.sanitized(try c.decodeIfPresent(Int.self, forKey: .historyLimit) ?? d.historyLimit)
        defaultModels = (try? c.decodeIfPresent([ProviderKind: String].self, forKey: .defaultModels)) ?? d.defaultModels
        aliasDefaultsMigrated = (try? c.decodeIfPresent(Bool.self, forKey: .aliasDefaultsMigrated)) ?? d.aliasDefaultsMigrated
        systemPrompt = (try? c.decodeIfPresent(String.self, forKey: .systemPrompt)) ?? nil
    }

    public static let defaultMaxTextLength = 20_000
    /// What Settings offers (in steps of 1 000): enough for a long letter, never megabytes.
    public static let maxTextLengthRange = 1_000...50_000

    public static func sanitizedTextLength(_ value: Int) -> Int {
        min(max(value, maxTextLengthRange.lowerBound), maxTextLengthRange.upperBound)
    }

    public func baseURL(for kind: ProviderKind) -> URL? {
        baseURLs[kind] ?? kind.defaultBaseURL
    }

    /// Sets the provider's default model only if none is set (nil or empty), so an auto-picked
    /// model never overwrites one the user chose meanwhile. Returns whether it changed.
    @discardableResult
    public mutating func fillDefaultModelIfEmpty(_ model: String, for kind: ProviderKind) -> Bool {
        guard !model.isEmpty, defaultModels[kind]?.isEmpty ?? true else { return false }
        defaultModels[kind] = model
        return true
    }

    /// Stores `model` as the default if none is set, or (self-healing) if the default is still the
    /// `replacing` model — never over a default the user changed in the meantime.
    public mutating func setDefaultModel(_ model: String, for kind: ProviderKind, replacing previous: String?) -> Bool {
        guard let previous, defaultModels[kind] == previous else {
            return fillDefaultModelIfEmpty(model, for: kind)
        }
        guard !model.isEmpty else { return false }
        defaultModels[kind] = model
        return true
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

public enum ActionMigration {
    /// The alias an earlier version stored as Gemini's default; it is dropped so the next run picks a
    /// concrete model like every other provider. Anything the user typed (incl. other aliases) stays.
    static let oldGeminiAlias = "gemini-flash-latest"

    public static func dropAliasDefaults(_ models: [ProviderKind: String]) -> (models: [ProviderKind: String], changed: Bool) {
        guard models[.gemini] == oldGeminiAlias else { return (models, false) }
        var kept = models
        kept[.gemini] = nil
        return (kept, true)
    }

    /// Runs `dropAliasDefaults` once per settings file: a user who later picks `gemini-flash-latest`
    /// on purpose keeps it. Returns whether `settings` changed (and needs saving).
    public static func migrateAliasDefaultsOnce(_ settings: inout AppSettings) -> Bool {
        guard !settings.aliasDefaultsMigrated else { return false }
        settings.defaultModels = dropAliasDefaults(settings.defaultModels).models
        settings.aliasDefaultsMigrated = true
        return true
    }

    /// A model id containing "/" is an LM Studio name (`google/gemma-…`); it means nothing to OpenAI,
    /// Claude or Gemini, so it is reset to "" (provider default). Custom and LM Studio are left alone:
    /// OpenRouter-style ids legitimately contain "/".
    public static func resetForeignModels(_ actions: [Action]) -> (actions: [Action], changed: Bool) {
        var changed = false
        let result = actions.map { action -> Action in
            switch action.provider {
            case .openAI, .anthropic, .gemini:
                guard action.model.contains("/") else { return action }
                var copy = action
                copy.model = ""
                changed = true
                return copy
            case .lmStudio, .custom:
                return action
            }
        }
        return (result, changed)
    }
}
