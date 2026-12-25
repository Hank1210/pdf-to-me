import AppKit
import DocKit
import Observation
import PDFKit
import PDFToMeCore

/// Seitenaktionen, die das Fenster ausführt (mit Undo, Fehlermeldungen und Dialogen).
@MainActor
protocol PageCommands: AnyObject {
    func movePages(_ ids: [PageRef.ID], to position: Int)
    func insertFiles(_ urls: [URL], at position: Int)
    func rotatePages(_ ids: [PageRef.ID], by rotation: Rotation)
    func deletePages(_ ids: [PageRef.ID])
    func extractPages(_ ids: [PageRef.ID])
    func printPages(_ ids: [PageRef.ID])
    func cancelTextRecognition()
    func redactAllMatches()
}

/// Zustand eines Dokumentfensters für die Ansichten. Die Logik liegt im Core (`WorkingDocument`, `DocumentSearch`);
/// hier wird nur verbunden und angezeigt.
@MainActor
@Observable
final class DocumentViewModel {
    enum SidebarMode: Hashable {
        case thumbnails, outline, search
    }

    @ObservationIgnored let working: WorkingDocument
    @ObservationIgnored weak var pdfView: PDFView?
    @ObservationIgnored weak var commands: PageCommands?

    var sidebarMode: SidebarMode = .thumbnails
    /// Anmerkungsmodus: Die Leiste ist sichtbar und Maus und Trackpad zeichnen mit `annotationTool`.
    var annotating = false
    var annotationTool: AnnotationTool = .highlight {
        // Mit einem anderen Werkzeug gibt es keine Auswahl.
        didSet { if annotationTool != .select { onToolLeftSelection?() } }
    }
    @ObservationIgnored var onToolLeftSelection: (() -> Void)?
    var annotationColor: AnnotationColor = .yellow
    /// Eine Unterschrift liegt auf der Seite und ist noch nicht bestätigt.
    var isPlacingSignature = false {
        didSet { if isPlacingSignature != oldValue { onPlacingChanged?() } }
    }
    @ObservationIgnored var onPlacingChanged: (() -> Void)?
    /// Die ausgewählte Anmerkung (Werkzeug „Auswählen“).
    var selection: AnnotationSelection?
    /// Die ausgewählte eigene Anmerkung, `nil` ohne Auswahl oder bei einer aus der Datei.
    var selectedOwnAnnotation: PageAnnotation.ID? {
        if case let .own(id) = selection { id } else { nil }
    }
    /// Wird aufgerufen, wenn in der Leiste eine Farbe gewählt wird (färbt eine ausgewählte Anmerkung um).
    @ObservationIgnored var onColorPicked: ((AnnotationColor) -> Void)?

    /// Kurzer Hinweis in der Leiste, was das gewählte Werkzeug tut.
    var annotationHint: String {
        switch annotationTool {
        case .select:
            switch selection {
            case nil:
                loc("Anmerkung anklicken, um sie auszuwählen.", "Click an annotation to select it.")
            case .own:
                loc("Ziehen verschiebt, Doppelklick bearbeitet den Text, ⌫ löscht.",
                    "Drag to move, double-click to edit text, ⌫ to delete.")
            case let .source(ref):
                switch working.editableSourceAnnotation(ref) {
                case .success:
                    loc("Ziehen verschiebt, Doppelklick bearbeitet den Text, ⌫ löscht samt Antworten.",
                        "Drag to move, double-click to edit text, ⌫ to delete with replies.")
                case let .failure(reason):
                    reason.message + loc(" ⌫ löscht sie samt Antworten.", " ⌫ deletes it with its replies.")
                }
            }
        case .highlight, .underline, .strikeOut:
            loc("Text mit der Maus auswählen.", "Select text with the mouse.")
        case .note: loc("Auf die Seite klicken.", "Click on the page.")
        case .ink: loc("Auf der Seite zeichnen.", "Draw on the page.")
        case .rectangle, .ellipse, .textBox: loc("Auf der Seite aufziehen.", "Drag on the page.")
        case .redact:
            loc("Text auswählen oder Fläche aufziehen (⌥ über Text).",
                "Select text or drag an area (⌥ over text).")
        }
    }
    /// Hinweis über der Seite, dass das Dokument ein Formular enthält; `nil`, wenn nicht oder nach dem Schließen.
    private(set) var formNotice: String?
    private var hiddenFormNotice: String?

    func hideFormNotice() {
        hiddenFormNotice = formNotice
        formNotice = nil
    }

    /// Erhöht sich bei jeder neuen Vorschau, damit Miniaturen neu gezeichnet werden.
    private(set) var previewVersion = 0
    private(set) var pageIDs: [PageRef.ID] = []
    private(set) var outline: [OutlineEntry] = []
    /// Je Seite die Nummer ihrer Quelle für den Farbmarker und der Dateiname für den Tooltip.
    private(set) var pageSources: [(colorIndex: Int, name: String)] = []
    /// Farbmarker nur, wenn Seiten aus mehr als einer Quelle stammen.
    private(set) var showsSourceMarkers = false
    private(set) var currentPageIndex = 0
    /// Je Seite: bekommt sie beim Speichern eine Textebene? Für das Symbol an der Miniatur.
    private(set) var recognizesText: [Bool] = []
    /// Fortschritt der laufenden Texterkennung, sonst `nil`.
    var recognitionProgress: (done: Int, total: Int)?
    /// Ausgewählte Miniaturen. Folgt beim Blättern der aktuellen Seite, solange nicht mehrere ausgewählt sind.
    var selectedPages: Set<PageRef.ID> = []

    private(set) var searchQuery = ""
    private(set) var searchResults: [PageMatches] = []
    var selectedMatch: Int?
    /// Der Suchbegriff kommt vor, aber nur noch unter Schwärzungen.
    private(set) var allMatchesRedacted = false
    /// „Alle Treffer schwärzen“ nimmt das ganze Wort, nicht nur den gefundenen Teil.
    var redactsWholeWords = true

    init(working: WorkingDocument) {
        self.working = working
        refreshFromPreview()
    }

    var document: PDFDocument { working.preview.document }

    func page(at index: Int) -> PDFPage? { document.page(at: index) }

    // MARK: Vorschau

    /// Nach einer Änderung am Dokument: neue Vorschau anzeigen, die aktuelle Seite möglichst halten.
    func previewDidChange() {
        let currentID = pageIDs.indices.contains(currentPageIndex) ? pageIDs[currentPageIndex] : nil
        // Genaue Stelle merken, damit z. B. eine neue Anmerkung unten auf der Seite nicht nach oben springen lässt.
        let destination = pdfView?.currentDestination
        let destinationID = destination?.page.flatMap { page -> PageRef.ID? in
            let index = pdfView?.document?.index(for: page) ?? -1
            return pageIDs.indices.contains(index) ? pageIDs[index] : nil
        }
        // Bleibt die Anordnung gleich (Anmerkung, Formularfeld), genau dieselbe Scrollposition behalten: Der Weg über
        // `currentDestination` verschiebt die Seite jedes Mal um ein paar Punkte.
        let scrolled = pdfView?.documentView.map { ($0.frame.size, $0.enclosingScrollView?.contentView.bounds.origin) }
        let oldIDs = pageIDs
        refreshFromPreview()
        pdfView?.document = document
        pdfView?.layoutDocumentView()
        if oldIDs == pageIDs, let (size, origin) = scrolled, let origin, let view = pdfView?.documentView,
           view.frame.size == size, let scrollView = view.enclosingScrollView {
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else if let destination, let destinationID, let index = pageIDs.firstIndex(of: destinationID),
           let page = page(at: index) {
            pdfView?.go(to: PDFDestination(page: page, at: destination.point))
        } else if let currentID, let index = pageIDs.firstIndex(of: currentID) {
            go(toPage: index)
        }
        if !searchQuery.isEmpty { search(searchQuery) }
    }

    private func refreshFromPreview() {
        pageIDs = working.preview.pageIDs
        let plan = working.plan
        pageSources = plan.pages.map { page in
            let index = plan.sources.firstIndex { $0.id == page.source } ?? 0
            return (index, plan.source(of: page)?.displayName ?? "")
        }
        showsSourceMarkers = plan.sourcesInUse.count > 1
        recognizesText = plan.pages.map(\.recognizesText)
        outline = OutlineEntry.entries(of: document)
        selectedPages.formIntersection(pageIDs)
        let notice = working.formNotice
        formNotice = notice == hiddenFormNotice ? nil : notice
        previewVersion += 1
    }

    // MARK: Navigation

    func go(toPage index: Int) {
        guard let page = page(at: index) else { return }
        pdfView?.go(to: page)
    }

    /// Von der `PDFView` gemeldet, wenn die sichtbare Seite wechselt.
    func pageDidChange(to index: Int) {
        currentPageIndex = index
        if selectedPages.count <= 1, pageIDs.indices.contains(index) {
            selectedPages = [pageIDs[index]]
        }
    }

    /// Von der Seitenleiste gemeldet, wenn eine einzelne Miniatur gewählt wurde.
    func thumbnailSelectionDidChange() {
        guard selectedPages.count == 1, let id = selectedPages.first, let index = pageIDs.firstIndex(of: id),
              index != currentPageIndex
        else { return }
        go(toPage: index)
    }

    // MARK: Seitenaktionen

    /// Die Seiten, auf die sich eine Aktion bezieht: die Auswahl in Dokumentreihenfolge, sonst die aktuelle Seite.
    var targetPageIDs: [PageRef.ID] {
        let selected = pageIDs.filter { selectedPages.contains($0) }
        if !selected.isEmpty { return selected }
        return pageIDs.indices.contains(currentPageIndex) ? [pageIDs[currentPageIndex]] : []
    }

    /// Einfügestelle für neue Dateien: hinter der letzten ausgewählten Seite, sonst hinter der aktuellen.
    var insertPosition: Int {
        let positions = targetPageIDs.compactMap { pageIDs.firstIndex(of: $0) }
        return (positions.max() ?? pageIDs.count - 1) + 1
    }

    // MARK: Suche

    func search(_ query: String) {
        searchQuery = query
        searchResults = working.search(query)
        allMatchesRedacted = searchResults.isEmpty && working.hasOnlyRedactedMatches(query)
        selectedMatch = nil
        pdfView?.highlightedSelections = searchResults.flatMap { $0.matches.filter { $0.fieldArea == nil }.map(\.selection) }.map {
            $0.color = .findHighlightColor
            return $0
        }
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            if sidebarMode == .search { sidebarMode = .thumbnails }
        } else {
            sidebarMode = .search
        }
    }

    func show(matchID: Int) {
        guard let match = searchResults.lazy.flatMap(\.matches).first(where: { $0.id == matchID }) else { return }
        if let area = match.fieldArea {
            guard let page = page(at: match.pageIndex) else { return }
            pdfView?.clearSelection()
            pdfView?.go(to: area, on: page)
            return
        }
        pdfView?.setCurrentSelection(match.selection, animate: false)
        pdfView?.go(to: match.selection)
    }

    var matchCount: Int { DocumentSearch.count(searchResults) }
}

/// Die ausgewählte Anmerkung: eine eigene aus dem Plan oder eine aus einer Quelldatei.
enum AnnotationSelection: Equatable {
    case own(PageAnnotation.ID)
    case source(SourceAnnotationRef)
}
