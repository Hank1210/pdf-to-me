import CoreGraphics
import Foundation
import PDFKit

/// Eine eigene Anmerkung in der Vorschau. Sie zeichnet sich mit derselben Zeichnung wie das gespeicherte
/// Erscheinungsbild (`AnnotationPDF.draw`) und wird nie gespeichert: Geschrieben wird mit qpdf aus dem Plan.
public final class PreviewAnnotation: PDFAnnotation {
    /// Die Anmerkung aus dem Plan, die hier angezeigt wird.
    public let annotation: PageAnnotation
    /// Ausgewählt: mit gestricheltem Rahmen. Nur auf dem Bildschirm; gedruckt wird aus einer eigenen Vorschau.
    public var isSelected = false

    /// Abstand des Auswahlrahmens zur Anmerkung in Punkt.
    static let selectionMargin: CGFloat = 3

    public init(_ annotation: PageAnnotation, isSelected: Bool = false) {
        self.annotation = annotation
        self.isSelected = isSelected
        // Als „Square“ ohne eigene PDFKit-Interaktion; gezeichnet wird in `draw(with:in:)`. Platz für den Rahmen.
        let margin = Self.selectionMargin + 1
        super.init(bounds: annotation.bounds.insetBy(dx: -margin, dy: -margin), forType: .square,
                   withProperties: nil)
        shouldPrint = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        drawOnPage(box, in: context) {
            AnnotationPDF.draw(annotation, in: context)
            guard isSelected else { return }
            context.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.45, blue: 1, alpha: 1))
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(annotation.bounds.insetBy(dx: -Self.selectionMargin, dy: -Self.selectionMargin))
        }
    }
}

/// Gestrichelter Auswahlrahmen um eine Anmerkung aus einer Quelldatei. Nur in der Vorschau, nie gespeichert.
public final class SelectionFrame: PDFAnnotation {
    public init(around bounds: CGRect) {
        let margin = PreviewAnnotation.selectionMargin
        super.init(bounds: bounds.insetBy(dx: -margin - 1, dy: -margin - 1), forType: .square, withProperties: nil)
        shouldPrint = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        drawOnPage(box, in: context) {
            context.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.45, blue: 1, alpha: 1))
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(bounds.insetBy(dx: 1, dy: 1))
        }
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
