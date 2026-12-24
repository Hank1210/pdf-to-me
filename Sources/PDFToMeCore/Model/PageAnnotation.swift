import CoreGraphics
import Foundation

/// Ein Punkt im Koordinatensystem einer Quellseite (PDF-Benutzerraum in Punkt, Ursprung unten links), so wie
/// PDFKit ihn für eine `PDFPage` angibt. Eigene Typen statt `CGPoint`/`CGRect`, weil der Plan `Hashable` ist.
public struct PagePoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }

    var isFinite: Bool { x.isFinite && y.isFinite }
}

/// Ein Rechteck im Koordinatensystem einer Quellseite, siehe `PagePoint`.
public struct PageRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Normalisiert: Breite und Höhe sind nie negativ.
    public init(_ rect: CGRect) {
        let rect = rect.standardized
        self.init(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    var isValid: Bool {
        [x, y, width, height].allSatisfy(\.isFinite) && width >= 0 && height >= 0
    }
}

/// Eine Farbe als sRGB mit Deckkraft, je 0…1.
public struct AnnotationColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let yellow = AnnotationColor(red: 1, green: 0.85, blue: 0.1)
    public static let green = AnnotationColor(red: 0.3, green: 0.8, blue: 0.3)
    public static let blue = AnnotationColor(red: 0.2, green: 0.5, blue: 1)
    public static let pink = AnnotationColor(red: 1, green: 0.4, blue: 0.7)
    public static let red = AnnotationColor(red: 0.9, green: 0.15, blue: 0.15)
    public static let black = AnnotationColor(red: 0, green: 0, blue: 0)

    var isValid: Bool {
        [red, green, blue, alpha].allSatisfy { $0.isFinite && (0...1).contains($0) }
    }
}

/// Eine eigene Anmerkung auf einer Seite, angelegt in dieser App und noch nicht gespeichert.
///
/// Alle Koordinaten beziehen sich auf die Quellseite (`PagePoint`, `PageRect`), unabhängig von der Drehung im
/// Plan: Eine Anmerkung dreht sich mit ihrer Seite wie auf Papier. Notiz- und Textbox-Text stehen in der Richtung,
/// in der die Seite beim Anlegen angezeigt wurde (`textRotation`).
///
/// Anmerkungen aus den Quelldateien gehören nicht hierher; sie bleiben beim Speichern unverändert erhalten. Erst beim
/// Bearbeiten ersetzt eine eigene die aus der Datei (`SourceAnnotations.converted`, `replacesSource`).
/// Notiz- und Textbox-Texte werden mit der Sitzung gesichert (Absturzsicherheit), nie protokolliert.
public struct PageAnnotation: Identifiable, Codable, Hashable, Sendable {
    public enum MarkupStyle: String, Codable, Hashable, Sendable, CaseIterable {
        case highlight, underline, strikeOut
    }

    public enum ShapeStyle: String, Codable, Hashable, Sendable, CaseIterable {
        case rectangle, ellipse
    }

    public enum Kind: Codable, Hashable, Sendable {
        /// Text markieren, unterstreichen oder durchstreichen; je Textzeile ein Rechteck.
        case markup(MarkupStyle, lines: [PageRect])
        /// Eine Notiz an einer Stelle der Seite (Symbol mit aufklappbarem Text).
        case note(at: PagePoint, text: String)
        /// Freihand: ein oder mehrere Striche.
        case ink(strokes: [[PagePoint]])
        /// Rechteck oder Ellipse als Umriss.
        case shape(ShapeStyle, rect: PageRect)
        /// Sichtbarer Text in einem Kasten auf der Seite.
        case textBox(rect: PageRect, text: String, fontSize: Double)
    }

    public let id: UUID
    public var kind: Kind
    public var color: AnnotationColor
    /// Strichstärke in Punkt für Freihand, Formen und Unterstreichen.
    public var lineWidth: Double
    /// Richtung des Textes bei Notizen und Textboxen: die Drehung, mit der die Seite beim Anlegen angezeigt wurde.
    public var textRotation: Rotation
    /// Kommentar zu einer Markierung, Freihandzeichnung oder Form. Notizen und Textboxen tragen ihren Text in `kind`.
    public var comment: String?
    /// Autor (`/T`) und Erstellungsdatum (`/CreationDate`, unverändert in PDF-Schreibweise), nur bei Anmerkungen, die
    /// aus einem anderen Programm stammen. Eigene Anmerkungen nennen keinen Autor.
    public var author: String?
    public var creationDate: String?
    /// Änderungsdatum (`/M`) in PDF-Schreibweise; gesetzt, sobald eine Anmerkung aus einem anderen Programm bearbeitet
    /// wurde.
    public var modificationDate: String?
    /// Position in `/Annots` der Quellseite, deren Anmerkung diese ersetzt; Antworten darauf gehören dann zu dieser.
    /// Gilt nur im Plan und wird nicht in die Datei geschrieben.
    public var replacesSource: Int?

    public init(id: UUID = UUID(), kind: Kind, color: AnnotationColor, lineWidth: Double = 2,
                textRotation: Rotation = .none) {
        self.id = id
        self.kind = kind
        self.color = color
        self.lineWidth = lineWidth
        self.textRotation = textRotation
    }

    /// Obergrenzen gegen beschädigte oder unsinnige Sitzungsdateien.
    static let maxTextLength = 100_000
    static let maxPoints = 100_000
    static let maxDetailLength = 1_000

    /// Ob die Werte brauchbar sind: endliche Koordinaten, sinnvolle Größen, nicht leer.
    public var isValid: Bool {
        guard color.isValid, lineWidth.isFinite, lineWidth > 0, lineWidth <= 100 else { return false }
        guard (comment?.count ?? 0) <= Self.maxTextLength, comment == nil || allowsComment,
              [author, creationDate, modificationDate].allSatisfy({ ($0?.count ?? 0) <= Self.maxDetailLength }),
              (replacesSource ?? 0) >= 0
        else { return false }
        switch kind {
        case let .markup(_, lines):
            return !lines.isEmpty && lines.count <= Self.maxPoints && lines.allSatisfy(\.isValid)
        case let .note(point, text):
            return point.isFinite && text.count <= Self.maxTextLength
        case let .ink(strokes):
            let points = strokes.joined()
            return !strokes.isEmpty && strokes.allSatisfy { !$0.isEmpty } && points.count <= Self.maxPoints
                && points.allSatisfy(\.isFinite)
        case let .shape(_, rect):
            return rect.isValid && rect.width > 0 && rect.height > 0
        case let .textBox(rect, text, fontSize):
            return rect.isValid && rect.width > 0 && rect.height > 0 && text.count <= Self.maxTextLength
                && fontSize.isFinite && fontSize > 0 && fontSize <= 500
        }
    }

    /// Notizen und Textboxen haben einen eigenen Text, alle anderen Arten einen Kommentar.
    public var allowsComment: Bool {
        switch kind {
        case .note, .textBox: false
        case .markup, .ink, .shape: true
        }
    }

    /// Der Text der Anmerkung, wie er in der Datei steht (`/Contents`): Notiz- oder Textbox-Text oder Kommentar.
    /// Ein leerer Kommentar entfällt.
    public var text: String? {
        get {
            switch kind {
            case let .note(_, text), let .textBox(_, text, _): text
            case .markup, .ink, .shape: comment
            }
        }
        set {
            switch kind {
            case let .note(point, _): kind = .note(at: point, text: newValue ?? "")
            case let .textBox(rect, _, size): kind = .textBox(rect: rect, text: newValue ?? "", fontSize: size)
            case .markup, .ink, .shape: comment = newValue.flatMap { $0.isEmpty ? nil : $0 }
            }
        }
    }

    /// Die Fläche, die die Anmerkung auf der Seite einnimmt, mit halber Strichstärke als Rand.
    public var bounds: CGRect {
        let margin = lineWidth / 2
        switch kind {
        case let .markup(_, lines):
            return lines.map(\.cgRect).reduce(CGRect.null) { $0.union($1) }
        case let .note(point, _):
            // Das Notizsymbol ist 20 × 20 pt groß und steht mit der linken oberen Ecke am Punkt.
            return CGRect(x: point.x, y: point.y - 20, width: 20, height: 20)
        case let .ink(strokes):
            let points = strokes.joined().map(\.cgPoint)
            guard let first = points.first else { return .null }
            return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                .insetBy(dx: -margin, dy: -margin)
        case let .shape(_, rect):
            return rect.cgRect.insetBy(dx: -margin, dy: -margin)
        case let .textBox(rect, _, _):
            return rect.cgRect
        }
    }

    /// Dieselbe Anmerkung, um `dx`/`dy` verschoben (Verschieben mit der Maus).
    public func moved(dx: Double, dy: Double) -> PageAnnotation {
        func shift(_ point: PagePoint) -> PagePoint { PagePoint(x: point.x + dx, y: point.y + dy) }
        func shift(_ rect: PageRect) -> PageRect {
            PageRect(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height)
        }
        var copy = self
        switch kind {
        case let .markup(style, lines): copy.kind = .markup(style, lines: lines.map(shift))
        case let .note(point, text): copy.kind = .note(at: shift(point), text: text)
        case let .ink(strokes): copy.kind = .ink(strokes: strokes.map { $0.map(shift) })
        case let .shape(style, rect): copy.kind = .shape(style, rect: shift(rect))
        case let .textBox(rect, text, size): copy.kind = .textBox(rect: shift(rect), text: text, fontSize: size)
        }
        return copy
    }
}
