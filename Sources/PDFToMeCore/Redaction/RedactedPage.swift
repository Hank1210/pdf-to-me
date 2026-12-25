import CoreGraphics
import CryptoKit
import DocKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Eine geschwärzte Seite als Bild: der sichtbare Ausschnitt, wie die Quelle ihn anzeigt, mit schwarzen Flächen.
///
/// Das Bild ersetzt den ganzen Inhalt der Seite (`qk_clear_last_page`). Was unter den Flächen oder außerhalb des
/// sichtbaren Ausschnitts lag, ist darin nicht enthalten: Geschwärzt wird, bevor das Bild kodiert oder sein Text erkannt
/// wird. Anmerkungen und Formularfelder sind nicht im Bild; sie bleiben echte Objekte der Seite. Liegt nur im
/// Arbeitsspeicher.
public struct RedactedPage: Sendable {
    /// JPEG oder PNG, je nachdem, was kleiner ist.
    let encoded: Data
    let isJPEG: Bool

    static let jpegQuality = 0.8

    // MARK: Zeichnen

    /// `page` stammt aus einer eigenen Lesung der Quelle, nie aus der Vorschau.
    static func render(_ page: PDFPage, areas: [CGRect], signatures: [PlacedSignature]) -> CGImage? {
        guard let content = page.pageRef else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(TextRecognitionRun.dpi / 72, CGFloat(TextRecognitionRun.maxPixels) / max(size.width, size.height))
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let toPixels = page.transform(for: .cropBox)
            .concatenating(CGAffineTransform(scaleX: CGFloat(width) / size.width, y: CGFloat(height) / size.height))
        context.saveGState()
        context.concatenate(toPixels)
        context.clip(to: bounds)
        context.interpolationQuality = .high
        context.saveGState()
        context.drawPDFPage(content)   // nur der Inhalt, ohne Anmerkungen und Felder
        context.restoreGState()
        signatures.forEach { $0.draw(in: context) }
        context.restoreGState()
        // Ganze Pixel ohne Kantenglättung: Am Rand schimmert nichts durch.
        context.setShouldAntialias(false)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for area in areas { context.fill(area.applying(toPixels).integral) }
        return context.makeImage()
    }

    init(_ image: CGImage) throws {
        let image = Self.grayIfColorless(image)
        guard let png = Self.encode(image, .png), let jpeg = Self.encode(image, .jpeg) else {
            throw AssemblyError.imagePageFailed
        }
        isJPEG = jpeg.count < png.count
        encoded = isJPEG ? jpeg : png
    }

    private static func encode(_ image: CGImage, _ type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Ein Bild ohne Farben als Graustufen: deutlich kleiner, sieht gleich aus.
    private static func grayIfColorless(_ image: CGImage) -> CGImage {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data), image.bitsPerPixel == 32 else {
            return image
        }
        for y in 0..<image.height {
            let row = bytes + y * image.bytesPerRow
            for x in 0..<image.width {
                let pixel = row + x * 4
                if abs(Int(pixel[0]) - Int(pixel[1])) > 2 || abs(Int(pixel[1]) - Int(pixel[2])) > 2 { return image }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }

    /// Eine einseitige PDF mit dem Bild und, falls erkannt, seiner unsichtbaren Textebene. `size` ist die angezeigte Größe
    /// der Quellseite (`TextLayerPage.displayedSize`).
    func pdfData(text: RecognizedPage?, size: CGSize) throws -> Data {
        var mediaBox = CGRect(origin: .zero, size: size)
        let data = NSMutableData()
        guard let provider = CGDataProvider(data: encoded as CFData),
              let image = isJPEG
                ? CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                : CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { throw AssemblyError.imagePageFailed }
        // Die Seitengröße muss je Seite angegeben werden; ohne sie nimmt CoreGraphics US-Letter.
        let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
        context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
        context.draw(image, in: mediaBox)
        if let text { InvisibleTextLayer.draw(text, over: mediaBox, in: context) }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    // MARK: Eine Seite des Plans

    /// Die Seite einer Quelle aus deren Bytes, bei Bildern die daraus erzeugte A4-Seite.
    static func freshDocument(_ content: LoadedSource.Content?, password: String?) throws -> PDFDocument? {
        switch content {
        case let .pdf(_, data): TextRecognitionRun.freshDocument(data, password: password)
        case let .image(image, orientation): PDFDocument(data: try ImagePage.pdfData(image, orientation: orientation))
        case nil: nil
        }
    }

    /// Kennzeichnet, was im Bild einer geschwärzten Seite zu sehen ist; leer ohne Schwärzung. Enthält nur eine Prüfsumme.
    static func variant(of page: PageRef) -> String {
        guard !page.redactions.isEmpty else { return "" }
        let places = page.redactedAreas.map { "\($0.minX) \($0.minY) \($0.width) \($0.height)" }
            + page.redactedSignatures.map { "\($0.id) \($0.rect)" }
        return SHA256.hash(data: Data(places.joined(separator: "|").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
