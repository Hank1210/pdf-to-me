import Foundation

/// Drehung einer Seite im Uhrzeigersinn, wie bei `PDFPage.rotation`. Nur Vielfache von 90° sind möglich.
public enum Rotation: Int, Codable, CaseIterable, Sendable {
    case none = 0
    case quarter = 90
    case half = 180
    case threeQuarters = 270

    public var degrees: Int { rawValue }

    /// Beliebige Gradzahl, die ein Vielfaches von 90 ist (auch negativ oder über 360). Sonst `nil`.
    public init?(degrees: Int) {
        guard degrees % 90 == 0 else { return nil }
        self.init(rawValue: ((degrees % 360) + 360) % 360)
    }

    /// Diese Drehung, ergänzt um eine weitere.
    public func rotated(by other: Rotation) -> Rotation {
        // Summe zweier Werte aus 0…270 ist immer ein Vielfaches von 90.
        Rotation(degrees: degrees + other.degrees)!
    }

    /// Die Drehung, die diese wieder aufhebt.
    public var inverse: Rotation {
        Rotation(degrees: -degrees)!
    }
}

/// Eine Seite im Ergebnis: ein Verweis auf eine Seite einer Quelle und die seitenbezogenen Änderungen.
public struct PageRef: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var source: SourceFile.ID
    /// Seitenindex in der Quelle, ab 0. Bei Bildquellen immer 0.
    public var index: Int
    /// Zusätzliche Drehung gegenüber der Seite in der Quelle.
    public var rotation: Rotation
    /// Die Seite bekommt beim Speichern eine unsichtbare Textebene aus der Texterkennung.
    ///
    /// Gesichert wird nur dieses Merkmal, nie der erkannte Text: Die Sitzungsdatei enthält keinen Dokumentinhalt
    /// (README, PRIVACY.md). Die Ergebnisse liegen nur im Arbeitsspeicher (`TextRecognitionCache`); nach einem
    /// Neustart wird die Seite erneut erkannt.
    public var recognizesText: Bool
    /// Eigene Anmerkungen auf dieser Seite, in der Reihenfolge des Anlegens (spätere liegen oben).
    ///
    /// Sie werden mit der Sitzung gesichert, auch Notiz- und Textbox-Texte: Das sind eigene Eingaben, die ein
    /// Absturz nicht kosten soll (PRIVACY.md). Ins Protokoll gelangen sie nie.
    public var annotations: [PageAnnotation]
    /// Anmerkungen der Quellseite, die entfallen (gelöscht): Positionen in ihrer Liste `/Annots`, aufsteigend.
    /// Die Quelle bleibt unverändert; Vorschau und gespeicherte Datei lassen sie weg (`SourceAnnotations`).
    public var removedSourceAnnotations: [Int]
    /// Sichtbare Unterschriften, die spätere oben. Beim Speichern werden sie Teil des Seiteninhalts.
    public var signatures: [PlacedSignature]
    /// Schwärzungen, in der Reihenfolge des Anlegens.
    public var redactions: [Redaction]

    public init(
        id: UUID = UUID(), source: SourceFile.ID, index: Int, rotation: Rotation = .none,
        recognizesText: Bool = false, annotations: [PageAnnotation] = [], removedSourceAnnotations: [Int] = [],
        signatures: [PlacedSignature] = [], redactions: [Redaction] = []
    ) {
        self.id = id
        self.source = source
        self.index = index
        self.rotation = rotation
        self.recognizesText = recognizesText
        self.annotations = annotations
        self.removedSourceAnnotations = removedSourceAnnotations
        self.signatures = signatures
        self.redactions = redactions
    }
}

extension PageRef {
    private enum CodingKeys: String, CodingKey {
        case id, source, index, rotation, recognizesText, annotations, removedSourceAnnotations, signatures,
             redactions
    }

    // Sitzungsdateien von Version 1.0 kennen `recognizesText` noch nicht, solche von 1.1 keine `annotations`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            source: try container.decode(SourceFile.ID.self, forKey: .source),
            index: try container.decode(Int.self, forKey: .index),
            rotation: try container.decode(Rotation.self, forKey: .rotation),
            recognizesText: try container.decodeIfPresent(Bool.self, forKey: .recognizesText) ?? false,
            annotations: try container.decodeIfPresent([PageAnnotation].self, forKey: .annotations) ?? [],
            removedSourceAnnotations: try container.decodeIfPresent([Int].self, forKey: .removedSourceAnnotations)
                ?? [],
            signatures: try container.decodeIfPresent([PlacedSignature].self, forKey: .signatures) ?? [],
            redactions: try container.decodeIfPresent([Redaction].self, forKey: .redactions) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(source, forKey: .source)
        try container.encode(index, forKey: .index)
        try container.encode(rotation, forKey: .rotation)
        try container.encode(recognizesText, forKey: .recognizesText)
        // Leere Liste weglassen: Sitzungen ohne Anmerkungen bleiben für Version 1.1 lesbar.
        if !annotations.isEmpty { try container.encode(annotations, forKey: .annotations) }
        if !removedSourceAnnotations.isEmpty {
            try container.encode(removedSourceAnnotations, forKey: .removedSourceAnnotations)
        }
        if !signatures.isEmpty { try container.encode(signatures, forKey: .signatures) }
        if !redactions.isEmpty { try container.encode(redactions, forKey: .redactions) }
    }
}

extension PageRef {
    /// Die Seite ohne Unterschriften, deren Bild fehlt.
    func withoutLostSignatures() -> PageRef {
        var page = self
        page.signatures.removeAll { $0.artwork == nil }
        return page
    }

    /// Nicht negativ und streng aufsteigend (also ohne Doppelte).
    static func isAscending(_ indices: [Int]) -> Bool {
        indices.allSatisfy { $0 >= 0 } && zip(indices, indices.dropFirst()).allSatisfy { $0 < $1 }
    }
}
