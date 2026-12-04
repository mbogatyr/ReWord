import KeyboardShortcuts
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var model: AppModel
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Toggle("Запускать при входе", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    do {
                        try LoginItem.set(on)
                        refreshLogin(requested: on)
                    } catch {
                        launchAtLogin = LoginItem.isEnabled || LoginItem.needsApproval // revert
                        loginError = "Не удалось изменить автозапуск: \(error.localizedDescription)"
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
                Text("Универсальный доступ: \(model.accessibilityGranted ? "выдан" : "не выдан")")
                    .foregroundStyle(model.accessibilityGranted ? Color.primary : Color.red)
                Spacer()
                Button("Открыть настройки") { AccessibilityPermission.openSettings() }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings.longTextThreshold) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.soundsEnabled) { _, _ in model.scheduleSettingsSave() }
        .onDisappear { model.flushPendingEdits() }
        .onAppear { refreshLogin(requested: nil); model.refreshAccessibility() }
    }

    private func refreshLogin(requested: Bool?) {
        if LoginItem.needsApproval {
            launchAtLogin = true
            loginError = "Требуется подтверждение в Системных настройках → Объекты входа"
        } else {
            launchAtLogin = requested ?? LoginItem.isEnabled
            loginError = nil
        }
    }
}
