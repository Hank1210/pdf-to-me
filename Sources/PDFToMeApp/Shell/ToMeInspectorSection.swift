import SwiftUI

/// Ein Abschnitt im Inspektor: Überschrift und Inhalt, linksbündig.
struct ToMeInspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: ToMeTokens.spacing) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ToMeTokens.spacing * 2)
    }
}
