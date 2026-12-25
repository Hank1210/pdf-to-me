import CoreGraphics
import PDFKit

extension PDFAnnotation {
    /// Zeichnet in Seitenkoordinaten. PDFKit übergibt den Kontext in den Koordinaten der Anzeige: Ohne diese Umrechnung
    /// sitzt alles daneben, sobald die Seite gedreht ist oder ihr Ausschnitt nicht bei 0/0 beginnt.
    func drawOnPage(_ box: PDFDisplayBox, in context: CGContext, _ draw: () -> Void) {
        context.saveGState()
        page?.transform(context, for: box)
        draw()
        context.restoreGState()
    }
}
