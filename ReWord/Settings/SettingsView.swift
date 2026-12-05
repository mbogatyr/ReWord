import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            ActionsSettingsView(model: model)
                .tabItem { Label("Действия", systemImage: "wand.and.sparkles") }
            ProvidersSettingsView(model: model)
                .tabItem { Label("AI-провайдеры", systemImage: "cpu") }
            LMStudioSettingsView(model: model)
                .tabItem { Label { Text(verbatim: "LM Studio") } icon: { Image(nsImage: LMStudioGlyph.image) } }
            GeneralSettingsView(model: model)
                .tabItem { Label("Общие", systemImage: "gearshape") }
        }
        .frame(width: 640, height: 460)
        .onChange(of: model.settings.defaultModels) { _, _ in model.scheduleSettingsSave() }
    }
}
