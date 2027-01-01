import AppKit
import DocKit
import PDFKit
@testable import PDFToMeCore
import SwiftUI
import ToMeKit
import XCTest
@testable import PDFToMeApp

/// Das neue Fenster-Gerüst: Schalter, gemerkte Bereiche und Vorschaubilder.
@MainActor
final class DesignTests: XCTestCase {
    private let suite = "PDFToMeDesignTests"
    private var defaults: UserDefaults!
    private var before = AppLanguage.en
    private var file: URL!
    /// Das Dokument des zuletzt geöffneten Fensters.
    private var working: WorkingDocument?

    override func setUp() async throws {
        _ = NSApplication.shared
        before = Localization.current
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        file = FileManager.default.temporaryDirectory.appendingPathComponent("Beispiel \(UUID().uuidString).pdf")
        try Self.example().write(to: file)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        Localization.current = before
        try? FileManager.default.removeItem(at: file)
    }

    func testNewDesignIsOnByDefault() {
        let shell = ToMeShellState(defaults: defaults)
        XCTAssertTrue(shell.usesNewDesign)
        XCTAssertTrue(shell.showsSidebar)
        XCTAssertTrue(shell.showsInspector)
    }

    func testLaunchArgumentSwitchesDesign() {
        // Startparameter kommen als Text an.
        defaults.set("YES", forKey: "toMeNewDesign")
        XCTAssertTrue(ToMeShellState(defaults: defaults).usesNewDesign)
        defaults.set("NO", forKey: "toMeNewDesign")
        XCTAssertFalse(ToMeShellState(defaults: defaults).usesNewDesign)
    }

    func testRemembersTheOldDesign() {
        ToMeShellState(defaults: defaults).usesNewDesign = false
        XCTAssertFalse(ToMeShellState(defaults: defaults).usesNewDesign)
    }

    func testOldDesignKeepsItsWindow() throws {
        try withWindow(newDesign: false) { controller, window in
            let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
            XCTAssertFalse(split is ToMeSplitViewController)
            XCTAssertEqual(split.splitViewItems.count, 2)
            XCTAssertEqual(window.toolbar?.identifier, "DocumentToolbar")
            XCTAssertEqual(window.frameAutosaveName, "DocumentWindow")
            XCTAssertFalse(controller.toolbarDefaultItemIdentifiers(window.toolbar!).contains(.toggleInspector))
        }
    }

    func testNewDesignHasThreePanesAndMinimumSize() throws {
        try withWindow(newDesign: true) { _, window in
            let split = try XCTUnwrap(window.contentViewController as? ToMeSplitViewController)
            XCTAssertEqual(split.splitViewItems.map(\.behavior), [.sidebar, .default, .inspector])
            XCTAssertEqual(window.toolbar?.identifier, "ToMeDocumentToolbar")
            window.setFrame(CGRect(x: 0, y: 0, width: 500, height: 300), display: false)
            window.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(window.frame.width, ToMeTokens.minimumWindow.width)
            XCTAssertGreaterThanOrEqual(window.frame.height, ToMeTokens.minimumWindow.height)
        }
    }

    func testRemembersHiddenPanes() throws {
        try withWindow(newDesign: true) { _, window in
            let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
            split.splitViewItems[0].isCollapsed = true
            split.splitViewItems[2].isCollapsed = true
        }
        let next = ToMeShellState(defaults: defaults)
        XCTAssertFalse(next.showsSidebar)
        XCTAssertFalse(next.showsInspector)
        try withWindow(newDesign: true) { _, window in
            let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [true, false, true])
        }
    }

    /// Mehrere Dokumente zugleich, wie in Tabs.
    func testSeveralWindowsAtOnce() throws {
        try withWindow(newDesign: true) { _, first in
            try withWindow(newDesign: true) { _, second in
                XCTAssertEqual(first.toolbar?.items.count, second.toolbar?.items.count)
                let count = try XCTUnwrap(first.toolbar?.items.count)
                first.toolbar?.removeItem(at: count - 1)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                XCTAssertEqual(second.toolbar?.items.count, count - 1)
                first.toolbar?.insertItem(withItemIdentifier: .toggleInspector, at: count - 1)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                // Die Taste, an der eine doppelte Kennung in SwiftUI-Fenstern scheitert, hier auch in Tabs.
                first.addTabbedWindow(second, ordered: .above)
                first.toolbar?.removeItem(at: 0)
                spin(0.2)
                XCTAssertNotEqual(second.toolbar?.items.first?.itemIdentifier, .toggleSidebar)
                first.toolbar?.insertItem(withItemIdentifier: .toggleSidebar, at: 0)
                spin(0.2)
                XCTAssertEqual(second.toolbar?.items.map(\.itemIdentifier), first.toolbar?.items.map(\.itemIdentifier))
                XCTAssertEqual(second.toolbar?.items.filter { $0.itemIdentifier == .toggleSidebar }.count, 1)
            }
        }
    }

    // MARK: Toolbar

    private func taskSwitch(_ window: NSWindow) throws -> ToMeSegmentedItem {
        try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "task" } as? ToMeSegmentedItem)
    }

    private func spin(_ seconds: Double = 0.1) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Der Schalter folgt dem Modell, egal ob Menü, Kürzel oder Leiste die Aufgabe ändert.
    func testTaskSwitchFollowsCommands() throws {
        try withWindow(newDesign: true) { controller, window in
            let taskSwitch = try self.taskSwitch(window)
            // Der Schalter zieht erst im nächsten Durchlauf nach; auf einem ausgelasteten Mac dauert das länger.
            @MainActor func expect(_ task: DesignTask, line: UInt = #line) {
                let end = Date().addingTimeInterval(10)
                repeat { spin() } while taskSwitch.control.selectedSegment != task.rawValue && Date() < end
                XCTAssertEqual(DesignTask(rawValue: taskSwitch.control.selectedSegment), task, line: line)
            }
            expect(.read)
            controller.showRedactTool(nil)
            expect(.redact)
            XCTAssertEqual(controller.activeTool, .redact)
            // ⇧⌘A beim Schwärzen führt zum Anmerken, und zwar nie mit dem Schwärzen-Werkzeug.
            controller.toggleAnnotationTools(nil)
            expect(.annotate)
            XCTAssertEqual(controller.activeTool, .highlight)
            controller.toggleAnnotationTools(nil)
            expect(.read)
            XCTAssertNil(controller.activeTool)
            controller.select(.pages)
            expect(.pages)
            XCTAssertNil(controller.activeTool)
            controller.toggleAnnotationTools(nil)
            controller.toggleAnnotationTools(nil)
            expect(.read)
        }
    }

    /// Der Knopf vor dem Dateinamen schließt das Dokument wie ⌘W.
    func testCloseButtonClosesTheDocument() throws {
        try withWindow(newDesign: true) { controller, window in
            let close = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "close" })
            XCTAssertTrue(close.isNavigational)
            XCTAssertTrue(close.target === window)
            let closed = expectation(forNotification: NSWindow.willCloseNotification, object: window)
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(close.action), to: close.target, from: close))
            wait(for: [closed], timeout: 10)
        }
    }

    func testAnnotateRemembersItsToolAfterRedacting() throws {
        let model = DocumentViewModel(working: try WorkingDocument(opening: file, sessionStore: nil))
        let tasks = DesignTasks(model: model)
        let set: (Bool) -> Void = { model.annotating = $0 }
        tasks.select(.annotate, setAnnotating: set)
        model.annotationTool = .ink
        tasks.select(.redact, setAnnotating: set)
        XCTAssertEqual(model.annotationTool, .redact)
        tasks.select(.annotate, setAnnotating: set)
        XCTAssertEqual(model.annotationTool, .ink)
        // Die bisherige Leiste kann „Schwärzen“ auch direkt wählen.
        model.annotationTool = .redact
        XCTAssertEqual(tasks.current, .redact)
    }

    /// VoiceOver liest die Zelle vor; an der Ansicht allein bliebe der Schalter ohne Namen.
    func testTaskSwitchHasANameForVoiceOver() throws {
        Localization.current = .de
        try withWindow(newDesign: true) { _, window in
            XCTAssertEqual(try taskSwitch(window).control.cell?.accessibilityLabel(), "Aufgabe")
        }
    }

    func testClickingASegmentChangesTheTask() throws {
        try withWindow(newDesign: true) { controller, window in
            let taskSwitch = try self.taskSwitch(window)
            taskSwitch.control.selectedSegment = DesignTask.annotate.rawValue
            taskSwitch.control.sendAction(taskSwitch.control.action, to: taskSwitch.control.target)
            XCTAssertEqual(controller.tasks.current, .annotate)
            XCTAssertEqual(controller.activeTool, .highlight)
        }
    }

    func testOldDesignKeepsRedactToolInTheAnnotationBar() throws {
        try withWindow(newDesign: false) { controller, window in
            XCTAssertEqual(window.subtitle, "")
            controller.showRedactTool(nil)
            XCTAssertEqual(controller.activeTool, .redact)
            controller.toggleAnnotationTools(nil)
            XCTAssertNil(controller.activeTool)
            controller.toggleAnnotationTools(nil)
            XCTAssertEqual(controller.activeTool, .redact)
        }
    }

    func testTaskAndSaveCannotBeRemovedOrUsedWhilePlacingASignature() throws {
        try withWindow(newDesign: true) { controller, window in
            let toolbar = try XCTUnwrap(window.toolbar)
            XCTAssertEqual(Set(controller.toolbarImmovableItemIdentifiers(toolbar).map(\.rawValue)), ["task", "save"])
            let taskSwitch = try self.taskSwitch(window)
            let save = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "save" })
            toolbar.validateVisibleItems()
            XCTAssertTrue(save.isEnabled)
            XCTAssertTrue(taskSwitch.isEnabled)
            try beginSignature(controller)
            spin()
            toolbar.validateVisibleItems()
            XCTAssertTrue(controller.isPlacingSignature)
            XCTAssertFalse(save.isEnabled)
            XCTAssertFalse(taskSwitch.isEnabled)
            taskSwitch.control.selectedSegment = DesignTask.redact.rawValue
            taskSwitch.control.sendAction(taskSwitch.control.action, to: taskSwitch.control.target)
            XCTAssertEqual(controller.tasks.current, .read)
        }
    }

    /// Der Knopf für macOS vor 26, der sich hier nur ohne Systemstil prüfen lässt.
    func testMainActionWithoutSystemStyle() throws {
        final class Target: NSObject { @objc func run(_ sender: Any?) {} }
        let target = Target()
        let item = ToMeMainActionItem(itemIdentifier: .init("main"))
        item.configure(symbol: "square.and.arrow.down", label: "Save", help: "Save", target: target, action: #selector(Target.run(_:)),
                       systemStyle: false)
        let button = try XCTUnwrap(item.view as? NSButton)
        XCTAssertEqual(button.action, #selector(Target.run(_:)))
        item.isAllowed = { false }
        item.validate()
        XCTAssertFalse(button.isEnabled)
    }

    /// In normaler Größe ist alles zu sehen. Im kleinsten Fenster dürfen nur zwei Einträge in das Überlaufmenü, die
    /// auch im Inspektor stehen.
    func testToolbarFitsTheWindow() throws {
        for (language, size) in AppLanguage.allCases.flatMap({ [($0, ToMeTokens.minimumWindow), ($0, ToMeTokens.defaultWindow)] }) {
            Localization.current = language
            try withWindow(newDesign: true, size: size) { _, window in
                window.title = "Ein ziemlich langer Dateiname, wie er im Alltag vorkommt.pdf"
                let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
                split.splitView.setPosition(ToMeTokens.idealSidebarWidth, ofDividerAt: 0)
                spin(0.3)
                let toolbar = try XCTUnwrap(window.toolbar)
                let hidden = Set(toolbar.items.map(\.itemIdentifier))
                    .subtracting((toolbar.visibleItems ?? []).map(\.itemIdentifier))
                    // Trennlinien zählt macOS nie als sichtbar.
                    .subtracting([.sidebarTrackingSeparator, .inspectorTrackingSeparator])
                let mayHide: Set<String> = size == ToMeTokens.minimumWindow ? ["insert", "recognize"] : []
                XCTAssertEqual(Set(hidden.map(\.rawValue)).subtracting(mayHide), [], "\(language) \(size)")
                XCTAssertEqual(window.subtitle, language == .de ? "3 Seiten" : "3 pages")
            }
        }
    }

    // MARK: Schwebende Leiste

    private func canvas(_ window: NSWindow) throws -> ToMeCanvasView {
        func find(_ view: NSView) -> ToMeCanvasView? {
            (view as? ToMeCanvasView) ?? view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(XCTUnwrap(window.contentView)))
    }

    private func pressEscape(_ window: NSWindow) throws -> Bool {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        return window.performKeyEquivalent(with: event)
    }

    private func beginSignature(_ controller: DocumentWindowController) throws {
        let artwork = try SignatureArtwork(strokes: [[CGPoint(x: 10, y: 10), CGPoint(x: 190, y: 90)]],
                                           color: CGColor(gray: 0, alpha: 1), lineWidth: 2)
        try XCTUnwrap((controller.document as? PDFToMeDocument)?.signaturePlacer).begin(artwork)
    }

    func testFloatingBarBelongsToTheTaskAndEscapeEndsIt() throws {
        try withWindow(newDesign: true) { controller, window in
            let bar = try canvas(window).bar
            @MainActor func height() -> CGFloat { spin(0.3); window.layoutIfNeeded(); return bar.frame.height }
            XCTAssertEqual(height(), 0)
            controller.select(.pages)
            XCTAssertEqual(height(), 0)
            for task in [DesignTask.annotate, .redact] {
                controller.select(task)
                XCTAssertGreaterThan(height(), 20)
                XCTAssertTrue(try pressEscape(window))
                XCTAssertEqual(controller.tasks.current, .read)
                XCTAssertEqual(height(), 0)
            }
            try beginSignature(controller)
            XCTAssertGreaterThan(height(), 20)
            XCTAssertTrue(try pressEscape(window))
            XCTAssertFalse(controller.isPlacingSignature)
            XCTAssertEqual(height(), 0)
        }
    }

    /// Auch wenn Seitenleiste und Inspektor so breit wie möglich sind, bleibt die Leiste ganz zu sehen.
    func testFloatingBarFitsTheNarrowestCanvas() throws {
        try withWindow(newDesign: true, size: ToMeTokens.minimumWindow) { controller, window in
            let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
            split.splitView.setPosition(ToMeTokens.sidebarWidth.upperBound, ofDividerAt: 0)
            split.splitView.setPosition(0, ofDividerAt: 1)
            controller.select(.annotate)
            spin(0.4)
            window.layoutIfNeeded()
            let canvas = try canvas(window)
            XCTAssertLessThan(canvas.frame.width, 520)
            XCTAssertGreaterThanOrEqual(canvas.bar.frame.minX, 0)
            XCTAssertLessThanOrEqual(canvas.bar.frame.maxX, canvas.bounds.maxX)
            XCTAssertGreaterThan(canvas.bar.frame.width, 300)
        }
    }

    /// Ganz nach unten gescrollt liegt das Ende der letzten Seite über der Leiste, auch nach einer Änderung.
    func testFloatingBarDoesNotCoverTheEndOfTheLastPage() throws {
        try withWindow(newDesign: true) { controller, window in
            let canvas = try canvas(window)
            let pdf = try XCTUnwrap(window.initialFirstResponder as? PDFView)
            @MainActor func endOfLastPage() throws -> CGFloat {
                let page = try XCTUnwrap(pdf.document?.page(at: 2))
                let clip = try XCTUnwrap(pdf.documentView?.enclosingScrollView?.contentView)
                var far = clip.bounds
                far.origin.y = clip.documentView?.isFlipped == true ? 100_000 : -100_000
                clip.scroll(to: clip.constrainBoundsRect(far).origin)
                pdf.layoutDocumentView()
                return canvas.convert(pdf.convert(pdf.convert(page.bounds(for: .cropBox), from: page), to: nil), from: nil).minY
            }
            controller.select(.annotate)
            spin(0.4)
            window.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(try endOfLastPage(), canvas.bar.frame.maxY - 1)
            let working = try XCTUnwrap(working)
            let first = try XCTUnwrap(working.plan.pages.first?.id)
            try working.change { try $0.rotate([first], by: .half) }
            spin(0.3)
            XCTAssertGreaterThanOrEqual(try endOfLastPage(), canvas.bar.frame.maxY - 1)
            controller.select(.read)
            spin(0.3)
            XCTAssertLessThan(try endOfLastPage(), 20)
        }
    }

    /// Eine weiße Seite unter der durchscheinenden Toolbar macht sie im Dunkelmodus unlesbar.
    func testPageStaysBelowTheToolbar() throws {
        try withWindow(newDesign: true) { controller, window in
            let page = try XCTUnwrap(window.initialFirstResponder as? PDFView)
            XCTAssertLessThanOrEqual(page.convert(page.bounds, to: nil).maxY, window.contentLayoutRect.maxY + 0.5)
        }
    }

    func testZoomInTheStatusBarFollowsThePage() throws {
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 600, height: 600))
        view.document = try XCTUnwrap(PDFDocument(url: file))
        let zoom = DesignZoom()
        zoom.attach(to: view)
        zoom.use(1.5)
        zoom.refresh()
        XCTAssertEqual(zoom.level, 1.5, accuracy: 0.001)
        zoom.zoomIn()
        zoom.refresh()
        XCTAssertGreaterThan(zoom.level, 1.5)
        zoom.fit()
        XCTAssertTrue(view.autoScales)
    }

    /// Schreibt das Fenster nach build/design-preview: hell und dunkel, Deutsch und Englisch.
    func testRendersPreviews() throws {
        for language in AppLanguage.allCases {
            Localization.current = language
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                try withWindow(newDesign: true, appearance) { _, window in
                    try save(picture(of: window), "\(language.rawValue)-\(name)-document")
                }
            }
            try withWindow(newDesign: true, size: ToMeTokens.minimumWindow) { _, window in
                try save(picture(of: window), "\(language.rawValue)-smallest-document")
            }
            try withWindow(newDesign: false, size: CGSize(width: 1000, height: 760)) { _, window in
                try save(picture(of: window), "\(language.rawValue)-old-document")
            }
            let settings = SettingsWindow.makeWindow(shell: ToMeShellState(defaults: defaults),
                                                     language: LanguageSetting(defaults: defaults))
            defer { settings.close() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            try save(picture(of: settings), "\(language.rawValue)-settings")
        }
    }

    /// Der Inspektor einzeln: Im ganzen Fenster zeichnet macOS die rechte Spalte nicht in das Vorschaubild.
    func testRendersInspector() throws {
        try Self.form().write(to: file)
        let model = DocumentViewModel(working: try WorkingDocument(opening: file, sessionStore: nil))
        let tasks = DesignTasks(model: model)
        for language in AppLanguage.allCases {
            Localization.current = language
            // Auch der Formular-Hinweis soll in der Sprache des Bildes stehen.
            model.previewDidChange()
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                for task in DesignTask.allCases {
                    tasks.select(task) { model.annotating = $0 }
                    let view = DesignInspector(model: model, tasks: tasks, actions: nil)
                        .background(Color(nsColor: .windowBackgroundColor))
                    let size = CGSize(width: ToMeTokens.inspectorWidth.lowerBound, height: 640)
                    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled],
                                          backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    defer { window.close() }
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView = NSHostingView(rootView: view)
                    window.setContentSize(size)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                    try save(picture(of: window), "\(language.rawValue)-inspector-\(task)-\(name)")
                }
            }
        }
    }

    // MARK: Inspektor

    func testInspectorShowsWhatBelongsToTheTask() throws {
        let model = DocumentViewModel(working: try WorkingDocument(opening: file, sessionStore: nil))
        let tasks = DesignTasks(model: model)
        let inspector = DesignInspector(model: model, tasks: tasks, actions: nil)
        let set: (Bool) -> Void = { model.annotating = $0 }
        XCTAssertEqual(inspector.sections, [.save])
        tasks.select(.pages, setAnnotating: set)
        XCTAssertEqual(inspector.sections, [.pages, .recognition, .save])
        tasks.select(.annotate, setAnnotating: set)
        XCTAssertEqual(inspector.sections, [.tool, .save])
        tasks.select(.redact, setAnnotating: set)
        XCTAssertEqual(inspector.sections, [.tool, .save])
        tasks.select(.pages, setAnnotating: set)
        model.isPlacingSignature = true
        XCTAssertEqual(inspector.sections, [.tool, .save])
    }

    func testInspectorNamesThePagesItActsOn() throws {
        Localization.current = .de
        let model = DocumentViewModel(working: try WorkingDocument(opening: file, sessionStore: nil))
        let inspector = DesignInspector(model: model, tasks: DesignTasks(model: model), actions: nil)
        // Ohne Auswahl gilt die aktuelle Seite.
        XCTAssertEqual(inspector.selection, "Seite 1 ausgewählt")
        model.selectedPages = [model.pageIDs[2]]
        XCTAssertEqual(inspector.selection, "Seite 3 ausgewählt")
        model.selectedPages = Set(model.pageIDs)
        XCTAssertEqual(inspector.selection, "3 Seiten ausgewählt")
    }

    /// Der Formular-Hinweis steht im Inspektor statt über der Seite; „Formular“ in der Statusleiste holt ihn hervor.
    func testFormNoticeMovesToTheInspector() throws {
        try Self.form().write(to: file)
        try withWindow(newDesign: true) { controller, window in
            let canvas = try canvas(window)
            let pdf = try XCTUnwrap(window.initialFirstResponder as? PDFView)
            XCTAssertEqual(pdf.frame.height, canvas.bounds.height, accuracy: 0.5)
            XCTAssertNotNil(try XCTUnwrap(working).formNotice)
            let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
            split.splitViewItems[2].isCollapsed = true
            controller.select(.annotate)
            controller.showFormInInspector()
            spin(0.6)
            XCTAssertFalse(split.splitViewItems[2].isCollapsed)
            XCTAssertEqual(controller.tasks.current, .read)
        }
    }

    func testOldDesignKeepsTheFormBar() throws {
        try Self.form().write(to: file)
        try withWindow(newDesign: false) { _, window in
            let pdf = try XCTUnwrap(window.initialFirstResponder as? PDFView)
            XCTAssertLessThan(pdf.frame.height, try XCTUnwrap(pdf.superview).bounds.height - 20)
        }
    }

    /// Die Ansicht darf das Fenster nicht festhalten.
    func testClosedWindowIsReleased() throws {
        weak var released: DocumentWindowController?
        try autoreleasepool {
            try withWindow(newDesign: true) { controller, _ in released = controller }
        }
        spin(0.5)
        XCTAssertNil(released)
    }

    // MARK: Startfenster und Statusleiste

    private func startWindow(_ model: StartModel, files: [URL] = []) -> (NSWindow, ToMeRecents) {
        let recents = ToMeRecents(store: .init(load: { files }))
        recents.reload()
        let window = DesignStart.makeWindow(model: model, recents: recents, open: { _ in }, choose: {})
        window.setFrameAutosaveName("")
        window.setFrame(CGRect(origin: .zero, size: ToMeTokens.minimumWindow), display: false)
        return (window, recents)
    }

    func testStartWindowHasSidebarButNoInspector() throws {
        // Ausgeblendete Miniaturen im Dokument verstecken hier nicht die Dateien.
        ToMeShellState(defaults: defaults).showsSidebar = false
        let (window, _) = startWindow(StartModel())
        defer { window.close() }
        spin(0.4)
        let split = try XCTUnwrap(window.contentViewController as? ToMeSplitViewController)
        XCTAssertEqual(split.splitViewItems.map(\.behavior), [.sidebar, .default])
        XCTAssertFalse(split.splitViewItems[0].isCollapsed)
        XCTAssertEqual(window.toolbar?.items.map(\.itemIdentifier), [.toggleSidebar, .sidebarTrackingSeparator])
        XCTAssertGreaterThanOrEqual(window.frame.width, ToMeTokens.minimumWindow.width)
        // Der Menübefehl darf ohne Inspektor nichts anrichten.
        split.showInspector()
        split.toggleInspector(nil)
        XCTAssertEqual(split.splitViewItems.count, 2)
    }

    func testClearingRecentsEmptiesTheSystemList() {
        var stored = [URL(fileURLWithPath: "/tmp/a.pdf")]
        let recents = ToMeRecents(store: .init(load: { stored }, clear: { stored = [] }))
        recents.reload()
        XCTAssertEqual(recents.urls.count, 1)
        recents.clear()
        XCTAssertTrue(recents.urls.isEmpty)
        XCTAssertTrue(stored.isEmpty)
    }

    func testRendersStartWindow() throws {
        let files = ["Rechnung.pdf", "Mietvertrag mit einem ziemlich langen Namen.pdf", "Anleitung.pdf"]
            .map { URL(fileURLWithPath: "/tmp/\($0)") }
        for language in AppLanguage.allCases {
            Localization.current = language
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let model = StartModel()
                if name == "dark" { model.message = StartWindow.onlyPDFs }
                let (window, _) = startWindow(model, files: files)
                defer { window.close() }
                window.appearance = NSAppearance(named: appearance)
                spin(0.5)
                try save(picture(of: window), "\(language.rawValue)-start-\(name)")
            }
        }
    }

    /// Im schmalsten Fenster: Fortschritt, Auswahl und die übrigen Angaben.
    func testRendersStatusBar() throws {
        let model = DocumentViewModel(working: try WorkingDocument(opening: file, sessionStore: nil))
        for language in AppLanguage.allCases {
            Localization.current = language
            for state in ["progress", "selection", "saved", "savedParts"] {
                model.recognitionProgress = state == "progress" ? (12, 345) : nil
                model.selectedPages = state == "selection" ? Set(model.pageIDs) : []
                let saved = DesignSaved()
                if state == "saved" { saved.show([URL(fileURLWithPath: "/tmp/Mietvertrag Musterstraße (bearbeitet).pdf")]) }
                if state == "savedParts" { saved.show(["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/\($0).pdf") }) }
                let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                let size = CGSize(width: ToMeTokens.minimumCanvasWidth, height: ToMeTokens.statusBarHeight)
                window.contentView = NSHostingView(rootView: DesignStatus(model: model, zoom: DesignZoom(), saved: saved, showForm: {})
                    .frame(width: size.width))
                window.setContentSize(size)
                spin(0.3)
                try save(picture(of: window), "\(language.rawValue)-status-\(state)")
            }
        }
    }

    // MARK: Meldungen

    func testOnlyPlainSuccessGoesToTheStatusBar() {
        let plain = SaveResult(url: file, warnings: [])
        XCTAssertFalse(SaveFlow.needsDialog([plain, plain], failures: [], sizes: nil, redacted: false))
        XCTAssertTrue(SaveFlow.needsDialog([], failures: [], sizes: nil, redacted: false))
        XCTAssertTrue(SaveFlow.needsDialog([plain], failures: [], sizes: nil, redacted: true))
        XCTAssertTrue(SaveFlow.needsDialog([plain], failures: ["Seite 2"], sizes: nil, redacted: false))
        let warned = SaveResult(url: file, warnings: [.requiredFieldsEmpty(count: 1)])
        XCTAssertTrue(SaveFlow.needsDialog([plain, warned], failures: [], sizes: nil, redacted: false))
    }

    /// Extrahieren speichert wirklich und meldet es nur im neuen Design in der Statusleiste. Den Dialog der alten
    /// Oberfläche zeigt macOS in unsichtbaren Fenstern nicht; er lässt sich hier nicht prüfen.
    func testExtractingReportsInTheStatusBar() throws {
        for newDesign in [true, false] {
            try withWindow(newDesign: newDesign) { controller, window in
                let working = try XCTUnwrap(working)
                var files: [URL] = []
                let onSaved: ([URL]) -> Void = { files = $0; controller.saved.show($0) }
                SaveFlow.extract([working.plan.pages[1].id], of: working, window: window, onSaved: newDesign ? onSaved : nil)
                spin(0.3)
                let name = working.stem + " (2).pdf"
                let target = file.deletingLastPathComponent().appendingPathComponent(name)
                defer { try? FileManager.default.removeItem(at: target) }
                XCTAssertEqual(PDFDocument(url: target)?.pageCount, 1)
                XCTAssertEqual(files.map(\.lastPathComponent), newDesign ? [name] : [])
                XCTAssertEqual(controller.saved.result?.files.count, newDesign ? 1 : nil)
            }
        }
    }

    func testNewerSavedMessageStays() throws {
        let saved = DesignSaved()
        saved.show([file])
        let first = try XCTUnwrap(saved.result)
        saved.show([file])
        saved.close(first)
        let second = try XCTUnwrap(saved.result)
        saved.close(second)
        XCTAssertNil(saved.result)
    }

    // MARK: Hilfen

    /// Die Seite selbst bleibt auf den Bildern weiß: PDFKit zeichnet sie nur in sichtbaren Fenstern.
    /// Öffnet das Beispiel in einem Fenster, das nie erscheint.
    private func withWindow(newDesign: Bool, _ appearance: NSAppearance.Name = .aqua,
                            size: CGSize = ToMeTokens.defaultWindow,
                            _ body: (DocumentWindowController, NSWindow) throws -> Void) throws {
        let shell = ToMeShellState(defaults: defaults)
        shell.usesNewDesign = newDesign
        let working = try WorkingDocument(opening: file, sessionStore: nil)
        self.working = working
        let document = PDFToMeDocument()
        document.displayName = "Beispiel.pdf"
        let controller = DocumentWindowController(document: document, working: working, shell: shell)
        document.addWindowController(controller)
        let window = try XCTUnwrap(controller.window)
        defer { document.close() }
        window.appearance = NSAppearance(named: appearance)
        window.setFrame(CGRect(origin: .zero, size: size), display: false)
        // SwiftUI und PDFKit bauen ihre Inhalte erst in den nächsten Durchläufen auf.
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        try body(controller, window)
    }

    private func picture(of window: NSWindow) throws -> NSBitmapImageRep {
        let frame = try XCTUnwrap(window.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        let picture = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: picture)
        return picture
    }

    private func save(_ picture: NSBitmapImageRep, _ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../build.noindex/design-preview", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(picture.representation(using: .png, properties: [:]))
            .write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// Eine erzeugte Seite mit einem Textfeld.
    private static func form() -> Data {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 12 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Annots [4 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (Jane Doe) /DA (/Helv 12 Tf 0 g) "
                + "/Rect [72 600 272 624] /P 3 0 R /F 4 >>",
        ]
        var pdf = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    /// Drei erzeugte A4-Seiten mit Überschrift und Blindtext.
    private static func example() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = try XCTUnwrap(CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: &box, nil) })
        for number in 1...3 {
            context.beginPDFPage(nil)
            for line in 0..<24 {
                let font = NSFont.systemFont(ofSize: line == 0 ? 26 : 13)
                let text = line == 0 ? "Seite \(number)" : "Zeile \(line): Dies ist erzeugter Beispieltext für die Vorschau."
                let string = CTLineCreateWithAttributedString(
                    NSAttributedString(string: text, attributes: [.font: font]))
                context.textPosition = CGPoint(x: 72, y: 760 - CGFloat(line) * 26)
                CTLineDraw(string, context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
