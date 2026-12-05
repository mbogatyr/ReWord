import KeyboardShortcuts
import ReWordKit
import SwiftUI

struct ActionsSettingsView: View {
    let model: AppModel
    @State private var selection: UUID?
    @State private var confirmDelete = false

    private var selectedAction: Action? { model.actions.first { $0.id == selection } }

    var body: some View {
        SettingsListPane {
            List(selection: $selection) {
                let _ = model.shortcutsRevision // re-render when a hotkey changes
                ForEach(model.actions) { action in
                    HStack {
                        Text(action.name.isEmpty ? String(localized: "Без названия") : action.name)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let shortcut = HotkeyCenter.shortcutText(for: action.id) {
                            Text(verbatim: shortcut).foregroundStyle(.secondary)
                        }
                    }
                    .tag(action.id)
                    .listRowSeparator(.hidden)
                }
            }
            .onDeleteCommand { if selection != nil { confirmDelete = true } }
        } footer: {
            AddRemoveBar(canRemove: selection != nil, remove: { confirmDelete = true }) {
                Menu {
                    Button("Пустое действие") { add(Action(name: String(localized: "Новое действие"), instruction: "", provider: .lmStudio, model: "")) }
                    Menu("Из шаблона") {
                        ForEach(ActionTemplates.all, id: \.name) { template in
                            Button(template.name) { add(template) }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Добавить действие")
            }
        } detail: {
            if let id = selection, model.actions.contains(where: { $0.id == id }) {
                ActionEditor(model: model, action: Binding(
                    get: { model.actions.first { $0.id == id } ?? Action(id: id, name: "", instruction: "", provider: .lmStudio, model: "") },
                    set: { new in
                        if let i = model.actions.firstIndex(where: { $0.id == id }) { model.actions[i] = new }
                    }))
                    .id(id)
            } else {
                Text("Выберите действие").foregroundStyle(.secondary)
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
    var body: some View {
        Form {
            TextField("Название", text: $action.name)
            KeyboardShortcuts.Recorder("Клавиша", name: HotkeyCenter.name(for: action.id))
            Picker("Провайдер", selection: $action.provider) {
                // Every provider is listed; one that isn't set up (no API key, or no address for the
                // custom provider) can't be picked until it is.
                ForEach(ProviderKind.allCases, id: \.self) { kind in
                    if model.isConfigured(kind) {
                        Text(kind.displayName).tag(kind)
                    } else if kind == .custom {
                        Text("\(kind.displayName) — не задан адрес").tag(kind).disabled(true)
                    } else {
                        Text("\(kind.displayName) — нет API-ключа").tag(kind).disabled(true)
                    }
                }
            }
            LabeledContent("Модель") {
                ModelChooser(kind: action.provider, selection: $action.model, emptyTitle: defaultPrompt,
                             load: { try await model.listModels(for: $0) })
            }
            Toggle("Своя температура", isOn: Binding(
                get: { action.temperature != nil },
                set: { action.temperature = $0 ? (action.temperature ?? 0.7) : nil }))
            if let t = action.temperature {
                HStack {
                    Slider(value: Binding(get: { t }, set: { action.temperature = $0 }), in: 0...1.5)
                    Text(String(format: "%.2f", t)).monospacedDigit().frame(width: 40)
                }
            }
            Section("Инструкция") {
                TextEditor(text: $action.instruction)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 110)
            }
        }
        .formStyle(.grouped)
        .onChange(of: action.provider) { _, _ in action.model = "" }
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
}
