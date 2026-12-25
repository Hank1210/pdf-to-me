import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Macht aus einer Bilddatei eine Unterschrift: aufrecht, verkleinert und auf Wunsch ohne den Papierhintergrund.
/// Übernommen werden nur Bildpunkte, keine Angaben wie Aufnahmeort oder Kamera.
public struct SignatureImage: Sendable {
    private let image: CGImage
    /// Das Bild ist schon freigestellt (z. B. eine PNG mit Transparenz); dann gibt es nichts zu entfernen.
    public let hasTransparency: Bool

    static let maxPixels = 1600

    public init(url: URL) throws {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxPixels,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { throw SignatureError.unreadableImage(fileName: url.lastPathComponent) }
        try self.init(image)
    }

    init(_ image: CGImage) throws {
        let pixels = try Pixels(image)
        self.image = image
        let clear = stride(from: 3, to: pixels.bytes.count, by: 4).reduce(0) { $0 + (pixels.bytes[$1] < 128 ? 1 : 0) }
        hasTransparency = clear * 100 > pixels.width * pixels.height
    }

    public func artwork(removingBackground: Bool) throws -> SignatureArtwork {
        if hasTransparency || removingBackground {
            var pixels = try Pixels(image)
            if !hasTransparency { pixels.removePaper() }
            guard let bounds = pixels.inkBounds(), let result = pixels.image()?.cropping(to: bounds) else {
                throw SignatureError.nothingFound
            }
            return try SignatureArtwork(image: result)
        }
        // Mit Hintergrund: als JPEG einbetten, sonst wird die Datei durch ein Foto unnötig groß.
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw SignatureError.nothingFound }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: data),
              let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                                 intent: .defaultIntent)
        else { throw SignatureError.nothingFound }
        return try SignatureArtwork(image: jpeg)
    }
}

/// Bildpunkte als sRGB mit 8 Bit und vormultiplizierter Deckkraft.
private struct Pixels {
    let width: Int
    let height: Int
    var bytes: [UInt8]

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let info = CGImageAlphaInfo.premultipliedLast.rawValue

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
        let (w, h) = (width, height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: Self.space, bitmapInfo: Self.info)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw SignatureError.nothingFound }
    }

    func image() -> CGImage? {
        CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: Self.space, bitmapInfo: CGBitmapInfo(rawValue: Self.info), provider: $0, decode: nil,
                    shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private func luminance(_ index: Int) -> Float {
        0.2126 * Float(bytes[index]) + 0.7152 * Float(bytes[index + 1]) + 0.0722 * Float(bytes[index + 2])
    }

    /// Macht das Papier durchsichtig. Die Helligkeit des Papiers wird je Bildausschnitt geschätzt, damit Schatten und
    /// ungleiches Licht auf Fotos nicht als Tinte gelten. Weiche Kanten bleiben weich.
    mutating func removePaper() {
        let block = max(16, max(width, height) / 24)
        let columns = (width + block - 1) / block, rows = (height + block - 1) / block
        var paper = [Float](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var histogram = [Int](repeating: 0, count: 256)
                var count = 0
                for y in stride(from: row * block, to: min((row + 1) * block, height), by: 2) {
                    for x in stride(from: column * block, to: min((column + 1) * block, width), by: 2) {
                        histogram[min(255, Int(luminance((y * width + x) * 4)))] += 1
                        count += 1
                    }
                }
                // Helle 80 % der Punkte liegen auf dem Papier oder darunter; das Rauschen nach oben zählt nicht.
                var seen = 0
                var level = 0
                while level < 255, seen + histogram[level] < count * 8 / 10 {
                    seen += histogram[level]
                    level += 1
                }
                paper[row * columns + column] = Float(level)
            }
        }
        // Das hellste Nachbarfeld zählt: Ein Feld kann ganz mit Tinte gefüllt sein.
        let raw = paper
        for row in 0..<rows {
            for column in 0..<columns {
                for y in max(0, row - 1)...min(rows - 1, row + 1) {
                    for x in max(0, column - 1)...min(columns - 1, column + 1) {
                        paper[row * columns + column] = max(paper[row * columns + column], raw[y * columns + x])
                    }
                }
            }
        }
        for y in 0..<height {
            let fy = max(0, min(Float(rows - 1), (Float(y) + 0.5) / Float(block) - 0.5))
            let y0 = Int(fy), y1 = min(rows - 1, y0 + 1), ty = fy - Float(y0)
            for x in 0..<width {
                let fx = max(0, min(Float(columns - 1), (Float(x) + 0.5) / Float(block) - 0.5))
                let x0 = Int(fx), x1 = min(columns - 1, x0 + 1), tx = fx - Float(x0)
                let top = paper[y0 * columns + x0] * (1 - tx) + paper[y0 * columns + x1] * tx
                let bottom = paper[y1 * columns + x0] * (1 - tx) + paper[y1 * columns + x1] * tx
                let white = max(1, top * (1 - ty) + bottom * ty)
                let index = (y * width + x) * 4
                let alpha = max(0, min(1, (0.8 - luminance(index) / white) / 0.3))
                // Farbe der Tinte ohne den Papieranteil, vormultipliziert.
                for channel in 0..<3 {
                    let ink = Float(bytes[index + channel]) / white * 255 - (1 - alpha) * 255
                    bytes[index + channel] = UInt8(max(0, min(alpha * 255, ink)))
                }
                bytes[index + 3] = UInt8(alpha * 255)
            }
        }
    }

    /// Der Ausschnitt mit Tinte und etwas Rand, Ursprung oben links. Zeilen und Spalten mit nur einzelnen Punkten
    /// (Staub, Rauschen) zählen nicht. `nil`, wenn nichts zu sehen ist.
    func inkBounds() -> CGRect? {
        var rowCounts = [Int](repeating: 0, count: height), columnCounts = [Int](repeating: 0, count: width)
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 100 {
                rowCounts[y] += 1
                columnCounts[x] += 1
            }
        }
        guard let top = rowCounts.firstIndex(where: { $0 > 1 }), let bottom = rowCounts.lastIndex(where: { $0 > 1 }),
              let left = columnCounts.firstIndex(where: { $0 > 1 }),
              let right = columnCounts.lastIndex(where: { $0 > 1 }), max(right - left, bottom - top) >= 8
        else { return nil }
        let margin = 4
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            .insetBy(dx: -CGFloat(margin), dy: -CGFloat(margin))
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }
}
