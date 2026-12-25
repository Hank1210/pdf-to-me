import CoreGraphics
import Foundation

/// Eine sichtbare Unterschrift auf einer Seite: ein Bild an einer Stelle, keine digitale Signatur.
///
/// Beim Speichern wird sie fester Teil des Seiteninhalts. Das Bild liegt nur im Arbeitsspeicher: Die Sitzungsdatei
/// enthält Stelle und Kennung, nie das Bild (PRIVACY.md). Nach einem Absturz fehlt es deshalb, und die Unterschrift
/// entfällt (`DocumentPlan.removeLostSignatures`).
public struct PlacedSignature: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// Die Stelle in Seitenkoordinaten (ungedreht, wie bei Anmerkungen).
    public let rect: PageRect
    /// Mit welcher Drehung die Seite beim Setzen angezeigt wurde; so steht die Unterschrift dort aufrecht.
    public let rotation: Rotation
    /// `nil` nur in einem Plan aus einer Sitzungsdatei.
    public let artwork: SignatureArtwork?

    public init(id: UUID = UUID(), rect: PageRect, rotation: Rotation, artwork: SignatureArtwork?) {
        self.id = id
        self.rect = rect
        self.rotation = rotation
        self.artwork = artwork
    }

    var isValid: Bool {
        let rect = rect.cgRect
        return [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width > 0 && rect.height > 0
    }

    /// Bildet das Unterschriftsbild (`artwork.size`, Ursprung unten links) auf die Seite ab.
    func transform(for size: CGSize) -> CGAffineTransform {
        let rect = rect.cgRect
        let (w, h) = (max(size.width, 0.001), max(size.height, 0.001))
        switch rotation {
        case .none:
            return CGAffineTransform(a: rect.width / w, b: 0, c: 0, d: rect.height / h, tx: rect.minX, ty: rect.minY)
        case .quarter:
            return CGAffineTransform(a: 0, b: rect.height / w, c: -rect.width / h, d: 0, tx: rect.maxX, ty: rect.minY)
        case .half:
            return CGAffineTransform(a: -rect.width / w, b: 0, c: 0, d: -rect.height / h, tx: rect.maxX, ty: rect.maxY)
        case .threeQuarters:
            return CGAffineTransform(a: 0, b: -rect.height / w, c: rect.width / h, d: 0, tx: rect.minX, ty: rect.maxY)
        }
    }

    /// Zeichnet die Unterschrift in Seitenkoordinaten.
    func draw(in context: CGContext) {
        guard let artwork else { return }
        context.saveGState()
        context.concatenate(transform(for: artwork.size))
        context.interpolationQuality = .high
        context.drawPDFPage(artwork.page)
        context.restoreGState()
    }
}

extension PlacedSignature: Codable {
    private enum CodingKeys: String, CodingKey { case id, rect, rotation }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try container.decode(UUID.self, forKey: .id),
                  rect: try container.decode(PageRect.self, forKey: .rect),
                  rotation: try container.decode(Rotation.self, forKey: .rotation), artwork: nil)
    }

    /// Ohne das Bild.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(rect, forKey: .rect)
        try container.encode(rotation, forKey: .rotation)
    }
}
