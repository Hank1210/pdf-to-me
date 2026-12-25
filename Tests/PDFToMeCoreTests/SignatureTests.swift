import AppKit
import DocKit
import PDFKit
import XCTest
@testable import PDFToMeCore

/// Sichtbare Unterschrift (Schritt 5): Bild, Plan, Sitzung, Vorschau, Schreiben und Prüfen.
final class SignatureTests: XCTestCase {
    private var corpus: TestCorpus!

    override func setUpWithError() throws {
        corpus = try TestCorpus()
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    // MARK: Hilfen

    private static let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

    /// Ein liegendes „L“: ein Strich unten über die ganze Breite, einer links über die ganze Höhe. Seitenverhältnis 2:1.
    private func artwork() throws -> SignatureArtwork {
        try SignatureArtwork(strokes: [[CGPoint(x: 10, y: 10), CGPoint(x: 190, y: 10)],
                                       [CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 90)]], color: Self.red, lineWidth: 10)
    }

    private func document(_ url: URL, password: String? = nil) throws -> WorkingDocument {
        try WorkingDocument(opening: url, password: password, sessionStore: nil)
    }

    @discardableResult
    private func sign(_ document: WorkingDocument, page: Int = 0, at rect: CGRect = CGRect(x: 100, y: 100, width: 200, height: 100),
                      with image: SignatureArtwork? = nil) throws -> PlacedSignature {
        let shown = try XCTUnwrap(document.preview.document.page(at: page))
        let signature = document.signature(try image ?? artwork(), at: rect, on: shown)
        try document.placeSignature(signature, on: document.plan.pages[page].id)
        return signature
    }

    private func save(_ document: WorkingDocument, options: WriteOptions = WriteOptions()) throws -> URL {
        let folder = corpus.url("Saved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try SavePipeline(writer: QPDFKitWriter())
            .save(document.plan, contents: document.contents, in: folder, baseName: "Out", options: options).url
    }

    /// Die Seite, wie sie angezeigt wird: Ist an einem Punkt (Anteile der Anzeige, Ursprung unten links) Rot?
    private func isRed(_ page: PDFPage?, _ x: CGFloat, _ y: CGFloat, file: StaticString = #filePath,
                       line: UInt = #line) throws -> Bool {
        let page = try XCTUnwrap(page, file: file, line: line)
        let bounds = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let image = page.thumbnail(of: size, for: .cropBox)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)), file: file, line: line)
        let color = try XCTUnwrap(bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide - 1)),
                                                 y: Int((1 - y) * CGFloat(bitmap.pixelsHigh - 1)))?
            .usingColorSpace(.sRGB), file: file, line: line)
        return color.redComponent > 0.7 && color.greenComponent < 0.4 && color.blueComponent < 0.4
    }

    /// Leere Seite mit Drehung und verschobenem Ausschnitt.
    private func page(rotate: Int, crop: String = "[0 0 400 600]", annotations: String = "", objects: [String] = [],
                      catalog: String = "") throws -> URL {
        let url = corpus.url("Page-\(UUID().uuidString).pdf")
        let text = TestCorpus.pdfFile(objects: [
            "<< /Type /Catalog /Pages 2 0 R \(catalog) >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 700 900] /CropBox \(crop) /Rotate \(rotate) "
                + "/Annots [\(annotations)] >>",
        ] + objects)
        try XCTUnwrap(text.data(using: .isoLatin1)).write(to: url)
        return url
    }

    // MARK: Bild

    func testDrawingIsCroppedToItsStrokes() throws {
        XCTAssertEqual(try artwork().size, CGSize(width: 200, height: 100))
        XCTAssertThrowsError(try SignatureArtwork(strokes: [], color: Self.red, lineWidth: 2))
        XCTAssertThrowsError(try SignatureArtwork(strokes: [[CGPoint(x: 5, y: 5)]], color: Self.red, lineWidth: 2))
    }

    /// Ein „Foto“: Papier mit Schattenverlauf und Rauschen, darauf ein blauer Strich.
    private func photo(ink: Bool, shade: Bool = true) throws -> CGImage {
        let (width, height) = (800, 500)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 7
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let paper = 235 - (shade ? Double(x) / Double(width) * 110 : 0) + Double(seed >> 29) - 4
                let onInk = ink && (200..<600).contains(x) && (240..<252).contains(y)
                let i = (y * width + x) * 4
                bytes[i] = UInt8(onInk ? paper * 0.1 : paper)
                bytes[i + 1] = UInt8(onInk ? paper * 0.15 : paper)
                bytes[i + 2] = UInt8(onInk ? paper * 0.6 : paper * 0.95)
            }
        }
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)), decode: nil, shouldInterpolate: true,
            intent: .defaultIntent))
    }

    func testPaperBecomesTransparentDespiteShadow() throws {
        let image = try SignatureImage(photo(ink: true))
        XCTAssertFalse(image.hasTransparency)
        // Zugeschnitten auf den Strich (400 × 12 Punkte plus Rand): Weder Schatten noch Rauschen zählen als Tinte.
        let cut = try image.artwork(removingBackground: true)
        XCTAssertEqual(cut.size.width / cut.size.height, 408.0 / 20, accuracy: 3)
        // Mit Hintergrund bleibt das ganze Bild.
        let whole = try image.artwork(removingBackground: false)
        XCTAssertEqual(whole.size.width / whole.size.height, 1.6, accuracy: 0.01)
    }

    func testEmptyPaperIsNoSignature() throws {
        XCTAssertThrowsError(try SignatureImage(photo(ink: false)).artwork(removingBackground: true)) {
            XCTAssertEqual($0 as? SignatureError, .nothingFound)
        }
    }

    func testTransparentImageStaysAsItIs() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(Self.red)
        context.fill(CGRect(x: 50, y: 50, width: 200, height: 20))
        let image = try SignatureImage(XCTUnwrap(context.makeImage()))
        XCTAssertTrue(image.hasTransparency)
        let artwork = try image.artwork(removingBackground: false)
        XCTAssertEqual(artwork.size.width / artwork.size.height, 208.0 / 28, accuracy: 0.1)
        let document = try document(page(rotate: 0))
        try sign(document, with: artwork)
        XCTAssertTrue(try isRed(PDFDocument(url: save(document))?.page(at: 0), 0.5, 0.25))
    }

    func testUnreadableImage() throws {
        XCTAssertThrowsError(try SignatureImage(url: corpus.notAPDF())) {
            guard case .unreadableImage = $0 as? SignatureError else { return XCTFail("\($0)") }
        }
    }

    // MARK: Plan und Sitzung

    func testPlaceAndRemoveWithUndo() throws {
        let document = try document(corpus.pdf(named: "Plan", pages: 2))
        let first = try sign(document)
        let second = try sign(document, at: CGRect(x: 100, y: 300, width: 200, height: 100))
        XCTAssertEqual(document.plan.pages[0].signatures.map(\.id), [first.id, second.id])
        try document.removeSignature(first.id)
        XCTAssertEqual(document.plan.pages[0].signatures.map(\.id), [second.id])
        try document.undo()
        XCTAssertEqual(document.plan.pages[0].signatures.map(\.id), [first.id, second.id])
        try document.undo()
        try document.undo()
        XCTAssertTrue(document.plan.pages[0].signatures.isEmpty)
        try document.redo()
        XCTAssertEqual(document.plan.pages[0].signatures.map(\.id), [first.id])
        XCTAssertNotNil(document.preview.document.page(at: 0)?.previewSignature(at: CGPoint(x: 150, y: 150)))
        XCTAssertNil(document.preview.document.page(at: 0)?.previewSignature(at: CGPoint(x: 50, y: 50)))
        XCTAssertThrowsError(try document.removeSignature(UUID()))
    }

    func testSessionNeverContainsTheImageAndLosesTheSignature() throws {
        let store = SessionStore(directory: corpus.url("Sessions"))
        let document = try WorkingDocument(opening: corpus.pdf(named: "Session", pages: 3), sessionStore: store)
        let ids = document.plan.pages.map(\.id)
        try document.change { try $0.rotate([ids[0]], by: .quarter) }
        let empty = try Data(contentsOf: store.url(for: document.plan.id)).count
        try sign(document, page: 1)
        // Unterschrieben und dann gelöscht: Auch der Verlauf enthält Seiten mit Unterschrift.
        try sign(document, page: 2)
        try document.change { try $0.remove([ids[2]]) }
        let data = try Data(contentsOf: store.url(for: document.plan.id))
        XCTAssertLessThan(data.count, empty + 4_000)
        XCTAssertNil(String(decoding: data, as: UTF8.self).range(of: "artwork"))

        let session = RestoredSession(try store.load(document.plan.id))
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(session.pagesWithLostSignatures, [ids[1]])
        let restored = try WorkingDocument(restored: session, sessionStore: store)
        XCTAssertTrue(restored.plan.pages.allSatisfy(\.signatures.isEmpty))
        // Der übrige Verlauf bleibt widerrufbar.
        XCTAssertEqual(restored.plan.undoStack.count, 2)
        try restored.undo()
        XCTAssertEqual(restored.plan.pages.map(\.id), ids)
        XCTAssertTrue(restored.plan.pages.allSatisfy(\.signatures.isEmpty))
        try restored.undo()
        XCTAssertEqual(restored.plan.pages[0].rotation, .none)
        XCTAssertFalse(restored.plan.canUndo)
        XCTAssertNoThrow(try save(restored))
    }

    // MARK: Schreiben

    /// Bei jeder Drehung der Quelle und des Plans steht die Unterschrift aufrecht an der gewählten Stelle, in der
    /// Vorschau wie in der gespeicherten Datei.
    func testUprightAtEveryRotation() throws {
        for own in [0, 90, 180, 270] {
            for added in Rotation.allCases {
                let document = try document(page(rotate: own, crop: "[50 80 450 680]"))
                try document.change { try $0.rotate([$0.pages[0].id], by: added) }
                // In der Anzeige: 40…60 % der Breite, 40…60 % der Höhe, in Seitenkoordinaten dieselben Anteile.
                try sign(document, at: CGRect(x: 50 + 160, y: 80 + 240, width: 80, height: 120))
                let written = try XCTUnwrap(PDFDocument(url: save(document)))
                for page in [document.preview.document.page(at: 0), written.page(at: 0)] {
                    let label = "\(own)+\(added.degrees)"
                    XCTAssertTrue(try isRed(page, 0.5, 0.42), "unten \(label)")
                    XCTAssertTrue(try isRed(page, 0.41, 0.5), "links \(label)")
                    XCTAssertFalse(try isRed(page, 0.5, 0.58), "oben \(label)")
                    XCTAssertFalse(try isRed(page, 0.59, 0.5), "rechts \(label)")
                }
            }
        }
    }

    func testTurnsWithThePageAfterwards() throws {
        let document = try document(page(rotate: 0))
        try sign(document, at: CGRect(x: 160, y: 240, width: 80, height: 120))
        try document.change { try $0.rotate([$0.pages[0].id], by: .quarter) }
        let written = try XCTUnwrap(PDFDocument(url: save(document)))
        // Im Uhrzeigersinn gedreht: unten liegt jetzt links, links liegt oben.
        XCTAssertTrue(try isRed(written.page(at: 0), 0.42, 0.5))
        XCTAssertTrue(try isRed(written.page(at: 0), 0.5, 0.59))
        XCTAssertFalse(try isRed(written.page(at: 0), 0.5, 0.41))
    }

    func testIsPageContentAndKeepsTheRest() throws {
        let document = try document(corpus.linkedPDF())
        let links = document.preview.document.page(at: 0)?.annotations.filter { $0.type == "Link" }.count
        let text = document.preview.document.page(at: 0)?.string
        try sign(document)
        let page = try XCTUnwrap(PDFDocument(url: save(document))?.page(at: 0))
        XCTAssertEqual(page.annotations.filter { $0.type == "Link" }.count, links)
        XCTAssertEqual(page.annotations.count, links)   // keine Anmerkung für die Unterschrift
        XCTAssertEqual(page.string, text)
    }

    func testOnlyTheSignedCopyOfAPageIsSigned() throws {
        let url = try page(rotate: 0)
        let document = try document(url)
        let source = document.plan.pages[0].source
        try document.change { try $0.insert([PageRef(source: source, index: 0)], at: 1) }
        try sign(document, page: 1)
        let written = try XCTUnwrap(PDFDocument(url: save(document)))
        XCTAssertFalse(try isRed(written.page(at: 0), 0.5, 0.175))
        XCTAssertTrue(try isRed(written.page(at: 1), 0.5, 0.175))
    }

    func testWithRecognizedTextAnnotationImagePageAndPassword() throws {
        let document = try document(corpus.image(named: "Photo", format: .png))
        try document.insertFiles([SourceLoader.load(corpus.encryptedPDF(), password: "test-password")], at: 1)
        try document.insertFiles([SourceLoader.load(corpus.scannedTextPDF(named: "Scan", pages: [["Bild"]]))], at: 0)
        try document.markForTextRecognition([document.plan.pages[0].id])
        let line = RecognizedLine(text: "Zeile 4711", box: CGRect(x: 0.1, y: 0.9, width: 0.5, height: 0.03))
        for job in document.pendingRecognition { document.recognitionCache[job.key] = RecognizedPage(lines: [line]) }
        try document.change {
            try $0.addAnnotation(PageAnnotation(kind: .shape(.rectangle, rect: PageRect(CGRect(x: 90, y: 90, width: 220, height: 120))),
                                                color: .blue), to: $0.pages[0].id)
        }
        let image = try artwork()
        for index in document.plan.pages.indices { try sign(document, page: index, with: image) }
        for reduce in [false, true] {
            let url = try save(document, options: WriteOptions(password: "geheim", textLayers: document.recognitionCache,
                                                               reduceImages: reduce))
            let written = try XCTUnwrap(PDFDocument(url: url))
            XCTAssertTrue(written.unlock(withPassword: "geheim"))
            for index in 0..<written.pageCount {
                let page = try XCTUnwrap(written.page(at: index))
                let size = page.bounds(for: .cropBox).size
                XCTAssertTrue(try isRed(page, 200 / size.width, 105 / size.height), "Seite \(index + 1)")
            }
        }
    }

    func testPhotoSignatureWithAndWithoutPaper() throws {
        let photo = try SignatureImage(photo(ink: true))
        for removing in [true, false] {
            let artwork = try photo.artwork(removingBackground: removing)
            let document = try document(corpus.pdf(named: "Photo-\(removing)", pages: 1))
            let height = 200 * artwork.size.height / artwork.size.width
            try sign(document, at: CGRect(x: 100, y: 300, width: 200, height: height), with: artwork)
            let url = try save(document)
            let size = try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            XCTAssertLessThan(size, 400_000)
        }
    }

    func testExtractingAndSplittingKeepTheSignature() throws {
        let document = try document(corpus.pdf(named: "Split", pages: 2))
        try sign(document, page: 1)
        let part = try document.plan.extracting([document.plan.pages[1].id])
        XCTAssertEqual(part.pages[0].signatures.count, 1)
        let results = Splitter.save(document.plan, contents: document.contents, parts: [SplitPart(first: 2, last: 2)],
                                    in: corpus.url(""), stem: "Teil", pipeline: SavePipeline(writer: QPDFKitWriter()))
        let url = try results[0].result.get().url
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertTrue(try isRed(page, 200 / 595, 105 / 842))
    }

    // MARK: Prüfen

    /// Schreibt den Plan, aber mit verschobener oder ohne Unterschrift.
    private struct FaultyWriter: PDFWriting {
        let shift: CGFloat?
        var capabilities: WriterCapabilities { .pageOperations }

        func compose(_ plan: DocumentPlan, contents: SourceContents, to url: URL, options: WriteOptions) throws {
            var plan = plan
            let page = plan.pages[0], signature = page.signatures[0]
            try plan.removeSignature(signature.id)
            if let shift {
                try plan.placeSignature(PlacedSignature(rect: PageRect(signature.rect.cgRect.offsetBy(dx: shift, dy: shift)),
                                                        rotation: signature.rotation, artwork: signature.artwork), on: page.id)
            }
            try QPDFKitWriter().compose(plan, contents: contents, to: url, options: options)
        }
    }

    func testMissingOrMisplacedSignatureIsNotSaved() throws {
        let document = try document(corpus.pdf(named: "Faulty", pages: 1))
        try sign(document)
        for shift in [nil, 15] as [CGFloat?] {
            XCTAssertThrowsError(try SavePipeline(writer: FaultyWriter(shift: shift)).save(
                document.plan, contents: document.contents, in: corpus.url(""), baseName: "Faulty")) {
                guard case let .verificationFailed(failures, _)? = $0 as? SaveError else { return XCTFail("\($0)") }
                XCTAssertEqual(failures, [.signaturesMissing(page: 1, count: 1)])
            }
        }
    }

    // MARK: Verdeckt

    private func widget(_ entries: String, rotate: Int = 0) throws -> WorkingDocument {
        try document(page(rotate: rotate, crop: rotate == 0 ? "[0 0 400 600]" : "[50 80 450 680]", annotations: "4 0 R", objects: [
            "<< /Type /Annot /Subtype /Widget /F 4 /T (x) /Rect [90 90 310 210] \(entries) >>",
        ], catalog: "/AcroForm << /Fields [4 0 R] /DA (/Helv 12 Tf 0 g) >>"))
    }

    func testFieldWithBackgroundCoversTheSignature() throws {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        for (entries, covered) in [("/FT /Sig", false), ("/FT /Tx", false), ("/FT /Tx /MK << /BC [0] >>", false),
                                   ("/FT /Tx /MK << /BG [1 1 1] >>", true), ("/FT /Tx /MK << /BG [0.8 0.9 1] >>", true)] {
            for rotate in [0, 90, 180, 270] {
                let document = try widget(entries, rotate: rotate)
                let page = try XCTUnwrap(document.preview.document.page(at: 0))
                let id = document.plan.pages[0].id
                XCTAssertEqual(document.isCovered(document.signature(try artwork(), at: rect, on: page), on: id), covered, entries)
                // Daneben nie.
                let beside = document.signature(try artwork(), at: rect.offsetBy(dx: 0, dy: 200), on: page)
                XCTAssertFalse(document.isCovered(beside, on: id), entries)
            }
        }
    }
}
