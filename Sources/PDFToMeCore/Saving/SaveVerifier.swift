import DocKit
import Foundation
import PDFKit

/// Ein Grund, warum eine geschriebene Datei die Prüfung nicht besteht. Seitenangaben ab 1.
public enum VerificationFailure: Error, Equatable, Sendable {
    case cannotOpen
    /// PDFKit kann die Datei öffnen, qpdf findet aber Fehler im Aufbau.
    case notReadableByQPDF
    case wrongPassword
    case pageCount(expected: Int, actual: Int)
    case textMismatch(page: Int)
    /// Die Seite sollte eine Textebene aus der Texterkennung haben, ihr Text fehlt aber.
    case recognizedTextMissing(page: Int)
    case linksMissing(page: Int, expected: Int, actual: Int)
    case formFieldsMissing(page: Int, expected: [String], actual: [String])
    case outlineMissing(expected: Int, actual: Int)
    /// Felder sind zwar sichtbar, stehen aber nicht im Formularverzeichnis und lassen sich nicht mehr ausfüllen.
    case formFieldsNotFillable(missing: [String])
    /// Eigene Anmerkungen fehlen auf der Seite oder ihr Text weicht ab.
    case annotationsMissing(page: Int, expected: Int, actual: Int)
    /// Auf der Seite steht noch eine von PDF to me geschriebene Anmerkung, die nicht mehr im Plan ist (z. B. die
    /// alte Fassung einer übernommenen und dann verschobenen oder gelöschten Anmerkung).
    case staleAnnotations(page: Int, count: Int)
    /// Gelöschte Anmerkungen aus der Quelle stehen noch auf der Seite.
    case removedAnnotationsPresent(page: Int, count: Int)

    /// Antworten auf eine bearbeitete Anmerkung zeigen nicht mehr auf sie.
    case repliesDetached(page: Int, count: Int)
    /// Eingaben in Formularfelder fehlen in der Datei oder weichen ab.
    case formValuesMissing(page: Int, count: Int)
    /// Unterschriften sind auf der Seite nicht oder an anderer Stelle zu sehen.
    case signaturesMissing(page: Int, count: Int)
    /// Eine geschwärzte Fläche ist nicht schwarz.
    case redactionNotBlack(page: Int)
    /// Auf einer geschwärzten Seite steht Text unter einer Fläche oder Text, der nicht auf dem Bild zu lesen ist.
    case redactedTextPresent(page: Int)
    /// Eine geschwärzte Seite besteht nicht nur aus ihrem Bild.
    case redactedPageNotCleared(page: Int)
    /// Die Datei enthält noch Inhalt geschwärzter Seiten.
    case redactedContentPresent(count: Int)
    /// Eine Datei mit Schwärzungen enthält Titel, Autor, Thema oder Stichwörter.
    case metadataPresent

    /// Fester Name für das Protokoll, ohne Daten (Formularfeldnamen könnten Inhalt sein).
    var logName: StaticString {
        switch self {
        case .cannotOpen: "cannotOpen"
        case .notReadableByQPDF: "notReadableByQPDF"
        case .wrongPassword: "wrongPassword"
        case .pageCount: "pageCount"
        case .textMismatch: "textMismatch"
        case .recognizedTextMissing: "recognizedTextMissing"
        case .linksMissing: "linksMissing"
        case .formFieldsMissing: "formFieldsMissing"
        case .outlineMissing: "outlineMissing"
        case .formFieldsNotFillable: "formFieldsNotFillable"
        case .annotationsMissing: "annotationsMissing"
        case .staleAnnotations: "staleAnnotations"
        case .removedAnnotationsPresent: "removedAnnotationsPresent"
        case .repliesDetached: "repliesDetached"
        case .formValuesMissing: "formValuesMissing"
        case .signaturesMissing: "signaturesMissing"
        case .redactionNotBlack: "redactionNotBlack"
        case .redactedTextPresent: "redactedTextPresent"
        case .redactedPageNotCleared: "redactedPageNotCleared"
        case .redactedContentPresent: "redactedContentPresent"
        case .metadataPresent: "metadataPresent"
        }
    }

    public var message: String {
        switch self {
        case .cannotOpen:
            loc("Die neue Datei lässt sich nicht öffnen.", "The new file cannot be opened.")
        case .notReadableByQPDF:
            loc("Die neue Datei ist fehlerhaft aufgebaut und lässt sich nicht in jedem PDF-Programm öffnen.",
                "The new file is malformed and cannot be opened by every PDF app.")
        case .wrongPassword:
            loc("Die neue Datei lässt sich mit dem gewählten Passwort nicht öffnen.",
                "The new file cannot be opened with the chosen password.")
        case let .pageCount(expected, actual):
            loc("Die neue Datei hat \(actual) statt \(expected) Seiten.",
                "The new file has \(actual) pages instead of \(expected).")
        case let .textMismatch(page):
            loc("Der Text auf Seite \(page) stimmt nicht mit dem Original überein.",
                "The text on page \(page) does not match the original.")
        case let .recognizedTextMissing(page):
            loc("Auf Seite \(page) fehlt der erkannte Text.", "The recognized text is missing on page \(page).")
        case let .linksMissing(page, expected, actual):
            loc("Auf Seite \(page) fehlen Links (\(actual) statt \(expected)).",
                "Links are missing on page \(page) (\(actual) instead of \(expected)).")
        case let .formFieldsMissing(page, _, _):
            loc("Auf Seite \(page) fehlen Formularfelder.", "Form fields are missing on page \(page).")
        case let .formFieldsNotFillable(missing):
            loc("Formularfelder lassen sich in der neuen Datei nicht mehr ausfüllen: "
                + "\(missing.joined(separator: ", ")).",
                "Form fields can no longer be filled in the new file: \(missing.joined(separator: ", ")).")
        case let .outlineMissing(expected, actual):
            loc("Im Inhaltsverzeichnis fehlen Einträge (\(actual) statt \(expected)).",
                "Entries are missing from the table of contents (\(actual) instead of \(expected)).")
        case let .annotationsMissing(page, expected, actual):
            loc("Auf Seite \(page) fehlen Anmerkungen (\(actual) statt \(expected) vollständig).",
                "Annotations are missing on page \(page) (\(actual) instead of \(expected) complete).")
        case let .staleAnnotations(page, count):
            loc("Auf Seite \(page) stehen \(count) Anmerkungen, die geändert oder gelöscht wurden, noch in alter Fassung.",
                "Page \(page) still has \(count) changed or deleted annotations in their old version.")
        case let .removedAnnotationsPresent(page, count):
            loc("Auf Seite \(page) stehen noch \(count) gelöschte Anmerkungen.",
                "Page \(page) still has \(count) deleted annotations.")
        case let .repliesDetached(page, count):
            loc("Auf Seite \(page) sind \(count) Antworten nicht mehr mit ihrem Kommentar verbunden.",
                "On page \(page), \(count) replies are no longer linked to their comment.")
        case let .formValuesMissing(page, count):
            loc("Auf Seite \(page) fehlen \(count) Eingaben in Formularfeldern.",
                "On page \(page), \(count) form field entries are missing.")
        case let .signaturesMissing(page, _):
            loc("Die Unterschrift auf Seite \(page) ist in der neuen Datei nicht richtig zu sehen.",
                "The signature on page \(page) does not appear correctly in the new file.")
        case let .redactionNotBlack(page):
            loc("Eine Schwärzung auf Seite \(page) ist in der neuen Datei nicht vollständig schwarz.",
                "A redaction on page \(page) is not completely black in the new file.")
        case let .redactedTextPresent(page):
            loc("Auf Seite \(page) ist in der neuen Datei noch Text unter einer Schwärzung enthalten.",
                "Page \(page) of the new file still contains text under a redaction.")
        case let .redactedPageNotCleared(page):
            loc("Der alte Inhalt von Seite \(page) wurde nicht vollständig entfernt.",
                "The old content of page \(page) was not removed completely.")
        case .redactedContentPresent:
            loc("Die neue Datei enthält noch Inhalt geschwärzter Seiten.",
                "The new file still contains content of redacted pages.")
        case .metadataPresent:
            loc("Die neue Datei enthält noch Angaben wie Titel oder Autor.",
                "The new file still contains details such as title or author.")
        }
    }
}

/// Ein Hinweis, der das Speichern nicht verhindert.
public enum SaveWarning: Equatable, Sendable {
    /// Die neue Datei ist deutlich größer als ihre Quellen zusammen.
    case unexpectedlyLarge(bytes: Int64, sourceBytes: Int64)
    /// Pflichtfelder eines ausgefüllten Formulars sind noch leer.
    case requiredFieldsEmpty(count: Int)

    public var message: String {
        switch self {
        case let .requiredFieldsEmpty(count):
            return count == 1
                ? loc("Ein Pflichtfeld im Formular ist noch leer.", "One required field in the form is still empty.")
                : loc("\(count) Pflichtfelder im Formular sind noch leer.",
                      "\(count) required fields in the form are still empty.")
        case let .unexpectedlyLarge(bytes, sourceBytes):
            let formatter = ByteCountFormatter()
            let size = formatter.string(fromByteCount: bytes)
            let sources = formatter.string(fromByteCount: sourceBytes)
            return loc("Die neue Datei ist mit \(size) deutlich größer als ihre Quellen (\(sources)).",
                       "At \(size), the new file is much larger than its sources (\(sources)).")
        }
    }
}

/// Prüft eine geschriebene Datei gegen das erwartete Dokument, bevor sie an ihrem Ziel landet.
///
/// Maßstab ist das von `PlanAssembler` im Speicher zusammengesetzte Dokument: Was dort steht, muss nach dem Schreiben
/// und erneuten Öffnen noch da sein. In M1b wird zusätzlich mit PDFium geöffnet.
public enum SaveVerifier {
    /// Ab welchem Verhältnis zur Größe der Quellen gewarnt wird, plus ein fester Spielraum für kleine Dateien.
    public static let sizeWarningFactor: Int64 = 2
    public static let sizeWarningSlack: Int64 = 1_000_000

    /// Prüft und gibt alle gefundenen Fehler zurück; leer heißt bestanden.
    public static func failures(
        of url: URL, expected: AssembledDocument, plan: DocumentPlan, contents: SourceContents, password: String?,
        textLayers: TextRecognitionCache? = nil
    ) -> [VerificationFailure] {
        // Schwärzungen anwenden, falls noch nicht geschehen: Was sie berühren, darf fehlen.
        let plan = (try? Redacting.applied(to: plan, contents: contents)) ?? plan
        guard let written = PDFDocument(url: url) else { return [.cannotOpen] }
        if written.isLocked {
            guard let password, written.unlock(withPassword: password) else { return [.wrongPassword] }
        }
        let reference = expected.document
        guard written.pageCount == reference.pageCount else {
            return [.pageCount(expected: reference.pageCount, actual: written.pageCount)]
        }
        // Zweite, unabhängige Leseprobe mit qpdf.
        switch QPDFCheck.run(url, password: password) {
        case let .failure(failure):
            return [failure]
        case let .success(check):
            guard check.pageCount == reference.pageCount else {
                return [.pageCount(expected: reference.pageCount, actual: check.pageCount)]
            }
            if check.warnings > 0 {
                Log.shared.warning("qpdf check warnings", ["plan": .id(plan.id), "warnings": .int(check.warnings)])
            }
        }

        var failures: [VerificationFailure] = []
        // Text: gegen eine frische, unabhängige Lesung der Original-Bytes, nicht gegen die Kopie aus der Vorschau.
        // Kopierte PDFKit-Seiten teilen Daten mit der angezeigten Quelle; ihre Textauslese ist kein sicherer Maßstab.
        let originals = freshSources(plan: plan, contents: contents)
        for index in textSamplePositions(plan) where !plan.pages[index].needsRecognition {
            let ref = plan.pages[index]
            guard let copy = written.page(at: index) else { continue }
            let expectedText: String?
            if let source = originals[ref.source] {
                expectedText = source.page(at: ref.index)?.string
            } else {
                expectedText = reference.page(at: index)?.string   // Bilder: keine Original-PDF, kein Text
            }
            if normalized(expectedText) != normalized(copy.string) {
                failures.append(.textMismatch(page: index + 1))
            }
        }
        // Erkannte Seiten: alle, nicht nur Stichproben. Jede erkannte Zeile muss im Text der Seite stehen; die
        // Reihenfolge kann PDFKit beim Auslesen anders wählen.
        for (index, ref) in plan.pages.enumerated() where ref.needsRecognition {
            guard let source = plan.source(of: ref) else { continue }
            let recognized = textLayers?[TextRecognitionCache.Key(source: source, page: ref)]
            let text = normalized(written.page(at: index)?.string)
            let lines = (recognized?.lines ?? []).map { normalized($0.text) }.filter { !$0.isEmpty }
            if recognized == nil || !lines.allSatisfy(text.contains) {
                failures.append(.recognizedTextMissing(page: index + 1))
            }
        }
        // Eigene Anmerkungen: jede mit ihrer Kennung (/NM) auf ihrer Seite, Text, Kommentar und Autor unverändert.
        for (index, ref) in plan.pages.enumerated() where !ref.annotations.isEmpty {
            let found = ownAnnotations(on: written.page(at: index))
            let complete = ref.annotations.filter { annotation in
                guard let written = found[annotation.id.uuidString] else { return false }
                return (written.contents ?? "") == (annotation.text ?? "")
                    && (annotation.author == nil || written.userName == annotation.author)
            }.count
            if complete < ref.annotations.count {
                failures.append(.annotationsMissing(page: index + 1, expected: ref.annotations.count, actual: complete))
            }
        }
        // Keine alte Fassung übernommener Anmerkungen: Jede Anmerkung, die beim erneuten Öffnen übernommen würde,
        // gehört zum Plan. In einem anderen Programm geänderte bleiben fremd und dürfen bleiben.
        for (index, ref) in plan.pages.enumerated() {
            guard let page = written.page(at: index) else { continue }
            let planned = Set(ref.annotations.map(\.id))
            let stale = SourceAnnotations.embedded(onFreshlyOpened: page).filter { !planned.contains($0.annotation.id) }
            if !stale.isEmpty {
                failures.append(.staleAnnotations(page: index + 1, count: stale.count))
            }
            guard let source = plan.source(of: ref), let cgPage = page.pageRef,
                  let info = SourceAnnotations.info(source: source, content: contents[ref.source], pageIndex: ref.index)
            else { continue }
            let entries = SourceAnnotations.entries(of: cgPage)
            // Gelöschte und ersetzte Anmerkungen der Quelle fehlen. Der Ersatz selbst kann genauso aussehen.
            if !ref.removedSourceAnnotations.isEmpty {
                let names = Set(planned.map(\.uuidString))
                let left = SourceAnnotations.leftovers(of: ref.removedSourceAnnotations, in: info,
                                                       written: entries.filter { !names.contains($0.name ?? "") })
                if left > 0 { failures.append(.removedAnnotationsPresent(page: index + 1, count: left)) }
            }
            let detached = detachedReplies(ref, info: info, written: entries)
            if detached > 0 { failures.append(.repliesDetached(page: index + 1, count: detached)) }
        }
        // Eingaben in Formularfelder: Jede Stelle eines ausgefüllten Felds hat in der Datei den eingetragenen Wert.
        for (index, ref) in plan.pages.enumerated() {
            guard let page = written.page(at: index)?.pageRef else { continue }
            let missing = missingFormValues(ref, plan: plan, contents: contents, written: page)
            if missing > 0 { failures.append(.formValuesMissing(page: index + 1, count: missing)) }
        }
        // Unterschriften: Der Seiteninhalt sieht an ihrer Stelle aus wie die Quelle mit der Unterschrift darüber.
        for (index, ref) in plan.pages.enumerated() where !ref.signatures.isEmpty {
            let missing = missingSignatures(ref, original: originals[ref.source], content: contents[ref.source],
                                            written: written.page(at: index)?.pageRef)
            if missing > 0 { failures.append(.signaturesMissing(page: index + 1, count: missing)) }
        }
        for index in 0..<reference.pageCount {
            guard let original = reference.page(at: index), let copy = written.page(at: index) else { continue }
            let expectedLinks = links(on: original), actualLinks = links(on: copy)
            if actualLinks < expectedLinks {
                failures.append(.linksMissing(page: index + 1, expected: expectedLinks, actual: actualLinks))
            }
            let expectedFields = fieldNames(on: original), actualFields = fieldNames(on: copy)
            // Gleichnamige Felder verschiedener Quellen benennt qpdf um; je Name muss die Anzahl stimmen.
            if !contains(actualFields, expectedFields) {
                failures.append(.formFieldsMissing(page: index + 1, expected: expectedFields, actual: actualFields))
            }
        }
        let expectedOutline = outlineCount(reference.outlineRoot), actualOutline = outlineCount(written.outlineRoot)
        if actualOutline < expectedOutline {
            failures.append(.outlineMissing(expected: expectedOutline, actual: actualOutline))
        }
        let missingFields = unregisteredFields(in: written, plan: plan, contents: contents, reference: reference,
                                               registered: FormFields.names(at: url, password: password))
        if !missingFields.isEmpty {
            failures.append(.formFieldsNotFillable(missing: missingFields.sorted()))
        }
        failures += RedactionCheck.failures(of: url, plan: plan, contents: contents, password: password,
                                            textLayers: textLayers)
        return failures
    }

    /// Die PDF-Quellen des Plans, neu aus ihren beim Öffnen gelesenen Bytes geöffnet (unabhängig von den
    /// PDFKit-Objekten, die die App anzeigt), bei Bedarf entsperrt.
    static func freshSources(plan: DocumentPlan, contents: SourceContents) -> [SourceFile.ID: PDFDocument] {
        var documents: [SourceFile.ID: PDFDocument] = [:]
        for source in plan.sourcesInUse {
            guard case let .pdf(_, data) = contents[source.id], let document = PDFDocument(data: data) else { continue }
            if document.isLocked {
                guard let password = source.password, document.unlock(withPassword: password) else { continue }
            }
            documents[source.id] = document
        }
        return documents
    }

    /// Felder, die in ihrer Quelle ausfüllbar waren, in der geschriebenen Datei aber nicht im Formularverzeichnis stehen.
    /// Widgets aus Quellen ohne Formularverzeichnis waren schon dort nicht ausfüllbar und zählen nicht.
    static func unregisteredFields(
        in written: PDFDocument, plan: DocumentPlan, contents: SourceContents, reference: PDFDocument,
        registered present: Set<String>
    ) -> Set<String> {
        var registered: [SourceFile.ID: Set<String>] = [:]
        for source in plan.sourcesInUse {
            guard case let .pdf(document, _) = contents[source.id], let cgDocument = document.documentRef else {
                continue
            }
            registered[source.id] = FormFields.names(in: cgDocument)
        }
        var missing = Set<String>()
        for (index, ref) in plan.pages.enumerated() {
            guard let fields = registered[ref.source], !fields.isEmpty, let page = reference.page(at: index) else {
                continue
            }
            // Verglichen wird mit dem Namen, den das Feld in der neuen Datei hat.
            let expected = Set(fieldNames(on: page).filter(fields.contains).map(baseName))
            let actual = written.page(at: index).map(fieldNames) ?? []
            missing.formUnion(actual.filter { expected.contains(baseName($0)) && !present.contains($0) })
        }
        return missing
    }

    /// Feldname ohne die Zusätze (`+1`), mit denen qpdf gleichnamige Felder verschiedener Quellen unterscheidet.
    private static func baseName(_ name: String) -> String {
        name.split(separator: ".", omittingEmptySubsequences: false)
            .map { $0.replacingOccurrences(of: #"\+\d+$"#, with: "", options: .regularExpression) }
            .joined(separator: ".")
    }

    /// Ob jeder erwartete Feldname mindestens so oft vorkommt wie erwartet.
    private static func contains(_ actual: [String], _ expected: [String]) -> Bool {
        let counts = Dictionary(actual.map { (baseName($0), 1) }, uniquingKeysWith: +)
        return Dictionary(expected.map { (baseName($0), 1) }, uniquingKeysWith: +)
            .allSatisfy { (counts[$0.key] ?? 0) >= $0.value }
    }

    /// Wie viele Stellen ausgefüllter Felder auf einer geschriebenen Seite nicht den eingetragenen Wert haben. Erkannt
    /// werden sie an ihrer Lage: Beim Zusammenführen kann qpdf gleichnamige Felder umbenennen.
    static func missingFormValues(_ page: PageRef, plan: DocumentPlan, contents: SourceContents,
                                  written: CGPDFPage) -> Int {
        guard let source = plan.source(of: page), !source.formValues.isEmpty else { return 0 }
        guard let form = FormReader.info(source: source, content: contents[source.id]) else {
            return source.formValues.count
        }
        let actual = FormReader.fields(on: written)
        var missing = 0
        for (name, value) in source.formValues {
            guard let field = form.field(named: name) else {
                missing += 1
                continue
            }
            for widget in field.widgets where widget.page == page.index && !page.isRedacted(widget.rect) {
                var expected = value
                if case let .state(state) = value { expected = .state(widget.onState == state ? state : nil) }
                let found = actual.contains { candidate in
                    guard let place = candidate.widgets.first else { return false }
                    return abs(place.rect.minX - widget.rect.minX) < 0.1 && abs(place.rect.minY - widget.rect.minY) < 0.1
                        && abs(place.rect.maxX - widget.rect.maxX) < 0.1 && abs(place.rect.maxY - widget.rect.maxY) < 0.1
                        && candidate.value == expected
                }
                if !found { missing += 1 }
            }
        }
        return missing
    }

    /// Wie weit der Inhalt an der Stelle einer Unterschrift abweichen darf (0…255); Spielraum für verkleinerte Bilder.
    static let signatureTolerance = 24.0

    /// Wie viele Unterschriften auf der geschriebenen Seite nicht so zu sehen sind wie erwartet.
    static func missingSignatures(_ page: PageRef, original: PDFDocument?, content: LoadedSource.Content?,
                                  written: CGPDFPage?) -> Int {
        var background = original?.page(at: page.index)?.pageRef
        if case let .image(image, orientation) = content, let data = try? ImagePage.pdfData(image, orientation: orientation),
           let provider = CGDataProvider(data: data as CFData) {
            background = CGPDFDocument(provider)?.page(at: 1)
        }
        // Unterschriften unter einer Schwärzung sind mit ihr schwarz.
        guard let written, let background else { return page.keptSignatures.count }
        return page.keptSignatures.filter { signature in
            guard let difference = SignatureRendering(signature)?.difference(written: written, original: background,
                                                                             signatures: page.signatures)
            else { return true }
            return difference > signatureTolerance
        }.count
    }

    /// Leere Pflichtfelder auf den Seiten des Plans, nur in Formularen, in die etwas eingetragen wurde.
    static func emptyRequiredFields(_ plan: DocumentPlan, contents: SourceContents) -> Int {
        plan.sourcesInUse.filter { !$0.formValues.isEmpty }.reduce(0) { total, source in
            let pages = plan.pages.filter { $0.source == source.id }
            let fields = FormReader.info(source: source, content: contents[source.id])?.fields ?? []
            return total + fields.filter { field in
                field.isRequired && field.widgets.contains { widget in
                    pages.contains { $0.index == widget.page && !$0.isRedacted(widget.rect) }
                }
                    && (source.formValues[field.name] ?? field.value).isEmpty
            }.count
        }
    }

    /// Hinweise, die das Speichern nicht verhindern.
    public static func warnings(
        of url: URL, plan: DocumentPlan, contents: SourceContents = [:], slack: Int64 = sizeWarningSlack
    ) -> [SaveWarning] {
        let empty = emptyRequiredFields(plan, contents: contents)
        return (empty > 0 ? [.requiredFieldsEmpty(count: empty)] : []) + sizeWarnings(of: url, plan: plan, slack: slack)
    }

    private static func sizeWarnings(of url: URL, plan: DocumentPlan, slack: Int64) -> [SaveWarning] {
        guard let bytes = fileSize(url) else { return [] }
        let usedSources = Set(plan.pages.map(\.source))
        let sourceBytes = plan.sources.filter { usedSources.contains($0.id) }
            .compactMap { SourceLoader.resolve($0).flatMap(fileSize) }
            .reduce(0, +)
        guard sourceBytes > 0, bytes > sourceBytes * sizeWarningFactor + slack else { return [] }
        return [.unexpectedlyLarge(bytes: bytes, sourceBytes: sourceBytes)]
    }

    // MARK: Hilfen

    /// Stichproben je Quelle: erste, mittlere und letzte Position, an der Seiten der Quelle stehen.
    static func textSamplePositions(_ plan: DocumentPlan) -> [Int] {
        var positionsBySource: [SourceFile.ID: [Int]] = [:]
        for (position, page) in plan.pages.enumerated() {
            positionsBySource[page.source, default: []].append(position)
        }
        let samples = positionsBySource.values.flatMap { positions in
            [positions.first, positions[positions.count / 2], positions.last].compactMap { $0 }
        }
        return Set(samples).sorted()
    }

    /// Text ohne Leerraum: Zeilenumbrüche und Abstände können sich beim Schreiben ändern, die Zeichen nicht.
    private static func normalized(_ text: String?) -> String {
        (text ?? "").unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
            .map(String.init).joined()
    }

    /// Wie viele Antworten auf ersetzte Anmerkungen der Quelle in der geschriebenen Seite nicht auf den Ersatz zeigen.
    static func detachedReplies(_ page: PageRef, info: SourceAnnotations.PageInfo,
                                written: [SourceAnnotations.Entry]) -> Int {
        let own = page.annotations.filter { $0.replacesSource != nil }
        let gone = info.replacedByOwn.union(page.removedSourceAnnotations).subtracting(own.compactMap(\.replacesSource))
        return own.reduce(0) { total, annotation in
            let expected = info.entries.indices.filter {
                info.entries[$0].inReplyTo == annotation.replacesSource && !gone.contains($0)
            }.count
            guard expected > 0 else { return total }
            let position = written.firstIndex { $0.name == annotation.id.uuidString }
            let actual = written.filter { $0.inReplyTo != nil && $0.inReplyTo == position }.count
            return total + max(0, expected - actual)
        }
    }

    /// Anmerkungen einer Seite nach ihrer Kennung `/NM`.
    static func ownAnnotations(on page: PDFPage?) -> [String: PDFAnnotation] {
        var result: [String: PDFAnnotation] = [:]
        for annotation in page?.annotations ?? [] {
            if let name = annotation.annotationKeyValues[PDFAnnotationKey(rawValue: "/NM")] as? String {
                result[name] = annotation
            }
        }
        return result
    }

    private static func links(on page: PDFPage) -> Int {
        page.annotations.filter { $0.type == "Link" }.count
    }

    private static func fieldNames(on page: PDFPage) -> [String] {
        page.annotations.filter { $0.type == "Widget" }.compactMap(\.fieldName).sorted()
    }

    private static func outlineCount(_ item: PDFOutline?) -> Int {
        guard let item else { return 0 }
        return (0..<item.numberOfChildren).reduce(0) { $0 + 1 + outlineCount(item.child(at: $1)) }
    }

    private static func fileSize(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    }
}
