import KeyboardShortcuts
import ReWordKit
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var model: AppModel
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var language = LanguagePreference.current

    var body: some View {
        Form {
            Picker("Язык интерфейса", selection: $language) {
                ForEach(AppLanguage.allCases, id: \.self) { label(for: $0).tag($0) }
            }
            if LanguagePreference.needsRelaunch(for: language) {
                HStack {
                    Text("Язык изменится после перезапуска").foregroundStyle(.secondary)
                    Spacer()
                    Button("Перезапустить сейчас") { Relauncher.relaunch(beforeTerminating: model.flushPendingEdits) }
                }
            }
            Toggle("Запускать при входе", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    do {
                        try LoginItem.set(on)
                        refreshLogin(requested: on)
                    } catch {
                        launchAtLogin = LoginItem.isEnabled || LoginItem.needsApproval // revert
                        loginError = String(localized: "Не удалось изменить автозапуск: \(error.localizedDescription)")
                    }
                }))
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            HStack {
                Toggle("Звуки в начале и в конце работы", isOn: $model.settings.soundsEnabled)
                Spacer()
                Button("Прослушать") {
                    model.sounds.play(.start)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.sounds.play(.success) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { model.sounds.play(.failure) }
                }
            }
            KeyboardShortcuts.Recorder("Быстрое меню:", name: HotkeyCenter.quickMenu)
            Stepper("Подтверждать тексты длиннее \(model.settings.longTextThreshold) символов",
                    value: $model.settings.longTextThreshold, in: 1_000...200_000, step: 1_000)
            HStack {
                Text(model.accessibilityGranted ? "Универсальный доступ: выдан" : "Универсальный доступ: не выдан")
                    .foregroundStyle(model.accessibilityGranted ? Color.primary : Color.red)
                Spacer()
                Button("Открыть настройки") { AccessibilityPermission.openSettings() }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings.longTextThreshold) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.soundsEnabled) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: language) { _, new in LanguagePreference.set(new) }
        .onDisappear { model.flushPendingEdits() }
        .onAppear { refreshLogin(requested: nil); model.refreshAccessibility() }
    }

    private func refreshLogin(requested: Bool?) {
        if LoginItem.needsApproval {
            launchAtLogin = true
            loginError = String(localized: "Требуется подтверждение в Системных настройках → Объекты входа")
        } else {
            launchAtLogin = requested ?? LoginItem.isEnabled
            loginError = nil
        }
    }

    /// «Русский» and «English» are shown as-is in every interface language.
    private func label(for language: AppLanguage) -> Text {
        switch language {
        case .system: Text("Как в системе")
        case .russian: Text(verbatim: "Русский")
        case .english: Text(verbatim: "English")
        }
    }
}
