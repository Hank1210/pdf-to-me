import DocKit
import PDFToMeCore

/// Werkzeuge der Anmerkungsleiste.
enum AnnotationTool: String, CaseIterable, Identifiable {
    case select, highlight, underline, strikeOut, note, ink, rectangle, ellipse, textBox, redact

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: loc("Auswählen", "Select")
        case .highlight: loc("Markieren", "Highlight")
        case .underline: loc("Unterstreichen", "Underline")
        case .strikeOut: loc("Durchstreichen", "Strike Out")
        case .note: loc("Notiz", "Note")
        case .ink: loc("Freihand", "Freehand")
        case .rectangle: loc("Rechteck", "Rectangle")
        case .ellipse: loc("Ellipse", "Ellipse")
        case .textBox: loc("Textbox", "Text Box")
        case .redact: loc("Schwärzen", "Redact")
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikeOut: "strikethrough"
        case .note: "note.text"
        case .ink: "scribble"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .textBox: "character.textbox"
        case .redact: "rectangle.fill"
        }
    }

    /// Markieren, Unterstreichen und Durchstreichen arbeiten mit der normalen Textauswahl.
    var markupStyle: PageAnnotation.MarkupStyle? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        default: nil
        }
    }

    /// Werkzeuge, die mit der Maus auf der Seite zeichnen (statt Text auszuwählen). „Schwärzen“ kann beides.
    var draws: Bool {
        switch self {
        case .note, .ink, .rectangle, .ellipse, .textBox: true
        default: false
        }
    }
}

/// Die Farben der Leiste, mit Namen für Bedienungshilfen.
enum AnnotationPalette {
    static let colors: [(color: AnnotationColor, name: String)] = [
        (.yellow, loc("Gelb", "Yellow")), (.green, loc("Grün", "Green")), (.blue, loc("Blau", "Blue")),
        (.pink, loc("Rosa", "Pink")), (.red, loc("Rot", "Red")), (.black, loc("Schwarz", "Black")),
    ]
}
