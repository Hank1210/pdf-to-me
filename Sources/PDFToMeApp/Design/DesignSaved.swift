import AppKit
import DocKit
import SwiftUI
import ToMeKit

/// Was zuletzt gespeichert wurde, für die Meldung in der Statusleiste. Sie verschwindet nach einigen Sekunden.
@MainActor @Observable
final class DesignSaved {
    struct Result: Equatable {
        /// Zweimal dieselbe Datei sind zwei Meldungen.
        let id = UUID()
        let files: [URL]

        /// Die ganze Meldung; `short` ist die Fassung für schmale Fenster.
        var text: String {
            guard files.count == 1 else { return short }
            return loc("Gespeichert: \(short)", "Saved: \(short)")
        }

        var short: String {
            files.count == 1 ? files[0].lastPathComponent
                             : loc("\(files.count) Dateien gespeichert", "\(files.count) files saved")
        }
    }

    private(set) var result: Result?

    func show(_ files: [URL]) {
        guard !files.isEmpty else { return }
        let result = Result(files: files)
        self.result = result
        // Der Dialog wurde vorgelesen; die Zeile unten im Fenster soll es auch werden.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: result.text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// Nur die gemeinte Meldung schließen: Inzwischen kann eine neuere dort stehen.
    func close(_ result: Result) {
        if self.result == result { self.result = nil }
    }
}

struct DesignSavedStatus: View {
    let saved: DesignSaved
    let result: DesignSaved.Result

    var body: some View {
        // Je schmaler das Fenster, desto kürzer: erst der Text, dann der Knopf.
        ViewThatFits(in: .horizontal) {
            line(result.text) { showButton.labelStyle(.titleOnly).controlSize(.small).fixedSize() }
            line(result.short) { showButton.labelStyle(.titleOnly).controlSize(.small).fixedSize() }
            line(result.short) {
                showButton.labelStyle(.iconOnly).buttonStyle(.plain).help(loc("Im Finder zeigen", "Show in Finder"))
            }
        }
        .task(id: result.id) {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { saved.close(result) }
        }
    }

    private func line(_ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: ToMeTokens.spacing) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            Text(verbatim: text)
                .truncationMode(.middle)
                .help(result.files.map(\.path).joined(separator: "\n") + "\n\n"
                    + loc("Ihr Original ist unverändert.", "Your original is unchanged."))
            button()
        }
    }

    private var showButton: some View {
        Button(loc("Im Finder zeigen", "Show in Finder"), systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting(result.files)
            saved.close(result)
        }
    }
}
