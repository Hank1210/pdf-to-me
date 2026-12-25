import DocKit
import PDFKit
import XCTest
@testable import PDFToMeCore

/// Schwärzungen aus Auswahl und Suche, die Suche nach Stellen, die übrig bleiben, und die Dateinamen.
final class RedactionMarkingTests: XCTestCase {
    private var corpus: TestCorpus!

    override func setUpWithError() throws { corpus = try TestCorpus() }

    override func tearDown() {
        Localization.current = .de
        corpus.remove()
        super.tearDown()
    }

    private func open(_ url: URL) throws -> WorkingDocument { try WorkingDocument(opening: url, sessionStore: nil) }

    /// Eine Seite je Eintrag, mit je einer Textzeile pro Element, Titel und Formular bei Bedarf über `extra`.
    private func textPDF(_ name: String, _ pages: [[String]]) throws -> URL {
        let url = corpus.url("\(name).pdf")
        var objects = ["<< /Type /Catalog /Pages 2 0 R >>", "",
                       "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
        var kids: [String] = []
        for lines in pages {
            let content = lines.enumerated().map { "BT /F1 18 Tf 72 \(742 - $0 * 40) Td (\($1)) Tj ET" }.joined(separator: "\n")
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents \(objects.count + 2) 0 R "
                + "/Resources << /Font << /F1 3 0 R >> >> >>")
            kids.append("\(objects.count) 0 R")
            objects.append("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        objects[1] = "<< /Type /Pages /Kids [\(kids.joined(separator: " "))] /Count \(kids.count) >>"
        try Data(TestCorpus.pdfFile(objects: objects).utf8).write(to: url)
        return url
    }

    private func find(_ text: String, in document: WorkingDocument) throws -> PDFSelection {
        try XCTUnwrap(document.preview.document.findString(text, withOptions: []).first)
    }

    @discardableResult
    private func redactAll(_ query: String, in document: WorkingDocument) async throws -> RedactAllResult {
        let draft = document.redactAllDraft(matching: query)
        return try document.redactAll(draft, located: try await draft.locate())
    }

    func testSelectionBecomesOneRedactionWithOneAreaPerLine() throws {
        let document = try open(textPDF("Letter", [["Erika Mustermann", "Musterweg 1"]]))
        let page = try XCTUnwrap(document.preview.document.page(at: 0))
        let selection = try XCTUnwrap(page.selection(for: page.bounds(for: .cropBox)))
        XCTAssertTrue(try document.redact(selection))
        XCTAssertEqual(document.plan.pages[0].redactions.map(\.areas.count), [2])
        XCTAssertTrue(document.isRedacted(try find("Mustermann", in: document)))
        try document.removeRedaction(document.plan.pages[0].redactions[0].id)
        XCTAssertFalse(document.plan.hasRedactions)
    }

    func testRedactAllMatches() async throws {
        let document = try open(textPDF("Letter", [["Erika Mustermann", "Frau MUSTERMANN"], ["Nichts"], ["Mustermann"], []]))
        let result = try await redactAll("Mustermann", in: document)
        XCTAssertEqual(result, RedactAllResult(added: 3, pagesWithoutText: [4]))
        XCTAssertEqual(document.plan.pages.map(\.redactions.count), [2, 0, 1, 0])
        XCTAssertTrue(document.search("Mustermann").isEmpty, "Geschwärzte Treffer stehen nicht mehr in der Liste")
        XCTAssertEqual(DocumentSearch.count(document.search("Erika")), 1)
        let again = try await redactAll("mustermann", in: document)
        XCTAssertEqual(again.added, 0, "Nichts wird doppelt geschwärzt")
        try document.undo()
        XCTAssertFalse(document.plan.hasRedactions, "Ein Undo-Schritt für alle")
        XCTAssertEqual(DocumentSearch.count(document.search("Mustermann")), 3)
        let empty = try await redactAll("  ", in: document)
        XCTAssertEqual(empty.added, 0)
    }

    /// Untereinander, neben einer zweiten Spalte, umgekehrt, ohne Leerzeichen: nichts vom Namen bleibt stehen.
    func testNameBlocks() async throws {
        let document = try open(textPDF("Block", [["Frau Erika Muster hat", "Erika", "Muster", "Muster, Erika", "ErikaMuster", "Erikaweg"]]))
        XCTAssertEqual(DocumentSearch.count(document.search("Erika Muster")), 4)
        let result = try await redactAll("Erika Muster", in: document)
        XCTAssertEqual(result.added, 4)
        let areas = document.plan.pages[0].redactedAreas
        let page = try XCTUnwrap(document.preview.document.page(at: 0)), text = try XCTUnwrap(page.string) as NSString
        let start = text.range(of: "\n").upperBound, end = text.range(of: "Erikaweg").location
        for index in start..<end where !text.substring(with: NSRange(location: index, length: 1)).allSatisfy(\.isWhitespace) {
            let center = try XCTUnwrap(page.center(of: NSRange(location: index, length: 1)))
            XCTAssertTrue(areas.contains { $0.contains(center) }, "Zeichen \(index)")
        }
        let other = try XCTUnwrap(page.center(of: text.range(of: "Erikaweg")))
        XCTAssertFalse(areas.contains { $0.contains(other) })
        XCTAssertTrue(document.search("Erika Muster").isEmpty)
        XCTAssertTrue(document.hasOnlyRedactedMatches("Erika Muster"))
        XCTAssertFalse(document.hasOnlyRedactedMatches("Unbekannt"))
    }

    func testWholeWordsAreOptional() async throws {
        let document = try open(textPDF("Word", [["Die Anzahlung und die An-", "zahl der Gesamtan-", "zahlen"]]))
        let part = document.redactAllDraft(matching: "Anzahl", wholeWords: false)
        let whole = document.redactAllDraft(matching: "Anzahl")
        XCTAssertEqual([part.items.count, whole.items.count], [3, 3])
        func width(_ draft: RedactAllDraft, _ index: Int) -> CGFloat { draft.items[index].redaction.areas.map(\.cgRect.width).reduce(0, +) }
        XCTAssertGreaterThan(width(whole, 0), width(part, 0) + 15)
        XCTAssertEqual(width(whole, 1), width(part, 1), accuracy: 0.5)
        XCTAssertEqual(whole.items[1].redaction.areas.count, 2, "Ein Rechteck je Zeile")
        XCTAssertGreaterThan(width(whole, 2), width(part, 2) + 40)
    }

    func testFormFieldsAreFoundAndRedacted() async throws {
        let document = try open(corpus.formPDF())
        let id = document.plan.pages[0].id
        let name = try XCTUnwrap(document.formFields(on: id).first { $0.field.name == "name" })
        try document.fill(name.ref, with: .text("Muster, Erika"))
        let match = try XCTUnwrap(document.search("Erika Muster").first?.matches.first)
        XCTAssertEqual(match.fieldArea, name.widget.rect)
        let result = try await redactAll("Erika Muster", in: document)
        XCTAssertEqual(result.added, 1)
        XCTAssertFalse(document.formFields(on: id).contains { $0.field.name == "name" })
        XCTAssertTrue(document.hasOnlyRedactedMatches("Erika Muster"))
    }

    func testNameBlocksOnScans() async throws {
        try requireTextRecognition()
        let scan = try open(corpus.scannedTextPDF(named: "Block", pages: [["Rechnung an", "Erika", "Muster", "Zweite Zeile"]]))
        try scan.markForTextRecognition([scan.plan.pages[0].id])
        try await TextRecognitionRun.run(scan.pendingRecognition, cache: scan.recognitionCache)
        let url = try SavePipeline(writer: QPDFKitWriter()).save(
            scan.plan, contents: scan.contents, in: corpus.directory, baseName: "BlockText",
            options: WriteOptions(textLayers: scan.recognitionCache)).url
        let document = try open(url)
        let result = try await redactAll("Erika Muster", in: document)
        XCTAssertEqual(result, RedactAllResult(added: 1, scannedPages: [1]))
        XCTAssertEqual(document.plan.pages[0].redactions.first?.areas.count, 2)
    }

    func testMoreMatchesThanTheListShows() async throws {
        let line = Array(repeating: "x7", count: 16).joined(separator: " ")
        let document = try open(textPDF("Many", Array(repeating: Array(repeating: line, count: 16), count: 4)))
        let result = try await redactAll("x7", in: document)
        XCTAssertEqual(result.added, 1024)
        XCTAssertGreaterThan(1024, DocumentSearch.maximumMatches)
    }

    /// Auf Scans liegt die Textebene nur ungefähr richtig: Die Fläche muss trotzdem das ganze Wort im Bild überdecken.
    func testMatchesOnScansCoverTheWholeWord() async throws {
        try requireTextRecognition()
        for rotated in [false, true] { try await checkScan(rotated: rotated) }
    }

    private func checkScan(rotated: Bool) async throws {
        let source = try corpus.scannedTextPDF(named: "Scan-\(rotated)", pages: [["Kunde Mustermann zahlt", "Zweite Zeile"]],
                                               rotated: rotated)
        let scan = try open(source)
        try scan.markForTextRecognition([scan.plan.pages[0].id])
        try await TextRecognitionRun.run(scan.pendingRecognition, cache: scan.recognitionCache)
        let searchable = try SavePipeline(writer: QPDFKitWriter()).save(
            scan.plan, contents: scan.contents, in: corpus.directory, baseName: "Searchable",
            options: WriteOptions(textLayers: scan.recognitionCache)).url

        let document = try open(searchable)
        let result = try await redactAll("Mustermann", in: document)
        XCTAssertEqual(result, RedactAllResult(added: 1, scannedPages: [1]))
        XCTAssertTrue(document.search("mustermann").isEmpty)
        XCTAssertEqual(DocumentSearch.count(document.search("Kunde")), 1)
        try await TextRecognitionRun.run(document.pendingRecognition, cache: document.recognitionCache)
        let url = try SavePipeline(writer: QPDFKitWriter()).save(
            document.plan, contents: document.contents, in: corpus.directory, baseName: "Redacted",
            options: WriteOptions(textLayers: document.recognitionCache)).url
        let text = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)?.string)
        for part in ["Mu", "nn"] { XCTAssertFalse(text.contains(part), text) }
        for word in ["Kunde", "zahlt", "Zweite Zeile"] { XCTAssertTrue(text.contains(word), text) }
        // Der Begriff ist bekannt, auch wenn die Textebene ungenau liegt.
        XCTAssertTrue(RedactionReview(document, pages: document.plan.pages.map(\.id)).isEmpty)
        let again = try await redactAll("Mustermann", in: document)
        XCTAssertEqual(again.added, 0)
    }

    /// Zeigt das Bild weniger Treffer als die Textebene, wird zusätzlich nach ihr geschwärzt und die Seite genannt.
    func testUnlocatedScanMatchesFallBackToTextLayer() async throws {
        let scan = try open(corpus.scannedTextPDF(named: "Other", pages: [["Kunde"]]))
        try scan.markForTextRecognition([scan.plan.pages[0].id])
        for job in scan.pendingRecognition {
            scan.recognitionCache[job.key] = RecognizedPage(lines: [
                RecognizedLine(text: "Mustermann", box: CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.03))])
        }
        let searchable = try SavePipeline(writer: QPDFKitWriter()).save(
            scan.plan, contents: scan.contents, in: corpus.directory, baseName: "Layer",
            options: WriteOptions(textLayers: scan.recognitionCache)).url
        let document = try open(searchable)
        let result = try document.redactAll(document.redactAllDraft(matching: "Mustermann"), located: [:])
        XCTAssertEqual(result, RedactAllResult(added: 1, scannedPages: [1], uncertainPages: [1]))
        XCTAssertEqual(DocumentSearch.count(document.search("Mustermann")), 1, "Unsichere Treffer bleiben in der Liste")
    }

    // MARK: Was übrig bleibt

    func testReviewNamesOtherPlaces() async throws {
        Localization.current = .de
        let document = try open(textPDF("Akte Mustermann", [["Erika Mustermann", "Mustermann wohnt hier"], ["Herr Mustermann"],
                                                             ["Nichts"]]))
        let ids = document.plan.pages.map(\.id)
        let note = PageAnnotation(kind: .note(at: PagePoint(x: 100, y: 100), text: "Mustermann anrufen"), color: .yellow)
        try document.change { try $0.addAnnotation(note, to: ids[2]) }
        XCTAssertTrue(RedactionReview(document, pages: ids).isEmpty)
        try document.redact(try find("Erika Mustermann", in: document))

        let review = RedactionReview(document, pages: ids)
        XCTAssertEqual(Set(review.findings.map(\.term)), ["Mustermann"])
        XCTAssertEqual(review.findings.map(\.place), [.text(page: 1), .text(page: 2), .annotation(page: 3), .fileName])
        XCTAssertEqual(review.findings.first?.place.label, "Seite 1, Text")
        XCTAssertEqual(review.uncheckedPages, [])
        // Nur was gespeichert wird, zählt.
        XCTAssertEqual(RedactionReview(document, pages: [ids[0]]).findings.map(\.place), [.text(page: 1), .fileName])

        try await redactAll("Mustermann", in: document)
        let rest = RedactionReview(document, pages: ids).findings
        XCTAssertEqual(rest.map(\.place), [.annotation(page: 3), .fileName], "\(rest)")
    }

    /// Positionen in späteren Zeilen: PDFKit zählt Umbrüche bei `characterBounds` nicht mit.
    func testReviewReadsTextUnderAreaOnLaterLines() throws {
        let document = try open(textPDF("Lines", [["Eins", "Zwei", "Drei", "Mustermann hier", "Ende"], ["Mustermann"]]))
        let page = try XCTUnwrap(document.preview.document.page(at: 0))
        let area = try find("Mustermann", in: document).bounds(for: page)
        XCTAssertTrue(RedactionCheck.hasText(under: [area], on: page))
        let last = try find("Ende", in: document).bounds(for: page)
        XCTAssertTrue(RedactionCheck.hasText(under: [last], on: page))
        try document.redact(area, on: document.plan.pages[0].id)
        XCTAssertEqual(RedactionReview(document, pages: document.plan.pages.map(\.id)).findings,
                       [.init(term: "Mustermann", place: .text(page: 2))])
    }

    /// PDFKit trägt den Benutzernamen in die Anzeige ein; das ist keine Fundstelle.
    func testReviewIgnoresUserNameInPreview() async throws {
        let user = NSFullUserName()
        try XCTSkipIf(user.count < 5 || !user.allSatisfy { $0.isASCII && ($0.isLetter || $0 == " ") })
        let document = try open(textPDF("User", [["Von \(user) gesendet", "Rest"]]))
        let id = document.plan.pages[0].id
        try document.change { try $0.addAnnotation(PageAnnotation(kind: .note(at: PagePoint(x: 100, y: 100), text: "Hallo"),
                                                                  color: .yellow), to: id) }
        try await redactAll(user, in: document)
        XCTAssertTrue(document.plan.hasRedactions)
        XCTAssertEqual(RedactionReview(document, pages: [id]).findings, [])
    }

    func testReviewReportsAreasWithoutText() throws {
        let document = try open(corpus.scannedPDF())
        try document.redact(CGRect(x: 100, y: 100, width: 50, height: 50), on: document.plan.pages[0].id)
        let review = RedactionReview(document, pages: document.plan.pages.map(\.id))
        XCTAssertEqual(review.uncheckedPages, [1])
        XCTAssertEqual(review.findings, [])
    }

    func testReviewFindsValueOfRedactedField() throws {
        let form = try open(corpus.formPDF())
        let id = form.plan.pages[0].id
        let name = try XCTUnwrap(form.formFields(on: id).first { $0.field.name == "name" })
        try form.change {
            try $0.addAnnotation(PageAnnotation(kind: .note(at: PagePoint(x: 100, y: 100), text: "siehe Jane Doe"),
                                                color: .yellow), to: id)
        }
        try form.redact(name.widget.rect, on: id)
        let review = RedactionReview(form, pages: [id])
        XCTAssertEqual(review.findings, [.init(term: "Jane Doe", place: .annotation(page: 1))])
        XCTAssertEqual(review.uncheckedPages, [])
    }

    func testTerms() {
        XCTAssertEqual(RedactionReview.terms(["Erika Mustermann"]), ["Erika Mustermann", "Erika", "Mustermann"])
        XCTAssertEqual(RedactionReview.terms(["ab"]), [])
        XCTAssertEqual(RedactionReview.terms(["der Vertrag vom", "5. Mai mit allen Anlagen"]),
                       ["der Vertrag vom 5. Mai mit allen Anlagen", "der Vertrag vom", "5. Mai mit allen Anlagen"])
    }

    // MARK: Dateinamen

    func testFileNames() {
        Localization.current = .de
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Vertrag.pdf"), "Vertrag (geschwärzt)")
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Vertrag (bearbeitet) 2.pdf"), "Vertrag (geschwärzt)")
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Vertrag (geschwärzt) 2.pdf"), "Vertrag (geschwärzt)")
        // Zerlegte Umlaute, wie sie in Dateinamen vorkommen.
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Vertrag (geschwa\u{308}rzt).pdf"), "Vertrag (geschwärzt)")
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Vertrag.pdf", reduced: true), "Vertrag (geschwärzt, verkleinert)")
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Vertrag (geschwärzt, verkleinert).pdf"), "Vertrag (geschwärzt)")
        XCTAssertEqual(FileNaming.editedBaseName(forOriginal: "Vertrag (geschwärzt).pdf"), "Vertrag (geschwärzt) (bearbeitet)")
        XCTAssertEqual(Splitter.extractBaseName(stem: "Vertrag (geschwärzt)", positions: [2, 3], redacted: true),
                       "Vertrag (3–4, geschwärzt)")
        Localization.current = .en
        XCTAssertEqual(FileNaming.redactedBaseName(forOriginal: "Contract.pdf"), "Contract (redacted)")
        XCTAssertEqual(Splitter.extractBaseName(stem: "Contract", positions: [0, 2], redacted: true), "Contract (extract, redacted)")
    }
}
