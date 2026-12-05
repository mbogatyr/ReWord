import ReWordKit
import SwiftUI

/// One button for picking a model: it shows the current choice; clicking it loads the provider's
/// model list and opens it right away (with search for long lists and a field for any other id).
struct ModelChooser: View {
    let kind: ProviderKind
    @Binding var selection: String
    /// Title of the "" choice ("По умолчанию — …" / "Выбирать автоматически"); shown on the button when empty.
    let emptyTitle: String
    let load: (ProviderKind) async throws -> [String]

    @State private var models: [String] = []
    @State private var loading = false
    @State private var error: String?
    @State private var showList = false
    @State private var search = ""
    @State private var custom = ""
    /// The provider the in-flight load is for; results for any other provider are dropped.
    @State private var loadingFor: ProviderKind?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Text(selection.isEmpty ? emptyTitle : selection)
                        .foregroundStyle(selection.isEmpty ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                    if loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(loading)
            .popover(isPresented: $showList, arrowEdge: .bottom) { list }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            if !models.isEmpty, !selection.isEmpty, !models.contains(selection) {
                Text("У провайдера нет такой модели").font(.caption).foregroundStyle(.orange)
            }
        }
        .onChange(of: kind) { _, _ in
            // A list for the previous provider must never show up (or be picked) for the new one.
            loadingFor = nil
            loading = false
            showList = false
            models = []
            error = nil
        }
    }

    private var list: some View {
        let shown = search.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(search) }
        return VStack(alignment: .leading, spacing: 8) {
            if models.count > 12 {
                TextField("Поиск", text: $search).textFieldStyle(.roundedBorder)
            }
            List {
                row(emptyTitle, value: "")
                ForEach(shown, id: \.self) { row($0, value: $0) }
            }
            .listStyle(.plain)
            .frame(minHeight: 120, maxHeight: 340)
            HStack {
                TextField("Другая модель", text: $custom).textFieldStyle(.roundedBorder)
                    .onSubmit(useCustom)
                Button("Использовать", action: useCustom)
                    .disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(10)
        .frame(width: 340)
    }

    private func row(_ title: String, value: String) -> some View {
        Button {
            selection = value
            showList = false
        } label: {
            HStack {
                Text(title).foregroundStyle(value.isEmpty ? .secondary : .primary)
                Spacer()
                if selection == value { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func useCustom() {
        let id = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        selection = id
        custom = ""
        showList = false
    }

    private func open() {
        let requested = kind
        loadingFor = requested
        loading = true
        error = nil
        Task {
            let result: Result<[String], Error>
            do { result = .success(try await load(requested)) } catch { result = .failure(error) }
            // @State is read live here (not from the struct copy the Task captured), so a provider
            // switch during the load — which clears `loadingFor` — makes this result stale.
            guard loadingFor == requested else { return }
            loadingFor = nil
            loading = false
            switch result {
            case .success(let list):
                models = list
                search = ""
            case .failure(let failure):
                // Still let the user type a model by hand.
                self.error = UserMessages.detailedText(for: failure, provider: requested)
                models = []
            }
            showList = true
        }
    }
}
