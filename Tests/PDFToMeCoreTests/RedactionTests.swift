import AppKit
import DocKit
import PDFKit
import XCTest
@testable import PDFToMeCore

/// Schwärzen: Was unter den Flächen stand, ist in der gespeicherten Datei nicht mehr enthalten.
final class RedactionTests: XCTestCase {
    private var corpus: TestCorpus!
    private var output: URL!
    private let pipeline = SavePipeline(writer: QPDFKitWriter())
    /// Über dem Text, den `TestCorpus.pdf` auf jede Seite schreibt.
    private let textArea = CGRect(x: 60, y: 735, width: 300, height: 25)

    override func setUpWithError() throws {
        corpus = try TestCorpus()
        output = corpus.url("Output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    // MARK: Hilfen

    private func open(_ url: URL) throws -> WorkingDocument { try WorkingDocument(opening: url, sessionStore: nil) }

    private func redact(_ document: WorkingDocument, page: Int, _ areas: CGRect...) throws {
        let id = document.plan.pages[page].id
        try document.change { try $0.addRedactions([(Redaction(areas: areas.map(PageRect.init)), id)]) }
    }

    /// Trägt für alle ausstehenden Seiten ein Ergebnis ein, ohne Vision.
    private func recognize(_ document: WorkingDocument, _ lines: [RecognizedLine] = []) {
        for job in document.pendingRecognition { document.recognitionCache[job.key] = RecognizedPage(lines: lines) }
    }

    private func save(_ document: WorkingDocument, password: String? = nil, reduce: Bool = false) throws -> URL {
        try pipeline.save(document.plan, contents: document.contents, in: output, baseName: UUID().uuidString,
                          options: WriteOptions(password: password, textLayers: document.recognitionCache,
                                                reduceImages: reduce)).url
    }

    private func failures(_ url: URL, _ document: WorkingDocument) throws -> [VerificationFailure] {
        RedactionCheck.failures(of: url, plan: try Redacting.applied(to: document.plan, contents: document.contents),
                                contents: document.contents, password: nil, textLayers: document.recognitionCache)
    }

    /// Helligkeit eines Punkts (Seitenkoordinaten, ungedreht) des Seiteninhalts, 0 = schwarz.
    private func brightness(_ url: URL, page: Int, at point: CGPoint) throws -> CGFloat {
        let content = try XCTUnwrap(PDFDocument(url: url)?.page(at: page)?.pageRef)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.translateBy(x: -point.x, y: -point.y)
        context.drawPDFPage(content)
        context.flush()
        return CGFloat(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 765
    }

    // MARK: Plan

    func testUndoRedoAndRemove() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 2))
        let ids = document.plan.pages.map(\.id)
        let first = Redaction(areas: [PageRect(textArea)]), second = Redaction(areas: [PageRect(textArea)])
        try document.change { try $0.addRedactions([(first, ids[0]), (second, ids[1])]) }
        XCTAssertEqual(document.plan.pages.map(\.redactions), [[first], [second]])
        try document.undo()
        XCTAssertFalse(document.plan.hasRedactions, "Mehrere Schwärzungen sind ein Undo-Schritt")
        try document.redo()
        try document.change { try $0.removeRedaction(first.id) }
        XCTAssertEqual(document.plan.pages.map(\.redactions), [[], [second]])
        try document.undo()
        XCTAssertEqual(document.plan.pages.map(\.redactions), [[first], [second]])
        XCTAssertEqual(try document.plan.extracting([ids[1]]).pages[0].redactions, [second])
    }

    func testInvalidRedactionsAreRejected() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 1))
        let id = document.plan.pages[0].id
        for areas in [[], [PageRect(.zero)], [PageRect(CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 5))]] {
            XCTAssertThrowsError(try document.change { try $0.addRedactions([(Redaction(areas: areas), id)]) })
        }
        XCTAssertFalse(document.plan.hasRedactions)
    }

    /// Mit der Sitzung wird nur die Lage gesichert.
    func testSessionKeepsPositionsButNoText() throws {
        let store = SessionStore(directory: corpus.url("Sessions"))
        let document = try WorkingDocument(opening: corpus.pdf(named: "Contract", pages: 1), sessionStore: store)
        try redact(document, page: 0, textArea)
        XCTAssertEqual(try store.load(document.plan.id).pages, document.plan.pages)
        let data = try Data(contentsOf: store.url(for: document.plan.id))
        XCTAssertNil(data.range(of: Data("Contract page 1".utf8)))
    }

    // MARK: Speichern

    func testRedactedPageLosesItsContentAndOthersStay() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 2))
        try redact(document, page: 0, textArea)
        recognize(document, [RecognizedLine(text: "Rest", box: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.02))])
        for (password, reduce) in [(nil, false), (nil, true), ("test-password", false)] as [(String?, Bool)] {
            let url = try save(document, password: password, reduce: reduce)
            XCTAssertEqual(try QPDFCheck.run(url, password: password).get().warnings, 0)
            let saved = try XCTUnwrap(PDFDocument(url: url))
            if let password { XCTAssertTrue(saved.unlock(withPassword: password)) }
            XCTAssertEqual(saved.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Rest")
            XCTAssertEqual(saved.page(at: 1)?.string, "Contract page 2")
            XCTAssertNil(saved.documentAttributes?[PDFDocumentAttribute.titleAttribute])
            if password == nil {
                XCTAssertLessThan(try brightness(url, page: 0, at: CGPoint(x: textArea.midX, y: textArea.midY)), 0.05)
                XCTAssertGreaterThan(try brightness(url, page: 0, at: CGPoint(x: 300, y: 400)), 0.95)
            }
        }
        // Das Original enthält den Text weiterhin.
        XCTAssertEqual(PDFDocument(url: corpus.url("Contract.pdf"))?.page(at: 0)?.string, "Contract page 1")
    }

    func testSavingNeedsRecognitionOfRedactedPage() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 1))
        try redact(document, page: 0, textArea)
        XCTAssertThrowsError(try save(document)) {
            XCTAssertEqual($0 as? WriterError, .textNotRecognized(page: 1))
        }
    }

    /// Ein Ergebnis der ungeschwärzten Seite oder einer früheren Schwärzung wird nie benutzt.
    func testRecognizedTextBelongsToExactlyTheseAreas() throws {
        let document = try open(corpus.scannedTextPDF(named: "Scan", pages: [["Geheim"]]))
        try document.markForTextRecognition([document.plan.pages[0].id])
        recognize(document, [RecognizedLine(text: "Geheim", box: CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.02))])
        try redact(document, page: 0, textArea)
        XCTAssertEqual(document.pendingRecognition.count, 1)
        recognize(document)
        XCTAssertEqual(document.pendingRecognition.count, 0)
        try redact(document, page: 0, CGRect(x: 10, y: 10, width: 50, height: 50))
        XCTAssertEqual(document.pendingRecognition.count, 1)
        recognize(document)
        XCTAssertEqual(PDFDocument(url: try save(document))?.string?.contains("Geheim"), false)
    }

    func testAreasAreBlackOnRotatedAndCroppedPages() throws {
        let area = CGRect(x: 200, y: 520, width: 60, height: 40)
        for (rotated, cropped) in [(true, false), (false, true), (true, true)] {
            let url = try corpus.scannedTextPDF(named: "Scan-\(rotated)-\(cropped)", pages: [["Oben"]], rotated: rotated,
                                                cropToTopHalf: cropped)
            let document = try open(url)
            try document.change { try $0.rotate([$0.pages[0].id], by: .quarter) }
            try redact(document, page: 0, area)
            recognize(document)
            let saved = try save(document)
            XCTAssertLessThan(try brightness(saved, page: 0, at: CGPoint(x: area.midX, y: area.midY)), 0.05)
            for point in [CGPoint(x: area.minX - 4, y: area.midY), CGPoint(x: area.maxX + 4, y: area.midY),
                          CGPoint(x: area.midX, y: area.minY - 4), CGPoint(x: area.midX, y: area.maxY + 4)] {
                XCTAssertEqual(try brightness(saved, page: 0, at: point), try brightness(url, page: 0, at: point),
                               accuracy: 0.1, "\(rotated) \(cropped) \(point)")
            }
        }
    }

    func testImageAsSource() throws {
        let document = try open(corpus.image(named: "Photo", format: .jpeg))
        try redact(document, page: 0, CGRect(x: 200, y: 400, width: 50, height: 50))
        recognize(document)
        let url = try save(document)
        XCTAssertLessThan(try brightness(url, page: 0, at: CGPoint(x: 225, y: 425)), 0.05)
    }

    func testProtectedSource() throws {
        let document = try WorkingDocument(opening: corpus.encryptedPDF(), password: "test-password", sessionStore: nil)
        try redact(document, page: 1, textArea)
        recognize(document)
        let saved = try XCTUnwrap(PDFDocument(url: save(document)))
        XCTAssertEqual(saved.page(at: 0)?.string, "Encrypted page 1")
        XCTAssertEqual((saved.page(at: 1)?.string ?? "").filter { !$0.isWhitespace }, "")
    }

    // MARK: Anmerkungen, Links, Felder, Unterschriften

    func testTouchedAnnotationsAndLinksAreRemoved() throws {
        let document = try open(corpus.linkedPDF())
        let id = document.plan.pages[1].id
        let covered = PageAnnotation(kind: .note(at: PagePoint(x: 300, y: 700), text: "Verdeckt"), color: .yellow)
        let free = PageAnnotation(kind: .note(at: PagePoint(x: 100, y: 200), text: "Frei"), color: .yellow)
        try document.change { try $0.addAnnotation(covered, to: id) }
        try document.change { try $0.addAnnotation(free, to: id) }
        try redact(document, page: 1, covered.bounds.insetBy(dx: 5, dy: 5), TestCorpus.linkRect.insetBy(dx: 90, dy: 5))
        XCTAssertEqual(document.plan.pages[1].annotations.count, 2, "Der Plan behält sie, bis gespeichert ist")
        XCTAssertFalse(try XCTUnwrap(document.preview.document.page(at: 1)).annotations.contains { $0.type == "Link" })
        recognize(document)
        let url = try save(document)
        let saved = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(saved.page(at: 1)?.annotations.filter { $0.type == "Link" }.count, 0)
        XCTAssertEqual(saved.page(at: 0)?.annotations.filter { $0.type == "Link" }.count, 1)
        XCTAssertEqual(try open(url).plan.pages[1].annotations.map(\.text), ["Frei"])
        // Ohne die Schwärzung ist alles wieder da.
        try document.undo()
        XCTAssertTrue(try XCTUnwrap(document.preview.document.page(at: 1)).annotations.contains { $0.type == "Link" })
    }

    func testTouchedFormFieldDisappearsWithItsValue() throws {
        let document = try open(corpus.formPDF())
        let name = try XCTUnwrap(document.formFields(on: document.plan.pages[0].id).first { $0.field.name == "name" })
        try document.fill(name.ref, with: .text("Erika Muster"))
        try redact(document, page: 0, CGRect(x: 100, y: 605, width: 40, height: 10))
        XCTAssertEqual(document.formFields(on: document.plan.pages[0].id).map(\.field.name), ["agree"])
        recognize(document)
        let url = try save(document)
        XCTAssertEqual(FormFields.names(at: url, password: nil), ["agree"])
        let widgets = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)).annotations.filter { $0.type == "Widget" }
        XCTAssertEqual(widgets.map(\.fieldName), ["agree"])
        for secret in ["Erika", "Jane"] { XCTAssertNil(try Data(contentsOf: url).range(of: Data(secret.utf8))) }
    }

    func testSignatures() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 1))
        let artwork = try SignatureArtwork(
            strokes: [[CGPoint(x: 10, y: 50), CGPoint(x: 190, y: 50)], [CGPoint(x: 100, y: 10), CGPoint(x: 100, y: 90)]],
            color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), lineWidth: 20)
        let page = try XCTUnwrap(document.preview.document.page(at: 0))
        for y in [100.0, 400.0] {
            let place = CGRect(x: 100, y: y, width: 200, height: 100)
            try document.placeSignature(document.signature(artwork, at: place, on: page), on: document.plan.pages[0].id)
        }
        try redact(document, page: 0, CGRect(x: 90, y: 390, width: 110, height: 120))   // linke Hälfte der oberen
        recognize(document)
        let url = try save(document)
        XCTAssertLessThan(try brightness(url, page: 0, at: CGPoint(x: 150, y: 450)), 0.05)
        XCTAssertEqual(try brightness(url, page: 0, at: CGPoint(x: 250, y: 450)), 0.33, accuracy: 0.1)
        XCTAssertEqual(try brightness(url, page: 0, at: CGPoint(x: 150, y: 150)), 0.33, accuracy: 0.1)
    }

    // MARK: Prüfung

    /// Eine Datei, in der nichts geschwärzt ist, fällt bei jeder Prüfung durch.
    func testCheckFindsWhatIsLeft() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 2))
        try document.markForTextRecognition([])
        let open = output.appendingPathComponent("open.pdf")
        try QPDFKitWriter().compose(document.plan, contents: document.contents, to: open, options: WriteOptions())
        try redact(document, page: 0, textArea)
        recognize(document)
        XCTAssertEqual(try failures(open, document), [
            .redactedPageNotCleared(page: 1), .redactionNotBlack(page: 1), .redactedTextPresent(page: 1), .metadataPresent,
            .redactedContentPresent(count: 1),
        ])
    }

    /// Nur schwarz überdeckt, wie es andere Programme oft tun: Der Text liegt noch darunter.
    func testCheckRejectsCoveringOnly() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 1))
        try redact(document, page: 0, textArea)
        recognize(document)
        let covered = corpus.url("Covered.pdf")
        try corpus.writePDF(to: covered) { context in
            TestCorpus.beginPage(context, size: TestCorpus.a4)
            context.drawPDFPage(CGPDFDocument(corpus.url("Contract.pdf") as CFURL)!.page(at: 1)!)
            context.fill(textArea)
            context.endPDFPage()
        }
        let found = try failures(covered, document)
        XCTAssertFalse(found.contains(.redactionNotBlack(page: 1)))
        XCTAssertTrue(found.contains(.redactedTextPresent(page: 1)))
        XCTAssertTrue(found.contains(.redactedPageNotCleared(page: 1)))
    }

    /// Scheitert die Prüfung, bleibt keine Datei zur Diagnose liegen: Sie könnte das Geschwärzte enthalten.
    func testFailedCheckLeavesNoFile() throws {
        struct Leaking: PDFWriting {
            let capabilities: WriterCapabilities = [.pageOperations]
            func compose(_ plan: DocumentPlan, contents: SourceContents, to url: URL, options: WriteOptions) throws {
                let open = try DocumentPlan(sources: plan.sources, pages: plan.pages.map {
                    PageRef(source: $0.source, index: $0.index)
                })
                try QPDFKitWriter().compose(open, contents: contents, to: url, options: options)
            }
        }
        let document = try open(corpus.pdf(named: "Contract", pages: 1))
        try redact(document, page: 0, textArea)
        recognize(document)
        XCTAssertThrowsError(try SavePipeline(writer: Leaking()).save(
            document.plan, contents: document.contents, in: output, baseName: "Leak",
            options: WriteOptions(textLayers: document.recognitionCache))) {
            guard case let SaveError.verificationFailed(failures, file) = $0 else { return XCTFail("\($0)") }
            XCTAssertTrue(failures.contains(.redactedTextPresent(page: 1)))
            XCTAssertNil(file)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [])
    }

    // MARK: Drucken

    func testPrintDocumentHasNoTextOnRedactedPages() throws {
        let document = try open(corpus.pdf(named: "Contract", pages: 2))
        XCTAssertNil(try Redacting.printDocument(document.plan, contents: document.contents))
        try redact(document, page: 0, textArea)
        let printed = try XCTUnwrap(Redacting.printDocument(document.plan, contents: document.contents))
        XCTAssertEqual((printed.page(at: 0)?.string ?? "").filter { !$0.isWhitespace }, "")
        XCTAssertEqual(printed.page(at: 1)?.string, "Contract page 2")
    }

    // MARK: Texterkennung

    func testVisiblePieces() {
        let line = CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.04)
        XCTAssertNil(TextRecognitionRun.visiblePieces(of: line, outside: [CGRect(x: 0.3, y: 0.535, width: 0.1, height: 0.04)]))
        let pieces = TextRecognitionRun.visiblePieces(of: line, outside: [CGRect(x: 0.6, y: 0.49, width: 0.1, height: 0.06),
                                                                          CGRect(x: 0.3, y: 0.518, width: 0.1, height: 0.004)])
        XCTAssertEqual(pieces?.map(\.minX) ?? [], [0.1, 0.4, 0.7])
        for (width, expected) in zip(pieces?.map(\.width) ?? [], [0.2, 0.2, 0.2]) { XCTAssertEqual(width, expected, accuracy: 1e-9) }
        XCTAssertEqual(TextRecognitionRun.visiblePieces(of: line, outside: [CGRect(x: 0, y: 0, width: 1, height: 1)]), [])
    }

    /// Mit Vision: Text links und rechts der Fläche bleibt durchsuchbar, der darunter nicht.
    func testRealRecognitionAroundRedactedWord() async throws {
        try requireTextRecognition()
        for rotated in [false, true] {
            let source = try corpus.scannedTextPDF(named: "Letter-\(rotated)", pages: [["Kunde Mustermann zahlt", "Zweite Zeile"]],
                                                   rotated: rotated)
            let document = try open(source)
            // Wo `textImage` das Wort zeichnet, in Punkten der aufrechten Seite, dann auf der gedrehten.
            let scale = TestCorpus.a4.width / 1240, fontSize = 1240.0 / 18
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            func width(_ text: String) -> CGFloat {
                let string = NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font])
                return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string), nil, nil, nil)
            }
            let upright = CGRect(x: (fontSize + width("Kunde ")) * scale, y: (1754 - fontSize * 2.3) * scale,
                                 width: width("Mustermann") * scale, height: fontSize * 1.1 * scale)
            let area = rotated ? CGRect(x: TestCorpus.a4.height - upright.maxY, y: upright.minX, width: upright.height,
                                        height: upright.width) : upright
            try redact(document, page: 0, area)
            try await TextRecognitionRun.run(document.pendingRecognition, cache: document.recognitionCache)
            let text = try XCTUnwrap(PDFDocument(url: save(document))?.page(at: 0)?.string)
            for word in ["Kunde", "zahlt", "Zweite Zeile"] { XCTAssertTrue(text.contains(word), "\(word) fehlt: \(text)") }
            for part in ["Muster", "mann"] { XCTAssertFalse(text.contains(part), text) }
        }
    }

    /// Größe einer geschwärzten Textseite, damit sie nicht unbemerkt wächst.
    func testSizeOfRedactedPage() throws {
        let lines = (1...24).map { "Zeile \($0) mit etwas Text darin" }
        let document = try open(corpus.scannedTextPDF(named: "Dense", pages: [lines]))
        try redact(document, page: 0, textArea)
        recognize(document)
        let size = try XCTUnwrap(save(document).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        print("redacted page bytes:", size)
        XCTAssertLessThan(size, 600_000)
    }
}
