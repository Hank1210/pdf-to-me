import CoreGraphics
import Foundation
import PDFKit

/// Eine eigene Anmerkung in der Vorschau. Sie zeichnet sich mit derselben Zeichnung wie das gespeicherte
/// Erscheinungsbild (`AnnotationPDF.draw`) und wird nie gespeichert: Geschrieben wird mit qpdf aus dem Plan.
public final class PreviewAnnotation: PDFAnnotation {
    /// Die Anmerkung aus dem Plan, die hier angezeigt wird.
    public let annotation: PageAnnotation

    public init(_ annotation: PageAnnotation) {
        self.annotation = annotation
        // Als „Square“ ohne eigene PDFKit-Interaktion; gezeichnet wird in `draw(with:in:)`.
        super.init(bounds: annotation.bounds.insetBy(dx: -1, dy: -1), forType: .square, withProperties: nil)
        shouldPrint = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        AnnotationPDF.draw(annotation, in: context)
    }
}

extension PDFPage {
    /// Die oberste eigene Anmerkung an einem Punkt der Seite, mit etwas Spielraum für dünne Striche.
    public func previewAnnotation(at point: CGPoint) -> PreviewAnnotation? {
        annotations.reversed().compactMap { $0 as? PreviewAnnotation }.first {
            $0.annotation.bounds.insetBy(dx: -4, dy: -4).contains(point)
        }
    }
}
