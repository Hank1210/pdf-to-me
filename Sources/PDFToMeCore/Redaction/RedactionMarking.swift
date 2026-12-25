import CoreGraphics
import Foundation
import PDFKit

/// Ergebnis von „Alle Treffer schwärzen“, für die Meldung danach. Seiten ab 1.
public struct RedactAllResult: Equatable, Sendable {
    /// Neu geschwärzte Stellen; schon geschwärzte zählen nicht.
    public var added = 0
    /// Seiten ohne Text: Dort konnte nicht gesucht werden.
    public var pagesWithoutText: [Int] = []
    /// Gescannte Seiten mit Treffern: Dort sollte man die Flächen ansehen.
    public var scannedPages: [Int] = []
    /// Davon solche, auf denen im Bild weniger Treffer zu finden waren als in der Textebene.
    public var uncertainPages: [Int] = []
}

/// „Alle Treffer schwärzen“, vorbereitet. Treffer auf Scans müssen erst im Bild gesucht werden (`locate`).
public struct RedactAllDraft {
    let query: String
    let items: [(redaction: Redaction, page: PageRef.ID)]
    let scans: [ScanLocator.Job]
    /// Lage laut Textebene, falls das Bild nicht alle Treffer zeigt.
    let fallback: [PageRef.ID: [CGRect]]
    let pagesWithoutText: [PageRef.ID]

    public var scanCount: Int { scans.count }

    /// Sucht die Treffer auf gescannten Seiten im Bild; dauert je Seite etwa so lange wie die Texterkennung.
    public func locate(progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async throws -> [PageRef.ID: [CGRect]] {
        try await ScanLocator.locate(query, on: scans, progress: progress)
    }
}

extension WorkingDocument {
    /// Schwärzt eine Textauswahl, ein Undo-Schritt. `false`, wenn sie keine Fläche hat.
    @discardableResult
    public func redact(_ selection: PDFSelection) throws -> Bool {
        let items = redactions(for: selection)
        try change { try $0.addRedactions(items) }
        return !items.isEmpty
    }

    /// Schwärzt ein Rechteck auf einer Seite.
    public func redact(_ rect: CGRect, on page: PageRef.ID) throws {
        try change { try $0.addRedactions([(Redaction(areas: [PageRect(rect.standardized)]), page)]) }
    }

    public func removeRedaction(_ id: Redaction.ID) throws {
        try change { try $0.removeRedaction(id) }
    }

    /// Bereitet „Alle Treffer schwärzen“ für das ganze Dokument vor, auch für Treffer über `DocumentSearch.maximumMatches`
    /// hinaus. Ändert noch nichts.
    public func redactAllDraft(matching query: String) -> RedactAllDraft {
        let document = preview.document
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutText = preview.pageIDs.enumerated().filter { index, _ in
            (document.page(at: index)?.string ?? "").allSatisfy(\.isWhitespace)
        }.map(\.element)
        var items: [(redaction: Redaction, page: PageRef.ID)] = []
        var jobs: [PageRef.ID: ScanLocator.Job] = [:], fallback: [PageRef.ID: [CGRect]] = [:]
        for selection in DocumentSearch.selections(query, in: document) {
            for (page, rects) in Self.places(of: selection) {
                guard let id = preview.pageID(of: page), let ref = plan.page(withID: id) else { continue }
                if page.showsScan, let source = plan.source(of: ref), case let .pdf(_, data)? = contents[ref.source] {
                    jobs[id] = ScanLocator.Job(page: id, key: source.sha256, index: ref.index, data: data,
                                               password: source.password, expected: (jobs[id]?.expected ?? 0) + 1)
                    fallback[id, default: []] += rects.map { $0.insetBy(dx: -$0.height, dy: -$0.height * 0.2) }
                } else if !isRedacted(rects, on: ref) {
                    items.append((Self.redaction(rects, on: page), id))
                }
            }
        }
        return RedactAllDraft(query: query, items: items, scans: preview.pageIDs.compactMap { jobs[$0] },
                              fallback: fallback, pagesWithoutText: withoutText)
    }

    /// Schwärzt alle Treffer, als ein Undo-Schritt. `located` ist das Ergebnis von `RedactAllDraft.locate`.
    public func redactAll(_ draft: RedactAllDraft, located: [PageRef.ID: [CGRect]]) throws -> RedactAllResult {
        var result = RedactAllResult()
        // Während der Suche im Bild können Seiten gelöscht worden sein.
        var items = draft.items.filter { plan.page(withID: $0.page) != nil }
        for job in draft.scans {
            guard let ref = plan.page(withID: job.page), let position = plan.position(of: job.page) else { continue }
            var rects = located[job.page] ?? []
            result.scannedPages.append(position + 1)
            if rects.count < job.expected {
                result.uncertainPages.append(position + 1)
                rects += draft.fallback[job.page] ?? []
            }
            let added = rects.filter { !isRedacted([$0], on: ref) }.map { Redaction(areas: [PageRect($0)]) }
            items += added.map { ($0, job.page) }
            if added.count == rects.count, result.uncertainPages.last != position + 1 {
                locatedOnScans.append((RedactionReview.folded(draft.query), job.page, Set(added.map(\.id))))
            }
        }
        result.added = items.count
        result.pagesWithoutText = draft.pagesWithoutText.compactMap { plan.position(of: $0) }.map { $0 + 1 }.sorted()
        result.scannedPages.sort()
        result.uncertainPages.sort()
        try change { try $0.addRedactions(items) }
        if !items.isEmpty { redactedQueries.append((draft.query, Set(items.map(\.redaction.id)))) }
        return result
    }

    /// Sucht im Dokument; schon geschwärzte Treffer fehlen. Im Zweifel bleibt ein Treffer in der Liste.
    public func search(_ query: String) -> [PageMatches] {
        let document = preview.document
        let term = RedactionReview.folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        // Auf Scans stimmt die Lage der Textebene nicht; dort zählt, ob „Alle Treffer schwärzen“ alle im Bild gefunden hat
        // und diese Schwärzungen noch da sind.
        let done = Set(locatedOnScans.filter { entry in
            entry.query == term
                && entry.redactions.isSubset(of: Set(plan.page(withID: entry.page)?.redactions.map(\.id) ?? []))
        }.map(\.page))
        let open = DocumentSearch.selections(query, in: document).filter { selection in
            let scans = selection.pages.filter(\.showsScan)
            guard !scans.isEmpty else { return !isRedacted(selection) }
            return !selection.pages.allSatisfy { page in preview.pageID(of: page).map(done.contains) ?? false }
        }
        return DocumentSearch.results(open, in: document)
    }

    /// Ob eine Stelle schon ganz geschwärzt ist.
    func isRedacted(_ selection: PDFSelection) -> Bool {
        let places = Self.places(of: selection)
        return !places.isEmpty && places.allSatisfy { page, rects in
            preview.pageID(of: page).flatMap(plan.page(withID:)).map { isRedacted(rects, on: $0) } ?? false
        }
    }

    private func isRedacted(_ rects: [CGRect], on page: PageRef) -> Bool {
        rects.allSatisfy { rect in page.redactedAreas.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(rect) } }
    }

    private func redactions(for selection: PDFSelection) -> [(redaction: Redaction, page: PageRef.ID)] {
        Self.places(of: selection).compactMap { page, rects in
            preview.pageID(of: page).map { (Self.redaction(rects, on: page), $0) }
        }
    }

    /// Entlang der Zeile 1 pt Rand, damit kein Buchstabenrand übersteht.
    private static func redaction(_ rects: [CGRect], on page: PDFPage) -> Redaction {
        let turned = page.rotation % 180 != 0
        return Redaction(areas: rects.map { PageRect($0.insetBy(dx: turned ? 0 : -1, dy: turned ? -1 : 0)) })
    }

    /// Je Seite ein Rechteck je Zeile.
    private static func places(of selection: PDFSelection) -> [(PDFPage, [CGRect])] {
        let lines = selection.selectionsByLine()
        return selection.pages.compactMap { page in
            let rects = lines.filter { $0.pages.contains(page) }.map { $0.bounds(for: page) }
                .filter { $0.width > 0 && $0.height > 0 }
            return rects.isEmpty ? nil : (page, rects)
        }
    }
}

extension PDFPage {
    /// Ob die Seite ein großes Bild enthält, wie ein Scan; ihr Text ist dann vermutlich eine Textebene darüber.
    var showsScan: Bool {
        guard let dictionary = pageRef?.dictionary else { return false }
        var resources: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources) && Self.hasLargeImage(resources, depth: 0)
    }

    private static func hasLargeImage(_ resources: CGPDFDictionaryRef?, depth: Int) -> Bool {
        var objects: CGPDFDictionaryRef?
        guard let resources, depth < 4, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects
        else { return false }
        var found = false
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?, subtype: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype
            else { return true }
            if String(cString: subtype) == "Image" {
                var width: CGPDFInteger = 0, height: CGPDFInteger = 0
                CGPDFDictionaryGetInteger(dictionary, "Width", &width)
                CGPDFDictionaryGetInteger(dictionary, "Height", &height)
                found = width >= 600 && height >= 600
            } else {
                var inner: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(dictionary, "Resources", &inner)
                found = hasLargeImage(inner, depth: depth + 1)
            }
            return !found
        }, nil)
        return found
    }
}
