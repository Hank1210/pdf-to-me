import AppKit
import DocKit
import PDFToMeCore

/// Bietet beim Start an, ungesicherte Arbeit nach einem Absturz wiederherzustellen (README: „Unsaved work survives
/// a crash“). Die Logik liegt im Core (`SessionStore`, `RestoredSession`); hier wird gefragt und angezeigt.
@MainActor
enum SessionRecovery {
    /// `true`, wenn mindestens ein Dokument wiederhergestellt wurde.
    static func offerAtLaunch() -> Bool {
        guard let store = try? SessionStore.standard(), let stored = try? store.loadAll() else { return false }
        handleDamaged(stored.damaged)
        guard !stored.sessions.isEmpty else { return false }

        let names = stored.sessions.map { $0.sources.first?.displayName ?? AppIdentity.name }
        let alert = NSAlert()
        alert.messageText = loc("Ungespeicherte Arbeit wiederherstellen?", "Restore unsaved work?")
        alert.informativeText = loc(
            "PDF to me wurde beendet, bevor diese Änderungen gespeichert waren:",
            "PDF to me quit before these changes were saved:")
            + "\n\n" + names.map { "• \($0)" }.joined(separator: "\n")
        alert.addButton(withTitle: loc("Wiederherstellen", "Restore"))
        alert.addButton(withTitle: loc("Nicht jetzt", "Not Now"))
        let discard = alert.addButton(withTitle: loc("Verwerfen", "Discard"))
        discard.hasDestructiveAction = true

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return stored.sessions.reduce(false) { restore($1, store: store) || $0 }
        case .alertThirdButtonReturn:
            for plan in stored.sessions { try? store.remove(plan.id) }
            return false
        default:
            return false
        }
    }

    // MARK: Ein Arbeitsstand

    private static func restore(_ plan: DocumentPlan, store: SessionStore) -> Bool {
        var session = RestoredSession(plan)
        while let problem = session.problems.first {
            switch resolve(problem, in: &session) {
            case .continue: continue
            case .discard:
                try? store.remove(plan.id)
                return false
            }
        }
        do {
            let working = try WorkingDocument(restored: session, sessionStore: store)
            try? store.save(working.plan)
            let document = PDFToMeDocument(restored: working)
            NSDocumentController.shared.addDocument(document)
            document.makeWindowControllers()
            document.showWindows()
            reportLostSignatures(session, in: working)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    /// Unterschriften werden nicht gesichert (PRIVACY.md). Sagt, auf welchen Seiten sie jetzt fehlen.
    private static func reportLostSignatures(_ session: RestoredSession, in working: WorkingDocument) {
        let pages = working.plan.pages.enumerated()
            .filter { session.pagesWithLostSignatures.contains($0.element.id) }.map { "\($0.offset + 1)" }
        guard !pages.isEmpty else { return }
        let list = pages.joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = loc("Bitte unterschreiben Sie „\(working.displayName)“ noch einmal.",
                                "Please sign “\(working.displayName)” again.")
        alert.informativeText = loc(
            "Unterschriften sichert PDF to me zu Ihrem Schutz nicht. Alle anderen Änderungen sind wieder da. "
                + (pages.count == 1 ? "Die Unterschrift fehlt auf Seite \(list)." : "Unterschriften fehlen auf den Seiten \(list)."),
            "To protect you, PDF to me does not back up signatures. All other changes are back. "
                + (pages.count == 1 ? "The signature is missing on page \(list)." : "Signatures are missing on pages \(list)."))
        alert.runModal()
    }

    private enum Outcome { case `continue`, discard }

    /// Zeigt ein Problem an und löst es nach Wahl des Nutzers.
    private static func resolve(_ problem: SourceProblem, in session: inout RestoredSession) -> Outcome {
        let source = problem.source
        if case .needsPassword = problem {
            var wrongBefore = false
            while let password = PasswordPrompt.ask(fileName: source.displayName, wrongBefore: wrongBefore) {
                do {
                    try session.providePassword(password, for: source.id)
                    return .continue
                } catch {
                    wrongBefore = true
                }
            }
            // Abgebrochen: Seiten entfernen oder verwerfen.
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = loc("Problem mit „\(source.displayName)“", "Problem with “\(source.displayName)”")
        alert.informativeText = problem.message
        let canRetry: Bool
        if case .missing = problem { canRetry = true } else { canRetry = false }
        if canRetry { alert.addButton(withTitle: loc("Erneut versuchen", "Try Again")) }
        alert.addButton(withTitle: loc("Seiten entfernen", "Remove Pages"))
        let discard = alert.addButton(withTitle: loc("Arbeitsstand verwerfen", "Discard Work"))
        discard.hasDestructiveAction = true

        let response = alert.runModal()
        let buttonIndex = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch (canRetry, buttonIndex) {
        case (true, 0):
            session.retry()
            return .continue
        case (true, 1), (false, 0):
            do {
                try session.removePages(from: source.id)
                return .continue
            } catch {
                return .discard
            }
        default:
            return .discard
        }
    }

    // MARK: Beschädigte Sicherungen

    private static func handleDamaged(_ files: [URL]) {
        guard !files.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = loc("Ungespeicherte Arbeit ist beschädigt", "Unsaved work is damaged")
        alert.informativeText = loc(
            "\(files.count) Arbeitsstände mit ungespeicherten Änderungen lassen sich nicht lesen und nicht "
            + "wiederherstellen. Ihre Originaldateien sind davon nicht betroffen.",
            "\(files.count) work states with unsaved changes cannot be read or restored. Your original files are "
            + "not affected.")
        alert.addButton(withTitle: loc("Löschen", "Delete"))
        alert.addButton(withTitle: loc("Behalten", "Keep"))
        if alert.runModal() == .alertFirstButtonReturn {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
    }
}
