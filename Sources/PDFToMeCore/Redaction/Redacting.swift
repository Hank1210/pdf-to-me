import Foundation
import PDFKit

/// Was Schwärzungen für den Rest einer Seite bedeuten.
public enum Redacting {
    /// Der Plan, wie er gezeigt und geschrieben wird: Anmerkungen, Links und Formularfelder, die eine geschwärzte Fläche
    /// berühren, entfallen, samt Antworten und Popups. Der Plan des Dokuments bleibt, wie er ist: Entfernt man die
    /// Schwärzung, sind sie wieder da. Zweimal angewendet ändert sich nichts mehr.
    static func applied(to plan: DocumentPlan, contents: SourceContents) throws -> DocumentPlan {
        guard plan.hasRedactions else { return plan }
        return try DocumentPlan(id: plan.id, sources: plan.sources, pages: plan.pages.map { page in
            page.redactions.isEmpty ? page : applied(to: page, source: plan.source(of: page), contents: contents)
        })
    }

    private static func applied(to page: PageRef, source: SourceFile?, contents: SourceContents) -> PageRef {
        var gone = Set<Int>()
        if let source,
           let info = SourceAnnotations.info(source: source, content: contents[page.source], pageIndex: page.index) {
            func remove(_ index: Int) {
                // Links und Formularfelder haben keine Antworten.
                let thread = SourceAnnotations.thread(of: index, in: info)
                gone.formUnion(thread.isEmpty ? [index] : thread)
            }
            for (index, entry) in info.entries.enumerated() {
                // Popups sind auf der Seite nicht zu sehen; sie gehen mit ihrer Anmerkung.
                guard let subtype = entry.subtype, subtype != "Popup", !info.replacedByOwn.contains(index) else { continue }
                // Ohne lesbare Lage lieber weglassen.
                if entry.rect.map(page.isRedacted) ?? true { remove(index) }
            }
            for annotation in page.annotations where page.isRedacted(annotation.bounds) {
                if let replaced = annotation.replacesSource { remove(replaced) }
            }
            gone.subtract(info.replacedByOwn)
        }
        var result = page
        result.annotations.removeAll { annotation in
            page.isRedacted(annotation.bounds) || annotation.replacesSource.map(gone.contains) ?? false
        }
        result.removedSourceAnnotations = Set(page.removedSourceAnnotations).union(gone).sorted()
        return result
    }

    /// Das Dokument zum Drucken. Mit Schwärzungen wird es wie beim Speichern geschrieben und wieder gelesen: Die Vorschau
    /// enthält den Text unter den Flächen noch, und „Als PDF sichern“ im Druckdialog gäbe ihn weiter.
    public static func printDocument(_ plan: DocumentPlan, contents: SourceContents) throws -> PDFDocument? {
        guard plan.hasRedactions else { return nil }
        let folder = FileManager.default.temporaryDirectory
        let file = try SavePipeline.temporaryURL(near: folder)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var options = WriteOptions()
        options.omitsText = true
        try QPDFKitWriter().compose(plan, contents: contents, to: file, options: options)
        let applied = try applied(to: plan, contents: contents)
        let failures = RedactionCheck.failures(of: file, plan: applied, contents: contents, password: nil, textLayers: nil)
        guard failures.isEmpty else { throw SaveError.verificationFailed(failures, diagnosticFile: nil) }
        // Aus dem Speicher, damit die Datei gleich verschwinden kann.
        guard let document = PDFDocument(data: try Data(contentsOf: file)) else {
            throw SaveError.verificationFailed([.cannotOpen], diagnosticFile: nil)
        }
        return document
    }
}
