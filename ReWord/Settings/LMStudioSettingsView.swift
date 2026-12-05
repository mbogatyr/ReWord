import SwiftUI

struct LMStudioSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            TextField("Путь к lms", text: $model.settings.lmsPath)
            Stepper("Выгружать модель через \(model.settings.lmIdleMinutes) мин простоя",
                    value: $model.settings.lmIdleMinutes, in: 1...240)
            LabeledContent("Модель по умолчанию") {
                Picker("Модель по умолчанию", selection: model.defaultModelBinding(for: .lmStudio)) {
                    Text("Не выбрана").tag("")
                    let current = model.settings.defaultModels[.lmStudio] ?? ""
                    if !current.isEmpty, !model.lmDownloaded.contains(where: { $0.modelKey == current }) {
                        Text(current).tag(current)
                    }
                    ForEach(model.lmDownloaded, id: \.modelKey) { Text($0.displayName).tag($0.modelKey) }
                }
                .labelsHidden()
                Button("Обновить") { Task { await model.refreshLMStudio() } }
            }
            HStack {
                Text(model.lmServerRunning ? "Сервер: работает" : "Сервер: остановлен")
                Spacer()
                Button(model.lmServerRunning ? "Остановить сервер" : "Запустить сервер") { model.toggleServer() }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings.lmIdleMinutes) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.lmsPath) { _, _ in model.scheduleSettingsSave() }
        .onChange(of: model.settings.defaultModels) { _, _ in model.scheduleSettingsSave() }
        .onDisappear { model.flushPendingEdits() }
        .task { await model.refreshLMStudio() }
    }
}
