import CoreGraphics
import Foundation

/// Eine Schwärzung auf einer Seite: eine Textauswahl (ein Rechteck je Zeile) oder ein aufgezogenes Rechteck.
///
/// Bis zum Speichern ist sie nur eine Markierung. In der gespeicherten Datei ist die ganze Seite ein Bild mit schwarzen
/// Flächen (`RedactedPage`); was darunter stand, ist dort nicht mehr enthalten. Gesichert wird mit der Sitzung nur die
/// Lage der Flächen, nie der Text darunter (PRIVACY.md).
public struct Redaction: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// In Seitenkoordinaten, ungedreht wie bei Anmerkungen.
    public let areas: [PageRect]

    public init(id: UUID = UUID(), areas: [PageRect]) {
        self.id = id
        self.areas = areas
    }

    var isValid: Bool {
        !areas.isEmpty && areas.allSatisfy { area in
            let rect = area.cgRect
            return [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width > 0
                && rect.height > 0
        }
    }
}

extension PageRef {
    /// Alle geschwärzten Flächen der Seite.
    var redactedAreas: [CGRect] { redactions.flatMap(\.areas).map(\.cgRect) }

    /// Die Seite bekommt beim Speichern eine Textebene: vorgemerkt oder geschwärzt (dann ist sie ein Bild).
    var needsRecognition: Bool { recognizesText || !redactions.isEmpty }

    /// Ob ein Rechteck eine geschwärzte Fläche berührt.
    public func isRedacted(_ rect: CGRect) -> Bool {
        redactedAreas.contains { area in
            // Auch Linien ohne Höhe oder Breite zählen.
            rect.minX < area.maxX && rect.maxX > area.minX && rect.minY < area.maxY && rect.maxY > area.minY
        }
    }

    /// Unterschriften, die eine Fläche berühren, werden Teil des Bildes und liegen unter dem Schwarz.
    var redactedSignatures: [PlacedSignature] { signatures.filter { isRedacted($0.rect.cgRect) } }
    /// Alle anderen legt der Writer wie sonst über die Seite.
    var keptSignatures: [PlacedSignature] { signatures.filter { !isRedacted($0.rect.cgRect) } }
}

extension DocumentPlan {
    public var hasRedactions: Bool { pages.contains { !$0.redactions.isEmpty } }
}
