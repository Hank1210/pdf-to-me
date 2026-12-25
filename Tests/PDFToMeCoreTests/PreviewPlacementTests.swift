import PDFKit
import XCTest
@testable import PDFToMeCore

/// Die Vorschau zeigt Anmerkungen und ausgefüllte Felder dort, wo sie in der gespeicherten Datei stehen, auch auf
/// gedrehten Seiten und bei einem Seitenausschnitt, der nicht bei 0/0 beginnt.
final class PreviewPlacementTests: XCTestCase {
    private var corpus: TestCorpus!

    override func setUpWithError() throws {
        corpus = try TestCorpus()
    }

    override func tearDown() {
        corpus.remove()
        super.tearDown()
    }

    private static let boxes = ["/MediaBox [0 0 400 600]", "/MediaBox [0 0 700 900] /CropBox [50 80 450 680]",
                                "/MediaBox [50 80 450 680]"]

    private func document(_ boxes: String, rotate: Int) throws -> WorkingDocument {
        let url = corpus.url("Placement-\(UUID().uuidString).pdf")
        let text = TestCorpus.pdfFile(objects: [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 24 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R \(boxes) /Rotate \(rotate) /Annots [4 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /F 4 /FT /Tx /T (name) /Rect [100 200 300 240] >>",
        ])
        try XCTUnwrap(text.data(using: .isoLatin1)).write(to: url)
        return try WorkingDocument(opening: url, sessionStore: nil)
    }

    /// Rechteck um alles Sichtbare auf der angezeigten Seite, in Bildpunkten.
    private func inked(_ page: PDFPage?) throws -> CGRect {
        let page = try XCTUnwrap(page)
        let bounds = page.bounds(for: .cropBox)
        let size = page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        let image = page.thumbnail(of: size, for: .cropBox)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        var result = CGRect.null
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      min(color.redComponent, color.greenComponent, color.blueComponent) < 0.5 else { continue }
                result = result.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return result
    }

    private func check(_ change: (WorkingDocument) throws -> Void) throws {
        for boxes in Self.boxes {
            for rotate in [0, 90, 180, 270] {
                let document = try document(boxes, rotate: rotate)
                try change(document)
                let folder = corpus.url("Saved-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = try SavePipeline(writer: QPDFKitWriter())
                    .save(document.plan, contents: document.contents, in: folder, baseName: "Out").url
                let shown = try inked(document.preview.document.page(at: 0))
                let written = try inked(PDFDocument(url: url)?.page(at: 0))
                let label = "\(boxes) \(rotate): \(shown) statt \(written)"
                XCTAssertFalse(shown.isNull, label)
                XCTAssertEqual(shown.minX, written.minX, accuracy: 2, label)
                XCTAssertEqual(shown.minY, written.minY, accuracy: 2, label)
                XCTAssertEqual(shown.maxX, written.maxX, accuracy: 2, label)
                XCTAssertEqual(shown.maxY, written.maxY, accuracy: 2, label)
            }
        }
    }

    func testAnnotation() throws {
        try check { document in
            try document.change {
                try $0.addAnnotation(PageAnnotation(kind: .shape(.rectangle, rect: PageRect(x: 120, y: 300, width: 90, height: 40)),
                                                    color: .red, lineWidth: 4), to: $0.pages[0].id)
            }
        }
    }

    func testFilledField() throws {
        try check { document in
            let field = try XCTUnwrap(document.formFields(on: document.plan.pages[0].id).first)
            try document.fill(field.ref, with: .text("Muster"))
        }
    }
}
