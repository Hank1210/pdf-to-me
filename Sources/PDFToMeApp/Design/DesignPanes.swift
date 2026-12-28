import DocKit
import SwiftUI

/// Der Zustand des Fenster-Gerüsts, gemeinsam für alle Fenster.
@MainActor
enum AppShell {
    static let state = ToMeShellState()
}

/// Statusleiste des neuen Designs.
struct DesignStatus: View {
    let model: DocumentViewModel

    var body: some View {
        ToMeStatusBar(badge: badge) {
            if !model.pageIDs.isEmpty {
                Text(loc("Seite \(model.currentPageIndex + 1) von \(model.pageIDs.count)",
                         "Page \(model.currentPageIndex + 1) of \(model.pageIDs.count)"))
                    .monospacedDigit()
            }
        } trailing: {}
    }

    private var badge: ToMeBadge {
        ToMeBadge(title: loc("Lokal", "Local"), symbol: "lock",
                  help: loc("Alles bleibt auf Ihrem Mac. PDF to me baut keine Netzwerkverbindungen auf.",
                            "Everything stays on your Mac. PDF to me does not connect to the internet."))
    }
}

/// Inspektor des neuen Designs.
struct DesignInspector: View {
    let model: DocumentViewModel
    let save: () -> Void
    let saveReduced: () -> Void

    var body: some View {
        ScrollView {
            ToMeInspectorSection(title: loc("Speichern", "Save")) {
                Text(loc("Gespeichert wird immer eine neue Datei. Ihr Original bleibt unverändert.",
                         "Saving always creates a new file. Your original stays unchanged."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    Button(loc("Als Kopie speichern", "Save as Copy"), action: save)
                    Button(loc("Verkleinert speichern", "Save Reduced"), action: saveReduced)
                        .help(loc("Rechnet Bilder auf 150 dpi herunter.", "Reduces images to 150 dpi."))
                }
                .disabled(model.pageIDs.isEmpty || model.isPlacingSignature)
            }
        }
    }
}
