import Foundation

public enum L10n {
    /// "ru" or "en" for the first preferred language that matches, else "en".
    public static func resolvedLanguage(preferred: [String]) -> String {
        for p in preferred {
            let code = p.lowercased()
            if code == "ru" || code.hasPrefix("ru-") || code.hasPrefix("ru_") { return "ru" }
            if code == "en" || code.hasPrefix("en-") || code.hasPrefix("en_") { return "en" }
        }
        return "en"
    }

    /// Computed once per process: a language change requires an app restart anyway.
    public static let bundle: Bundle = {
        subBundle(language: resolvedLanguage(preferred: Bundle.main.preferredLocalizations)) ?? Bundle.module
    }()

    /// The `<language>.lproj` sub-bundle of the Kit's resource bundle, if present.
    static func subBundle(language: String) -> Bundle? {
        Bundle.module.path(forResource: language, ofType: "lproj").flatMap { Bundle(path: $0) }
    }

    public static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: bundle)
    }
}
