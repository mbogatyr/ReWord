import KeyboardShortcuts
import ReWordKit
import SwiftUI

struct ActionsSettingsView: View {
    let model: AppModel
    @State private var selection: UUID?
    @State private var confirmDelete = false

    private var selectedAction: Action? { model.actions.first { $0.id == selection } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(model.actions, selection: $selection) { action in
                    Text(action.name.isEmpty ? String(localized: "Без названия") : action.name).tag(action.id)
                }
                Divider()
                toolbar.padding(6)
            }
            .frame(width: 190)
            Divider()
            Group {
                if let id = selection, model.actions.contains(where: { $0.id == id }) {
                    ActionEditor(model: model, action: Binding(
                        get: { model.actions.first { $0.id == id } ?? Action(id: id, name: "", instruction: "", provider: .lmStudio, model: "") },
                        set: { new in
                            if let i = model.actions.firstIndex(where: { $0.id == id }) { model.actions[i] = new }
                        }))
                        .id(id)
                } else {
                    Text("Выберите действие").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear { if selection == nil { selection = model.actions.first?.id } }
        .onChange(of: model.actions) { _, _ in model.scheduleActionsSave() }
        .onDisappear { model.flushPendingEdits() }
        .confirmationDialog("Удалить действие «\(selectedAction?.name ?? "")»?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { deleteSelected() }
            Button("Отмена", role: .cancel) {}
        }
    }

    private var toolbar: some View {
        HStack {
            Menu {
                Button("Пустое действие") { add(Action(name: String(localized: "Новое действие"), instruction: "", provider: .lmStudio, model: "")) }
                Menu("Из шаблона") {
                    ForEach(ActionTemplates.all, id: \.name) { template in
                        Button(template.name) { add(template) }
                    }
                }
            } label: { Image(systemName: "plus") }
                .menuIndicator(.hidden)
                .fixedSize()
            Button("Дублировать") { if let id = selection { model.duplicateAction(id: id) } }
                .disabled(selection == nil)
            Spacer()
            Button("Удалить") { confirmDelete = true }.disabled(selection == nil)
        }
        .controlSize(.small)
    }

    private func add(_ template: Action) {
        let fresh = Action(name: template.name, instruction: template.instruction, provider: template.provider,
                           model: template.model, temperature: template.temperature)
        model.addAction(fresh)
        selection = fresh.id
    }

    private func deleteSelected() {
        guard let id = selection else { return }
        let next = model.actions.firstIndex { $0.id == id }.flatMap { i in
            model.actions.indices.contains(i + 1) ? model.actions[i + 1].id : (i > 0 ? model.actions[i - 1].id : nil)
        }
        model.deleteAction(id: id)
        selection = next
    }
}

private struct ActionEditor: View {
    let model: AppModel
    @Binding var action: Action
    @State private var models: [String] = []
    @State private var loading = false
    @State private var listError: String?

    var body: some View {
        Form {
            TextField("Название", text: $action.name)
            KeyboardShortcuts.Recorder("Клавиша:", name: HotkeyCenter.name(for: action.id))
            Picker("Провайдер", selection: $action.provider) {
                ForEach(ProviderKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            LabeledContent("Модель") {
                HStack {
                    TextField("Модель", text: $action.model, prompt: Text(defaultPrompt)).labelsHidden()
                    Menu {
                        Button("По умолчанию") { action.model = "" }
                        if !models.isEmpty { Divider() }
                        ForEach(models, id: \.self) { m in Button(m) { action.model = m } }
                    } label: { Image(systemName: "list.bullet") }
                        .menuIndicator(.hidden).fixedSize()

                    Button(loading ? "Загружаю…" : "Загрузить список") { load() }.disabled(loading)
                }
            }
            if !models.isEmpty, !action.model.isEmpty, !models.contains(action.model) {
                Text("У провайдера нет такой модели").font(.caption).foregroundStyle(.orange)
            }
            if let listError { Text(listError).font(.caption).foregroundStyle(.red) }
            Toggle("Своя температура", isOn: Binding(
                get: { action.temperature != nil },
                set: { action.temperature = $0 ? (action.temperature ?? 0.7) : nil }))
            if let t = action.temperature {
                HStack {
                    Slider(value: Binding(get: { t }, set: { action.temperature = $0 }), in: 0...1.5)
                    Text(String(format: "%.2f", t)).monospacedDigit().frame(width: 40)
                }
            }
            Text("Инструкция")
            TextEditor(text: $action.instruction)
                .font(.body)
                .frame(minHeight: 120)
                .border(Color.secondary.opacity(0.3))
        }
        .formStyle(.grouped)
        .onChange(of: action.provider) { _, _ in
            models = []
            listError = nil
            action.model = ""
        }
    }

    private var defaultPrompt: String {
        if let name = model.settings.defaultModels[action.provider], !name.isEmpty {
            return String(localized: "По умолчанию — \(name)")
        }
        // LM Studio and custom servers have no auto-pick: an empty default stays empty.
        if action.provider == .lmStudio || action.provider == .custom {
            return String(localized: "По умолчанию — не выбрана")
        }
        return String(localized: "По умолчанию — выберется при первом запуске")
    }

    private func load() {
        let kind = action.provider
        loading = true
        listError = nil
        Task {
            do {
                let list = try await model.listModels(for: kind)
                if action.provider == kind { models = list }
            } catch {
                if action.provider == kind { listError = UserMessages.text(for: error, provider: kind) }
            }
            loading = false
        }
    }
}
