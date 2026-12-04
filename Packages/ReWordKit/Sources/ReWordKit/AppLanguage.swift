import Foundation

/// The interface language choice. `system` means "no override" (no `AppleLanguages` key in the app domain).
public enum AppLanguage: String, CaseIterable, Sendable {
    case system, russian, english

    public var appleLanguages: [String]? {
        switch self {
        case .system: nil
        case .russian: ["ru"]
        case .english: ["en"]
        }
    }

    public static func from(appleLanguages: [String]?) -> AppLanguage {
        guard let first = appleLanguages?.first?.lowercased() else { return .system }
        if first.hasPrefix("ru") { return .russian }
        if first.hasPrefix("en") { return .english }
        return .system
    }
}
