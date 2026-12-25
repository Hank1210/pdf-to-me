import CoreGraphics
import PDFKit

/// Eine gesetzte Unterschrift in der Vorschau. Zeigt genau das Bild, das der Writer in die Seite schreibt, und wird
/// selbst nie gespeichert.
public final class PreviewSignature: PDFAnnotation {
    public let signature: PlacedSignature

    init(_ signature: PlacedSignature) {
        self.signature = signature
        // Als „Square“ ohne eigene PDFKit-Interaktion, wie `PreviewAnnotation`.
        super.init(bounds: signature.rect.cgRect, forType: .square, withProperties: nil)
        shouldPrint = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        drawOnPage(box, in: context) { signature.draw(in: context) }
    }
}

extension PDFPage {
    /// Die oberste Unterschrift an einem Punkt der Seite.
    public func previewSignature(at point: CGPoint) -> PreviewSignature? {
        annotations.reversed().lazy.compactMap { $0 as? PreviewSignature }.first { $0.bounds.contains(point) }
    }
}
