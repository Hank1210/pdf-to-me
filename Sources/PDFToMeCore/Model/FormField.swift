import CoreGraphics
import DocKit
import Foundation

/// Der Wert eines Formularfelds.
///
/// Eingetragene Werte liegen je Quelle im Plan (`SourceFile.formValues`) und werden mit der Sitzung gesichert, damit
/// ein Absturz sie nicht kostet (PRIVACY.md). Ins Protokoll gelangen sie nie.
public enum FormValue: Codable, Hashable, Sendable {
    case text(String)
    /// Kästchen und Optionsfelder: der Name des eingeschalteten Zustands, `nil` heißt aus.
    case state(String?)
    /// Auswahlfelder: die gewählten Einträge (Exportwerte) oder ein selbst eingetippter Text.
    case choice([String])

    public var isEmpty: Bool {
        switch self {
        case let .text(text): text.isEmpty
        case let .state(state): state == nil
        case let .choice(values): values.allSatisfy(\.isEmpty)
        }
    }
}

/// Ein ausfüllbares Formularfeld einer Quelle. Gleichnamige Widgets, auch auf mehreren Seiten, sind ein Feld und haben
/// immer denselben Wert.
public struct FormField: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case text(multiline: Bool)
        case checkbox
        /// `canBeOff`: Ein Klick auf die gewählte Option hebt die Wahl auf.
        case radio(canBeOff: Bool)
        /// `editable`: Auch eigener Text ist erlaubt. `list`: alle Einträge sichtbar statt eines Aufklappfelds.
        case choice(options: [Option], editable: Bool, multiple: Bool, list: Bool)
    }

    public struct Option: Hashable, Sendable {
        /// Der gespeicherte Wert und der angezeigte Text; oft gleich.
        public var value: String
        public var label: String
    }

    /// Eine sichtbare Stelle des Felds.
    public struct Widget: Hashable, Sendable {
        /// Seite der Quelle (ab 0) und Position in ihrer Liste `/Annots`.
        public var page: Int
        public var index: Int
        public var rect: CGRect
        /// Kästchen und Optionsfelder: der Name des Zustands „an“.
        public var onState: String?
        /// Das Kästchen hat in der Datei kein Bild für „an“; PDF to me zeichnet eines.
        public var needsAppearance = false
        public var style = FormFieldStyle()
    }

    /// Voller Name (`Eltern.Kind`), eindeutig je Quelle.
    public var name: String
    /// Beschreibung für Menschen (`/TU`), falls vorhanden.
    public var label: String?
    public var kind: Kind
    /// Der Wert in der Quelldatei.
    public var value: FormValue
    public var maxLength: Int?
    /// Jedes Zeichen in einem eigenen Kästchen (nur mit `maxLength`).
    public var comb = false
    public var isRequired = false
    public var widgets: [Widget]

    /// Ob man in das Feld tippen kann.
    public var acceptsText: Bool {
        switch kind {
        case .text: true
        case let .choice(_, editable, _, _): editable
        case .checkbox, .radio: false
        }
    }

    /// Der angezeigte Text eines Werts: bei Auswahlfeldern der Text der Einträge, nicht ihr Exportwert.
    public func displayText(_ value: FormValue) -> String {
        switch value {
        case let .text(text): text
        case .state: ""
        case let .choice(values): values.map(label(of:)).joined(separator: ", ")
        }
    }

    func label(of value: String) -> String {
        guard case let .choice(options, _, _, _) = kind else { return value }
        return options.first { $0.value == value }?.label ?? value
    }

    /// Der Wert zu einem eingetippten Text, gekürzt auf die erlaubte Länge. Entspricht der Text einem Eintrag der
    /// Auswahl, zählt dieser Eintrag.
    public func value(forTyped text: String) -> FormValue {
        var text = text
        if case .text(multiline: true) = kind {} else {
            text = text.components(separatedBy: .newlines).joined(separator: " ")
        }
        if let maxLength { text = String(text.prefix(maxLength)) }
        guard case let .choice(options, _, _, _) = kind else { return .text(text) }
        if text.isEmpty { return .choice([]) }
        return .choice([options.first { $0.label == text }?.value ?? text])
    }

    /// Ob ein Wert zur Art des Felds passt.
    func accepts(_ value: FormValue) -> Bool {
        switch (kind, value) {
        case let (.text, .text(text)):
            return maxLength.map { text.count <= $0 } ?? true
        case let (.checkbox, .state(state)), let (.radio, .state(state)):
            return state == nil || widgets.contains { $0.onState == state }
        case let (.choice(options, editable, multiple, _), .choice(values)):
            return (multiple || values.count <= 1)
                && (editable || values.allSatisfy { value in options.contains { $0.value == value } })
        default:
            return false
        }
    }
}

/// Aussehen eines Felds, wie es die Datei vorgibt.
public struct FormFieldStyle: Hashable, Sendable {
    public enum Alignment: Int, Hashable, Sendable { case left, center, right }
    public enum Border: Hashable, Sendable { case solid, dashed, underline }

    public var fontName = "Helvetica"
    /// 0 heißt: so groß, dass der Text ins Feld passt.
    public var fontSize: CGFloat = 0
    /// Farben als RGB, 0…1.
    public var textColor: [CGFloat] = [0, 0, 0]
    public var background: [CGFloat]?
    public var borderColor: [CGFloat]?
    public var borderWidth: CGFloat = 1
    public var border: Border = .solid
    public var alignment: Alignment = .left
    public var rotation: Rotation = .none
    /// Zeichen für „an“ in der Kodierung von ZapfDingbats (`4` = Haken).
    public var symbol = "4"
}

/// Was über das Formular einer Quelle bekannt ist.
public struct FormInfo: Hashable, Sendable {
    /// Die ausfüllbaren Felder in der Reihenfolge der Seiten. Nicht dabei sind schreibgeschützte und versteckte Felder,
    /// Schaltflächen, Unterschriften- und Passwortfelder.
    public var fields: [FormField] = []
    /// Nur ein XFA-Formular ohne gewöhnliche Felder; das kann PDF to me nicht anzeigen.
    public var isXFAOnly = false
    /// Die Datei enthält Skripte, z. B. zum Rechnen oder Prüfen. PDF to me führt sie nicht aus.
    public var hasScripts = false
    /// Mindestens ein Unterschriftenfeld ist digital signiert.
    public var isSigned = false

    public func field(named name: String) -> FormField? {
        fields.first { $0.name == name }
    }

    /// Ein Satz für die Leiste über der Seite, `nil` ohne Formular.
    public var notice: String? {
        if isXFAOnly {
            return loc("Dieses XFA-Formular kann PDF to me nicht anzeigen oder ausfüllen.",
                       "PDF to me cannot show or fill in this XFA form.")
        }
        guard !fields.isEmpty else { return nil }
        var parts = [loc("Formular: Klicken Sie in ein Feld, um es auszufüllen.", "Form: Click a field to fill it in.")]
        if hasScripts {
            parts.append(loc("Automatische Berechnungen und Prüfungen des Formulars werden nicht ausgeführt.",
                             "The form’s automatic calculations and checks are not run."))
        }
        return parts.joined(separator: " ")
    }
}

/// Eine Stelle eines Formularfelds auf einer Seite des Plans.
public struct FormFieldRef: Hashable, Sendable {
    public let page: PageRef.ID
    /// Position in `/Annots` der Quellseite.
    public let index: Int
}

/// Warum sich ein Feld nicht ausfüllen ließ.
public enum FormError: Error, Equatable, LocalizedError {
    case unknownField
    case invalidValue
    /// Die Datei ließ sich mit den eingetragenen Werten nicht aufbauen; `reason` ist die (englische) Beschreibung.
    case fillingFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .unknownField:
            loc("Das Formularfeld gehört nicht zu diesem Dokument.", "The form field does not belong to this document.")
        case .invalidValue:
            loc("Dieser Wert ist in dem Formularfeld nicht möglich.", "This value is not possible in the form field.")
        case let .fillingFailed(reason):
            loc("Das Formularfeld ließ sich nicht ausfüllen (\(reason)).",
                "The form field could not be filled in (\(reason)).")
        }
    }
}
