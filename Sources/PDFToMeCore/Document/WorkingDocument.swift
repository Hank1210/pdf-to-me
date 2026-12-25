import Foundation
import PDFKit

/// Der Arbeitsstand eines Fensters: Plan, geöffnete Quellen und die Vorschau.
///
/// Jede Änderung läuft über `change`: Der Plan wird geändert, die Vorschau neu zusammengesetzt und die Sitzung
/// gesichert. Schlägt etwas fehl, bleibt alles beim alten Stand. Die Oberfläche hört auf `onChange`.
public final class WorkingDocument {
    public private(set) var plan: DocumentPlan
    public private(set) var contents: SourceContents
    public private(set) var preview: AssembledDocument
    public let sessionStore: SessionStore?
    /// Ergebnisse der Texterkennung dieses Dokuments, nur im Arbeitsspeicher.
    public let recognitionCache = TextRecognitionCache()

    /// Suchbegriffe, deren Treffer geschwärzt wurden, mit den Schwärzungen dazu; nur im Arbeitsspeicher (`RedactionReview`).
    var redactedQueries: [(query: String, redactions: Set<Redaction.ID>)] = []
    /// Seiten mit Scans, auf denen „Alle Treffer schwärzen“ jeden Treffer im Bild gefunden hat; nur im Arbeitsspeicher.
    var locatedOnScans: [(query: String, page: PageRef.ID, redactions: Set<Redaction.ID>)] = []

    /// Wird nach jeder übernommenen Änderung aufgerufen.
    public var onChange: (() -> Void)?

    /// Öffnet eine Datei als neues Dokument. Wirft `SourceLoadError`, z. B. wenn ein Passwort nötig ist.
    public convenience init(opening url: URL, password: String? = nil, sessionStore: SessionStore?) throws {
        let loaded = try SourceLoader.load(url, password: password)
        try self.init(
            plan: DocumentPlan(sources: [loaded.source], pages: SourceAnnotations.pages(of: loaded)), contents: [loaded.source.id: loaded.content],
            sessionStore: sessionStore)
    }

    /// Übernimmt einen wiederhergestellten Arbeitsstand. Er muss vollständig sein (`isComplete`).
    public convenience init(restored session: RestoredSession, sessionStore: SessionStore?) throws {
        try self.init(plan: session.plan, contents: session.contents, sessionStore: sessionStore)
    }

    init(plan: DocumentPlan, contents: SourceContents, sessionStore: SessionStore?) throws {
        self.plan = plan
        self.contents = contents
        self.preview = try PlanAssembler.assemble(plan, contents: contents)
        self.sessionStore = sessionStore
    }

    /// Name für Fenster und Meldungen: der Name der ersten Quelle.
    public var displayName: String {
        plan.sources.first?.displayName ?? AppIdentity.name
    }

    /// Ändert den Plan. Ändert sich nichts, geschieht nichts; bei einem Fehler bleibt alles unverändert.
    public func change(_ body: (inout DocumentPlan) throws -> Void) throws {
        var candidate = plan
        try body(&candidate)
        guard candidate != plan else { return }
        try commit(plan: candidate, contents: contents)
    }

    /// Fügt geladene Quellen hinzu (Zusammenführen, Bilder einfügen) und ändert dabei den Plan.
    public func add(_ loaded: [LoadedSource], change body: (inout DocumentPlan) throws -> Void) throws {
        var newContents = contents
        for source in loaded { newContents[source.source.id] = source.content }
        var candidate = plan
        try body(&candidate)
        try commit(plan: candidate, contents: newContents)
    }

    /// Fügt geladene Dateien mit allen Seiten an `position` ein, als ein einziger Undo-Schritt.
    public func insertFiles(_ loaded: [LoadedSource], at position: Int) throws {
        guard !loaded.isEmpty else { return }
        let pages = loaded.flatMap(SourceAnnotations.pages(of:))
        try add(loaded) { try $0.insert(pages, at: position, addingSources: loaded.map(\.source)) }
    }

    /// Der Ordner, in dem neue Dateien landen: der Ordner der ersten Quelle (README: „next to the original“).
    public var defaultFolder: URL? {
        plan.sources.first.flatMap(SourceLoader.resolve)?.deletingLastPathComponent()
    }

    /// Name ohne Endung für die erste Quelle, ohne Kennzeichnung als bearbeitet; Grundlage aller Zielnamen.
    public var stem: String {
        FileNaming.stem(of: displayName)
    }

    // MARK: Texterkennung

    /// Merkt die Seiten aus `ids` für die Texterkennung vor, die noch keine Textebene haben, als ein Undo-Schritt.
    /// Gibt die Zahl der neu vorgemerkten Seiten zurück; 0 heißt, alle haben schon Text oder sind vorgemerkt.
    @discardableResult
    public func markForTextRecognition(_ ids: [PageRef.ID]) throws -> Int {
        try markedForTextRecognition(ids).count
    }

    /// Wie `markForTextRecognition`, gibt aber die neu vorgemerkten Seiten zurück (zum Abbrechen).
    public func markedForTextRecognition(_ ids: [PageRef.ID]) throws -> [PageRef.ID] {
        let withoutText = TextRecognitionRun.pagesWithoutText(ids, plan: plan, contents: contents)
            .filter { plan.page(withID: $0)?.recognizesText == false }
        guard !withoutText.isEmpty else { return [] }
        try change { try $0.recognizeText(withoutText) }
        return withoutText
    }

    /// Nimmt die Vormerkung der Seiten zurück, die noch im Dokument stehen und vorgemerkt sind (Abbrechen).
    /// Fertige Ergebnisse bleiben im Zwischenspeicher; wird neu gestartet, sind diese Seiten sofort fertig.
    public func stopTextRecognition(_ ids: [PageRef.ID]) throws {
        let present = ids.filter { plan.page(withID: $0) != nil }
        try change { try $0.stopRecognizingText(present) }
    }

    /// Vorgemerkte Seiten, deren Text noch nicht erkannt ist (z. B. nach einem Neustart).
    public var pendingRecognition: [TextRecognitionRun.Job] {
        TextRecognitionRun.pendingJobs(plan: plan, contents: contents, cache: recognitionCache)
    }

    // MARK: Anmerkungen

    /// Löscht eine Anmerkung aus einer Quelldatei samt Popup und Antworten, als ein Undo-Schritt. Gibt `false`
    /// zurück, wenn es nichts zu löschen gibt (z. B. ein Link).
    @discardableResult
    public func removeSourceAnnotation(_ ref: SourceAnnotationRef) throws -> Bool {
        try removeThread(of: ref.index, on: ref.page, own: [])
    }

    /// Löscht eine eigene Anmerkung. Stand sie schon in der Datei, gehen die Antworten darauf mit, wie bei
    /// `removeSourceAnnotation`; sonst blieben sie ohne Bezug stehen.
    public func removeAnnotation(_ id: PageAnnotation.ID) throws {
        guard let (page, index) = plan.annotation(withID: id) else { throw DocumentPlanError.unknownAnnotation(id) }
        guard let replaced = page.annotations[index].replacesSource else {
            return try change { try $0.removeAnnotation(id) }
        }
        try removeThread(of: replaced, on: page.id, own: [id])
    }

    @discardableResult
    private func removeThread(of index: Int, on page: PageRef.ID, own: Set<PageAnnotation.ID>) throws -> Bool {
        guard let ref = plan.page(withID: page) else { return false }
        let info = annotationInfo(page) ?? SourceAnnotations.PageInfo(entries: [], takenOver: [])
        let thread = Set(SourceAnnotations.thread(of: index, in: info))
        // Antworten, die selbst schon bearbeitet wurden, stehen als eigene im Plan.
        let edited = ref.annotations.filter { $0.replacesSource.map(thread.contains) ?? false }.map(\.id)
        let before = plan
        try change {
            try $0.removeAnnotations(own.union(edited), sourceIndices: thread.subtracting(info.replacedByOwn).sorted(),
                                     on: page)
        }
        return plan != before
    }

    /// Eine Anmerkung aus einer Quelldatei als eigene, zum Bearbeiten, oder der Grund, warum das nicht geht.
    /// Der Plan ändert sich erst mit `replaceSourceAnnotation`.
    public func editableSourceAnnotation(_ ref: SourceAnnotationRef) -> Result<PageAnnotation, NotEditable> {
        guard let info = annotationInfo(ref.page), info.entries.indices.contains(ref.index),
              !info.replacedByOwn.contains(ref.index),
              plan.page(withID: ref.page)?.removedSourceAnnotations.contains(ref.index) == false
        else { return .failure(.incomplete) }
        return info.entries[ref.index].conversion.map { $0.withNewID(replacing: ref.index) }
    }

    /// Ersetzt eine Anmerkung aus einer Quelldatei durch ihre bearbeitete Fassung aus `editableSourceAnnotation`, als
    /// ein Undo-Schritt. Autor, Erstellungsdatum und Antworten bleiben, das Änderungsdatum wird gesetzt.
    public func replaceSourceAnnotation(_ ref: SourceAnnotationRef, with edited: PageAnnotation,
                                        date: Date = Date()) throws {
        guard let info = annotationInfo(ref.page), info.entries.indices.contains(ref.index) else {
            throw DocumentPlanError.invalidAnnotation
        }
        var annotation = AnnotationPDF.fittingText(edited)
        annotation.replacesSource = ref.index
        annotation.modificationDate = AnnotationPDF.pdfDate(date)
        let indices = [ref.index] + SourceAnnotations.popups(of: ref.index, in: info.entries)
        try change { try $0.replaceSourceAnnotations(indices, with: annotation, on: ref.page) }
    }

    /// Ändert eine eigene Anmerkung. Stammt sie ursprünglich aus einem anderen Programm, wird ihr Änderungsdatum neu
    /// gesetzt.
    public func changeAnnotation(_ new: PageAnnotation, date: Date = Date()) throws {
        guard let (page, index) = plan.annotation(withID: new.id), page.annotations[index] != new else { return }
        var new = new
        if new.modificationDate != nil {
            new = AnnotationPDF.fittingText(new)
            new.modificationDate = AnnotationPDF.pdfDate(date)
        }
        try change { try $0.changeAnnotation(new) }
    }

    private func annotationInfo(_ page: PageRef.ID) -> SourceAnnotations.PageInfo? {
        guard let page = plan.page(withID: page), let source = plan.source(of: page) else { return nil }
        return SourceAnnotations.info(source: source, content: contents[page.source], pageIndex: page.index)
    }

    // MARK: Formulare

    /// Das Formular einer Quelle, `nil` ohne lesbare PDF.
    public func form(of source: SourceFile.ID) -> FormInfo? {
        plan.source(withID: source).flatMap { FormReader.info(source: $0, content: contents[source]) }
    }

    /// Der Hinweis für die Leiste über der Seite, zusammengefasst für alle Quellen im Dokument; `nil` ohne Formular.
    public var formNotice: String? {
        let forms = plan.sourcesInUse.compactMap { form(of: $0.id) }
        var usable = FormInfo()
        for form in forms where !form.fields.isEmpty {
            usable.fields += form.fields
            usable.hasScripts = usable.hasScripts || form.hasScripts
        }
        let parts = [usable.notice, forms.first(where: \.isXFAOnly)?.notice].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Alle ausfüllbaren Stellen einer Seite, in der Reihenfolge der Datei. Geschwärzte gibt es in der neuen Datei nicht.
    public func formFields(on page: PageRef.ID) -> [(ref: FormFieldRef, field: FormField, widget: FormField.Widget)] {
        guard let page = plan.page(withID: page), let form = form(of: page.source) else { return [] }
        return form.fields.flatMap { field in
            field.widgets.filter { $0.page == page.index && !page.isRedacted($0.rect) }.map {
                (FormFieldRef(page: page.id, index: $0.index), field, $0)
            }
        }.sorted { $0.ref.index < $1.ref.index }
    }

    public func formField(_ ref: FormFieldRef) -> (field: FormField, widget: FormField.Widget)? {
        formFields(on: ref.page).first { $0.ref == ref }.map { ($0.field, $0.widget) }
    }

    /// Der aktuelle Wert: der eingetragene, sonst der aus der Datei.
    public func value(of ref: FormFieldRef) -> FormValue? {
        guard let (field, _) = formField(ref), let page = plan.page(withID: ref.page) else { return nil }
        return plan.source(of: page)?.formValues[field.name] ?? field.value
    }

    /// Füllt ein Feld aus, als ein Undo-Schritt. Alle gleichnamigen Stellen derselben Datei bekommen den Wert.
    public func fill(_ ref: FormFieldRef, with value: FormValue) throws {
        guard let (field, _) = formField(ref), let page = plan.page(withID: ref.page) else {
            throw FormError.unknownField
        }
        guard field.accepts(value) else { throw FormError.invalidValue }
        // Wieder wie in der Datei: nichts eintragen.
        try change { try $0.setFormValue(value == field.value ? nil : value, field: field.name, of: page.source) }
    }

    /// Klick auf ein Kästchen oder Optionsfeld. Der Wert danach; `nil`, wenn der Klick nichts ändert.
    public func toggledValue(of ref: FormFieldRef) -> FormValue? {
        guard let (field, widget) = formField(ref), case let .state(state) = value(of: ref) else { return nil }
        guard state == widget.onState else { return .state(widget.onState) }
        if case .radio(canBeOff: false) = field.kind { return nil }
        return .state(nil)
    }

    /// Die nächste Stelle, in die man tippen kann (Tabulator), über Seiten hinweg und am Ende wieder von vorn. Ohne
    /// `ref` die erste auf oder nach Seite `page`.
    public func nextTextField(after ref: FormFieldRef?, backwards: Bool = false, page: Int = 0) -> FormFieldRef? {
        let all = plan.pages.enumerated().flatMap { position, page in
            formFields(on: page.id).filter { $0.field.acceptsText }.map { (position: position, ref: $0.ref) }
        }
        guard !all.isEmpty else { return nil }
        guard let ref, let current = all.firstIndex(where: { $0.ref == ref }) else {
            return backwards ? (all.last { $0.position <= page } ?? all[all.count - 1]).ref
                : (all.first { $0.position >= page } ?? all[0]).ref
        }
        return all[(current + (backwards ? all.count - 1 : 1)) % all.count].ref
    }

    // MARK: Unterschriften

    /// Eine Unterschrift für eine Stelle der Vorschau, noch nicht gesetzt. Aufrecht, wie die Seite angezeigt wird.
    public func signature(_ artwork: SignatureArtwork, at rect: CGRect, on page: PDFPage) -> PlacedSignature {
        PlacedSignature(rect: PageRect(rect), rotation: Rotation(degrees: page.rotation) ?? .none, artwork: artwork)
    }

    public func placeSignature(_ signature: PlacedSignature, on page: PageRef.ID) throws {
        try change { try $0.placeSignature(signature, on: page) }
    }

    public func removeSignature(_ id: PlacedSignature.ID) throws {
        try change { try $0.removeSignature(id) }
    }

    /// Ob Formularfelder oder Anmerkungen der Datei die Unterschrift merklich verdecken würden: Sie liegen in jeder PDF
    /// über dem Seiteninhalt, also auch über der gespeicherten Unterschrift. Die Vorschau zeigt das nicht.
    public func isCovered(_ signature: PlacedSignature, on page: PageRef.ID) -> Bool {
        guard let ref = plan.page(withID: page), case let .pdf(document, _) = contents[ref.source],
              let original = document.page(at: ref.index), let rendering = SignatureRendering(signature)
        else { return false }
        // Durchscheinend, unsichtbar oder nur auf dem Bildschirm.
        let harmless: Set = ["Highlight", "Underline", "StrikeOut", "Squiggly", "Link", "Popup", "Text"]
        let gone = Set(ref.removedSourceAnnotations).union(annotationInfo(page)?.replacedByOwn ?? [])
        let above = original.annotations.enumerated().filter { index, annotation in
            !gone.contains(index) && annotation.shouldDisplay && !harmless.contains(annotation.type ?? "")
                && annotation.bounds.intersects(signature.rect.cgRect)
        }.map(\.element)
        return rendering.covered(by: above) > 0.1
    }

    /// Ob die Datei, aus der eine Seite stammt, digital signiert ist.
    public func isDigitallySigned(_ page: PageRef.ID) -> Bool {
        plan.page(withID: page).flatMap { form(of: $0.source)?.isSigned } ?? false
    }

    public func undo() throws { try change { try $0.undo() } }
    public func redo() throws { try change { try $0.redo() } }

    /// Entfernt die Sitzungssicherung, z. B. wenn das Fenster ohne ungespeicherte Änderungen geschlossen wird.
    public func discardSession() {
        try? sessionStore?.remove(plan.id)
    }

    private func commit(plan newPlan: DocumentPlan, contents newContents: SourceContents) throws {
        let newPreview = try PlanAssembler.assemble(newPlan, contents: newContents)
        plan = newPlan
        contents = newContents
        preview = newPreview
        do {
            try sessionStore?.save(plan)
        } catch {
            Log.shared.error("session not saved", ["plan": .id(plan.id), "error": .error(error)])
        }
        onChange?()
    }
}
