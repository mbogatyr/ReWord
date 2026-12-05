import ReWordKit
import SwiftUI

struct ProvidersSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            ForEach(ProviderKind.allCases, id: \.self) { kind in
                Section(kind.displayName) { ProviderRow(model: model, kind: kind) }
            }
        }
        .formStyle(.grouped)
    }
}

extension AppModel {
    /// Two-way binding to `settings.defaultModels[kind]`, where empty means "not chosen".
    func defaultModelBinding(for kind: ProviderKind) -> Binding<String> {
        Binding(
            get: { self.settings.defaultModels[kind] ?? "" },
            set: { self.settings.defaultModels[kind] = $0.isEmpty ? nil : $0 })
    }
}

private struct ProviderRow: View {
    let model: AppModel
    let kind: ProviderKind
    @State private var key = ""
    @State private var loadedKey = ""
    /// The stored key has been read (or the read failed); until then the field is locked and nothing is written.
    @State private var keyLoaded = false
    @State private var urlText = ""
    @State private var urlInvalid = false
    @State private var status = ""
    @State private var checking = false
    @State private var keyError: String?
    @FocusState private var keyFocused: Bool
    @FocusState private var urlFocused: Bool

    var body: some View {
        if kind != .lmStudio {
            SecureField(kind.needsAPIKey ? "API-ключ" : "API-ключ (необязательно)", text: $key)
                .disabled(!keyLoaded)
                .focused($keyFocused)
                .onSubmit(commitKey)
                .onChange(of: keyFocused) { _, f in if !f { commitKey() } }
            if let keyError { Text(keyError).font(.caption).foregroundStyle(.red) }
        }
        TextField("Адрес", text: $urlText,
                  prompt: Text(kind.defaultBaseURL?.absoluteString ?? "https://…/v1"))
            .focused($urlFocused)
            .onSubmit(commitURL)
            .onChange(of: urlFocused) { _, f in if !f { commitURL() } }
        if urlInvalid { Text("Неверный адрес").font(.caption).foregroundStyle(.red) }
        HStack {
            Button("Проверить") { check() }.disabled(checking)
            Text(status).font(.callout).foregroundStyle(status.hasPrefix("✓") ? .green : .secondary)
        }
        .task {
            // Off the main actor: the read may wait on a Keychain prompt. A failed read leaves the
            // field empty with loadedKey "", so commitKey never deletes the stored key.
            guard kind != .lmStudio, !keyLoaded else { return }
            do {
                key = try await model.readAPIKey(for: kind) ?? ""
            } catch {
                key = ""
                keyError = UserMessages.text(for: LLMError.keychainAccessDenied, provider: kind)
            }
            loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            keyLoaded = true
        }
        .onAppear {
            urlText = model.settings.baseURLs[kind]?.absoluteString ?? ""
            model.registerFlusher("provider-\(kind.rawValue)") { commitKey(); commitURL() }
        }
        .onDisappear {
            commitKey(); commitURL()
            model.unregisterFlusher("provider-\(kind.rawValue)")
        }
        LabeledContent("Модель по умолчанию") {
            ModelChooser(kind: kind, selection: model.defaultModelBinding(for: kind),
                         emptyTitle: kind == .lmStudio || kind == .custom
                            ? String(localized: "Не выбрана") : String(localized: "Выберется при первом запуске"),
                         load: { try await model.listModels(for: $0) })
        }
    }

    private func commitKey() {
        // Only write when the user changed the field: a failed Keychain read shows an empty field
        // and must never turn into a delete.
        guard keyLoaded else { return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != loadedKey else { return }
        do {
            try model.secrets.setAPIKey(trimmed, for: kind)
            loadedKey = trimmed
            keyError = nil
        } catch {
            keyError = String(localized: "Не удалось сохранить ключ в Keychain")
        }
    }

    private func commitURL() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            urlInvalid = false
            if model.settings.baseURLs[kind] != nil {
                model.settings.baseURLs[kind] = nil
                model.saveSettings()
            }
            return
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else {
            urlInvalid = true
            return
        }
        urlInvalid = false
        if model.settings.baseURLs[kind] != url {
            model.settings.baseURLs[kind] = url
            model.saveSettings()
        }
    }

    private func check() {
        commitKey(); commitURL()
        guard !urlInvalid else { return }
        checking = true
        status = String(localized: "Проверяю…")
        Task {
            do {
                let checked = try await model.checkProvider(kind)
                status = String(localized: "✓ Доступно моделей: \(checked.models.count)")
                checking = false
                // The check is done; choosing a default happens after, without holding the button.
                await model.suggestDefaultModel(for: kind, from: checked.models, using: checked.provider)
            } catch {
                status = UserMessages.text(for: error, provider: kind)
                checking = false
            }
        }
    }
}
