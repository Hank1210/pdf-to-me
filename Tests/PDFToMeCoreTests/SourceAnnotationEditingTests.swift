import PDFKit
import XCTest
@testable import PDFToMeCore

/// Anmerkungen aus anderen Programmen bearbeiten (Schritt 3e): umwandeln, ersetzen, Autor, Datum und Antworten behalten.
final class SourceAnnotationEditingTests: XCTestCase {
    private var corpus: TestCorpus!
    private let date = Date(timeIntervalSince1970: 1_800_000_000)   // 15.01.2027, 08:00 UTC

    override func setUpWithError() throws {
        corpus = try TestCorpus()
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    // MARK: Hilfen

    /// Eine Seite mit den angegebenen Anmerkungen; Objekt 5 ist die erste.
    private func document(_ annotations: [String]) throws -> WorkingDocument {
        let refs = annotations.indices.map { "\($0 + 5) 0 R" }.joined(separator: " ")
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Annots [\(refs)] >>",
            "<< /Length 0 >>\nstream\n\nendstream",
        ] + annotations.map { "<< /Type /Annot \($0) >>" }
        let url = corpus.url("Source-\(UUID().uuidString).pdf")
        try Data(TestCorpus.pdfFile(objects: objects).utf8).write(to: url)
        return try WorkingDocument(opening: url, sessionStore: nil)
    }

    private func ref(_ document: WorkingDocument, _ index: Int) -> SourceAnnotationRef {
        SourceAnnotationRef(page: document.plan.pages[0].id, index: index)
    }

    private func convert(_ annotation: String) throws -> Result<PageAnnotation, NotEditable> {
        let document = try document([annotation])
        return document.editableSourceAnnotation(ref(document, 0))
    }

    private func save(_ document: WorkingDocument) throws -> URL {
        let folder = corpus.url("Saved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try SavePipeline(writer: QPDFKitWriter())
            .save(document.plan, contents: document.contents, in: folder, baseName: "Out", options: WriteOptions()).url
    }

    private func entries(_ url: URL) throws -> [SourceAnnotations.Entry] {
        let file = try XCTUnwrap(CGPDFDocument(url as CFURL))
        return SourceAnnotations.entries(of: try XCTUnwrap(file.page(at: 1)))
    }

    private static let quads = "/QuadPoints [72 762 240 762 72 738 240 738]"
    private static let highlight = "/Subtype /Highlight /Rect [72 738 240 762] /C [1 1 0] \(quads)"

    /// Notiz mit Popup, Antwort darauf mit Popup, Antwort auf die Antwort.
    private func thread() throws -> WorkingDocument {
        try document([
            "/Subtype /Text /Rect [400 780 420 800] /Contents (Bitte pruefen) /T (Reviewer) /C [1 0 0] "
                + "/CreationDate (D:20260102030405+01'00') /M (D:20260102030405+01'00') /Popup 6 0 R",
            "/Subtype /Popup /Rect [420 700 580 780] /Parent 5 0 R",
            "/Subtype /Text /Rect [400 780 420 800] /Contents (Erledigt) /T (Autor) /IRT 5 0 R /RT /R /Popup 8 0 R",
            "/Subtype /Popup /Rect [420 620 580 700] /Parent 7 0 R",
            "/Subtype /Text /Rect [400 780 420 800] /Contents (Danke) /T (Reviewer) /IRT 7 0 R",
        ])
    }

    // MARK: Umwandeln

    func testEveryKnownKindIsConverted() throws {
        let markup = try convert(Self.highlight + " /CA 0.5 /Contents (Zeile 1\\rZeile 2) /T (Reviewer) "
            + "/CreationDate (D:20260102030405Z)").get()
        XCTAssertEqual(markup.kind, .markup(.highlight, lines: [PageRect(x: 72, y: 738, width: 168, height: 24)]))
        XCTAssertEqual(markup.color, AnnotationColor(red: 1, green: 1, blue: 0, alpha: 0.5))
        XCTAssertEqual(markup.comment, "Zeile 1\nZeile 2")
        XCTAssertEqual(markup.author, "Reviewer")
        XCTAssertEqual(markup.creationDate, "D:20260102030405Z")
        XCTAssertEqual(markup.replacesSource, 0)

        for (subtype, style) in [("Underline", PageAnnotation.MarkupStyle.underline), ("StrikeOut", .strikeOut)] {
            guard case let .markup(found, _) = try convert("/Subtype /\(subtype) /Rect [72 738 240 762] /C [0 0 0 1] "
                + Self.quads).get().kind else { return XCTFail(subtype) }
            XCTAssertEqual(found, style)
        }

        let note = try convert("/Subtype /Text /Rect [400 780 424 804] /Contents (Hallo)").get()
        XCTAssertEqual(note.kind, .note(at: PagePoint(x: 400, y: 804), text: "Hallo"))
        XCTAssertEqual(note.color, .yellow)
        XCTAssertNil(note.comment)

        let ink = try convert("/Subtype /Ink /Rect [10 10 50 50] /C [0] /InkList [[10 10 50 50] [20 20 30 30]] "
            + "/BS << /W 3 >>").get()
        XCTAssertEqual(ink.kind, .ink(strokes: [[PagePoint(x: 10, y: 10), PagePoint(x: 50, y: 50)],
                                                [PagePoint(x: 20, y: 20), PagePoint(x: 30, y: 30)]]))
        XCTAssertEqual(ink.lineWidth, 3)

        // Die Linie liegt innerhalb von /Rect, nach Abzug von /RD.
        let shape = try convert("/Subtype /Circle /Rect [100 100 200 180] /C [1 0 0] /RD [1 2 3 4] /Border [0 0 4]").get()
        XCTAssertEqual(shape.kind, .shape(.ellipse, rect: PageRect(x: 103, y: 104, width: 92, height: 70)))
        XCTAssertEqual(shape.lineWidth, 4)

        let box = try convert("/Subtype /FreeText /Rect [72 500 272 540] /Contents (Randnotiz) /Rotate 90 "
            + "/DA (0 0 1 rg /Helv 12 Tf) /BS << /W 0 >>").get()
        XCTAssertEqual(box.kind, .textBox(rect: PageRect(x: 72, y: 500, width: 200, height: 40), text: "Randnotiz",
                                          fontSize: 12))
        XCTAssertEqual(box.color, AnnotationColor(red: 0, green: 0, blue: 1))
        XCTAssertEqual(box.textRotation, .quarter)
    }

    func testWhatWouldBeLostStaysAsItIs() throws {
        let square = "/Subtype /Square /Rect [100 100 200 180] /C [1 0 0]"
        let box = "/Subtype /FreeText /Rect [72 500 272 540] /Contents (Text)"
        let cases: [(String, NotEditable)] = [
            ("/Subtype /Stamp /Rect [10 10 50 50]", .unsupportedKind),
            ("/Subtype /Squiggly /Rect [72 738 240 762] /C [1 0 0] \(Self.quads)", .unsupportedKind),
            ("/Subtype /Text /Rect [10 10 30 30] /State (Accepted) /StateModel (Review)", .status),
            (Self.highlight + " /F 128", .locked),
            (Self.highlight + " /F 2", .incomplete),
            (square + " /IC [1 1 0]", .filled),
            (square + " /BS << /W 1 /S /D /D [3 3] >>", .border),
            (square + " /Border [0 0 1 [3 2]]", .border),
            (square + " /BE << /S /C /I 1 >>", .border),
            (square + " /BS << /W 0 >>", .incomplete),
            (box, .incomplete),
            (box + " /DA (/Helv 0 Tf 0 g)", .incomplete),
            (box + " /DA (/Helv 12 Tf 0 g) /Q 1", .formattedText),
            (box + " /DA (/HeBo 12 Tf 0 g)", .formattedText),
            (box + " /DA (/Helv 12 Tf 0 g) /C [1 1 0]", .filled),
            (box + " /DA (/Helv 12 Tf 0 g) /BS << /W 1 >>", .border),
            (box + " /DA (/Helv 12 Tf 0 g) /CL [1 1 2 2]", .unsupportedKind),
            ("/Subtype /Highlight /Rect [0 0 100 100] /C [1 1 0]", .incomplete),
            ("/Subtype /Highlight /Rect [0 0 100 100] /C [1 1 0] /QuadPoints [0 50 50 100 20 0 100 60]", .slanted),
            ("/Subtype /Underline /Rect [0 0 20 100] /C [1 0 0] /QuadPoints [0 0 0 100 20 0 20 100]", .slanted),
            (Self.highlight + " /Contents (fett) /RC (<body><p><b>fett</b></p></body>)", .formattedText),
        ]
        for (annotation, reason) in cases {
            XCTAssertEqual(try convert(annotation), .failure(reason), annotation)
            XCTAssertFalse(reason.message.isEmpty)
        }
    }

    /// Acrobat schreibt formatierten Text auch zu schlichten Kommentaren.
    func testPlainRichTextIsNotFormatting() {
        let plain = "<body xmlns=\"http://www.w3.org/1999/xhtml\"><p dir=\"ltr\"><span style=\"font-size:10.5pt;"
            + "text-align:left;color:#000000;font-weight:normal;font-style:normal\">Text</span></p></body>"
        XCTAssertFalse(AnnotationConversion.hasFormatting(plain, freeText: false))
        XCTAssertFalse(AnnotationConversion.hasFormatting(plain, freeText: true))
        let twoColors = plain + "<span style=\"font-size:10.5pt;color:#FF0000\">rot</span>"
        XCTAssertFalse(AnnotationConversion.hasFormatting(twoColors, freeText: false))
        XCTAssertTrue(AnnotationConversion.hasFormatting(twoColors, freeText: true))
    }

    // MARK: Bearbeiten

    func testEditKeepsAuthorDateAndReplies() throws {
        let document = try thread()
        let original = document.plan
        var edited = try document.editableSourceAnnotation(ref(document, 0)).get()
        edited.text = "Bitte nochmal pruefen"
        try document.replaceSourceAnnotation(ref(document, 0), with: edited, date: date)
        XCTAssertEqual(document.plan.undoStack.count, 1)
        XCTAssertEqual(document.plan.pages[0].removedSourceAnnotations, [0, 1])
        XCTAssertNil(document.preview.shownAnnotation(ref(document, 0)))
        XCTAssertNotNil(document.preview.shownAnnotation(ref(document, 2)))
        // Die Sitzung enthält alles.
        XCTAssertEqual(try JSONDecoder().decode(DocumentPlan.self, from: JSONEncoder().encode(document.plan)),
                       document.plan)

        let url = try save(document)
        let written = try entries(url)
        XCTAssertEqual(written.map(\.subtype), ["Text", "Popup", "Text", "Text"])
        let note = try XCTUnwrap(written.firstIndex { $0.contents == "Bitte nochmal pruefen" })
        XCTAssertEqual(written[note].author, "Reviewer")
        XCTAssertNil(written[note].inReplyTo)
        XCTAssertEqual(written[0].contents, "Erledigt")
        XCTAssertEqual(written[0].inReplyTo, note)
        XCTAssertEqual(written[2].inReplyTo, 0)

        // Neu geöffnet: wieder eigen, mit Autor, Erstellungsdatum und neuem Änderungsdatum.
        let reopened = try WorkingDocument(opening: url, sessionStore: nil)
        let own = try XCTUnwrap(reopened.plan.pages[0].annotations.first)
        XCTAssertEqual(own.creationDate, "D:20260102030405+01'00'")
        XCTAssertEqual(own.modificationDate, "D:20270115080000Z")
        // Erneut geändert und gespeichert: Die Antwort folgt wieder.
        var again = own
        again.color = .blue
        try reopened.changeAnnotation(again, date: date)
        let second = try entries(save(reopened))
        XCTAssertEqual(second[0].inReplyTo, second.firstIndex { $0.contents == "Bitte nochmal pruefen" })

        try document.undo()
        XCTAssertEqual(document.plan.pages, original.pages)
        XCTAssertNotNil(document.preview.shownAnnotation(ref(document, 0)))
    }

    /// Eine Antwort bearbeiten: Sie bleibt Antwort, auch wenn der Kommentar selbst ebenfalls bearbeitet ist.
    func testEditedReplyStaysAReply() throws {
        let document = try thread()
        var reply = try document.editableSourceAnnotation(ref(document, 2)).get()
        reply.text = "Fast erledigt"
        try document.replaceSourceAnnotation(ref(document, 2), with: reply, date: date)
        let once = try entries(save(document))
        let position = try XCTUnwrap(once.firstIndex { $0.contents == "Fast erledigt" })
        XCTAssertEqual(once[position].inReplyTo, once.firstIndex { $0.contents == "Bitte pruefen" })
        XCTAssertEqual(once.first { $0.contents == "Danke" }?.inReplyTo, position)

        let note = try document.editableSourceAnnotation(ref(document, 0)).get()
        try document.replaceSourceAnnotation(ref(document, 0), with: note.moved(dx: -50, dy: 0), date: date)
        let twice = try entries(save(document))
        XCTAssertEqual(twice.first { $0.contents == "Fast erledigt" }?.inReplyTo,
                       twice.firstIndex { $0.contents == "Bitte pruefen" })
    }

    /// Löschen nimmt Antworten mit, egal ob Kommentar oder Antwort schon bearbeitet wurden.
    func testDeletingTakesTheWholeThread() throws {
        for edits in [[0], [2], [0, 2]] {
            let document = try thread()
            for index in edits {
                let annotation = try document.editableSourceAnnotation(ref(document, index)).get()
                try document.replaceSourceAnnotation(ref(document, index), with: annotation, date: date)
            }
            let before = document.plan.pages
            if let own = document.plan.pages[0].annotations.first(where: { $0.replacesSource == 0 }) {
                try document.removeAnnotation(own.id)
            } else {
                XCTAssertTrue(try document.removeSourceAnnotation(ref(document, 0)))
            }
            XCTAssertTrue(document.plan.pages[0].annotations.isEmpty, "\(edits)")
            XCTAssertEqual(document.plan.pages[0].removedSourceAnnotations, [0, 1, 2, 3, 4], "\(edits)")
            XCTAssertEqual(try entries(save(document)).count, 0)
            try document.undo()
            XCTAssertEqual(document.plan.pages, before)
        }
    }

    /// Bearbeitet und wieder an dieselbe Stelle gelegt, sieht der Ersatz aus wie das Original; die Prüfung darf ihn
    /// nicht für ein Überbleibsel halten.
    func testReplacementThatLooksLikeTheOriginalPassesTheCheck() throws {
        let document = try document(["/Subtype /Highlight /Rect [71 737 241 763] /C [1 1 0] \(Self.quads)"])
        var annotation = try document.editableSourceAnnotation(ref(document, 0)).get()
        annotation.color = .green
        try document.replaceSourceAnnotation(ref(document, 0), with: annotation, date: date)
        XCTAssertEqual(try entries(save(document)).count, 1)
    }

    func testVerifierReportsDetachedReplies() throws {
        let document = try thread()
        let annotation = try document.editableSourceAnnotation(ref(document, 0)).get()
        try document.replaceSourceAnnotation(ref(document, 0), with: annotation, date: date)
        // Eine Fassung, in der die neue Anmerkung nichts von der ersetzten weiß.
        var page = document.plan.pages[0]
        page.annotations[0].replacesSource = nil
        let broken = try DocumentPlan(sources: document.plan.sources, pages: [page])
        let url = corpus.url("Detached.pdf")
        try QPDFKitWriter().compose(broken, contents: document.contents, to: url, options: WriteOptions())
        let failures = SaveVerifier.failures(of: url, expected: document.preview, plan: document.plan,
                                             contents: document.contents, password: nil)
        XCTAssertEqual(failures, [.repliesDetached(page: 1, count: 1)])
    }

    // MARK: Eigene Anmerkungen

    func testOwnMarkupCanCarryAComment() throws {
        let document = try document([Self.highlight])
        var annotation = PageAnnotation(kind: .shape(.rectangle, rect: PageRect(x: 100, y: 100, width: 80, height: 40)),
                                        color: .red)
        annotation.comment = "Hier fehlt etwas – ä€"
        try document.change { try $0.addAnnotation(annotation, to: $0.pages[0].id) }
        try document.changeAnnotation(annotation.moved(dx: 1, dy: 1), date: date)
        // Eigene Anmerkungen verraten weder Autor noch Zeitpunkt.
        XCTAssertNil(document.plan.pages[0].annotations[0].modificationDate)
        let url = try save(document)
        XCTAssertEqual(try entries(url).last?.contents, annotation.comment)
        XCTAssertNil(try entries(url).last?.author)
        let reopened = try WorkingDocument(opening: url, sessionStore: nil)
        XCTAssertEqual(reopened.plan.pages[0].annotations.map(\.comment), [annotation.comment])
    }

    /// Nach dem Umwandeln passt der ganze Text in den Kasten, in jeder Richtung.
    func testTextBoxGrowsUntilItsTextFits() {
        for rotation in Rotation.allCases {
            let turned = rotation == .quarter || rotation == .threeQuarters
            let box = PageRect(x: 200, y: 200, width: turned ? 14 : 100, height: turned ? 100 : 14)
            let annotation = PageAnnotation(
                kind: .textBox(rect: box, text: "Ein Text, der über mehrere Zeilen läuft", fontSize: 12),
                color: .black, textRotation: rotation)
            guard case let .textBox(rect, _, _) = AnnotationPDF.fittingText(annotation).kind else { return XCTFail() }
            XCTAssertGreaterThan(turned ? rect.width : rect.height, 28)
            XCTAssertEqual(turned ? rect.height : rect.width, 100)
            // Der Anfang des Textes bleibt, wo er war.
            switch rotation {
            case .none: XCTAssertEqual(rect.y + rect.height, 214, accuracy: 0.001)
            case .quarter: XCTAssertEqual(rect.x, 200)
            case .half: XCTAssertEqual(rect.y, 200)
            case .threeQuarters: XCTAssertEqual(rect.x + rect.width, 214, accuracy: 0.001)
            }
        }
    }

    func testOldSessionsStayReadable() throws {
        let annotation = PageAnnotation(kind: .note(at: PagePoint(x: 1, y: 2), text: "x"), color: .yellow)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(annotation), encoding: .utf8))
        for key in ["comment", "author", "creationDate", "modificationDate", "replacesSource"] {
            XCTAssertFalse(json.contains(key))
        }
        XCTAssertEqual(try JSONDecoder().decode(PageAnnotation.self, from: Data(json.utf8)), annotation)
    }
}
