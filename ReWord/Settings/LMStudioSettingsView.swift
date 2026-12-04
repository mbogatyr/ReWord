import SwiftUI

struct LMStudioSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            TextField("Путь к lms", text: $model.settings.lmsPath)
            Stepper("Выгружать модель через \(model.settings.lmIdleMinutes) мин простоя",
                    value: $model.settings.lmIdleMinutes, in: 1...240)
            HStack {
                Text(model.lmServerRunning ? "Сервер: работает" : "Сервер: остановлен")
                Spacer()
                Button(model.lmServerRunning ? "Остановить сервер" : "Запустить сервер") { model.toggleServer() }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings.lmIdleMinutes) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.lmsPath) { _, _ in model.scheduleSettingsSave() }
        .onDisappear { model.flushPendingEdits() }
        .task { await model.refreshLMStudio() }
    }
}
