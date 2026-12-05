import SwiftUI

struct SettingsView: View {
    let model: AppModel
    /// The settings window reopens on the pane used last (Apple's settings-window guidance).
    @AppStorage("settingsPane") private var pane = "actions"

    var body: some View {
        TabView(selection: $pane) {
            ActionsSettingsView(model: model)
                .tabItem { Label("Действия", systemImage: "wand.and.sparkles") }
                .tag("actions")
            ProvidersSettingsView(model: model)
                .tabItem { Label("AI-провайдеры", systemImage: "cpu") }
                .tag("providers")
            LMStudioSettingsView(model: model)
                .tabItem { Label { Text(verbatim: "LM Studio") } icon: { Image(nsImage: LMStudioGlyph.image) } }
                .tag("lmstudio")
            GeneralSettingsView(model: model)
                .tabItem { Label("Общие", systemImage: "gearshape") }
                .tag("general")
        }
        .frame(width: 640, height: 460)
        .onChange(of: model.settings.defaultModels) { _, _ in model.scheduleSettingsSave() }
    }
}
