import DocKit
import Observation

/// Die Aufgaben im Segment-Schalter der Toolbar.
enum DesignTask: Int, CaseIterable {
    case read, pages, annotate, redact

    var title: String {
        switch self {
        case .read: loc("Lesen", "Read")
        case .pages: loc("Seiten", "Pages")
        case .annotate: loc("Anmerken", "Annotate")
        case .redact: loc("Schwärzen", "Redact")
        }
    }

    var help: String {
        switch self {
        case .read: loc("Lesen, Text auswählen und Formulare ausfüllen", "Read, select text and fill in forms")
        case .pages: loc("Seiten drehen, umsortieren, einfügen und löschen", "Rotate, reorder, insert and delete pages")
        case .annotate: loc("Markieren, zeichnen und kommentieren", "Highlight, draw and comment")
        case .redact: loc("Stellen schwärzen: In der neuen Datei fehlt der Inhalt darunter",
                          "Redact areas: The content under them is missing from the new file")
        }
    }
}

/// Welche Aufgabe gewählt ist. Quelle für „Anmerken“ und „Schwärzen“ bleibt das Modell; hier steht nur, was es nicht
/// kennt: ob „Lesen“ oder „Seiten“ gewählt ist und welches Werkzeug zuletzt zum Anmerken diente.
@MainActor @Observable
final class DesignTasks {
    private let model: DocumentViewModel
    private var managesPages = false
    @ObservationIgnored private var lastTool = AnnotationTool.highlight

    init(model: DocumentViewModel) { self.model = model }

    var current: DesignTask {
        if model.annotating { return model.annotationTool == .redact ? .redact : .annotate }
        return managesPages ? .pages : .read
    }

    /// Wechselt die Aufgabe. `setAnnotating` schaltet den Anmerkungsmodus des Fensters.
    func select(_ task: DesignTask, setAnnotating: (Bool) -> Void) {
        guard task != current else { return }
        if model.annotating, model.annotationTool != .redact { lastTool = model.annotationTool }
        managesPages = task == .pages
        switch task {
        case .read, .pages:
            if model.annotating { setAnnotating(false) }
        case .annotate, .redact:
            // Erst das Werkzeug: „Schwärzen“ darf beim Anmerken nie aktiv sein, auch nicht kurz.
            model.annotationTool = task == .redact ? .redact : lastTool
            if !model.annotating { setAnnotating(true) }
        }
    }
}
