import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            ActionsSettingsView(model: model)
                .tabItem { Label("Действия", systemImage: "wand.and.sparkles") }
            ProvidersSettingsView(model: model)
                .tabItem { Label("Провайдеры", systemImage: "key") }
            LMStudioSettingsView(model: model)
                .tabItem { Label("LM Studio", systemImage: "desktopcomputer") }
            GeneralSettingsView(model: model)
                .tabItem { Label("Общие", systemImage: "gearshape") }
        }
        .frame(width: 640, height: 460)
        .onChange(of: model.settings.defaultModels) { _, _ in model.scheduleSettingsSave() }
    }
}
