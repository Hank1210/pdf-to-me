import DocKit
import PDFKit
import SwiftUI

/// Der Zustand des Fenster-Gerüsts, gemeinsam für alle Fenster.
@MainActor
enum AppShell {
    static let state = ToMeShellState()
}

/// Zoom der Seite für die Anzeige. Die `PDFView` verwaltet ihn selbst; hier wird er nur gelesen und weitergegeben.
@MainActor @Observable
final class DesignZoom {
    static let steps: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]

    private(set) var level = 1.0
    private(set) var canZoomIn = true
    private(set) var canZoomOut = true
    @ObservationIgnored private weak var view: PDFView?

    func attach(to view: PDFView) {
        self.view = view
        refresh()
    }

    func refresh() {
        guard let view else { return }
        level = view.scaleFactor
        canZoomIn = view.canZoomIn
        canZoomOut = view.canZoomOut
    }

    func zoomIn() { view?.zoomIn(nil) }
    func zoomOut() { view?.zoomOut(nil) }
    func fit() { view?.autoScales = true }

    func use(_ level: Double) {
        view?.autoScales = false
        view?.scaleFactor = level
    }
}

/// Statusleiste des neuen Designs.
struct DesignStatus: View {
    let model: DocumentViewModel
    let zoom: DesignZoom

    var body: some View {
        ToMeStatusBar(badge: badge) {
            if !model.pageIDs.isEmpty {
                Text(loc("Seite \(model.currentPageIndex + 1) von \(model.pageIDs.count)",
                         "Page \(model.currentPageIndex + 1) of \(model.pageIDs.count)"))
                    .monospacedDigit()
                    .fixedSize()
            }
            if let hint {
                Divider().frame(height: 12)
                Text(hint)
                    .truncationMode(.tail)
                    .help(hint)
            }
        } trailing: {
            ToMeZoomControl(
                level: zoom.level, steps: DesignZoom.steps, canZoomIn: zoom.canZoomIn, canZoomOut: zoom.canZoomOut,
                texts: .init(zoom: loc("Zoom", "Zoom"), zoomIn: loc("Vergrößern", "Zoom In"),
                             zoomOut: loc("Verkleinern", "Zoom Out"), fit: loc("An Fenster anpassen", "Zoom to Fit")),
                zoomIn: zoom.zoomIn, zoomOut: zoom.zoomOut, fit: zoom.fit, use: zoom.use)
        }
    }

    /// Was gerade zu tun ist: Werkzeug oder Unterschrift.
    private var hint: String? {
        if model.isPlacingSignature { return SignatureBar.hint }
        return model.annotating ? model.annotationHint : nil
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
