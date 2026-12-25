import CoreGraphics
import DocKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Das Bild einer Unterschrift, gezeichnet oder aus einer Bilddatei. Nur im Arbeitsspeicher, nie auf der Festplatte.
///
/// Es ist eine einseitige PDF. Vorschau und gespeicherte Datei benutzen dieselbe und sehen deshalb gleich aus; eine
/// gezeichnete Unterschrift bleibt in jeder Größe scharf.
public final class SignatureArtwork: @unchecked Sendable {
    /// Größe in Punkt; maßgeblich ist nur das Seitenverhältnis.
    public let size: CGSize
    let pdfData: Data
    let page: CGPDFPage

    private init(size: CGSize, draw: (CGContext) -> Void) throws {
        var mediaBox = CGRect(origin: .zero, size: size)
        let data = NSMutableData()
        guard size.width > 0, size.height > 0, let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { throw SignatureError.empty }
        // Die Seitengröße muss je Seite angegeben werden; ohne sie nimmt CoreGraphics US-Letter.
        var box = mediaBox
        let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
        context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1)
        else { throw SignatureError.empty }
        self.size = size
        self.pdfData = data as Data
        self.page = page
    }

    // MARK: Gezeichnet

    /// Eine gezeichnete Unterschrift, zugeschnitten auf ihre Striche. Koordinaten mit Ursprung unten links. Einzelne
    /// Tippser ohne Strecke ergeben Punkte (i-Punkt).
    public convenience init(strokes: [[CGPoint]], color: CGColor, lineWidth: CGFloat) throws {
        let points = strokes.flatMap { $0 }
        guard let first = points.first else { throw SignatureError.empty }
        var bounds = CGRect(origin: first, size: .zero)
        for point in points { bounds = bounds.union(CGRect(origin: point, size: .zero)) }
        // Ein einzelner Tippser ist keine Unterschrift.
        guard max(bounds.width, bounds.height) >= lineWidth * 3 else { throw SignatureError.empty }
        bounds = bounds.insetBy(dx: -lineWidth, dy: -lineWidth)
        try self.init(size: bounds.size) { context in
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            Self.draw(strokes, color: color, lineWidth: lineWidth, in: context)
        }
    }

    /// Dieselbe Zeichnung für die Zeichenfläche und das fertige Bild.
    public static func draw(_ strokes: [[CGPoint]], color: CGColor, lineWidth: CGFloat, in context: CGContext) {
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes {
            guard let first = stroke.first, let last = stroke.last else { continue }
            context.beginPath()
            context.move(to: first)
            // Weich durch die Mitten zwischen den Punkten; die Maus liefert sonst sichtbare Ecken.
            for (point, next) in zip(stroke.dropFirst(), stroke.dropFirst(2)) {
                context.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
            }
            context.addLine(to: last)
            context.strokePath()
        }
    }

    // MARK: Aus einem Bild

    /// Eine Unterschrift aus einem Bild (`SignatureImage`).
    convenience init(image: CGImage) throws {
        let width: CGFloat = 200
        let size = CGSize(width: width, height: width * CGFloat(image.height) / CGFloat(max(image.width, 1)))
        try self.init(size: size) { context in
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: Anzeigen und Setzen

    /// Zeichnet die Unterschrift in ein Rechteck, z. B. in der Oberfläche.
    public func draw(in rect: CGRect, context: CGContext) {
        PlacedSignature(rect: PageRect(rect), rotation: .none, artwork: self).draw(in: context)
    }
}

extension SignatureArtwork: Hashable {
    public static func == (a: SignatureArtwork, b: SignatureArtwork) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// Warum aus einer Eingabe keine Unterschrift wurde.
public enum SignatureError: Error, Equatable, LocalizedError {
    case empty
    case unreadableImage(fileName: String)
    case nothingFound

    public var errorDescription: String? {
        switch self {
        case .empty:
            loc("Bitte zeichnen Sie zuerst Ihre Unterschrift.", "Please draw your signature first.")
        case let .unreadableImage(name):
            loc("„\(name)“ lässt sich nicht als Bild öffnen.", "“\(name)” cannot be opened as an image.")
        case .nothingFound:
            loc("Auf dem Bild ist keine Unterschrift zu erkennen. Am besten geht dunkle Tinte auf hellem Papier.",
                "No signature could be found in the image. Dark ink on light paper works best.")
        }
    }
}
