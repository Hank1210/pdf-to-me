import CoreGraphics
import PDFKit

/// Zeichnet den Ausschnitt einer Seite um eine Unterschrift, um zu prüfen, ob sie zu sehen ist.
struct SignatureRendering {
    let width: Int
    let height: Int
    private let signature: PlacedSignature
    /// Punkte, die die Unterschrift weitgehend deckt.
    let ink: [Int]

    init?(_ signature: PlacedSignature) {
        let rect = signature.rect.cgRect
        guard signature.artwork != nil, signature.isValid else { return nil }
        let scale = 500 / max(rect.width, rect.height)
        width = max(1, Int((rect.width * scale).rounded()))
        height = max(1, Int((rect.height * scale).rounded()))
        self.signature = signature
        let bitmap = Self.render(rect, width: width, height: height, white: false) { signature.draw(in: $0) } ?? []
        ink = stride(from: 0, to: bitmap.count, by: 4).filter { bitmap[$0 + 3] > 200 }
    }

    /// Mittlere Abweichung (0…255) an den Stellen der Unterschrift zwischen der geschriebenen Seite und der Seite der
    /// Quelle mit ihren Unterschriften. Gezeichnet wird nur der Seiteninhalt, ohne Anmerkungen und Felder.
    func difference(written: CGPDFPage, original: CGPDFPage, signatures: [PlacedSignature]) -> Double? {
        let rect = signature.rect.cgRect
        guard !ink.isEmpty,
              let actual = Self.render(rect, width: width, height: height, white: true, { $0.drawPDFPage(written) }),
              let expected = Self.render(rect, width: width, height: height, white: true, { context in
                  context.saveGState()
                  context.drawPDFPage(original)
                  context.restoreGState()
                  signatures.forEach { $0.draw(in: context) }
              })
        else { return nil }
        let sum = ink.reduce(0) { total, index in
            total + (0..<3).reduce(0) { $0 + abs(Int(actual[index + $1]) - Int(expected[index + $1])) }
        }
        return Double(sum) / Double(ink.count * 3)
    }

    /// Anteil der Unterschrift (0…1), den diese Anmerkungen verdecken.
    func covered(by annotations: [PDFAnnotation]) -> Double {
        guard !ink.isEmpty, !annotations.isEmpty,
              let bitmap = Self.render(signature.rect.cgRect, width: width, height: height, white: false, { context in
                  for annotation in annotations {
                      context.saveGState()
                      // PDFKit erwartet die Koordinaten der Anzeige und rechnet selbst auf die Seite um.
                      if let page = annotation.page {
                          context.concatenate(page.transform(for: .mediaBox).inverted())
                      }
                      annotation.draw(with: .mediaBox, in: context)
                      context.restoreGState()
                  }
              })
        else { return 0 }
        return Double(ink.filter { bitmap[$0 + 3] > 128 }.count) / Double(ink.count)
    }

    private static func render(_ rect: CGRect, width: Int, height: Int, white: Bool,
                               _ draw: (CGContext) -> Void) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let done = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            if white {
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            context.scaleBy(x: CGFloat(width) / rect.width, y: CGFloat(height) / rect.height)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            draw(context)
            return true
        }
        return done ? bytes : nil
    }
}
