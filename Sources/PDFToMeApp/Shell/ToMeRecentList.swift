import SwiftUI

/// Seitenleiste mit den zuletzt verwendeten Dateien und „Liste leeren“.
struct ToMeRecentList: View {
    let recents: ToMeRecents
    let title: String
    let emptyText: String
    let clearTitle: String
    let symbol: String
    let open: (URL) -> Void

    var body: some View {
        List {
            Section(title) {
                if recents.urls.isEmpty { Text(emptyText).foregroundStyle(.secondary) }
                ForEach(recents.urls, id: \.self) { url in
                    Button { open(url) } label: {
                        Label { Text(verbatim: url.lastPathComponent) } icon: { Image(systemName: symbol) }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(url.path)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !recents.urls.isEmpty {
                Button(clearTitle) { recents.clear() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, ToMeTokens.spacing)
            }
        }
    }
}
