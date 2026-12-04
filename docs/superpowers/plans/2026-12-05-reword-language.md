# ReWord Interface Language Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Russian and English interface with a «Как в системе / Русский / English» choice (default: system), applied after a restart.

**Architecture:** String Catalogs whose keys are the current Russian texts (source language `ru`) with English translations: one for the app target, one for ReWordKit. The app's choice is stored in `AppleLanguages` of the app's own defaults domain; macOS picks the bundle language at launch, falling back to English via `CFBundleDevelopmentRegion = en`. ReWordKit resolves its strings in the language the main bundle actually chose, so Kit messages always match the UI.

**Tech Stack:** Swift 6, String Catalogs (`.xcstrings`), SwiftPM localized resources, XcodeGen, swift-testing.

**Spec:** `docs/superpowers/specs/2026-12-05-reword-language-design.md`

## Global Constraints

- Languages: exactly `ru` and `en`. Any other system language → English.
- Default choice «Как в системе» = no `AppleLanguages` key in the app domain `com.reword.app`.
- Change applies after restart; picker shows «Язык изменится после перезапуска» and a «Перезапустить сейчас» button.
- Catalog keys = existing Russian strings verbatim; catalogs' `sourceLanguage` = `ru`; every key has an English translation (state `translated`).
- Option labels: «Как в системе» is translated («Same as system» in English); «Русский» and «English» are shown as-is in both languages.
- Prompts/instructions sent to models stay English and unlocalized. Existing user actions are never renamed.
- `ResponseCleaner` preamble regex (вот/конечно…) is not UI text — leave it.
- Swift 6, zero warnings; Kit tests: `swift test --package-path Packages/ReWordKit`; app build: `xcodegen generate && xcodebuild -project ReWord.xcodeproj -scheme ReWord -configuration Debug -derivedDataPath build build`.

## Review Focus

1. **App domain vs global `AppleLanguages`:** reading `UserDefaults.standard.array(forKey:)` returns the merged global list when the app has no override, so «Как в системе» would show as «Русский». Must read the app's persistent domain only — test in Task 1 (`AppLanguage.from(appleLanguages:)` with `nil`) and code note in Task 2.
2. **Kit strings in a third system language (e.g. German):** Kit must follow the main bundle's resolved language (→ en), not fall back to its own source language ru — test in Task 1 (`L10n.resolvedLanguage(preferred: ["de"]) == "en"`).
3. **Missing translation silently shows Russian in English UI:** a key added in code but absent from the catalog — tests in Task 1 (Kit catalog completeness) and a script check in Task 2 (app catalog completeness after build-time extraction).
4. **Relaunch racing the old instance:** the new process starting before the old one exits can fail to register global hotkeys — Task 2 relaunch waits for the old pid to exit.
5. **Interpolated messages** (`\(p)`, `\(m)`) must keep their arguments in both languages — Task 1 test with an interpolated UserMessages case in English.

---

### Task 1: ReWordKit localization

**Files:**
- Create: `Packages/ReWordKit/Sources/ReWordKit/AppLanguage.swift`, `Packages/ReWordKit/Sources/ReWordKit/L10n.swift`, `Packages/ReWordKit/Sources/ReWordKit/Localizable.xcstrings`
- Modify: `Packages/ReWordKit/Package.swift` (`defaultLocalization: "ru"`, process the catalog), `UserMessages.swift`, `ActionTemplates.swift` (names only), `Models.swift` (`ProviderKind.custom` display name, `"Без названия"`), `LMStudioManager.swift`, `CommandRunner.swift` (user-visible error texts)
- Test: `Packages/ReWordKit/Tests/ReWordKitTests/LocalizationTests.swift` (+ adjust `JSONFileStoreTests.swift` if it hardcodes the Russian corrupt-file text — compare against `UserMessages.corruptFile(_:)` instead)

**Interfaces:**
- Produces:
  - `public enum AppLanguage: String, CaseIterable, Sendable { case system, russian, english }` with `public var appleLanguages: [String]?` (`nil`, `["ru"]`, `["en"]`) and `public static func from(appleLanguages: [String]?) -> AppLanguage` (nil/empty → `.system`; first element with prefix `ru` → `.russian`; prefix `en` → `.english`; anything else → `.system`).
  - `public enum L10n { public static func resolvedLanguage(preferred: [String]) -> String; public static var bundle: Bundle; public static func string(_ key: String.LocalizationValue) -> String }` — `resolvedLanguage` returns `"ru"` or `"en"` for the first entry whose language code matches, else `"en"`; `bundle` = the `<lang>.lproj` sub-bundle of `Bundle.module` for `resolvedLanguage(preferred: Bundle.main.preferredLocalizations)` (falls back to `Bundle.module`); `string` = `String(localized: key, bundle: bundle)`.
  - All Kit user-visible strings go through `L10n.string(...)` (interpolations become `%@`/`%lld` keys automatically).

- [ ] **Step 1: Write failing tests** in `LocalizationTests.swift`:

```swift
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
    // Parse Sources/ReWordKit/Localizable.xcstrings (locate via #filePath):
    // sourceLanguage == "ru"; for every key, localizations["en"].stringUnit.state == "translated" and value non-empty.
}
@Test func englishBundleTranslatesInterpolatedMessages() throws {
    // Load Bundle.module's en.lproj sub-bundle; String(localized: "Не задан адрес для \("OpenAI").", bundle: en)
    // equals "No address set for OpenAI." (or whatever the catalog's English is) and contains "OpenAI".
}
```

- [ ] **Step 2: Run** `swift test --package-path Packages/ReWordKit` — Expected: FAIL (types missing).
- [ ] **Step 3: Implement** `AppLanguage`, `L10n`, the catalog (all Kit keys with natural English translations; template names: «Перефразировать» → "Rephrase", «Исправить ошибки» → "Fix mistakes", «Перевести RU↔EN» → "Translate RU↔EN", «Официальнее» → "More formal"; «Свой (OpenAI-совместимый)» → "Custom (OpenAI-compatible)"; «Без названия» → "Untitled"), switch Kit strings to `L10n.string`, add `defaultLocalization: "ru"` and the resource to `Package.swift`. Verify the built resource bundle contains `en.lproj` (`find Packages/ReWordKit/.build -path '*ReWordKit_ReWordKit.bundle*' -name '*.strings*'` or the compiled equivalent).
- [ ] **Step 4: Run** the Kit suite — Expected: all pass, zero warnings.
- [ ] **Step 5: Commit** `feat: localize ReWordKit strings (ru/en)`.

---

### Task 2: App localization, language picker, relaunch

**Files:**
- Create: `ReWord/Localizable.xcstrings`, `ReWord/System/LanguagePreference.swift`, `ReWord/System/Relauncher.swift`, `scripts/check-translations.py`
- Modify: `project.yml` (`options.developmentLanguage: ru`; keep catalog as a resource), `ReWord/Info.plist` (`CFBundleDevelopmentRegion` = `en` literal, `CFBundleLocalizations` = `[en, ru]`), `ReWord/Settings/GeneralSettingsView.swift` (picker), any view/model code with `String`-typed Russian literals (notifications, NSAlert texts in `LongTextConfirmer`, `AppModel` messages, `QuickMenuPresenter`, history submenu titles) → `String(localized:)`; `README.md` (one paragraph on language)

**Interfaces:**
- Consumes: `AppLanguage` (Task 1).
- Produces:
  - `enum LanguagePreference { static var current: AppLanguage; static func set(_ language: AppLanguage) }` — reads `UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["AppleLanguages"] as? [String]` (never the merged `array(forKey:)`); `set` writes `["ru"]`/`["en"]` with `UserDefaults.standard.set(_:forKey:)` or `removeObject(forKey: "AppleLanguages")` for `.system`.
  - `enum Relauncher { @MainActor static func relaunch() }` — flushes pending edits (via `AppModel.flushPendingEdits`, passed in or called by the caller), spawns `/bin/sh -c 'while kill -0 <pid> 2>/dev/null; do sleep 0.1; done; open "<bundle path>"'` detached, then `NSApp.terminate(nil)`.

- [ ] **Step 1: Configure** project.yml and Info.plist as above; create `ReWord/Localizable.xcstrings` with `sourceLanguage: "ru"`.
- [ ] **Step 2: Build once** so Xcode's string extraction fills the catalog with every SwiftUI literal and `String(localized:)` key; confirm `sourceLanguage` stayed `ru` and keys are the Russian texts.
- [ ] **Step 3: Write `scripts/check-translations.py`** — exits non-zero listing keys whose `en` translation is missing/empty/not `translated` (in both `ReWord/Localizable.xcstrings` and the Kit catalog). Run it — Expected: FAIL listing untranslated keys.
- [ ] **Step 4: Add English translations** for every app key; convert remaining `String`-typed Russian literals to `String(localized:)`; add the picker to General settings:
  `Picker("Язык интерфейса", selection:)` with options `AppLanguage.allCases` labelled «Как в системе» / «Русский» / «English»; initial value `LanguagePreference.current`; on change `LanguagePreference.set`, show «Язык изменится после перезапуска» and button «Перезапустить сейчас» → `Relauncher.relaunch()`.
- [ ] **Step 5: Verify:** `python3 scripts/check-translations.py` → exit 0; app build → BUILD SUCCEEDED, zero warnings in ReWord sources; Kit suite green. Launch smoke in English without touching the user's setting: `open build/Build/Products/Debug/ReWord.app --args -AppleLanguages '(en)'`, check `log show` for errors, quit; confirm `defaults read com.reword.app AppleLanguages` is unchanged by this test.
- [ ] **Step 6: Commit** `feat: Russian/English interface with language picker`.

**Needs human check (after Task 2):** pick «English» → «Перезапустить сейчас» → menu, settings tabs, notifications (e.g. press a hotkey with nothing selected), NSAlert for long text, quick menu, template names when adding «Из шаблона» are English; pick «Русский» → Russian; «Как в системе» → follows macOS language.
