import AppKit
import DocKit
import PDFKit
import XCTest
@testable import PDFToMeCore

/// Alles zusammen: Anmerkungen, Formularwerte, Unterschriften und Texterkennung in einem Dokument aus zwei Dateien, auf
/// jedem Weg gespeichert, den die App anbietet.
final class CombinedChangesTests: XCTestCase {
    private var corpus: TestCorpus!
    private var output: URL!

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

    private let pipeline = SavePipeline(writer: QPDFKitWriter())
    private let signaturePlace = CGRect(x: 100, y: 100, width: 200, height: 100)

    /// Seite 1: Formular, ausgefüllt. Seite 2: gedrehter Scan mit erkanntem Text. Beide mit Notiz und Unterschrift.
    private func document() throws -> WorkingDocument {
        let form = corpus.url("Form.pdf")
        try Data(TestCorpus.pdfFile(objects: [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 12 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 595 842] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [4 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /F 4 /Rect [72 700 272 724] /FT /Tx /T (name) >>",
        ]).utf8).write(to: form)
        let scan = try corpus.scannedTextPDF(named: "Scan", pages: [["Bild"]], rotated: true)

        let document = try WorkingDocument(opening: form, sessionStore: nil)
        try document.insertFiles([SourceLoader.load(scan)], at: 1)
        try document.markForTextRecognition([document.plan.pages[1].id])
        let line = RecognizedLine(text: "Synthetische Zeile 4711", box: CGRect(x: 0.1, y: 0.9, width: 0.5, height: 0.03))
        for job in document.pendingRecognition { document.recognitionCache[job.key] = RecognizedPage(lines: [line]) }

        let field = try XCTUnwrap(document.formFields(on: document.plan.pages[0].id).first)
        try document.fill(field.ref, with: .text("Erika Muster"))
        let artwork = try SignatureArtwork(
            strokes: [[CGPoint(x: 10, y: 50), CGPoint(x: 190, y: 50)], [CGPoint(x: 100, y: 10), CGPoint(x: 100, y: 90)]],
            color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), lineWidth: 20)
        for (index, page) in document.plan.pages.enumerated() {
            let note = PageAnnotation(kind: .note(at: PagePoint(x: 400, y: 400), text: "Notiz \(index + 1)"), color: .yellow)
            try document.change { try $0.addAnnotation(note, to: page.id) }
            let shown = try XCTUnwrap(document.preview.document.page(at: index))
            try document.placeSignature(document.signature(artwork, at: signaturePlace, on: shown), on: page.id)
        }
        return document
    }

    private func options(_ document: WorkingDocument, password: String? = nil, reduce: Bool = false) -> WriteOptions {
        WriteOptions(password: password, textLayers: document.recognitionCache, reduceImages: reduce)
    }

    /// Prüft eine gespeicherte Datei, die die Seiten `pages` (ab 0) des Dokuments enthält.
    private func check(_ url: URL, pages: [Int], password: String? = nil, file: StaticString = #filePath,
                       line: UInt = #line) throws {
        XCTAssertEqual(try QPDFCheck.run(url, password: password).get().warnings, 0, file: file, line: line)
        let saved = try XCTUnwrap(PDFDocument(url: url), file: file, line: line)
        XCTAssertEqual(saved.isLocked, password != nil, file: file, line: line)
        if let password { XCTAssertTrue(saved.unlock(withPassword: password), file: file, line: line) }
        XCTAssertEqual(saved.pageCount, pages.count, file: file, line: line)

        // Wieder geöffnet: Notizen sind weiter bearbeitbar, der Wert steht im Feld.
        let reopened = try WorkingDocument(opening: url, password: password, sessionStore: nil)
        for (position, index) in pages.enumerated() {
            let page = try XCTUnwrap(saved.page(at: position), file: file, line: line)
            let center = page.bounds(for: .cropBox)
            // Mitte der Unterschrift, wie angezeigt; der Scan ist um 90° gedreht.
            let point = page.rotation == 90
                ? CGPoint(x: signaturePlace.midY / center.height, y: (center.width - signaturePlace.midX) / center.width)
                : CGPoint(x: signaturePlace.midX / center.width, y: signaturePlace.midY / center.height)
            XCTAssertTrue(try isRed(page, at: point), "Unterschrift auf Seite \(index + 1)", file: file, line: line)
            guard case let .note(_, text)? = reopened.plan.pages[position].annotations.first?.kind else {
                XCTFail("Notiz auf Seite \(index + 1) fehlt", file: file, line: line)
                continue
            }
            XCTAssertEqual(text, "Notiz \(index + 1)", file: file, line: line)
            let field = reopened.formFields(on: reopened.plan.pages[position].id).first
            XCTAssertEqual(field.flatMap { reopened.value(of: $0.ref) }, index == 0 ? .text("Erika Muster") : nil,
                           file: file, line: line)
            XCTAssertEqual(page.string?.contains("4711") ?? false, index == 1, file: file, line: line)
        }
    }

    /// Ob die Seite, wie sie angezeigt wird, an einem Punkt (Anteile, Ursprung unten links) rot ist.
    private func isRed(_ page: PDFPage, at point: CGPoint) throws -> Bool {
        let bounds = page.bounds(for: .cropBox)
        let size = page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(page.thumbnail(of: size, for: .cropBox).tiffRepresentation)))
        let color = try XCTUnwrap(bitmap.colorAt(x: Int(point.x * CGFloat(bitmap.pixelsWide - 1)),
                                                 y: Int((1 - point.y) * CGFloat(bitmap.pixelsHigh - 1)))?
            .usingColorSpace(.sRGB))
        return color.redComponent > 0.7 && color.greenComponent < 0.4 && color.blueComponent < 0.4
    }

    // MARK: Wege

    func testSaveAsCopy() throws {
        let document = try document()
        let url = try pipeline.save(document.plan, contents: document.contents, in: output, baseName: "Copy",
                                    options: options(document)).url
        try check(url, pages: [0, 1])
    }

    func testSaveReduced() throws {
        let document = try document()
        let url = try pipeline.save(document.plan, contents: document.contents, in: output, baseName: "Reduced",
                                    options: options(document, reduce: true)).url
        try check(url, pages: [0, 1])
    }

    func testSaveWithPassword() throws {
        let document = try document()
        let url = try pipeline.save(document.plan, contents: document.contents, in: output, baseName: "Locked",
                                    options: options(document, password: "test-password")).url
        try check(url, pages: [0, 1], password: "test-password")
    }

    func testSplit() throws {
        let document = try document()
        let results = Splitter.save(document.plan, contents: document.contents,
                                    parts: try Splitter.parts(every: 1, pageCount: 2), in: output, stem: "Part",
                                    pipeline: pipeline, options: options(document))
        XCTAssertEqual(results.count, 2)
        for (index, part) in results.enumerated() { try check(part.result.get().url, pages: [index]) }
    }

    /// Eine gespeicherte Datei noch einmal öffnen, ändern und speichern.
    func testSaveAgainAfterReopening() throws {
        let document = try document()
        let first = try pipeline.save(document.plan, contents: document.contents, in: output, baseName: "First",
                                      options: options(document)).url
        let reopened = try WorkingDocument(opening: first, sessionStore: nil)
        try reopened.change { try $0.move([$0.pages[1].id], to: 0) }
        let second = try pipeline.save(reopened.plan, contents: reopened.contents, in: output, baseName: "Second",
                                       options: options(reopened)).url
        try check(second, pages: [1, 0])
    }
}
