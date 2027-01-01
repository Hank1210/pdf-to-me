import AppKit
import DocKit
import PDFKit
import PDFToMeCore
import SwiftUI
import ToMeKit

/// Das Dokumentfenster: Seitenleiste (SwiftUI) und `PDFView`, dazu Werkzeugleiste und Menüaktionen.
final class DocumentWindowController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate,
    NSMenuItemValidation, NSToolbarItemValidation, DocumentActions, PDFViewZoom, PageCommands, AnnotationInput,
    SignatureInput {
    private let model: DocumentViewModel
    private let pdfView = AnnotatingPDFView()
    private var annotationBar: NSView?
    private var formBar: NSView?
    private let formFiller: FormFiller
    private var signatureBar: NSView?
    private let signaturePlacer: SignaturePlacer
    private var splitViewController = NSSplitViewController()
    /// Neues Design: anderes Gerüst mit eigenen Kennungen, damit sich die gemerkten Größen nicht überschreiben.
    private let usesNewDesign: Bool
    private let shell: ToMeShellState
    /// Aufgabenwahl und Zoomanzeige des neuen Designs.
    let tasks: DesignTasks
    private let zoom = DesignZoom()
    let saved = DesignSaved()
    private var observers: [NSObjectProtocol] = []

    init(document: PDFToMeDocument, working: WorkingDocument, shell: ToMeShellState) {
        self.shell = shell
        usesNewDesign = shell.usesNewDesign
        model = DocumentViewModel(working: working)
        tasks = DesignTasks(model: model)
        formFiller = FormFiller(pdfView: pdfView, model: model, document: document)
        signaturePlacer = SignaturePlacer(pdfView: pdfView, model: model)
        let size = usesNewDesign ? ToMeTokens.defaultWindow : NSSize(width: 1000, height: 760)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.tabbingMode = .preferred
        window.titlebarSeparatorStyle = .automatic
        super.init(window: window)

        configurePDFView()
        configureSplitView()
        window.contentViewController = splitViewController
        window.setContentSize(size)
        window.setFrameAutosaveName(usesNewDesign ? "ToMeDocumentWindow" : "DocumentWindow")
        // Fenster beider Oberflächen nicht in denselben Tabs mischen.
        if usesNewDesign { window.tabbingIdentifier = "ToMeDocumentWindow" }
        configureToolbar()
        if usesNewDesign { followModel() }
        window.initialFirstResponder = pdfView

        working.onChange = { [weak self] in
            self?.model.previewDidChange()
            self?.showAnnotationSelection()
            self?.showForm()
            self?.signaturePlacer.previewDidChange()
        }
        model.onColorPicked = { [weak self] color in self?.recolorSelectedAnnotation(color) }
        model.onToolLeftSelection = { [weak self] in self?.selectAnnotation(nil) }
        model.pdfView = pdfView
        model.commands = self
        document.formFiller = formFiller
        document.signaturePlacer = signaturePlacer
        signaturePlacer.onConfirm = { [weak self] in self?.setSignature($0, on: $1) ?? true }
        model.onPlacingChanged = { [weak self] in
            guard let self else { return }
            self.signatureBar?.isHidden = !self.model.isPlacingSignature
            self.window?.toolbar?.validateVisibleItems()
        }
        showForm()
        shouldCascadeWindows = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        // Fenster zu: eine laufende Erkennung nicht weiterrechnen lassen.
        recognitionTask?.cancel()
    }

    // MARK: Aufbau

    private func configurePDFView() {
        pdfView.document = model.document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.input = self
        pdfView.form = formFiller
        pdfView.signing = self
        observers.append(NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged, object: pdfView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let page = self.pdfView.currentPage else { return }
                self.model.pageDidChange(to: self.model.document.index(for: page))
            }
        })
        guard usesNewDesign else { return }
        zoom.attach(to: pdfView)
        observers.append(NotificationCenter.default.addObserver(
            forName: .PDFViewScaleChanged, object: pdfView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.zoom.refresh() }
        })
    }

    private func configureSplitView() {
        let sidebar = NSHostingController(rootView: SidebarView(model: model, showsProgress: !usesNewDesign))
        // Die Größe gibt das Fenster vor: Eine leere Liste („Keine Ergebnisse“) zöge es sonst zusammen und hielte es fest.
        sidebar.sizingOptions = []
        if usesNewDesign {
            let content = makeCanvas()
            splitViewController = ToMeSplitViewController(
                state: shell, sidebar: sidebar, canvas: content,
                status: DesignStatus(model: model, zoom: zoom, saved: saved, showForm: { [weak self] in self?.showFormInInspector() }),
                inspector: AnyView(DesignInspector(model: model, tasks: tasks, actions: self)),
                autosaveName: "ToMeDocumentSplitView")
            return
        }
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 160
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true
        let controller = NSViewController()
        controller.view = makeContentStack()
        let contentItem = NSSplitViewItem(viewController: controller)
        contentItem.minimumThickness = 320

        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(contentItem)
        splitViewController.splitView.autosaveName = "DocumentSplitView"
    }

    /// Neues Design: die Seite mit der schwebenden Leiste. Der Formular-Hinweis steht im Inspektor.
    private func makeCanvas() -> NSView {
        let canvas = ToMeCanvasView(content: pdfView, bar: DesignFloatingBar(
            model: model, tasks: tasks, done: { [weak self] in self?.endAnnotating() },
            confirmSignature: { [weak self] in self?.signaturePlacer.confirm() },
            cancelSignature: { [weak self] in self?.signaturePlacer.end() }))
        pdfView.coveringView = canvas.bar
        return canvas
    }

    /// Die Seite mit den Leisten darüber.
    private func makeContentStack() -> NSView {
        // Über der Seite die Anmerkungsleiste, nur im Anmerkungsmodus sichtbar.
        let bar = NSHostingView(rootView: AnnotationBar(model: model) { [weak self] in
            self?.endAnnotating()
        })
        bar.isHidden = true
        bar.setContentHuggingPriority(.required, for: .vertical)
        annotationBar = bar
        let signatureBar = NSHostingView(rootView: SignatureBar(
            model: model, confirm: { [weak self] in self?.signaturePlacer.confirm() },
            cancel: { [weak self] in self?.signaturePlacer.end() }))
        signatureBar.isHidden = true
        signatureBar.setContentHuggingPriority(.required, for: .vertical)
        // Die Breite gibt das Fenster vor: Leer oder mit langem Text würde die Leiste es sonst schmaler oder breiter ziehen.
        signatureBar.sizingOptions = [.intrinsicContentSize]
        signatureBar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        signatureBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.signatureBar = signatureBar
        return stack([bar, signatureBar, makeFormBar(), pdfView])
    }

    private func makeFormBar() -> NSView {
        let formBar = NSHostingView(rootView: FormBar(model: model) { [weak self] in
            self?.model.hideFormNotice()
            self?.showForm()
        })
        formBar.setContentHuggingPriority(.required, for: .vertical)
        self.formBar = formBar
        return formBar
    }

    /// Untereinander, jede Ansicht über die ganze Breite.
    private func stack(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.distribution = .fill
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        pdfView.setContentHuggingPriority(.defaultLow, for: .vertical)
        return stack
    }

    /// Nach einer neuen Vorschau: Felder hinterlegen und den Hinweis zeigen.
    private func showForm() {
        formFiller.previewDidChange()
        formBar?.isHidden = model.formNotice == nil
    }

    // MARK: Werkzeugleiste

    private enum ItemID {
        static let zoomOut = NSToolbarItem.Identifier("zoomOut")
        static let zoomIn = NSToolbarItem.Identifier("zoomIn")
        static let twoPages = NSToolbarItem.Identifier("twoPages")
        static let search = NSToolbarItem.Identifier("search")
        static let rotateLeft = NSToolbarItem.Identifier("rotateLeft")
        static let rotateRight = NSToolbarItem.Identifier("rotateRight")
        static let insert = NSToolbarItem.Identifier("insert")
        static let split = NSToolbarItem.Identifier("split")
        static let recognize = NSToolbarItem.Identifier("recognize")
        static let annotate = NSToolbarItem.Identifier("annotate")
        static let sign = NSToolbarItem.Identifier("sign")
        static let save = NSToolbarItem.Identifier("save")
        /// Nur im neuen Design.
        static let task = NSToolbarItem.Identifier("task")
        static let close = NSToolbarItem.Identifier("close")
    }

    /// Alle Fenster einer Oberfläche teilen sich die Kennung: So gilt eine Anpassung überall und wird gemerkt.
    /// Deshalb nie selbst Einträge einfügen oder entfernen: macOS gleicht die Fenster ab, und eine zweite
    /// Seitenleisten-Taste („already contains an item …“) beendet die App.
    private func configureToolbar() {
        let toolbar = NSToolbar(identifier: usesNewDesign ? "ToMeDocumentToolbar" : "DocumentToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window?.toolbar = toolbar
        window?.toolbarStyle = .unified
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        if usesNewDesign {
            // So verteilt, dass auch im kleinsten Fenster alles zu sehen ist: Der Platz über dem Inspektor zählt mit.
            return [.toggleSidebar, .sidebarTrackingSeparator, ItemID.close, ItemID.task, .flexibleSpace, ItemID.rotateLeft,
                    ItemID.rotateRight, ItemID.insert, ItemID.recognize,
                    .inspectorTrackingSeparator, ItemID.sign, ItemID.twoPages, ItemID.save, ItemID.search, .toggleInspector]
        }
        return [.toggleSidebar, .sidebarTrackingSeparator, ItemID.rotateLeft, ItemID.rotateRight, ItemID.insert,
         ItemID.split, ItemID.recognize, ItemID.annotate, ItemID.sign, .flexibleSpace, ItemID.zoomOut, ItemID.zoomIn,
         ItemID.twoPages, .space, ItemID.save, ItemID.search]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
            + (usesNewDesign ? [ItemID.split, ItemID.zoomOut, ItemID.zoomIn] : [])
    }

    /// Aufgabenwahl und Hauptaktion lassen sich nicht entfernen.
    func toolbarImmovableItemIdentifiers(_ toolbar: NSToolbar) -> Set<NSToolbarItem.Identifier> {
        usesNewDesign ? [ItemID.task, ItemID.save] : []
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case ItemID.zoomOut:
            return button(identifier, loc("Verkleinern", "Zoom Out"), "minus.magnifyingglass",
                          #selector(zoomOut(_:)))
        case ItemID.zoomIn:
            return button(identifier, loc("Vergrößern", "Zoom In"), "plus.magnifyingglass", #selector(zoomIn(_:)))
        case ItemID.twoPages:
            return button(identifier, loc("Zwei Seiten", "Two Pages"), "rectangle.split.2x1",
                          #selector(toggleTwoPages(_:)))
        case ItemID.rotateLeft:
            return button(identifier, loc("Nach links drehen", "Rotate Left"), "rotate.left",
                          #selector(rotateLeft(_:)))
        case ItemID.rotateRight:
            return button(identifier, loc("Nach rechts drehen", "Rotate Right"), "rotate.right",
                          #selector(rotateRight(_:)))
        case ItemID.insert:
            return button(identifier, loc("Dateien einfügen", "Insert Files"), "doc.badge.plus",
                          #selector(insertFiles(_:)))
        case ItemID.split:
            return button(identifier, loc("Aufteilen", "Split"), "scissors", #selector(splitDocument(_:)))
        case ItemID.recognize:
            return button(identifier, loc("Text erkennen", "Recognize Text"), "text.viewfinder",
                          #selector(recognizeTextInDocument(_:)))
        case ItemID.annotate:
            return button(identifier, loc("Anmerkungen", "Annotate"), "highlighter",
                          #selector(toggleAnnotationTools(_:)))
        case ItemID.sign:
            return button(identifier, loc("Unterschrift", "Signature"), "signature", #selector(addSignature(_:)))
        case ItemID.task:
            return taskItem()
        case ItemID.close:
            // Wie ⌘W: fragt bei ungesicherten Änderungen nach und schließt in Tabs nur diesen.
            let item = button(identifier, loc("Schließen", "Close"), "xmark.circle", #selector(NSWindow.performClose(_:)))
            item.target = window
            item.toolTip = loc("Dokument schließen (⌘W)", "Close the document (⌘W)")
            // Steht damit direkt vor dem Dateinamen.
            item.isNavigational = true
            return item
        case ItemID.save where usesNewDesign:
            let item = ToMeMainActionItem(itemIdentifier: identifier)
            item.configure(symbol: "square.and.arrow.down", label: loc("Als Kopie speichern", "Save as Copy"),
                           help: loc("Als neue Datei speichern. Ihr Original bleibt unverändert.",
                                     "Save as a new file. Your original stays unchanged."),
                           target: self, action: #selector(saveCopy(_:)))
            item.isAllowed = { [weak self] in self?.canEditDocument ?? false }
            return item
        case ItemID.save:
            return button(identifier, loc("Als Kopie speichern", "Save as Copy"), "square.and.arrow.down",
                          #selector(saveCopy(_:)))
        case ItemID.search:
            let item = NSSearchToolbarItem(itemIdentifier: identifier)
            item.label = loc("Suchen", "Search")
            item.searchField.placeholderString = loc("Im Dokument suchen", "Search in document")
            item.searchField.delegate = self
            item.searchField.sendsWholeSearchString = true
            item.searchField.target = self
            item.searchField.action = #selector(searchFieldChanged(_:))
            return item
        default:
            return nil
        }
    }

    private func button(_ identifier: NSToolbarItem.Identifier, _ label: String, _ symbol: String,
                        _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }

    /// Es gibt Seiten, und es wird gerade keine Unterschrift platziert.
    private var canEditDocument: Bool { !model.pageIDs.isEmpty && !signaturePlacer.isPlacing }

    /// Aus der Toolbar gelesen statt gemerkt: „Symbolleiste anpassen“ legt weitere Exemplare an.
    private var searchItem: NSSearchToolbarItem? {
        window?.toolbar?.items.lazy.compactMap { $0 as? NSSearchToolbarItem }.first
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case ItemID.zoomIn: return pdfView.canZoomIn
        case ItemID.zoomOut: return pdfView.canZoomOut
        case ItemID.rotateLeft, ItemID.rotateRight: return !model.pageIDs.isEmpty
        case ItemID.split, ItemID.save, ItemID.annotate, ItemID.sign:
            return canEditDocument
        case ItemID.recognize: return !model.pageIDs.isEmpty && recognitionTask == nil
        default: return true
        }
    }

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        model.search(sender.stringValue)
    }

    // MARK: Aufgabenwahl (neues Design)

    private func taskItem() -> NSToolbarItem {
        let item = ToMeSegmentedItem(itemIdentifier: ItemID.task)
        item.configure(
            label: loc("Aufgabe", "Task"), segments: DesignTask.allCases.map { .init(title: $0.title, help: $0.help) },
            current: { [weak self] in self?.tasks.current.rawValue ?? 0 },
            isAllowed: { [weak self] in self?.canEditDocument ?? false },
            select: { [weak self] in if let task = DesignTask(rawValue: $0) { self?.select(task) } })
        return item
    }

    func select(_ task: DesignTask) {
        tasks.select(task, setAnnotating: setAnnotating)
        window?.invalidateCursorRects(for: pdfView)
    }

    /// „Formular“ in der Statusleiste: der volle Hinweis, auch bei ausgeblendetem Inspektor.
    func showFormInInspector() {
        select(.read)
        (splitViewController as? ToMeSplitViewController)?.showInspector()
    }

    /// Hält Untertitel und Aufgabenwahl auf dem Stand des Modells, auch nach Menübefehlen und Tastenkürzeln.
    private func followModel() {
        withObservationTracking {
            let count = model.pageIDs.count
            window?.subtitle = count == 1 ? loc("1 Seite", "1 page") : loc("\(count) Seiten", "\(count) pages")
            // Lesen heißt hier auch beobachten: Jede Änderung daran bringt den Schalter auf den neuen Stand.
            let floats = model.isPlacingSignature || [.annotate, .redact].contains(tasks.current)
            pdfView.bottomSpace = floats ? 60 : 0
            window?.toolbar?.items.first { $0.itemIdentifier == ItemID.task }?.validate()
        } onChange: { [weak self] in
            // Gemeldet wird vor der Änderung; gelesen wird danach.
            DispatchQueue.main.async { self?.followModel() }
        }
    }

    // MARK: Menüaktionen

    func focusSearch(_ sender: Any?) {
        searchItem?.beginSearchInteraction()
    }

    func showThumbnails(_ sender: Any?) { showSidebar(.thumbnails) }
    func showOutline(_ sender: Any?) { showSidebar(.outline) }

    private func showSidebar(_ mode: DocumentViewModel.SidebarMode) {
        model.sidebarMode = mode
        if let sidebar = splitViewController.splitViewItems.first, sidebar.isCollapsed {
            sidebar.animator().isCollapsed = false
        }
    }

    func zoomIn(_ sender: Any?) { pdfView.zoomIn(sender) }
    func zoomOut(_ sender: Any?) { pdfView.zoomOut(sender) }

    func resetZoom(_ sender: Any?) {
        pdfView.autoScales = false
        pdfView.scaleFactor = 1
    }

    func zoomToFit(_ sender: Any?) {
        pdfView.autoScales = true
    }

    func toggleTwoPages(_ sender: Any?) {
        pdfView.displayMode = pdfView.displayMode == .twoUpContinuous ? .singlePageContinuous : .twoUpContinuous
    }

    func goToPreviousPage(_ sender: Any?) { pdfView.goToPreviousPage(sender) }
    func goToNextPage(_ sender: Any?) { pdfView.goToNextPage(sender) }
    func goToFirstPage(_ sender: Any?) { pdfView.goToFirstPage(sender) }
    func goToLastPage(_ sender: Any?) { pdfView.goToLastPage(sender) }

    // MARK: Seiten-Werkstatt

    private var pdfDocument: PDFToMeDocument? { document as? PDFToMeDocument }

    func rotateLeft(_ sender: Any?) { rotatePages(model.targetPageIDs, by: .threeQuarters) }
    func rotateRight(_ sender: Any?) { rotatePages(model.targetPageIDs, by: .quarter) }

    /// Entf in der Seitenleiste oder „Seiten → Seiten löschen“. Ist eine eigene Anmerkung ausgewählt, wird sie
    /// gelöscht; der Menüeintrag heißt dann „Anmerkung löschen“.
    @objc func delete(_ sender: Any?) {
        if model.selection != nil {
            deleteSelectedAnnotation()
        } else {
            deletePages(model.targetPageIDs)
        }
    }

    func extractSelectedPages(_ sender: Any?) { extractPages(model.targetPageIDs) }
    func printSelectedPages(_ sender: Any?) { printPages(model.targetPageIDs) }

    /// Druckt nur die gewählten Seiten in Dokumentreihenfolge (README: „selected pages“).
    func printPages(_ ids: [PageRef.ID]) {
        formFiller.finishEditing()
        guard signaturePlacer.finished() else { return }
        guard let window, let pdfDocument, let working = pdfDocument.working, !ids.isEmpty else { return }
        do {
            let selection = try working.plan.extracting(ids)
            let document = try Redacting.printDocument(selection, contents: working.contents)
                ?? PlanAssembler.assemble(selection, contents: working.contents).document
            guard let operation = document.printOperation(
                for: pdfDocument.printInfo, scalingMode: .pageScaleToFit, autoRotate: true)
            else { return }
            operation.jobTitle = working.displayName
            operation.printPanel.options.formUnion([.showsCopies, .showsPreview, .showsOrientation, .showsScaling,
                                                    .showsPaperSize])
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } catch {
            pdfDocument.presentErrorSheet(error)
        }
    }

    func insertFiles(_ sender: Any?) {
        guard let urls = FileImport.chooseFiles() else { return }
        insertFiles(urls, at: model.insertPosition)
    }

    func saveCopy(_ sender: Any?) {
        guard let pdfDocument, let window else { return }
        afterRecognition { [onSaved] in SaveFlow.saveCopy(of: pdfDocument, window: window, onSaved: onSaved) }
    }

    /// „Speichern …“ in der Rückfrage beim Schließen. Meldet, ob gespeichert wurde und das Fenster schließen darf.
    func saveBeforeClosing(_ answer: @escaping (Bool) -> Void) {
        guard let pdfDocument, let window else { return answer(false) }
        // Keine Erfolgsmeldung: Das Fenster schließt gleich.
        afterRecognition({ answer(SaveFlow.saveCopy(of: pdfDocument, window: window, reportResult: false)) },
                         otherwise: { answer(false) })
    }

    /// Wie „Als Kopie speichern“, aber mit Bildern auf 150 dpi als JPEG; meldet die Größe vorher und nachher.
    func saveReduced(_ sender: Any?) {
        guard let pdfDocument, let window else { return }
        afterRecognition { [onSaved] in
            SaveFlow.saveCopy(of: pdfDocument, window: window, reduceImages: true, onSaved: onSaved)
        }
    }

    /// Im neuen Design steht ein reiner Erfolg in der Statusleiste statt in einem Dialog.
    private var onSaved: (([URL]) -> Void)? {
        usesNewDesign ? { [saved] in saved.show($0) } : nil
    }

    func splitDocument(_ sender: Any?) {
        afterRecognition { [weak self] in self?.showSplitSheet() }
    }

    private func showSplitSheet() {
        guard let window, let working = pdfDocument?.working else { return }
        var sheet: NSViewController?
        let view = SplitSheet(
            pageCount: working.plan.pages.count, stem: working.stem,
            onSplit: { [onSaved] parts in
                if let sheet { window.contentViewController?.dismiss(sheet) }
                SaveFlow.split(working, into: parts, window: window, onSaved: onSaved)
            },
            onCancel: { if let sheet { window.contentViewController?.dismiss(sheet) } })
        let controller = NSHostingController(rootView: view)
        sheet = controller
        window.contentViewController?.presentAsSheet(controller)
    }

    func movePages(_ ids: [PageRef.ID], to position: Int) {
        pdfDocument?.perform(loc("Seiten verschieben", "Move Pages")) {
            try $0.change { try $0.move(ids, to: position) }
        }
    }

    func insertFiles(_ urls: [URL], at position: Int) {
        let loaded = FileImport.load(urls, window: window)
        guard !loaded.isEmpty else { return }
        let before = model.pageIDs.count
        pdfDocument?.perform(loc("Dateien einfügen", "Insert Files")) { try $0.insertFiles(loaded, at: position) }
        // Die neuen Seiten auswählen, damit man sieht, wo sie gelandet sind.
        let inserted = model.pageIDs.count - before
        if inserted > 0, position + inserted <= model.pageIDs.count {
            model.selectedPages = Set(model.pageIDs[position..<(position + inserted)])
        }
    }

    func rotatePages(_ ids: [PageRef.ID], by rotation: Rotation) {
        guard !ids.isEmpty else { return }
        pdfDocument?.perform(loc("Drehen", "Rotate")) { try $0.change { try $0.rotate(ids, by: rotation) } }
    }

    func deletePages(_ ids: [PageRef.ID]) {
        guard !ids.isEmpty else { return }
        pdfDocument?.perform(loc("Seiten löschen", "Delete Pages")) { try $0.change { try $0.remove(ids) } }
    }

    func extractPages(_ ids: [PageRef.ID]) {
        guard let window, let working = pdfDocument?.working, !ids.isEmpty else { return }
        afterRecognition { [onSaved] in SaveFlow.extract(ids, of: working, window: window, onSaved: onSaved) }
    }

    // MARK: Texterkennung

    /// Die laufende Erkennung; es läuft immer höchstens eine je Fenster.
    private var recognitionTask: Task<Void, Never>?

    func recognizeTextInDocument(_ sender: Any?) { recognizeText(model.pageIDs) }
    func recognizeTextOnSelectedPages(_ sender: Any?) { recognizeText(model.targetPageIDs) }

    /// Merkt Seiten ohne Text vor (ein Undo-Schritt) und erkennt sie sofort im Hintergrund.
    func recognizeText(_ ids: [PageRef.ID]) {
        guard let pdfDocument, let working = pdfDocument.working, recognitionTask == nil, !ids.isEmpty else { return }
        var marked: [PageRef.ID] = []
        pdfDocument.perform(loc("Text erkennen", "Recognize Text")) { marked = try $0.markedForTextRecognition(ids) }
        guard !marked.isEmpty || !working.pendingRecognition.isEmpty else {
            let alert = NSAlert()
            alert.messageText = ids.count == model.pageIDs.count
                ? loc("Alle Seiten haben schon Text.", "All pages already have text.")
                : loc("Die ausgewählten Seiten haben schon Text.", "The selected pages already have text.")
            alert.informativeText = loc("Texterkennung ist nur für gescannte Seiten ohne Text nötig.",
                                        "Text recognition is only needed for scanned pages without text.")
            if let window { alert.beginSheetModal(for: window) }
            return
        }
        runRecognition(cancelling: marked, then: nil)
    }

    func cancelTextRecognition() {
        recognitionTask?.cancel()
    }

    /// Führt `action` aus, sobald alle vorgemerkten Seiten erkannt sind; erkennt fehlende vorher (z. B. nach einem
    /// Neustart). Bei Abbruch oder Fehler entfällt `action`, stattdessen läuft `otherwise`.
    private func afterRecognition(_ action: @escaping () -> Void, otherwise: (() -> Void)? = nil) {
        // Alles, was speichert, kommt hier vorbei: Eine laufende Eingabe gehört dazu.
        formFiller.finishEditing()
        guard signaturePlacer.finished() else {
            otherwise?()
            return
        }
        guard let working = pdfDocument?.working, recognitionTask == nil else {
            if recognitionTask != nil { NSSound.beep() }
            otherwise?()
            return
        }
        if working.pendingRecognition.isEmpty { action() } else { runRecognition(cancelling: [], then: action, otherwise: otherwise) }
    }

    /// `cancelling`: Seiten, deren Vormerkung beim Abbrechen zurückgenommen wird (die dieses Durchlaufs).
    private func runRecognition(cancelling marked: [PageRef.ID], then action: (() -> Void)?,
                                otherwise: (() -> Void)? = nil) {
        guard let pdfDocument, let working = pdfDocument.working else { return }
        let jobs = working.pendingRecognition
        guard !jobs.isEmpty else {
            action?()
            return
        }
        let cache = working.recognitionCache
        model.recognitionProgress = (0, jobs.count)
        recognitionTask = Task { [weak self] in
            var failure: Error?
            do {
                try await TextRecognitionRun.run(jobs, cache: cache) { done, total in
                    await MainActor.run { self?.model.recognitionProgress = (done, total) }
                }
            } catch {
                failure = error
            }
            guard let self else { return }
            self.recognitionTask = nil
            self.model.recognitionProgress = nil
            switch failure {
            case nil:
                action?()
            case is CancellationError:
                if !marked.isEmpty {
                    pdfDocument.perform(loc("Texterkennung abbrechen", "Cancel Text Recognition")) {
                        try $0.stopTextRecognition(marked)
                    }
                }
                otherwise?()
            case let error?:
                otherwise?()
                pdfDocument.presentErrorSheet(error)
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let hasPages = !model.pageIDs.isEmpty
        switch menuItem.action {
        case #selector(delete(_:)):
            // Die Oberfläche sagt, was gelöscht wird.
            menuItem.title = model.selection != nil ? loc("Anmerkung löschen", "Delete Annotation")
                                                    : loc("Seiten löschen", "Delete Pages")
            return hasPages
        case #selector(rotateLeft(_:)), #selector(rotateRight(_:)):
            return hasPages
        case #selector(saveCopy(_:)), #selector(saveReduced(_:)), #selector(splitDocument(_:)),
             #selector(extractSelectedPages(_:)), #selector(printSelectedPages(_:)), #selector(addSignature(_:)),
             #selector(showRedactTool(_:)):
            return hasPages && !signaturePlacer.isPlacing
        case #selector(recognizeTextInDocument(_:)), #selector(recognizeTextOnSelectedPages(_:)):
            return hasPages && recognitionTask == nil
        case #selector(toggleTwoPages(_:)):
            menuItem.state = pdfView.displayMode == .twoUpContinuous ? .on : .off
        case #selector(toggleAnnotationTools(_:)):
            menuItem.state = (usesNewDesign ? tasks.current == .annotate : model.annotating) ? .on : .off
            return (hasPages || model.annotating) && !signaturePlacer.isPlacing
        case #selector(showThumbnails(_:)):
            menuItem.state = model.sidebarMode == .thumbnails ? .on : .off
        case #selector(showOutline(_:)):
            menuItem.state = model.sidebarMode == .outline ? .on : .off
        case #selector(zoomIn(_:)):
            return pdfView.canZoomIn
        case #selector(zoomOut(_:)):
            return pdfView.canZoomOut
        case #selector(goToPreviousPage(_:)), #selector(goToFirstPage(_:)):
            return pdfView.canGoToPreviousPage
        case #selector(goToNextPage(_:)), #selector(goToLastPage(_:)):
            return pdfView.canGoToNextPage
        default:
            break
        }
        return true
    }
}

// MARK: - Unterschrift

extension DocumentWindowController {
    var isPlacingSignature: Bool { signaturePlacer.isPlacing }

    func movePlacedSignature(to point: CGPoint) {
        signaturePlacer.move(centerTo: point)
        signaturePlacer.focus()
    }

    func addSignature(_ sender: Any?) {
        guard let window, !model.pageIDs.isEmpty, !signaturePlacer.isPlacing else { return }
        formFiller.finishEditing()
        if model.annotating { endAnnotating() }
        var sheet: NSViewController?
        let close = { if let sheet { window.contentViewController?.dismiss(sheet) } }
        let view = SignatureSheet(
            onPlace: { [weak self] artwork in
                SignatureMemory.last = artwork
                close()
                // Erst wenn der Dialog zu ist: Danach gehört der Fokus der Unterschrift.
                DispatchQueue.main.async { self?.signaturePlacer.begin(artwork) }
            },
            onCancel: { close() })
        let controller = NSHostingController(rootView: view)
        sheet = controller
        window.contentViewController?.presentAsSheet(controller)
    }

    /// Setzt eine bestätigte Unterschrift. `false`, wenn weiter platziert werden soll.
    private func setSignature(_ signature: PlacedSignature, on page: PageRef.ID) -> Bool {
        guard formFiller.confirmSigned(page, button: loc("Trotzdem unterschreiben", "Sign Anyway")) else { return false }
        if model.working.isCovered(signature, on: page) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = loc("Hier wäre die Unterschrift verdeckt.", "The signature would be covered here.")
            alert.informativeText = loc(
                "An dieser Stelle liegt ein Formularfeld oder eine Anmerkung der Datei. In der gespeicherten Kopie liegt "
                    + "es über der Unterschrift und verdeckt sie ganz oder teilweise, auch wenn sie hier zu sehen ist.",
                "A form field or an annotation of the file is at this spot. In the saved copy it lies on top of the "
                    + "signature and covers all or part of it, even though you can see the signature here.")
            alert.addButton(withTitle: loc("Andere Stelle wählen", "Choose Another Spot"))
            alert.addButton(withTitle: loc("Trotzdem hinzufügen", "Add Anyway"))
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
        }
        signaturePlacer.end()
        pdfDocument?.perform(loc("Unterschrift hinzufügen", "Add Signature")) { try $0.placeSignature(signature, on: page) }
        return true
    }

    func menu(for signature: PlacedSignature) -> NSMenu? {
        guard !signaturePlacer.isPlacing else { return nil }
        let menu = NSMenu()
        let item = NSMenuItem(title: loc("Unterschrift entfernen", "Remove Signature"),
                              action: #selector(removeSignature(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = signature.id
        menu.addItem(item)
        return menu
    }

    @objc private func removeSignature(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? PlacedSignature.ID else { return }
        pdfDocument?.perform(loc("Unterschrift entfernen", "Remove Signature")) { try $0.removeSignature(id) }
    }
}

// MARK: - Schwärzen

extension DocumentWindowController {
    /// „Bearbeiten → Schwärzen“: die Leiste mit diesem Werkzeug.
    func showRedactTool(_ sender: Any?) {
        if usesNewDesign { return select(.redact) }
        if !model.annotating { setAnnotating(true) }
        model.annotationTool = .redact
        window?.invalidateCursorRects(for: pdfView)
    }

    func redact(_ selection: PDFSelection) {
        guard confirmSigned(selection.pages) else { return }
        pdfDocument?.perform(loc("Schwärzen", "Redact")) { try $0.redact(selection) }
    }

    func redact(_ rect: CGRect, on page: PDFPage) {
        guard let id = model.working.preview.pageID(of: page), confirmSigned([page]) else { return }
        pdfDocument?.perform(loc("Schwärzen", "Redact")) { try $0.redact(rect, on: id) }
    }

    private func confirmSigned(_ pages: [PDFPage]) -> Bool {
        pages.compactMap { model.working.preview.pageID(of: $0) }.allSatisfy {
            formFiller.confirmSigned($0, button: loc("Trotzdem schwärzen", "Redact Anyway"))
        }
    }

    func menu(for redaction: Redaction) -> NSMenu? {
        guard !signaturePlacer.isPlacing else { return nil }
        let menu = NSMenu()
        let item = NSMenuItem(title: loc("Schwärzung entfernen", "Remove Redaction"), action: #selector(removeRedaction(_:)),
                              keyEquivalent: "")
        item.target = self
        item.representedObject = redaction.id
        menu.addItem(item)
        return menu
    }

    @objc private func removeRedaction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Redaction.ID else { return }
        pdfDocument?.perform(loc("Schwärzung entfernen", "Remove Redaction")) { try $0.removeRedaction(id) }
    }

    /// Eine Anmerkung, die eine Schwärzung berührt, käme nicht in die Datei; sie entsteht deshalb gar nicht erst.
    private func refusesRedacted(_ annotations: [(annotation: PageAnnotation, page: PageRef.ID)]) -> Bool {
        let touches = annotations.contains { entry in
            model.working.plan.page(withID: entry.page)?.isRedacted(entry.annotation.bounds) == true
        }
        guard touches, let window else { return touches }
        let alert = NSAlert()
        alert.messageText = loc("Hier ist geschwärzt.", "This area is redacted.")
        alert.informativeText = loc(
            "Anmerkungen, die eine Schwärzung berühren, werden nicht gespeichert. Wählen Sie eine andere Stelle.",
            "Annotations that touch a redaction are not saved. Choose another spot.")
        alert.beginSheetModal(for: window)
        return true
    }

    /// Schwärzt den Suchbegriff im ganzen Dokument. Auf gescannten Seiten wird er vorher im Bild gesucht.
    func redactAllMatches() {
        formFiller.finishEditing()
        guard recognitionTask == nil, signaturePlacer.finished(), let pdfDocument, !model.searchQuery.isEmpty else { return }
        let pages = model.searchResults.compactMap { model.page(at: $0.pageIndex) }
        guard confirmSigned(pages) else { return }
        let draft = model.working.redactAllDraft(matching: model.searchQuery, wholeWords: model.redactsWholeWords)
        guard draft.scanCount > 0 else { return finishRedactAll(draft, located: [:]) }
        model.recognitionProgress = (0, draft.scanCount)
        recognitionTask = Task { [weak self] in
            let result: Result<[PageRef.ID: [[CGRect]]], Error>
            do {
                result = .success(try await draft.locate { done, total in
                    await MainActor.run { self?.model.recognitionProgress = (done, total) }
                })
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.recognitionTask = nil
            self.model.recognitionProgress = nil
            switch result {
            case let .success(located): self.finishRedactAll(draft, located: located)
            case .failure(is CancellationError): break
            case let .failure(error): pdfDocument.presentErrorSheet(error)
            }
        }
    }

    private func finishRedactAll(_ draft: RedactAllDraft, located: [PageRef.ID: [[CGRect]]]) {
        var result: RedactAllResult?
        pdfDocument?.perform(loc("Alle Treffer schwärzen", "Redact All Matches")) {
            result = try $0.redactAll(draft, located: located)
        }
        guard let result, let window else { return }
        let alert = NSAlert()
        alert.messageText = switch result.added {
        case 0: loc("Es gibt nichts weiter zu schwärzen.", "There is nothing more to redact.")
        case 1: loc("Eine Stelle geschwärzt.", "One place redacted.")
        default: loc("\(result.added) Stellen geschwärzt.", "\(result.added) places redacted.")
        }
        var details: [String] = []
        if !result.scannedPages.isEmpty {
            let pages = SaveFlow.list(result.scannedPages)
            details.append(loc("Gescannt: \(pages). Bitte sehen Sie dort nach, ob jede Stelle ganz überdeckt ist.",
                               "Scanned: \(pages). Please check there that every place is completely covered."))
        }
        if !result.uncertainPages.isEmpty {
            let pages = SaveFlow.list(result.uncertainPages)
            details.append(loc("Auf \(pages) waren nicht alle Treffer im Bild zu finden.",
                               "On \(pages), not all matches could be found in the image."))
        }
        if !result.pagesWithoutText.isEmpty {
            let pages = SaveFlow.list(result.pagesWithoutText)
            details.append(loc("Nicht durchsucht, weil ohne Text: \(pages).", "Not searched because they have no text: \(pages)."))
        }
        details.append(loc("Andere Schreibweisen (etwa „Mueller“ statt „Müller“) und Text in Bildern findet die Suche nicht.",
                           "The search does not find other spellings (such as “Mueller” for “Müller”) or text in images."))
        alert.informativeText = details.joined(separator: "\n\n")
        alert.beginSheetModal(for: window)
    }
}

// MARK: - Anmerkungen

extension DocumentWindowController {
    /// Schaltet die Anmerkungswerkzeuge um; im neuen Design zwischen „Anmerken“ und „Lesen“.
    func toggleAnnotationTools(_ sender: Any?) {
        if usesNewDesign {
            select(tasks.current == .annotate ? .read : .annotate)
        } else {
            setAnnotating(!model.annotating)
        }
    }

    /// „Fertig“, auch beim Schwärzen.
    private func endAnnotating() {
        if usesNewDesign { select(.read) } else { setAnnotating(false) }
    }

    /// Blendet die Anmerkungsleiste ein oder aus. Aus heißt: Maus und Trackpad verhalten sich wieder normal.
    private func setAnnotating(_ annotating: Bool) {
        formFiller.finishEditing()
        model.annotating = annotating
        if !model.annotating { selectAnnotation(nil) }
        annotationBar?.isHidden = !model.annotating
        pdfView.clearSelection()
        window?.invalidateCursorRects(for: pdfView)
    }

    var activeTool: AnnotationTool? { model.annotating ? model.annotationTool : nil }
    var activeColor: AnnotationColor { model.annotationColor }

    func add(_ annotation: PageAnnotation, on page: PDFPage) {
        var annotation = annotation
        // Notizen und Textboxen brauchen einen Text; ohne Text entsteht nichts.
        switch annotation.kind {
        case let .note(point, _):
            guard let text = TextPrompt.ask(title: loc("Notiz", "Note"), confirm: loc("Hinzufügen", "Add"))
            else { return }
            annotation.kind = .note(at: point, text: text)
        case let .textBox(rect, _, size):
            guard let text = TextPrompt.ask(title: loc("Textbox", "Text Box"), confirm: loc("Hinzufügen", "Add"))
            else { return }
            annotation.kind = .textBox(rect: rect, text: text, fontSize: size)
        default:
            break
        }
        guard let pdfDocument, let id = model.working.preview.pageID(of: page), !refusesRedacted([(annotation, id)])
        else { return }
        pdfDocument.perform(loc("Anmerkung hinzufügen", "Add Annotation")) { working in
            try working.change { try $0.addAnnotation(annotation, to: id) }
        }
    }

    func mark(_ selection: PDFSelection, style: PageAnnotation.MarkupStyle) {
        guard let pdfDocument else { return }
        let lines = selection.selectionsByLine()
        // Je Seite eine Anmerkung mit einem Rechteck je Zeile.
        var additions: [(annotation: PageAnnotation, page: PageRef.ID)] = []
        for page in selection.pages {
            guard let id = model.working.preview.pageID(of: page) else { continue }
            let rects = lines.filter { $0.pages.contains(page) }.map { $0.bounds(for: page) }
                .filter { $0.width > 0 && $0.height > 0 }
            guard !rects.isEmpty else { continue }
            additions.append((PageAnnotation(kind: .markup(style, lines: rects.map(PageRect.init)),
                                             color: model.annotationColor, lineWidth: 1), id))
        }
        guard !additions.isEmpty, !refusesRedacted(additions) else { return }
        let name = switch style {
        case .highlight: loc("Markieren", "Highlight")
        case .underline: loc("Unterstreichen", "Underline")
        case .strikeOut: loc("Durchstreichen", "Strike Out")
        }
        pdfDocument.perform(name) { working in
            try working.change { try $0.addAnnotations(additions) }
        }
    }
}

// MARK: - Eigene Anmerkungen bearbeiten

extension DocumentWindowController {
    var hasAnnotationSelection: Bool { model.selection != nil }

    func selectAnnotation(_ id: PageAnnotation.ID?) {
        select(id.map(AnnotationSelection.own))
    }

    func selectSourceAnnotation(at point: CGPoint, on page: PDFPage) -> Bool {
        let preview = model.working.preview
        // Die oberste, ohne Popups (deren Fläche ist auch zugeklappt groß) und ohne den Auswahlrahmen.
        let hit = page.annotations.reversed().first { annotation in
            annotation.type != "Popup" && !(annotation is SelectionFrame)
                && preview.sourceAnnotation(for: annotation) != nil
                && annotation.bounds.insetBy(dx: -2, dy: -2).contains(point)
        }
        guard let hit, let ref = preview.sourceAnnotation(for: hit) else { return false }
        select(.source(ref))
        return true
    }

    func comment(at point: CGPoint, on page: PDFPage) -> AnnotationComment? {
        // Eigene Anmerkung: Notiztext oder Kommentar. Eigene Textboxen zeigen ihren Text ohnehin.
        if let own = page.previewAnnotation(at: point)?.annotation {
            if case .textBox = own.kind { return nil }
            guard let text = own.text, !text.isEmpty else { return nil }
            return AnnotationComment(author: own.author, text: text, bounds: own.bounds, editTarget: .own(own.id))
        }
        // Aus der Datei: die oberste löschbare Anmerkung an der Stelle (keine Links, keine Formularfelder).
        let preview = model.working.preview
        for annotation in page.annotations.reversed() {
            guard annotation.type != "Popup", !(annotation is SelectionFrame),
                  annotation.bounds.insetBy(dx: -2, dy: -2).contains(point),
                  let ref = preview.sourceAnnotation(for: annotation)
            else { continue }
            let shown = preview.shownAnnotation(ref) ?? annotation
            let text = (shown.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Eine Textbox zeigt ihren Text schon auf der Seite.
            guard !text.isEmpty, shown.type != "FreeText" else { return nil }
            let author = shown.userName.flatMap { $0.isEmpty ? nil : $0 }
            let editable = (try? model.working.editableSourceAnnotation(ref).get()) != nil
            return AnnotationComment(author: author, text: text, bounds: shown.bounds,
                                     editTarget: editable ? .source(ref) : nil)
        }
        return nil
    }

    private func select(_ selection: AnnotationSelection?) {
        guard model.selection != selection else { return }
        model.selection = selection
        showAnnotationSelection()
    }

    /// Markiert die ausgewählte Anmerkung in der Vorschau, auch nach einer neuen Vorschau. Gibt es sie nicht mehr
    /// (z. B. nach Rückgängig), wird die Auswahl aufgehoben.
    func showAnnotationSelection() {
        let preview = model.working.preview
        switch model.selection {
        case let .own(id) where model.working.plan.annotation(withID: id) == nil:
            model.selection = nil
        case let .source(ref) where preview.shownAnnotation(ref) == nil:
            model.selection = nil
        default:
            break
        }
        let document = model.document
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            var changed = false
            for case let shown as PreviewAnnotation in page.annotations {
                let selected = shown.annotation.id == model.selectedOwnAnnotation
                if shown.isSelected != selected {
                    shown.isSelected = selected
                    changed = true
                }
            }
            for case let frame as SelectionFrame in page.annotations {
                page.removeAnnotation(frame)
                changed = true
            }
            if case let .source(ref) = model.selection, let shown = preview.shownAnnotation(ref),
               shown.page === page {
                page.addAnnotation(SelectionFrame(around: shown.bounds))
                changed = true
            }
            if changed { pdfView.annotationsChanged(on: page) }
        }
    }

    // MARK: Ändern

    func editableSelectedSourceAnnotation() -> (annotation: PageAnnotation, shown: PDFAnnotation)? {
        guard case let .source(ref) = model.selection, let shown = model.working.preview.shownAnnotation(ref),
              let annotation = try? model.working.editableSourceAnnotation(ref).get()
        else { return nil }
        return (annotation, shown)
    }

    func moveSelectedAnnotation(to annotation: PageAnnotation) {
        guard let selection = model.selection else { return }
        apply(annotation, to: selection, name: loc("Anmerkung verschieben", "Move Annotation"))
    }

    func editTextOfSelectedAnnotation() {
        if let selection = model.selection { editText(of: selection) }
    }

    func editText(of selection: AnnotationSelection) {
        guard var edited = editableAnnotation(selection) else {
            NSSound.beep()   // der Grund steht in der Leiste
            return
        }
        // Vor dem Tippen fragen: Ein Abbruch soll keinen Text kosten.
        if case .source = selection, !confirmReplacing() { return }
        let title = switch edited.kind {
        case .note: loc("Notiz", "Note")
        case .textBox: loc("Textbox", "Text Box")
        case .markup, .ink, .shape: loc("Kommentar", "Comment")
        }
        let old = edited.text ?? ""
        guard let new = TextPrompt.ask(title: title, initial: old, confirm: loc("Übernehmen", "Apply"),
                                       allowsEmpty: edited.allowsComment && !old.isEmpty),
              new != old
        else { return }
        edited.text = new
        apply(edited, to: selection, name: loc("Anmerkung bearbeiten", "Edit Annotation"))
    }

    /// Die Anmerkung zu einer Auswahl in bearbeitbarer Fassung.
    private func editableAnnotation(_ selection: AnnotationSelection) -> PageAnnotation? {
        switch selection {
        case let .own(id):
            model.working.plan.annotation(withID: id).map { $0.page.annotations[$0.index] }
        case let .source(ref):
            try? model.working.editableSourceAnnotation(ref).get()
        }
    }

    /// Übernimmt eine geänderte Anmerkung. Eine aus der Datei wird dabei durch die eigene Fassung ersetzt und bleibt
    /// ausgewählt.
    private func apply(_ annotation: PageAnnotation, to selection: AnnotationSelection, name: String) {
        let page: PageRef.ID? = switch selection {
        case let .own(id): model.working.plan.annotation(withID: id)?.page.id
        case let .source(ref): ref.page
        }
        if let page, refusesRedacted([(annotation, page)]) { return }
        switch selection {
        case .own:
            pdfDocument?.perform(name) { try $0.changeAnnotation(annotation) }
        case let .source(ref):
            guard confirmReplacing() else { return }
            let wasSelected = model.selection == selection
            pdfDocument?.perform(name) { try $0.replaceSourceAnnotation(ref, with: annotation) }
            if wasSelected, model.working.plan.annotation(withID: annotation.id) != nil {
                select(.own(annotation.id))
            }
        }
    }

    /// Weist beim ersten Mal darauf hin, dass sich das Aussehen ändern kann. `false` bei Abbruch.
    private func confirmReplacing() -> Bool {
        let key = "didExplainReplacingAnnotations"
        guard !UserDefaults.standard.bool(forKey: key) else { return true }
        let alert = NSAlert()
        alert.messageText = loc("Anmerkung aus einem anderen Programm bearbeiten?",
                                "Edit an annotation from another app?")
        alert.informativeText = loc(
            "PDF to me zeichnet sie dabei im eigenen Stil neu; sie kann danach etwas anders aussehen. Autor, "
                + "Erstellungsdatum und Antworten bleiben erhalten. Ihre Originaldatei wird nicht verändert. "
                + "Dieser Hinweis erscheint nur einmal.",
            "PDF to me redraws it in its own style, so it may look slightly different. Author, creation date and "
                + "replies are kept. Your original file is not changed. This message is shown only once.")
        alert.addButton(withTitle: loc("Bearbeiten", "Edit"))
        alert.addButton(withTitle: loc("Abbrechen", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return true
    }

    func deleteSelectedAnnotation() {
        guard let selection = model.selection else { return }
        model.selection = nil
        pdfDocument?.perform(loc("Anmerkung löschen", "Delete Annotation")) { working in
            switch selection {
            case let .own(id): try working.removeAnnotation(id)
            case let .source(ref): try working.removeSourceAnnotation(ref)
            }
        }
    }

    func recolorSelectedAnnotation(_ color: AnnotationColor) {
        guard let selection = model.selection, var recolored = editableAnnotation(selection) else { return }
        // Die Deckkraft einer Anmerkung aus einem anderen Programm bleibt.
        let old = recolored.color
        recolored.color = color
        recolored.color.alpha = old.alpha
        guard recolored.color != old else { return }
        apply(recolored, to: selection, name: loc("Farbe ändern", "Change Color"))
    }
}
