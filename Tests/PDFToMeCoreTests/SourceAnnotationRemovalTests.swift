import PDFKit
import XCTest
@testable import PDFToMeCore

/// Anmerkungen aus Quelldateien löschen (Schritt 3d): samt Popup und Antworten, mit Undo, in Vorschau, Datei und
/// Prüfung. Links lassen sich nicht löschen.
final class SourceAnnotationRemovalTests: XCTestCase {
    private var corpus: TestCorpus!

    override func setUpWithError() throws {
        corpus = try TestCorpus()
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    /// Positionen in `/Annots` der Testdatei.
    private enum Position {
        static let note = 0, notePopup = 1, reply = 2, replyPopup = 3, highlight = 4, link = 5, textBox = 6
    }

    /// Eine Seite mit Kommentaren wie aus einem anderen Programm: Notiz mit Popup und einer Antwort darauf (auch mit
    /// Popup), Markierung, externer Link und Textbox.
    private func commentedPDF(named name: String = "Commented") throws -> URL {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R "
                + "/Resources << /Font << /F1 12 0 R >> >> /Annots [5 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R] >>",
            "<< /Length 44 >>\nstream\nBT /F1 18 Tf 72 742 Td (Commented page) Tj ET\nendstream",
            "<< /Type /Annot /Subtype /Text /Rect [400 780 420 800] /Contents (Bitte pruefen) /T (Reviewer) "
                + "/Popup 6 0 R /C [1 1 0] >>",
            "<< /Type /Annot /Subtype /Popup /Rect [420 700 580 780] /Parent 5 0 R /Open false >>",
            "<< /Type /Annot /Subtype /Text /Rect [400 780 420 800] /Contents (Erledigt) /T (Autor) "
                + "/IRT 5 0 R /Popup 8 0 R >>",
            "<< /Type /Annot /Subtype /Popup /Rect [420 620 580 700] /Parent 7 0 R /Open false >>",
            "<< /Type /Annot /Subtype /Highlight /Rect [72 738 240 762] /C [1 1 0] "
                + "/QuadPoints [72 762 240 762 72 738 240 738] >>",
            "<< /Type /Annot /Subtype /Link /Rect [72 600 200 620] /A << /S /URI /URI (https://example.org) >> >>",
            "<< /Type /Annot /Subtype /FreeText /Rect [72 500 272 540] /Contents (Randnotiz) "
                + "/DA (/Helv 12 Tf 0 g) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        ]
        let url = corpus.url("\(name).pdf")
        try Data(TestCorpus.pdfFile(objects: objects).utf8).write(to: url)
        return url
    }

    private func open(_ url: URL) throws -> WorkingDocument {
        try WorkingDocument(opening: url, sessionStore: nil)
    }

    private func info(_ document: WorkingDocument, page: Int = 0) throws -> SourceAnnotations.PageInfo {
        let ref = document.plan.pages[page]
        let source = try XCTUnwrap(document.plan.source(of: ref))
        return try XCTUnwrap(SourceAnnotations.info(source: source, content: document.contents[ref.source],
                                                    pageIndex: ref.index))
    }

    private func save(_ document: WorkingDocument) throws -> PDFDocument {
        let folder = corpus.url("Saved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = try SavePipeline(writer: QPDFKitWriter())
            .save(document.plan, contents: document.contents, in: folder, baseName: "Out", options: WriteOptions())
            .url
        return try XCTUnwrap(PDFDocument(url: url))
    }

    private func types(_ page: PDFPage?) -> [String] {
        (page?.annotations ?? []).compactMap(\.type)
    }

    // MARK: Tests

    func testRemovalIncludesPopupAndReplies() throws {
        let info = try info(open(commentedPDF()))
        XCTAssertEqual(info.entries[Position.note].popup, Position.notePopup)
        XCTAssertEqual(info.entries[Position.reply].inReplyTo, Position.note)
        let thread = [Position.note, Position.notePopup, Position.reply, Position.replyPopup]
        XCTAssertEqual(SourceAnnotations.removal(of: Position.note, in: info), thread)
        // Ein Popup steht für seine Notiz.
        XCTAssertEqual(SourceAnnotations.removal(of: Position.notePopup, in: info), thread)
        // Nur die Antwort.
        XCTAssertEqual(SourceAnnotations.removal(of: Position.reply, in: info), [Position.reply, Position.replyPopup])
        XCTAssertEqual(SourceAnnotations.removal(of: Position.highlight, in: info), [Position.highlight])
        XCTAssertEqual(SourceAnnotations.removal(of: Position.link, in: info), [])
        XCTAssertEqual(SourceAnnotations.removal(of: 99, in: info), [])
    }

    /// Die Vorschau kennt zu jeder angezeigten fremden Anmerkung ihre Stelle in der Quelle, außer bei Links.
    func testPreviewMapsSourceAnnotations() throws {
        let document = try open(commentedPDF())
        let preview = document.preview
        let page = try XCTUnwrap(preview.document.page(at: 0))
        let highlight = try XCTUnwrap(page.annotations.first { $0.type == "Highlight" })
        let ref = SourceAnnotationRef(page: document.plan.pages[0].id, index: Position.highlight)
        XCTAssertEqual(preview.sourceAnnotation(for: highlight), ref)
        XCTAssertTrue(preview.shownAnnotation(ref) === highlight)
        let link = try XCTUnwrap(page.annotations.first { $0.type == "Link" })
        XCTAssertNil(preview.sourceAnnotation(for: link))
    }

    func testRemoveUndoRedoAndSession() throws {
        let document = try open(commentedPDF())
        let page = document.plan.pages[0].id
        XCTAssertTrue(try document.removeSourceAnnotation(SourceAnnotationRef(page: page, index: Position.note)))
        XCTAssertEqual(document.plan.pages[0].removedSourceAnnotations, [0, 1, 2, 3])
        XCTAssertEqual(document.plan.undoStack.count, 1)
        XCTAssertFalse(types(document.preview.document.page(at: 0)).contains("Text"))
        XCTAssertNil(document.preview.shownAnnotation(SourceAnnotationRef(page: page, index: Position.note)))

        // Ein Link lässt sich nicht löschen.
        XCTAssertFalse(try document.removeSourceAnnotation(SourceAnnotationRef(page: page, index: Position.link)))
        XCTAssertEqual(document.plan.undoStack.count, 1)

        let decoded = try JSONDecoder().decode(DocumentPlan.self, from: JSONEncoder().encode(document.plan))
        XCTAssertEqual(decoded, document.plan)

        try document.undo()
        XCTAssertTrue(document.plan.pages[0].removedSourceAnnotations.isEmpty)
        XCTAssertEqual(types(document.preview.document.page(at: 0)).filter { $0 == "Text" }.count, 2)
        try document.redo()
        XCTAssertEqual(document.plan.pages[0].removedSourceAnnotations, [0, 1, 2, 3])
    }

    func testSavedFileLacksDeletedAnnotations() throws {
        let document = try open(commentedPDF())
        let page = document.plan.pages[0].id
        try document.removeSourceAnnotation(SourceAnnotationRef(page: page, index: Position.reply))
        try document.removeSourceAnnotation(SourceAnnotationRef(page: page, index: Position.highlight))
        let written = try save(document)
        let cgPage = try XCTUnwrap(written.page(at: 0)?.pageRef)
        let entries = SourceAnnotations.entries(of: cgPage)
        XCTAssertEqual(entries.map(\.subtype), ["Text", "Popup", "Link", "FreeText"])
        XCTAssertEqual(entries[0].contents, "Bitte pruefen")
        XCTAssertEqual(entries[0].popup, 1)

        // Neu geöffnet (Objekt-Streams, ohne Objekt-Identität in CoreGraphics): Notiz und Popup gehören zusammen.
        let url = try XCTUnwrap(written.documentURL)
        let reopened = try open(url)
        XCTAssertEqual(SourceAnnotations.removal(of: 1, in: try info(reopened)), [0, 1])
    }

    /// Antwort und Popups zeigen auf die Anmerkungen der Seite, nicht auf verwaiste Kopien: Jede steht genau so oft in
    /// der Datei, wie sie auf Seiten vorkommt.
    func testRelationsPointToTheAnnotationsOnThePage() throws {
        let document = try open(commentedPDF())
        XCTAssertEqual(try occurrences(of: "Bitte pruefen", in: document), 1)
        try document.change { plan in
            try plan.insert([PageRef(source: plan.sources[0].id, index: 0)], at: 1)
        }
        XCTAssertEqual(try occurrences(of: "Bitte pruefen", in: document), 2)
    }

    /// Wie oft ein Text in den Objekten der geschriebenen Datei steht (ohne Objekt-Streams, unkomprimiert lesbar).
    private func occurrences(of text: String, in document: WorkingDocument) throws -> Int {
        let url = corpus.url("Raw-\(UUID().uuidString).pdf")
        try QPDFKitWriter().compose(document.plan, contents: document.contents, to: url,
                                    options: WriteOptions(compact: false))
        return String(decoding: try Data(contentsOf: url), as: UTF8.self).components(separatedBy: text).count - 1
    }

    /// Gelöscht gehört zur Seite: Eine zweite Seite aus derselben Quellseite zeigt die Anmerkung weiter.
    func testDuplicatePageKeepsItsAnnotations() throws {
        let document = try open(commentedPDF())
        try document.change { plan in
            try plan.insert([PageRef(source: plan.sources[0].id, index: 0)], at: 1)
        }
        try document.removeSourceAnnotation(SourceAnnotationRef(page: document.plan.pages[0].id,
                                                                index: Position.highlight))
        let written = try save(document)
        XCTAssertFalse(types(written.page(at: 0)).contains("Highlight"))
        XCTAssertTrue(types(written.page(at: 1)).contains("Highlight"))
    }

    func testVerifierReportsDeletedAnnotationsStillPresent() throws {
        let document = try open(commentedPDF())
        let url = corpus.url("Unchanged.pdf")
        try QPDFKitWriter().compose(document.plan, contents: document.contents, to: url, options: WriteOptions())
        try document.removeSourceAnnotation(SourceAnnotationRef(page: document.plan.pages[0].id, index: Position.note))
        let failures = SaveVerifier.failures(of: url, expected: document.preview, plan: document.plan,
                                             contents: document.contents, password: nil)
        XCTAssertEqual(failures, [.removedAnnotationsPresent(page: 1, count: 4)])
    }

    /// So speichert Vorschau Kommentare zu Markierungen: Die Markierung trägt den Text, das Popup verweist nur mit
    /// `/Parent` auf sie. PDFKit lässt solche Popups beim Kopieren weg.
    private func previewStylePDF() throws -> URL {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Annots [4 0 R 5 0 R 6 0 R 7 0 R] >>",
            "<< /Type /Annot /Subtype /Link /Rect [72 600 200 620] /A << /S /URI /URI (https://example.org) >> >>",
            "<< /Type /Annot /Subtype /Highlight /Rect [72 738 240 762] /C [1 1 0] "
                + "/QuadPoints [72 762 240 762 72 738 240 738] >>",
            "<< /Type /Annot /Subtype /Highlight /Rect [72 638 240 662] /C [1 1 0] /Contents (Kommentar) "
                + "/QuadPoints [72 662 240 662 72 638 240 638] >>",
            "<< /Type /Annot /Subtype /Popup /Rect [300 600 480 700] /Parent 6 0 R /Open false >>",
        ]
        let url = corpus.url("PreviewStyle.pdf")
        try Data(TestCorpus.pdfFile(objects: objects).utf8).write(to: url)
        return url
    }

    func testCommentOnHighlightCanBeSelectedReadAndDeleted() throws {
        let document = try open(previewStylePDF())
        let source = try XCTUnwrap(document.contents[document.plan.sources[0].id])
        guard case let .pdf(sourceDocument, _) = source else { return XCTFail() }
        // Auswählbar, und die Vorschau zeigt den Kommentar wieder in einem Popup.
        let page = try XCTUnwrap(document.preview.document.page(at: 0))
        let ref = SourceAnnotationRef(page: document.plan.pages[0].id, index: 2)
        let highlight = try XCTUnwrap(document.preview.shownAnnotation(ref))
        XCTAssertEqual(highlight.contents, "Kommentar")
        XCTAssertEqual(highlight.popup?.contents, "Kommentar")
        XCTAssertTrue(page.annotations.contains { $0 === highlight.popup })
        XCTAssertEqual(page.annotations.filter { $0.type == "Popup" }.count, 1)
        // Auch wenn PDFKit das Popup beim nächsten Zusammensetzen anders kopiert.
        let again = try PlanAssembler.assemble(document.plan, contents: document.contents)
        XCTAssertEqual(again.shownAnnotation(ref)?.popup?.contents, "Kommentar")
        XCTAssertEqual(again.document.page(at: 0)?.annotations.filter { $0.type == "Popup" }.count, 1)
        // Die geladene Quelle bleibt unverändert.
        XCTAssertEqual(types(sourceDocument.page(at: 0)), ["Link", "Highlight", "Highlight", "Popup"])
        XCTAssertNil(sourceDocument.page(at: 0)?.annotations[2].popup)

        // Löschen nimmt das Popup mit.
        XCTAssertTrue(try document.removeSourceAnnotation(ref))
        XCTAssertEqual(document.plan.pages[0].removedSourceAnnotations, [2, 3])
        XCTAssertEqual(types(document.preview.document.page(at: 0)), ["Link", "Highlight"])
        let written = try save(document)
        XCTAssertEqual(types(written.page(at: 0)), ["Link", "Highlight"])
    }

    /// Eine beschädigte Sitzung mit unsinnigen Positionen wird abgelehnt.
    func testInvalidPositionsAreRejected() throws {
        let document = try open(commentedPDF())
        var plan = document.plan
        XCTAssertThrowsError(try plan.removeSourceAnnotations([-1], on: plan.pages[0].id))
        var page = plan.pages[0]
        page.removedSourceAnnotations = [3, 1]
        XCTAssertThrowsError(try DocumentPlan(sources: plan.sources, pages: [page]))
    }
}
