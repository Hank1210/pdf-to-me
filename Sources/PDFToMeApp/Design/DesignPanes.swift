import DocKit
import PDFKit
import SwiftUI
import ToMeKit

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
    let saved: DesignSaved
    /// Zeigt den vollen Formular-Hinweis im Inspektor.
    let showForm: () -> Void

    var body: some View {
        ToMeStatusBar(badge: .local) {
            if !model.pageIDs.isEmpty {
                Text(loc("Seite \(model.currentPageIndex + 1) von \(model.pageIDs.count)",
                         "Page \(model.currentPageIndex + 1) of \(model.pageIDs.count)"))
                    .monospacedDigit()
                    .fixedSize()
            }
            if let info {
                Divider().frame(height: 12)
                ZStack(alignment: .leading) { content(of: info) }
            }
        } trailing: {
            ToMeZoomControl(
                level: zoom.level, steps: DesignZoom.steps, canZoomIn: zoom.canZoomIn, canZoomOut: zoom.canZoomOut,
                texts: .init(zoom: loc("Zoom", "Zoom"), zoomIn: loc("Vergrößern", "Zoom In"),
                             zoomOut: loc("Verkleinern", "Zoom Out"), fit: loc("An Fenster anpassen", "Zoom to Fit")),
                zoomIn: zoom.zoomIn, zoomOut: zoom.zoomOut, fit: zoom.fit, use: zoom.use)
        }
        .animation(ToMeTokens.fade, value: info)
    }

    /// Was neben der Seitenzahl steht; das Wichtigste gewinnt.
    private enum Info { case progress, saved, hint, selection, form }

    private var info: Info? {
        if model.recognitionProgress != nil { return .progress }
        if saved.result != nil { return .saved }
        if hint != nil { return .hint }
        if selection != nil { return .selection }
        return model.formNotice == nil ? nil : .form
    }

    @ViewBuilder private func content(of info: Info) -> some View {
        switch info {
        case .progress:
            if let progress = model.recognitionProgress {
                recognition(done: progress.done, total: progress.total).transition(.opacity)
            }
        case .saved:
            if let result = saved.result { DesignSavedStatus(saved: saved, result: result).transition(.opacity) }
        case .hint:
            Text(hint ?? "").truncationMode(.tail).help(hint ?? "").transition(.opacity)
        case .selection:
            Text(selection ?? "").monospacedDigit().transition(.opacity)
        case .form:
            Button(action: showForm) {
                Label(loc("Formular", "Form"), systemImage: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .help(model.formNotice ?? "")
            .accessibilityHint(loc("Zeigt den Hinweis zum Formular im Inspektor.",
                                   "Shows the note about the form in the inspector."))
            .transition(.opacity)
        }
    }

    /// Was gerade zu tun ist: Werkzeug oder Unterschrift.
    private var hint: String? {
        if model.isPlacingSignature { return SignatureBar.hint }
        return model.annotating ? model.annotationHint : nil
    }

    /// Mehrere ausgewählte Seiten; eine einzelne ist die aktuelle und steht schon da.
    private var selection: String? {
        let count = model.selectedPages.count
        return count > 1 ? loc("\(count) ausgewählt", "\(count) selected") : nil
    }

    /// Fortschritt der Texterkennung. „Abbrechen“ ist auch im schmalsten Fenster ganz zu sehen; der Text wird dann kürzer.
    private func recognition(done: Int, total: Int) -> some View {
        let text = loc("Text erkennen: \(done) von \(total) Seiten", "Recognizing text: \(done) of \(total) pages")
        return HStack(spacing: ToMeTokens.spacing) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .progressViewStyle(.linear)
                .controlSize(.small)
                .frame(width: 60)
                .accessibilityLabel(text)
            ViewThatFits(in: .horizontal) {
                Text(text)
                Text(loc("\(done) von \(total)", "\(done) of \(total)"))
            }
            .monospacedDigit()
            .help(text)
            .accessibilityHidden(true)
            Button { model.commands?.cancelTextRecognition() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .help(loc("Texterkennung abbrechen", "Cancel Text Recognition"))
                .accessibilityLabel(loc("Texterkennung abbrechen", "Cancel Text Recognition"))
        }
    }
}

extension ToMeBadge {
    static var local: ToMeBadge {
        ToMeBadge(title: loc("Lokal", "Local"), symbol: "lock",
                  help: loc("Alles bleibt auf Ihrem Mac. PDF to me baut keine Netzwerkverbindungen auf.",
                            "Everything stays on your Mac. PDF to me does not connect to the internet."))
    }
}
