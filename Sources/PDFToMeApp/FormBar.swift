import DocKit
import SwiftUI

/// Hinweis über der Seite, wenn das Dokument ein Formular enthält: was geht und was nicht.
struct FormBar: View {
    let model: DocumentViewModel
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.and.pencil")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(model.formNotice ?? "")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .help(loc("Hinweis ausblenden", "Hide this note"))
                .accessibilityLabel(loc("Hinweis ausblenden", "Hide this note"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
