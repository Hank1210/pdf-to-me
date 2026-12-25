import CoreGraphics
import Foundation
import PDFKit

/// Ein ausgefülltes Text- oder Auswahlfeld in der Vorschau. Zeigt genau das Erscheinungsbild, das der Writer speichert
/// (`FormFieldPDF`), und wird selbst nie gespeichert.
final class FilledField: PDFAnnotation {
    private let appearance: CGPDFPage

    private init(_ appearance: CGPDFPage, rect: CGRect) {
        self.appearance = appearance
        // Als „Square“ ohne eigene PDFKit-Interaktion, wie `PreviewAnnotation`.
        super.init(bounds: rect, forType: .square, withProperties: nil)
        shouldPrint = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: bounds.minX, y: bounds.minY)
        context.drawPDFPage(appearance)
        context.restoreGState()
    }

    /// Die ausgefüllten Felder einer Quellseite mit ihrer Position in `/Annots`. Kästchen und Optionsfelder nicht: Ihr
    /// Bild kommt aus der Datei, und PDFKit zeigt es richtig an.
    static func fields(_ source: SourceFile, content: LoadedSource.Content?, pageIndex: Int) throws
        -> [(index: Int, field: FilledField)] {
        guard !source.formValues.isEmpty, let form = FormReader.info(source: source, content: content) else { return [] }
        var result: [(index: Int, field: FilledField)] = []
        for field in form.fields {
            guard let value = source.formValues[field.name] else { continue }
            if case .state = value { continue }
            for widget in field.widgets where widget.page == pageIndex {
                let data = try FormFieldPDF.appearance(of: field, widget: widget, value: value)
                guard let provider = CGDataProvider(data: data as CFData),
                      let page = CGPDFDocument(provider)?.page(at: 1)
                else { throw AnnotationPDFError.emptyAppearance }
                result.append((widget.index, FilledField(page, rect: widget.rect)))
            }
        }
        return result
    }
}

/// Zarte Tönung über einem ausfüllbaren Feld, damit man es auf der Seite findet. Nur auf dem Bildschirm, nie gedruckt
/// oder gespeichert.
public final class FieldHighlight: PDFAnnotation {
    public init(_ rect: CGRect) {
        super.init(bounds: rect, forType: .square, withProperties: nil)
        shouldPrint = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.45, blue: 1, alpha: 0.13))
        context.fill(bounds)
        context.restoreGState()
    }
}
