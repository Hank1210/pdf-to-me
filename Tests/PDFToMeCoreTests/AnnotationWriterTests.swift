import DocKit
import PDFKit
import XCTest
@testable import PDFToMeCore

/// Eigene Anmerkungen werden als echte PDF-Anmerkungen mit Erscheinungsbild geschrieben und geprüft.
final class AnnotationWriterTests: XCTestCase {
    private var corpus: TestCorpus!

    override func setUpWithError() throws {
        corpus = try TestCorpus()
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    // MARK: Hilfen

    private func load(_ urls: URL...) throws -> (DocumentPlan, SourceContents) {
        var plan: DocumentPlan?
        var contents: SourceContents = [:]
        for url in urls {
            let loaded = try SourceLoader.load(url)
            contents[loaded.source.id] = loaded.content
            if plan == nil {
                plan = try DocumentPlan(source: loaded.source)
            } else {
                try plan!.insertPages(of: loaded.source, at: plan!.pages.count)
            }
        }
        return (try XCTUnwrap(plan), contents)
    }

    /// Speichert über die Pipeline, also mit Prüfung, und öffnet das Ergebnis.
    private func save(_ plan: DocumentPlan, _ contents: SourceContents,
                      options: WriteOptions = WriteOptions()) throws -> PDFDocument {
        let folder = corpus.url("Saved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = try SavePipeline(writer: QPDFKitWriter())
            .save(plan, contents: contents, in: folder, baseName: "Out", options: options)
        return try XCTUnwrap(PDFDocument(url: result.url))
    }

    private func own(_ document: PDFDocument, page: Int) -> [String: PDFAnnotation] {
        SaveVerifier.ownAnnotations(on: document.page(at: page))
    }

    /// Kennungen (/NM) der Anmerkungen einer Seite, die ein normales Erscheinungsbild (/AP /N) als Stream haben.
    /// PDFKit gibt /AP nicht heraus, deshalb über CGPDF.
    private func namesWithAppearance(_ document: PDFDocument, page: Int) throws -> Set<String> {
        let data = try XCTUnwrap(document.dataRepresentation())
        let pdf = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        let dictionary = try XCTUnwrap(pdf.page(at: page + 1)?.dictionary)
        var annots: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &annots), let annots else { return [] }
        var names = Set<String>()
        for index in 0..<CGPDFArrayGetCount(annots) {
            var annotation: CGPDFDictionaryRef?, appearance: CGPDFDictionaryRef?, stream: CGPDFStreamRef?
            var name: CGPDFStringRef?
            guard CGPDFArrayGetDictionary(annots, index, &annotation), let annotation,
                  CGPDFDictionaryGetString(annotation, "NM", &name), let name,
                  CGPDFDictionaryGetDictionary(annotation, "AP", &appearance), let appearance,
                  CGPDFDictionaryGetStream(appearance, "N", &stream), stream != nil,
                  let text = CGPDFStringCopyTextString(name)
            else { continue }
            names.insert(text as String)
        }
        return names
    }

    private static func everyKind() -> [PageAnnotation] {
        [
            PageAnnotation(kind: .markup(.highlight, lines: [PageRect(x: 72, y: 700, width: 200, height: 14)]),
                           color: .yellow),
            PageAnnotation(kind: .markup(.underline, lines: [PageRect(x: 72, y: 650, width: 120, height: 12)]),
                           color: .blue, lineWidth: 1),
            PageAnnotation(kind: .markup(.strikeOut, lines: [PageRect(x: 72, y: 600, width: 90, height: 12)]),
                           color: .red),
            PageAnnotation(kind: .note(at: PagePoint(x: 500, y: 780), text: "Rückfrage (Termin) – bis 3. 12. ✓"),
                           color: .yellow),
            PageAnnotation(kind: .ink(strokes: [[PagePoint(x: 100, y: 100), PagePoint(x: 150, y: 140)],
                                                [PagePoint(x: 160, y: 100)]]), color: .black, lineWidth: 3),
            PageAnnotation(kind: .shape(.rectangle, rect: PageRect(x: 300, y: 300, width: 100, height: 50)),
                           color: .red, lineWidth: 4),
            PageAnnotation(kind: .shape(.ellipse, rect: PageRect(x: 300, y: 200, width: 80, height: 80)),
                           color: .green),
            PageAnnotation(kind: .textBox(rect: PageRect(x: 72, y: 400, width: 200, height: 40),
                                          text: "Erledigt\nzweite Zeile", fontSize: 14), color: .blue),
        ]
    }

    // MARK: Tests

    func testEveryKindIsWrittenWithAppearance() throws {
        var (plan, contents) = try load(corpus.pdf(named: "Brief", pages: 1))
        let kinds = Self.everyKind()
        for annotation in kinds { try plan.addAnnotation(annotation, to: plan.pages[0].id) }
        let written = try save(plan, contents)
        let found = own(written, page: 0)
        XCTAssertEqual(found.count, kinds.count)
        XCTAssertEqual(try namesWithAppearance(written, page: 0), Set(kinds.map(\.id.uuidString)))
        let expectedTypes = ["Highlight", "Underline", "StrikeOut", "Text", "Ink", "Square", "Circle", "FreeText"]
        for (annotation, type) in zip(kinds, expectedTypes) {
            let pdfAnnotation = try XCTUnwrap(found[annotation.id.uuidString], type)
            XCTAssertEqual(pdfAnnotation.type, type)
            // /Rect umschließt die Anmerkung (auf ganze Punkte gerundet plus 1 pt Rand).
            XCTAssertTrue(pdfAnnotation.bounds.insetBy(dx: -0.01, dy: -0.01).contains(annotation.bounds), type)
            // Auf ganze Punkte gerundet plus 1 pt Rand; Notizen meldet PDFKit mit fester Symbolgröße (24 pt).
            XCTAssertLessThanOrEqual(pdfAnnotation.bounds.width, max(annotation.bounds.width + 4, 24), type)
        }
        XCTAssertEqual(found[kinds[3].id.uuidString]?.contents, "Rückfrage (Termin) – bis 3. 12. ✓")
        XCTAssertEqual(found[kinds[7].id.uuidString]?.contents, "Erledigt\nzweite Zeile")
        // Kein Autor im Wörterbuch.
        XCTAssertTrue(found.values.allSatisfy { $0.userName == nil })
    }

    /// Das Erscheinungsbild wird gezeichnet: Der rote Rahmen ist auf der gerasterten Seite zu sehen.
    func testAppearanceIsVisible() throws {
        var (plan, contents) = try load(corpus.pdf(named: "Brief", pages: 1))
        try plan.addAnnotation(Self.everyKind()[5], to: plan.pages[0].id)
        let page = try XCTUnwrap(try save(plan, contents).page(at: 0))
        let size = page.bounds(for: .mediaBox).size
        let image = page.thumbnail(of: size, for: .mediaBox)
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        // Linke Kante des Rechtecks bei x = 300, mitten in der Höhe (y = 325, im Bild von oben gezählt).
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let color = try XCTUnwrap(bitmap.colorAt(x: Int(300 * scale), y: Int((size.height - 325) * scale)))
            .usingColorSpace(.sRGB)
        XCTAssertGreaterThan(color?.redComponent ?? 0, 0.7)
        XCTAssertLessThan(color?.greenComponent ?? 1, 0.4)
    }

    /// Eine Markierung deckt nicht ab, auch ohne Text darunter gezeichnet (so zeichnet die PDFView Anmerkungen).
    func testHighlightIsTranslucentOnItsOwn() throws {
        let highlight = PageAnnotation(kind: .markup(.highlight, lines: [PageRect(x: 0, y: 0, width: 10, height: 10)]),
                                       color: .red)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        AnnotationPDF.draw(highlight, in: context)
        let alpha = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)[5 * 40 + 5 * 4 + 3]
        XCTAssertGreaterThan(alpha, 50)
        XCTAssertLessThan(alpha, 150, "Markierung ist deckend")
    }

    /// Koordinaten gelten im Raum der Quellseite; gedreht wird die Seite, die Anmerkung dreht sich mit.
    func testRotatedPageKeepsAnnotationCoordinates() throws {
        var (plan, contents) = try load(corpus.pdf(named: "Brief", pages: 1))
        let shape = Self.everyKind()[5]
        try plan.addAnnotation(shape, to: plan.pages[0].id)
        try plan.rotate([plan.pages[0].id], by: .quarter)
        let written = try save(plan, contents)
        XCTAssertEqual(written.page(at: 0)?.rotation, 90)
        let annotation = try XCTUnwrap(own(written, page: 0)[shape.id.uuidString])
        XCTAssertTrue(annotation.bounds.contains(shape.bounds))
    }

    /// Vorhandene Anmerkungen der Quelle (hier Links) bleiben, die eigene kommt dazu.
    func testExistingAnnotationsStay() throws {
        var (plan, contents) = try load(corpus.linkedPDF())
        let note = Self.everyKind()[3]
        try plan.addAnnotation(note, to: plan.pages[0].id)
        let written = try save(plan, contents)
        let page = try XCTUnwrap(written.page(at: 0))
        XCTAssertFalse(page.annotations.filter { $0.type == "Link" }.isEmpty)
        XCTAssertNotNil(own(written, page: 0)[note.id.uuidString])
    }

    /// Dieselbe Quellseite zweimal: Die Anmerkung steht nur auf der Seite, zu der sie gehört.
    func testDuplicatePageGetsOnlyItsOwnAnnotations() throws {
        var (plan, contents) = try load(corpus.linkedPDF())
        try plan.insert([PageRef(source: plan.sources[0].id, index: 0)], at: plan.pages.count)
        let last = plan.pages.count - 1
        let note = Self.everyKind()[3]
        try plan.addAnnotation(note, to: plan.pages[last].id)
        let written = try save(plan, contents)
        XCTAssertNil(own(written, page: 0)[note.id.uuidString])
        XCTAssertNotNil(own(written, page: last)[note.id.uuidString])
        // Die Links der ersten Kopie sind unberührt.
        let links = { (index: Int) in written.page(at: index)?.annotations.filter { $0.type == "Link" }.count }
        XCTAssertEqual(links(0), links(last))
    }

    /// Bildseiten und Seiten mit Textebene bekommen ihre Anmerkungen ebenso.
    func testImagePageAndRecognizedPage() throws {
        let image = try corpus.image(named: "Foto", format: .jpeg)
        var (plan, contents) = try load(image, corpus.scannedTextPDF(named: "Scan", pages: [["Rechnung"]]))
        let first = Self.everyKind()[0], second = Self.everyKind()[6]
        try plan.addAnnotation(first, to: plan.pages[0].id)
        try plan.addAnnotation(second, to: plan.pages[1].id)
        try plan.recognizeText([plan.pages[1].id])
        let cache = TextRecognitionCache()
        let source = try XCTUnwrap(plan.source(of: plan.pages[1]))
        cache[.init(source: source, page: plan.pages[1])] = RecognizedPage(lines: [
            RecognizedLine(text: "Rechnung", box: CGRect(x: 0.1, y: 0.85, width: 0.3, height: 0.03)),
        ])
        let written = try save(plan, contents, options: WriteOptions(textLayers: cache))
        XCTAssertNotNil(own(written, page: 0)[first.id.uuidString])
        XCTAssertNotNil(own(written, page: 1)[second.id.uuidString])
        XCTAssertTrue(written.page(at: 1)?.string?.contains("Rechnung") ?? false)
    }

    /// Die Prüfung bemerkt fehlende Anmerkungen.
    func testVerifierReportsMissingAnnotations() throws {
        var (plan, contents) = try load(corpus.pdf(named: "Brief", pages: 2))
        let url = corpus.url("Ohne.pdf")
        try QPDFKitWriter().compose(plan, contents: contents, to: url, options: WriteOptions())
        try plan.addAnnotation(Self.everyKind()[3], to: plan.pages[1].id)
        let expected = try PlanAssembler.assemble(plan, contents: contents)
        let failures = SaveVerifier.failures(of: url, expected: expected, plan: plan, contents: contents, password: nil)
        XCTAssertEqual(failures, [.annotationsMissing(page: 2, expected: 1, actual: 0)])
    }

    /// Notiz- und Textbox-Texte werden sicher kodiert, auch Klammern, Backslash und Zeichen außerhalb von Latin-1.
    func testTextEncoding() {
        XCTAssertEqual(AnnotationPDF.text("A"), "<FEFF0041>")
        XCTAssertEqual(AnnotationPDF.text("(\\)"), "<FEFF0028005C0029>")
        XCTAssertEqual(AnnotationPDF.text("✓"), "<FEFF2713>")
    }

    /// Text einer Textbox steht so, wie die Seite beim Anlegen angezeigt wurde.
    func testTextBoxRotationIsRecorded() throws {
        // Auf einer um 90° gedreht angezeigten Seite ist ein breiter Kasten in Seitenkoordinaten hoch.
        var box = PageAnnotation(kind: .textBox(rect: PageRect(x: 72, y: 400, width: 40, height: 200),
                                                text: "Erledigt", fontSize: 14), color: .blue)
        box.textRotation = .quarter
        let entry = try AnnotationPDF.entry(for: box)
        XCTAssertTrue(entry.dictionary.contains("/Rotate 90"))
        XCTAssertFalse(try AnnotationPDF.entry(for: Self.everyKind()[7]).dictionary.contains("/Rotate"))
        // Das Erscheinungsbild enthält den Text.
        let appearance = try XCTUnwrap(PDFDocument(data: entry.appearance))
        XCTAssertTrue(appearance.page(at: 0)?.string?.contains("Erledigt") ?? false)
    }
}
