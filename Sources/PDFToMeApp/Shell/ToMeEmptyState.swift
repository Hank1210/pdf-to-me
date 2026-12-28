import SwiftUI

/// Leerer Zustand: Symbol, Name und Claim der App, eine Zeile Text und ein Knopf.
struct ToMeEmptyState: View {
    let icon: NSImage
    let name: String
    let claim: String
    let text: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
                Text(verbatim: name).font(.title.weight(.semibold))
                Text(verbatim: claim).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.bottom, 12)
            Text(text)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(buttonTitle, action: action).controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
