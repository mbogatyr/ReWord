import Foundation
import Testing
@testable import ReWordKit

@Test func appLanguageMapsToAppleLanguages() {
    #expect(AppLanguage.system.appleLanguages == nil)
    #expect(AppLanguage.russian.appleLanguages == ["ru"])
    #expect(AppLanguage.english.appleLanguages == ["en"])
}

@Test func appLanguageReadsAppDomainValue() {
    #expect(AppLanguage.from(appleLanguages: nil) == .system)
    #expect(AppLanguage.from(appleLanguages: []) == .system)
    #expect(AppLanguage.from(appleLanguages: ["ru-RU"]) == .russian)
    #expect(AppLanguage.from(appleLanguages: ["en"]) == .english)
    #expect(AppLanguage.from(appleLanguages: ["de"]) == .system)
}

@Test func kitFollowsResolvedLanguageWithEnglishFallback() {
    #expect(L10n.resolvedLanguage(preferred: ["ru"]) == "ru")
    #expect(L10n.resolvedLanguage(preferred: ["en-GB"]) == "en")
    #expect(L10n.resolvedLanguage(preferred: ["de", "ru"]) == "ru")
    #expect(L10n.resolvedLanguage(preferred: ["de"]) == "en")
    #expect(L10n.resolvedLanguage(preferred: []) == "en")
}

@Test func everyKitKeyHasAnEnglishTranslation() throws {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ReWordKit/Localizable.xcstrings")
    let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    #expect(root["sourceLanguage"] as? String == "ru")
    let strings = try #require(root["strings"] as? [String: [String: Any]])
    #expect(!strings.isEmpty)
    for (key, entry) in strings {
        let locs = entry["localizations"] as? [String: [String: Any]]
        let unit = locs?["en"]?["stringUnit"] as? [String: String]
        #expect(unit?["state"] == "translated", "\(key): en not translated")
        let value = unit?["value"] ?? ""
        #expect(!value.isEmpty, "\(key): empty en value")
    }
}

private func englishBundle() throws -> Bundle {
    try #require(L10n.subBundle(language: "en"))
}

@Test func englishBundleTranslatesInterpolatedMessages() throws {
    let en = try englishBundle()
    let p = "OpenAI"
    #expect(String(localized: "Не задан адрес для \(p).", bundle: en) == "No address set for OpenAI.")
    let s = 500, m = "x"
    #expect(String(localized: "\(p) вернул ошибку \(s): \(m)", bundle: en) == "OpenAI returned error 500: x")
    let secs = 180, model = "o3"
    #expect(String(localized: "\(p) не ответил за \(secs) с — модель \(model) может долго думать; выберите более быструю", bundle: en)
            == "OpenAI did not respond within 180 s — the model o3 may be thinking for a long time; choose a faster one")
    #expect(String(localized: "Нет доступа к ключу \(p) в связке ключей — разрешите доступ (Настройки → AI-провайдеры)", bundle: en)
            == "No access to the OpenAI key in the keychain — allow access (Settings → AI Providers)")
}

@Test func appLanguageEffectiveLanguage() {
    #expect(AppLanguage.russian.effectiveLanguage(systemPreferred: ["en-US"]) == "ru")
    #expect(AppLanguage.english.effectiveLanguage(systemPreferred: ["ru-RU"]) == "en")
    #expect(AppLanguage.system.effectiveLanguage(systemPreferred: ["ru-RU", "en"]) == "ru")
    #expect(AppLanguage.system.effectiveLanguage(systemPreferred: ["de-DE"]) == "en")
    #expect(AppLanguage.system.effectiveLanguage(systemPreferred: nil) == "en")
}

@Test func russianBundleResolvesRussianText() throws {
    let ru = try #require(L10n.subBundle(language: "ru"))
    let p = "OpenAI"
    #expect(String(localized: "Не задан адрес для \(p).", bundle: ru) == "Не задан адрес для OpenAI.")
}
