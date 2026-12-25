import CoreGraphics
import PDFKit

/// Eine markierte Schwärzung in der Vorschau: schwarze Flächen wie in der gespeicherten Datei. Der Text darunter ist hier
/// noch vorhanden; gedruckt und gespeichert wird deshalb nie aus der Vorschau (`Redacting.printDocument`).
public final class PreviewRedaction: PDFAnnotation {
    public let redaction: Redaction

    public init(_ redaction: Redaction) {
        self.redaction = redaction
        // Als „Square“ ohne eigene PDFKit-Interaktion, wie `PreviewAnnotation`.
        super.init(bounds: redaction.areas.map(\.cgRect).reduce(.null) { $0.union($1) }, forType: .square,
                   withProperties: nil)
        shouldPrint = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        drawOnPage(box, in: context) {
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            for area in redaction.areas { context.fill(area.cgRect) }
        }
    }
}

extension PDFPage {
    /// Die oberste Schwärzung an einem Punkt der Seite.
    public func previewRedaction(at point: CGPoint) -> PreviewRedaction? {
        annotations.reversed().lazy.compactMap { $0 as? PreviewRedaction }.first { shown in
            shown.redaction.areas.contains { $0.cgRect.contains(point) }
        }
    }
}
