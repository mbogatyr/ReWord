import KeyboardShortcuts
import ReWordKit
import SwiftUI
import UserNotifications

struct GeneralSettingsView: View {
    @Bindable var model: AppModel
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var language = LanguagePreference.current
    @State private var confirmClearHistory = false
    @State private var notificationsAuthorized = true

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
            HStack {
                Picker("История", selection: $model.settings.historyLimit) {
                    ForEach(HistoryLog.limitOptions, id: \.self) { limit in
                        historyLabel(limit).tag(limit)
                    }
                }
                Button("Очистить…") { confirmClearHistory = true }
                    .disabled(model.history.entries.isEmpty)
            }
            .confirmationDialog("Очистить историю?", isPresented: $confirmClearHistory) {
                Button("Очистить", role: .destructive) { model.clearHistory() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Все сохранённые замены будут удалены без возможности восстановления.")
            }
            if model.settings.historyLimit > 0 {
                Text("История хранится только в памяти и стирается при выходе из ReWord")
                    .font(.caption).foregroundStyle(.secondary)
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
            Stepper("Максимальная длина текста: \(model.settings.maxTextLength) символов",
                    value: $model.settings.maxTextLength, in: AppSettings.maxTextLengthRange, step: 1_000)
            HStack {
                Text(model.accessibilityGranted ? "Универсальный доступ: выдан" : "Универсальный доступ: не выдан")
                    .foregroundStyle(model.accessibilityGranted ? Color.primary : Color.red)
                Spacer()
                Button("Открыть настройки") { AccessibilityPermission.openSettings() }
            }
            if !notificationsAuthorized {
                HStack {
                    Text("Уведомления: выключены").foregroundStyle(.red)
                    Spacer()
                    Button("Открыть настройки") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings.maxTextLength) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.soundsEnabled) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.historyLimit) { _, _ in
            model.applyHistoryLimit()
            model.scheduleSettingsSave()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshNotifications() }
        .onChange(of: language) { _, new in LanguagePreference.set(new) }
        .onDisappear { model.flushPendingEdits() }
        .onAppear { refreshLogin(requested: nil); model.refreshAccessibility(); refreshNotifications() }
    }

    private func refreshNotifications() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsAuthorized = settings.authorizationStatus == .authorized
        }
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

    private func historyLabel(_ limit: Int) -> Text {
        limit == 0 ? Text("Не хранить") : Text("Последние \(limit)")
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
