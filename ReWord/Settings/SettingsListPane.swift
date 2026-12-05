import SwiftUI

/// The settings-pane master–detail layout (as in Mail → Accounts): a bordered list inside the pane's
/// margins on the left, optionally with attached + and − buttons below it, and the selected item's
/// form on the right. Used by the Actions and AI Providers panes so both look and behave the same.
struct SettingsListPane<ListView: View, Footer: View, Detail: View>: View {
    var listWidth: CGFloat = 190
    /// The `List` (with its selection); the pane gives it the bordered style.
    @ViewBuilder var list: ListView
    @ViewBuilder var footer: Footer
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Same rounded plate as the grouped form's sections next to it, with + / − inside at the
            // bottom — the way System Settings shows editable lists (e.g. General → Login Items).
            VStack(spacing: 0) {
                list
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                if Footer.self != EmptyView.self {
                    Divider()
                    footer
                }
            }
            .background(Color(nsColor: .quaternarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .frame(width: listWidth)
            .padding(.leading, 20)
            .padding(.vertical, 20)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension SettingsListPane where Footer == EmptyView {
    init(listWidth: CGFloat = 190, @ViewBuilder list: () -> ListView, @ViewBuilder detail: () -> Detail) {
        self.listWidth = listWidth
        self.list = list()
        self.footer = EmptyView()
        self.detail = detail()
    }
}

/// The small + and − buttons at the bottom of the list plate. `add` is the + control (a button or a menu).
struct AddRemoveBar<Add: View>: View {
    let canRemove: Bool
    let remove: () -> Void
    @ViewBuilder var add: Add

    var body: some View {
        HStack(spacing: 2) {
            add
                .frame(width: 24, height: 22)
            Button(action: remove) {
                Image(systemName: "minus").frame(width: 24, height: 22).contentShape(Rectangle())
            }
            .disabled(!canRemove)
            .help(String(localized: "Удалить"))
            Spacer()
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }
}
