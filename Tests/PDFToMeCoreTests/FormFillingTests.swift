import PDFKit
import XCTest
@testable import PDFToMeCore

/// Formulare ausfüllen (Schritt 4): Felder lesen, Werte im Plan, Vorschau, Schreiben und Prüfen.
final class FormFillingTests: XCTestCase {
    private var corpus: TestCorpus!

    override func setUpWithError() throws {
        corpus = try TestCorpus()
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    // MARK: Hilfen

    private static let on = "<< /Type /XObject /Subtype /Form /BBox [0 0 18 18] /Length 18 >>\nstream\n"
        + "0 g 3 3 12 12 re f\nendstream"
    private static let off = "<< /Type /XObject /Subtype /Form /BBox [0 0 18 18] /Length 0 >>\nstream\n\nendstream"

    /// Zwei Seiten mit Feldern jeder Art. Objekt 7 ist das erste Feld.
    private func form(named name: String = "Fields", extraForm: String = "", replacing: [Int: String] = [:]) throws
        -> URL {
        func widget(_ entries: String, _ x: Int, _ y: Int, _ w: Int = 200, _ h: Int = 24) -> String {
            "<< /Type /Annot /Subtype /Widget /F 4 /Rect [\(x) \(y) \(x + w) \(y + h)] \(entries) >>"
        }
        let states = "/AP << /N << /An 5 0 R /Off 6 0 R >> >>"
        var fields = [
            /* 7 */ widget("/FT /Tx /T (name) /Ff 2 /DA (/Helv 12 Tf 0 0 1 rg) /TU (Ihr Name)", 72, 700),
            /* 8 */ widget("/FT /Tx /T (notes) /Ff 4096 /DA (/Helv 0 Tf 0 g) /V (eins\\rzwei)", 72, 600, 200, 80),
            /* 9 */ widget("/FT /Tx /T (iban) /Ff 16777216 /MaxLen 6 /MK << /BC [0] >>", 72, 560),
            /* 10 */ widget("/FT /Btn /T (agree) /AS /Off \(states)", 72, 520, 18, 18),
            /* 11 */ widget("/FT /Btn /T (bare) /MK << /BC [0] /CA (8) >>", 120, 520, 18, 18),
            /* 12 */ "<< /FT /Btn /T (kind) /Ff 49152 /V /Off /Kids [13 0 R 14 0 R] >>",
            /* 13 */ widget("/Parent 12 0 R /AS /Off /AP << /N << /M#E4nnlich 5 0 R /Off 6 0 R >> >>", 72, 480, 18, 18),
            /* 14 */ widget("/Parent 12 0 R /AS /Off /AP << /N << /Zwei 5 0 R /Off 6 0 R >> >>", 120, 480, 18, 18),
            /* 15 */ widget("/FT /Ch /T (country) /Ff 131072 /Opt [[(de) (Deutschland)] [(at) (Österreich)]]", 72, 440),
            /* 16 */ widget("/FT /Ch /T (city) /Ff 393216 /Opt [(Wien) (Graz)] /V (Graz)", 72, 400),
            /* 17 */ widget("/FT /Ch /T (tags) /Ff 2097152 /Opt [(a) (b) (c)]", 72, 330, 200, 50),
            /* 18 */ "<< /FT /Tx /T (address) /DA (/Helv 10 Tf 0 g) /Kids [19 0 R] >>",
            /* 19 */ widget("/Parent 18 0 R /T (street)", 72, 290),
            /* 20 */ widget("/FT /Tx /T (locked) /Ff 1 /V (fest)", 300, 700),
            /* 21 */ widget("/FT /Tx /T (secret) /Ff 8192", 300, 660),
            /* 22 */ widget("/FT /Btn /T (push) /Ff 65536", 300, 620),
            /* 23 */ widget("/FT /Sig /T (sign)", 300, 580),
            /* 24 */ "<< /FT /Tx /T (both) /Kids [25 0 R 26 0 R] >>",
            /* 25 */ widget("/Parent 24 0 R", 300, 540),
            /* 26 */ widget("/Parent 24 0 R", 72, 700),
            /* 27 */ widget("/FT /Tx /T (loose)", 300, 500),   // nicht im Formularverzeichnis
        ]
        for (object, body) in replacing { fields[object - 7] = body }
        let first = [7, 8, 9, 10, 11, 13, 14, 15, 16, 17, 19, 20, 21, 22, 23, 25, 27].map { "\($0) 0 R" }
        let top = [7, 8, 9, 10, 11, 12, 15, 16, 17, 18, 20, 21, 22, 23, 24].map { "\($0) 0 R" }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [\(top.joined(separator: " "))] "
                + "/DA (/Helv 12 Tf 0 g) \(extraForm) >> >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 595 842] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [\(first.joined(separator: " "))] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [26 0 R] >>",
            Self.on, Self.off,
        ] + fields
        let url = corpus.url("\(name).pdf")
        // Latin-1, damit Umlaute in PDFDocEncoding stehen.
        try XCTUnwrap(TestCorpus.pdfFile(objects: objects).data(using: .isoLatin1)).write(to: url)
        return url
    }

    private func document(_ url: URL) throws -> WorkingDocument {
        try WorkingDocument(opening: url, sessionStore: nil)
    }

    private func ref(_ document: WorkingDocument, _ name: String, page: Int = 0, widget: Int = 0) throws -> FormFieldRef {
        let matches = document.formFields(on: document.plan.pages[page].id).filter { $0.field.name == name }
        return try XCTUnwrap(matches.indices.contains(widget) ? matches[widget].ref : nil, name)
    }

    private func save(_ document: WorkingDocument, options: WriteOptions = WriteOptions()) throws -> SaveResult {
        let folder = corpus.url("Saved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try SavePipeline(writer: QPDFKitWriter())
            .save(document.plan, contents: document.contents, in: folder, baseName: "Out", options: options)
    }

    /// Werte einer gespeicherten Datei nach Feldnamen, neu gelesen.
    private func values(_ url: URL) throws -> [String: FormValue] {
        let info = FormReader.info(of: try XCTUnwrap(CGPDFDocument(url as CFURL)))
        return Dictionary(uniqueKeysWithValues: info.fields.map { ($0.name, $0.value) })
    }

    /// Anteil dunkler oder farbiger Bildpunkte in einem Bereich einer Seite, gezeichnet mit PDFKit.
    private func ink(_ page: PDFPage, in rect: CGRect) throws -> Double {
        let scale: CGFloat = 4
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(rect.width * scale), height: Int(rect.height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        page.draw(with: .mediaBox, to: context)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var count = 0
        for y in 0..<context.height {
            for x in 0..<context.width where bytes[y * context.bytesPerRow + x * 4] < 128 { count += 1 }
        }
        return Double(count) / Double(context.width * context.height)
    }

    // MARK: Lesen

    func testReadsFillableFieldsOnly() throws {
        let document = try document(form())
        let info = try XCTUnwrap(document.form(of: document.plan.sources[0].id))
        XCTAssertEqual(info.fields.map(\.name), ["name", "notes", "iban", "agree", "bare", "kind", "country", "city",
                                                 "tags", "address.street", "both"])
        XCTAssertEqual(info.field(named: "name")?.label, "Ihr Name")
        XCTAssertEqual(info.field(named: "name")?.isRequired, true)
        XCTAssertEqual(info.field(named: "notes")?.value, .text("eins\nzwei"))
        XCTAssertEqual(info.field(named: "iban")?.comb, true)
        XCTAssertEqual(info.field(named: "kind")?.widgets.map(\.onState), ["Männlich", "Zwei"])
        XCTAssertEqual(info.field(named: "country")?.kind, .choice(
            options: [.init(value: "de", label: "Deutschland"), .init(value: "at", label: "Österreich")],
            editable: false, multiple: false, list: false))
        XCTAssertEqual(info.field(named: "address.street")?.widgets[0].style.fontSize, 10)
        XCTAssertEqual(info.field(named: "both")?.widgets.map(\.page), [0, 1])
        XCTAssertFalse(info.hasScripts)
        XCTAssertFalse(info.isSigned)
        XCTAssertFalse(info.isXFAOnly)
    }

    func testReportsScriptsAndSignatures() throws {
        let scripted = try document(form(named: "Scripts", extraForm: "/CO [7 0 R]"))
        XCTAssertEqual(scripted.form(of: scripted.plan.sources[0].id)?.hasScripts, true)
        let signed = try document(form(named: "Signed", replacing: [
            23: "<< /Type /Annot /Subtype /Widget /FT /Sig /T (sign) /Rect [300 580 500 604] /V << /Type /Sig >> >>",
        ]))
        XCTAssertEqual(signed.form(of: signed.plan.sources[0].id)?.isSigned, true)
    }

    func testRecognizesXFAWithoutFields() throws {
        let url = corpus.url("XFA.pdf")
        try Data(TestCorpus.pdfFile(objects: [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [] /XFA (x) >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>",
        ]).utf8).write(to: url)
        let document = try document(url)
        let info = try XCTUnwrap(document.form(of: document.plan.sources[0].id))
        XCTAssertTrue(info.isXFAOnly)
        XCTAssertNotNil(info.notice)
    }

    /// Der Hinweis fasst alle Quellen zusammen: Ein Formular mit Skripten genügt für den Zusatz.
    func testNoticeCoversAllSources() throws {
        let document = try document(form())
        let plain = try XCTUnwrap(document.formNotice)
        try document.insertFiles([SourceLoader.load(form(named: "Scripts", extraForm: "/CO [7 0 R]"))], at: 2)
        let combined = try XCTUnwrap(document.formNotice)
        XCTAssertTrue(combined.hasPrefix(plain))
        XCTAssertGreaterThan(combined.count, plain.count)
        try document.change { try $0.remove($0.pages.map(\.id).dropLast(2)) }
        XCTAssertEqual(document.formNotice, combined)
    }

    // MARK: Ausfüllen und Speichern

    /// Jede Art von Feld, mit Umlauten und anderen Schriften: Werte in Datei und Vorschau gleich, Original unverändert.
    func testFillsEveryKindAndSaves() throws {
        let url = try form()
        let before = try Data(contentsOf: url)
        let document = try document(url)
        try document.fill(ref(document, "name"), with: .text("Jürgen Müßig Ωδ 漢字"))
        try document.fill(ref(document, "notes"), with: .text("Erste Zeile\nZweite Zeile (ä) \\"))
        try document.fill(ref(document, "iban"), with: .text("DE1234"))
        try document.fill(ref(document, "agree"), with: .state("An"))
        try document.fill(ref(document, "bare"), with: .state("Yes"))
        try document.fill(ref(document, "kind"), with: .state("Männlich"))
        try document.fill(ref(document, "country"), with: .choice(["at"]))
        try document.fill(ref(document, "city"), with: .choice(["Köln"]))
        try document.fill(ref(document, "tags"), with: .choice(["a", "c"]))
        try document.fill(ref(document, "address.street"), with: .text("Hauptstraße 1"))
        try document.fill(ref(document, "both"), with: .text("überall"))

        let expected: [String: FormValue] = [
            "name": .text("Jürgen Müßig Ωδ 漢字"), "notes": .text("Erste Zeile\nZweite Zeile (ä) \\"),
            "iban": .text("DE1234"), "agree": .state("An"), "bare": .state("Yes"), "kind": .state("Männlich"),
            "country": .choice(["at"]), "city": .choice(["Köln"]), "tags": .choice(["a", "c"]),
            "address.street": .text("Hauptstraße 1"), "both": .text("überall"),
        ]
        let result = try save(document)
        var saved = try values(result.url)
        // qpdf nimmt auch Felder auf, die in der Quelle nicht im Formularverzeichnis standen.
        XCTAssertEqual(saved.removeValue(forKey: "loose"), .text(""))
        XCTAssertEqual(saved, expected)
        XCTAssertEqual(result.warnings, [])
        XCTAssertEqual(try Data(contentsOf: url), before)

        // Sichtbar, in der Datei und in der Vorschau, auch auf der zweiten Seite.
        let written = try XCTUnwrap(PDFDocument(url: result.url))
        let original = try XCTUnwrap(PDFDocument(url: url))
        for field in try XCTUnwrap(document.form(of: document.plan.sources[0].id)).fields {
            for widget in field.widgets where field.name != "kind" || widget.onState == "Männlich" {
                let empty = try ink(XCTUnwrap(original.page(at: widget.page)), in: widget.rect)
                let saved = try ink(XCTUnwrap(written.page(at: widget.page)), in: widget.rect)
                let shown = try ink(XCTUnwrap(document.preview.document.page(at: widget.page)), in: widget.rect)
                // Diese zeigen schon in der Quelle Text.
                if !["notes", "city", "tags"].contains(field.name) { XCTAssertGreaterThan(saved, empty + 0.002, field.name) }
                // PDFKit zeichnet Felder der Datei etwas anders; in der Vorschau steht das gespeicherte Bild.
                XCTAssertEqual(shown, saved, accuracy: 0.03, field.name)
            }
        }
        // Die Datei bleibt ausfüllbar: noch einmal öffnen und ändern.
        let reopened = try self.document(result.url)
        try reopened.fill(ref(reopened, "name"), with: .text("Zweite Fassung"))
        try reopened.fill(ref(reopened, "kind", widget: 1), with: .state("Zwei"))
        try reopened.fill(ref(reopened, "agree"), with: .state(nil))
        let second = try values(save(reopened).url)
        XCTAssertEqual(second["name"], .text("Zweite Fassung"))
        XCTAssertEqual(second["kind"], .state("Zwei"))
        XCTAssertEqual(second["agree"], .state(nil))
        XCTAssertEqual(second["both"], .text("überall"))
    }

    func testProtectedFileWithRotatedPageKeepsValues() throws {
        let document = try document(form())
        try document.change { try $0.rotate([$0.pages[0].id], by: .quarter) }
        try document.fill(ref(document, "name"), with: .text("geschützt"))
        let url = try save(document, options: WriteOptions(password: "test-password")).url
        let file = try XCTUnwrap(CGPDFDocument(url as CFURL))
        XCTAssertTrue(file.unlockWithPassword("test-password"))
        XCTAssertEqual(FormReader.info(of: file).field(named: "name")?.value, .text("geschützt"))
    }

    /// Zwei Dateien mit gleichen Feldnamen behalten beim Zusammenführen ihre eigenen Werte.
    func testMergedFormsWithTheSameNamesKeepTheirOwnValues() throws {
        let document = try document(form(named: "A"))
        try document.insertFiles([SourceLoader.load(form(named: "B", extraForm: "/Q 1"))], at: 2)
        try document.fill(ref(document, "name", page: 0), with: .text("Erste"))
        try document.fill(ref(document, "name", page: 2), with: .text("Zweite"))
        try document.fill(ref(document, "agree", page: 2), with: .state("An"))
        XCTAssertEqual(document.value(of: try ref(document, "name", page: 0)), .text("Erste"))
        XCTAssertEqual(document.value(of: try ref(document, "agree", page: 0)), .state(nil))
        let file = try XCTUnwrap(CGPDFDocument(save(document).url as CFURL))
        let texts = try [1, 3].map { number in
            FormReader.fields(on: try XCTUnwrap(file.page(at: number))).first { $0.name.hasPrefix("name") }?.value
        }
        XCTAssertEqual(texts, [.text("Erste"), .text("Zweite")])
    }

    /// Extrahieren nimmt die Werte mit; dieselbe Datei zweimal im Plan hat zwei unabhängige Formulare.
    func testExtractingAndInsertingTheSameFileTwice() throws {
        let url = try form()
        let document = try document(url)
        try document.fill(ref(document, "both"), with: .text("geteilt"))
        let part = try document.plan.extracting([document.plan.pages[1].id])
        let folder = corpus.url("Part")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = try SavePipeline(writer: QPDFKitWriter())
            .save(part, contents: document.contents, in: folder, baseName: "Part").url
        XCTAssertEqual(try values(saved)["both"], .text("geteilt"))

        try document.insertFiles([SourceLoader.load(url)], at: 2)
        XCTAssertEqual(document.value(of: try ref(document, "both", page: 2)), .text(""))
        _ = try save(document)
    }

    /// Ein Feld auf zwei Seiten bleibt ein Feld, und Felder unter einem gemeinsamen Elternfeld behalten ihren Namen.
    /// Bis 1.1.0 ließen sich solche Formulare nicht speichern.
    func testFieldsOnSeveralPagesStayTogether() throws {
        let widget = "/Type /Annot /Subtype /Widget /F 4 /FT /Tx"
        let url = corpus.url("Tree.pdf")
        try Data(TestCorpus.pdfFile(objects: [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [6 0 R] /DA (/Helv 12 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 595 842] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [7 0 R 10 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [8 0 R 11 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [12 0 R] >>",
            "<< /T (form1) /Kids [7 0 R 8 0 R 9 0 R] >>",
            "<< \(widget) /T (a) /Parent 6 0 R /Rect [72 600 272 624] >>",
            "<< \(widget) /T (b) /Parent 6 0 R /Rect [72 600 272 624] >>",
            "<< /T (shared) /FT /Tx /Parent 6 0 R /Kids [10 0 R 11 0 R 12 0 R] >>",
            "<< \(widget) /Parent 9 0 R /Rect [72 500 272 524] >>",
            "<< \(widget) /Parent 9 0 R /Rect [72 500 272 524] >>",
            "<< \(widget) /Parent 9 0 R /Rect [72 500 272 524] >>",
        ]).utf8).write(to: url)
        let document = try document(url)
        try document.fill(ref(document, "form1.a"), with: .text("VertraulichA"))
        try document.fill(ref(document, "form1.b", page: 1), with: .text("B"))
        try document.fill(ref(document, "form1.shared", page: 2), with: .text("S"))
        let saved = try save(document).url
        XCTAssertEqual(try values(saved), ["form1.a": .text("VertraulichA"), "form1.b": .text("B"),
                                           "form1.shared": .text("S")])
        let info = FormReader.info(of: try XCTUnwrap(CGPDFDocument(saved as CFURL)))
        XCTAssertEqual(info.field(named: "form1.shared")?.widgets.map(\.page), [0, 1, 2])

        // Nur die letzten Seiten: Die Eingabe der ersten steht nirgends mehr in der Datei.
        let part = try document.plan.extracting(document.plan.pages.dropFirst().map(\.id))
        let folder = corpus.url("Part")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let extracted = try SavePipeline(writer: QPDFKitWriter())
            .save(part, contents: document.contents, in: folder, baseName: "Part", options: WriteOptions(compact: false)).url
        XCTAssertEqual(FormFields.names(at: extracted, password: nil), ["form1", "b", "form1.b", "shared", "form1.shared"])
        XCTAssertEqual(try values(extracted), ["form1.b": .text("B"), "form1.shared": .text("S")])
    }

    /// Zwei Dateien mit gleichen Feldnamen lassen sich auch ohne Eingaben speichern (bis 1.1.0 nicht).
    func testMergingFormsWithTheSameNamesSaves() throws {
        let document = try document(corpus.formPDF(named: "A"))
        try document.insertFiles([SourceLoader.load(corpus.formPDF(named: "B"))], at: 1)
        let names = FormFields.names(at: try save(document).url, password: nil)
        XCTAssertEqual(names.count, 4)
    }

    // MARK: Plan

    func testUndoRedoAndReturningToTheOriginalValue() throws {
        let document = try document(form())
        let notes = try ref(document, "notes")
        try document.fill(notes, with: .text("neu"))
        XCTAssertEqual(document.plan.undoStack.count, 1)
        try document.undo()
        XCTAssertEqual(document.value(of: notes), .text("eins\nzwei"))
        try document.redo()
        XCTAssertEqual(document.value(of: notes), .text("neu"))
        try document.fill(notes, with: .text("eins\nzwei"))
        XCTAssertTrue(document.plan.sources[0].formValues.isEmpty)
        let steps = document.plan.undoStack.count
        try document.fill(notes, with: .text("eins\nzwei"))
        XCTAssertEqual(document.plan.undoStack.count, steps)
    }

    func testRejectsValuesThatDoNotFit() throws {
        let document = try document(form())
        XCTAssertThrowsError(try document.fill(ref(document, "iban"), with: .text("zu lang!")))
        XCTAssertThrowsError(try document.fill(ref(document, "country"), with: .choice(["fr"])))
        XCTAssertThrowsError(try document.fill(ref(document, "agree"), with: .state("Anders")))
        XCTAssertThrowsError(try document.fill(ref(document, "name"), with: .state("An")))
        XCTAssertTrue(document.plan.undoStack.isEmpty)
        let iban = try XCTUnwrap(document.formField(ref(document, "iban"))).field
        XCTAssertEqual(iban.value(forTyped: "12\n34567"), .text("12 345"))
        let country = try XCTUnwrap(document.formField(ref(document, "country"))).field
        XCTAssertEqual(country.value(forTyped: "Österreich"), .choice(["at"]))
    }

    func testClickingButtons() throws {
        let document = try document(form())
        XCTAssertEqual(document.toggledValue(of: try ref(document, "agree")), .state("An"))
        try document.fill(ref(document, "agree"), with: .state("An"))
        XCTAssertEqual(document.toggledValue(of: try ref(document, "agree")), .state(nil))
        try document.fill(ref(document, "kind"), with: .state("Männlich"))
        XCTAssertNil(document.toggledValue(of: try ref(document, "kind")))
        XCTAssertEqual(document.toggledValue(of: try ref(document, "kind", widget: 1)), .state("Zwei"))
    }

    func testTabOrderCrossesPagesAndWraps() throws {
        let document = try document(form())
        var names: [String] = []
        var current: FormFieldRef?
        for _ in 0..<8 {
            current = document.nextTextField(after: current)
            names.append(try XCTUnwrap(current.flatMap(document.formField)).field.name)
        }
        XCTAssertEqual(names, ["name", "notes", "iban", "city", "address.street", "both", "both", "name"])
        XCTAssertEqual(document.nextTextField(after: try ref(document, "name"), backwards: true),
                       try ref(document, "both", page: 1))
    }

    /// Eingaben überstehen einen Absturz; Sitzungen ohne Formular bleiben unverändert lesbar.
    func testSessionKeepsValues() throws {
        let document = try document(form())
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(document.plan), as: UTF8.self).contains("formValues"))
        try document.fill(ref(document, "name"), with: .text("Größe"))
        try document.fill(ref(document, "agree"), with: .state("An"))
        let plan = try JSONDecoder().decode(DocumentPlan.self, from: JSONEncoder().encode(document.plan))
        XCTAssertEqual(plan, document.plan)
        XCTAssertFalse("\(plan.sources[0])".contains("Größe"))
        var dumped = ""
        dump(plan.sources[0], to: &dumped)
        XCTAssertFalse(dumped.contains("Größe"))
        let restored = try WorkingDocument(restored: RestoredSession(plan), sessionStore: nil)
        XCTAssertEqual(restored.value(of: try ref(restored, "name")), .text("Größe"))
        try restored.undo()
        XCTAssertEqual(restored.value(of: try ref(restored, "agree")), .state(nil))
    }

    // MARK: Prüfen

    func testCheckFindsMissingValues() throws {
        let document = try document(form())
        let empty = try save(document).url
        try document.fill(ref(document, "name"), with: .text("fehlt"))
        try document.fill(ref(document, "both"), with: .text("fehlt"))
        let failures = SaveVerifier.failures(of: empty, expected: document.preview, plan: document.plan,
                                             contents: document.contents, password: nil)
        XCTAssertEqual(failures, [.formValuesMissing(page: 1, count: 2), .formValuesMissing(page: 2, count: 1)])
    }

    func testEmptyRequiredFieldsAreOnlyAHint() throws {
        let document = try document(form())
        XCTAssertEqual(try save(document).warnings, [])
        try document.fill(ref(document, "iban"), with: .text("1"))
        XCTAssertEqual(try save(document).warnings, [.requiredFieldsEmpty(count: 1)])
    }
}
