import DocKit
import Foundation
import PDFKit

/// Sucht vor dem Speichern, ob geschwärzter Text noch an anderer Stelle steht. Schwärzt dort nichts; die App fragt nach.
/// Die Begriffe sind Dokumentinhalt: nur anzeigen, nie protokollieren.
public struct RedactionReview: Equatable {
    public struct Finding: Hashable {
        public let term: String
        public let place: Place
    }

    /// Seiten ab 1.
    public enum Place: Hashable {
        case text(page: Int), annotation(page: Int), formField(page: Int), link(page: Int), outline, fileName

        public var label: String {
            switch self {
            case let .text(page): loc("Seite \(page), Text", "Page \(page), text")
            case let .annotation(page): loc("Seite \(page), Anmerkung", "Page \(page), annotation")
            case let .formField(page): loc("Seite \(page), Formularfeld", "Page \(page), form field")
            case let .link(page): loc("Seite \(page), Adresse eines Links", "Page \(page), address of a link")
            case .outline: loc("Inhaltsverzeichnis", "Table of contents")
            case .fileName: loc("Dateiname", "File name")
            }
        }
    }

    public private(set) var findings: [Finding] = []
    /// Seiten mit Flächen, unter denen der Text nicht (Bild) oder nicht sicher (Scan mit Textebene) bekannt ist.
    public private(set) var uncheckedPages: [Int] = []

    public var isEmpty: Bool { findings.isEmpty && uncheckedPages.isEmpty }

    /// Prüft die Seiten `pages` des Dokuments; nur sie landen in der neuen Datei.
    public init(_ document: WorkingDocument, pages: [PageRef.ID]) {
        let shown = document.preview.document, plan = document.plan
        let positions = pages.compactMap { plan.position(of: $0) }.sorted()
        var terms: [String] = [], known = Set<String>()
        let present = Set(positions.flatMap { plan.pages[$0].redactions.map(\.id) })
        for (query, redactions) in document.redactedQueries where !redactions.isDisjoint(with: present) {
            if known.insert(Self.folded(query)).inserted { terms.append(query) }
        }
        /// Schwärzungen, deren Text über die Suche bekannt ist.
        let searched = Set(document.redactedQueries.flatMap(\.redactions))
        for position in positions where !plan.pages[position].redactions.isEmpty {
            guard let page = shown.page(at: position) else { continue }
            // Die Textebene eines Scans liegt nicht genau genug.
            let characters = page.showsScan ? [] : Self.characters(of: page)
            // Ein Feld kann an anderer Stelle noch einmal mit demselben Wert stehen.
            let ref = plan.pages[position]
            let fields = (document.form(of: ref.source)?.fields ?? []).flatMap { field in
                field.widgets.filter { $0.page == ref.index }.map { (rect: $0.rect, field: field) }
            }
            for redaction in ref.redactions where !searched.contains(redaction.id) {
                let areas = redaction.areas.map(\.cgRect)
                let lines = areas.map { area in Self.text(characters) { area.contains($0) } }
                let values = fields.filter { entry in areas.contains { $0.intersects(entry.rect) } }.map { _, field in
                    (plan.source(of: ref)?.formValues[field.name] ?? field.value).searchableText
                }
                for value in values where value.count >= 3 && known.insert(Self.folded(value)).inserted { terms.append(value) }
                if values.isEmpty, lines.allSatisfy(\.isEmpty) {
                    if uncheckedPages.last != position + 1 { uncheckedPages.append(position + 1) }
                }
                for term in Self.terms(lines) where known.insert(Self.folded(term)).inserted { terms.append(term) }
            }
        }
        guard !terms.isEmpty else { return }

        var texts: [(Place, String)] = []
        for position in positions {
            let ref = plan.pages[position], number = position + 1
            guard let page = shown.page(at: position) else { continue }
            let recognized = plan.source(of: ref).flatMap {
                document.recognitionCache[TextRecognitionCache.Key(source: $0, page: ref)]
            }
            if ref.redactions.isEmpty {
                texts.append((.text(page: number), page.string ?? ""))
            } else if recognized == nil {
                // Sonst zählt, was auf dem geschwärzten Bild zu lesen ist: Genau das steht in der neuen Datei.
                let areas = ref.redactedAreas
                texts.append((.text(page: number), Self.text(Self.characters(of: page)) { point in
                    !areas.contains { $0.contains(point) }
                }))
            }
            if let recognized {
                texts.append((.text(page: number), recognized.lines.map(\.text).joined(separator: " ")))
            }
            // Die Vorschau enthält nur, was auch gespeichert wird; Berührtes fehlt dort schon.
            // Eigene Anmerkungen und Feldwerte folgen unten aus dem Plan: PDFKit trägt in neue Anmerkungen von sich aus den
            // Namen des macOS-Benutzers ein, der nie gespeichert wird.
            for annotation in page.annotations where !Self.isDrawnByApp(annotation) {
                if let url = (annotation.action as? PDFActionURL)?.url ?? annotation.url {
                    texts.append((.link(page: number), url.absoluteString.removingPercentEncoding ?? url.absoluteString))
                }
                if annotation.type == "Widget" {
                    // Auch gesperrte Felder, die `formFields` nicht nennt.
                    texts.append((.formField(page: number), annotation.widgetStringValue ?? ""))
                } else {
                    texts.append((.annotation(page: number), [annotation.contents, annotation.userName].compactMap { $0 }
                            .joined(separator: " ")))
                }
            }
            for annotation in ref.annotations where !ref.isRedacted(annotation.bounds) {
                texts.append((.annotation(page: number), [annotation.text, annotation.author].compactMap { $0 }
                        .joined(separator: " ")))
            }
            for entry in document.formFields(on: ref.id) {
                guard let value = document.value(of: entry.ref) else { continue }
                texts.append((.formField(page: number), value.searchableText))
            }
        }
        func titles(_ entries: [OutlineEntry]) -> [String] { entries.flatMap { [$0.title] + titles($0.children ?? []) } }
        texts += titles(OutlineEntry.entries(of: shown)).map { (.outline, $0) }
        texts.append((.fileName, document.stem))

        var seen = Set<Finding>()
        let folded = texts.map { (place: $0.0, text: $0.1, folded: Self.folded($0.1)) }
        for term in terms {
            let needle = Self.folded(term)
            // Längere Begriffe auch getrennt, umbrochen oder als „Nachname, Vorname“.
            let matcher = needle.count >= 5 ? TextMatcher(term) : nil
            for entry in folded where Self.contains(entry.folded, needle) || matcher?.isFound(in: entry.text) == true {
                let finding = Finding(term: term, place: entry.place)
                if seen.insert(finding).inserted { findings.append(finding) }
            }
        }
    }

    private static func isDrawnByApp(_ annotation: PDFAnnotation) -> Bool {
        annotation is PreviewRedaction || annotation is PreviewAnnotation || annotation is PreviewSignature
            || annotation is FilledField || annotation is FieldHighlight || annotation is SelectionFrame
    }

    // MARK: Text und Begriffe

    /// Zeichen einer Seite mit ihrer Mitte; Leerraum ohne Lage.
    private static func characters(of page: PDFPage) -> [(text: String, center: CGPoint?)] {
        let string = (page.string ?? "") as NSString
        var result: [(String, CGPoint?)] = []
        var index = 0
        while index < string.length {
            let range = string.rangeOfComposedCharacterSequence(at: index)
            let text = string.substring(with: range)
            result.append((text, text.allSatisfy(\.isWhitespace) ? nil : page.center(of: range)))
            index = range.location + range.length
        }
        return result
    }

    /// Der Text der Zeichen, deren Mitte `isIncluded` erfüllt; Lücken werden zu einem Leerzeichen.
    private static func text(_ characters: [(text: String, center: CGPoint?)], _ isIncluded: (CGPoint) -> Bool) -> String {
        var result = ""
        for (text, center) in characters {
            if let center, isIncluded(center) {
                result += text
            } else if !result.isEmpty, result.last != " " {
                result += " "
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Wonach gesucht wird: der ganze geschwärzte Text und, bei wenigen Wörtern, auch die auffälligen einzeln („Erika
    /// Mustermann“ → „Mustermann“). Bei langen Stellen nicht, sonst träfe fast jede Seite.
    static func terms(_ lines: [String]) -> [String] {
        let whole = lines.filter { !$0.isEmpty }.joined(separator: " ")
        var result = [whole] + (lines.count > 1 ? lines.filter { $0.count >= 10 } : [])
        let words = whole.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
        if words.count <= 4 {
            result += words.filter { $0.count >= 4 && ($0.first?.isUppercase == true || $0.contains(where: \.isNumber)) }
        }
        var seen = Set<String>()
        return result.map { $0.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }
            .filter { $0.count >= 3 && seen.insert(folded($0)).inserted }
    }

    static func folded(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Kurze Begriffe nur als ganzes Wort („Ann“ nicht in „Annahme“).
    private static func contains(_ text: String, _ term: String) -> Bool {
        guard term.count < 5 else { return text.contains(term) }
        var start = text.startIndex
        while let range = text.range(of: term, range: start..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? " " : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? " " : text[range.upperBound]
            if !before.isLetter, !before.isNumber, !after.isLetter, !after.isNumber { return true }
            start = range.upperBound
        }
        return false
    }
}

extension FormValue {
    /// Der sichtbare Inhalt; Kästchen haben keinen.
    var searchableText: String {
        switch self {
        case let .text(text): text
        case .state: ""
        case let .choice(values): values.joined(separator: " ")
        }
    }
}
