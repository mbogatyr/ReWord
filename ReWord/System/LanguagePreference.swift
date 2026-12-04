import Foundation
import ReWordKit

/// The interface language choice, stored as `AppleLanguages` in the app's own defaults domain
/// (`com.reword.app`); «Как в системе» means no key there. Takes effect on the next launch.
enum LanguagePreference {
    private static let key = "AppleLanguages"

    /// Reads the app's persistent domain only. `UserDefaults.standard.array(forKey:)` would return the
    /// merged list (launch arguments, then the system-wide languages) when the app has no override,
    /// so «Как в системе» would show up as «Русский».
    static var current: AppLanguage {
        let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        return AppLanguage.from(appleLanguages: domain?[key] as? [String])
    }

    static func set(_ language: AppLanguage) {
        if let languages = language.appleLanguages {
            UserDefaults.standard.set(languages, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// "ru" or "en": the language this process runs in.
    static var running: String { L10n.resolvedLanguage(preferred: Bundle.main.preferredLocalizations) }

    /// The system-wide preferred languages (global domain), unaffected by the app's override.
    static var systemLanguages: [String]? {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String]
    }

    /// Whether a relaunch would change the interface language.
    static func needsRelaunch(for choice: AppLanguage) -> Bool {
        choice.effectiveLanguage(systemPreferred: systemLanguages) != running
    }
}
