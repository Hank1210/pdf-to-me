import AppKit
import DocKit
import PDFToMeCore
import SwiftUI
import XCTest
@testable import PDFToMeApp

/// Das neue Fenster-Gerüst: Schalter, gemerkte Bereiche und Vorschaubilder.
@MainActor
final class DesignTests: XCTestCase {
    private let suite = "PDFToMeDesignTests"
    private var defaults: UserDefaults!
    private var before = AppLanguage.en
    private var file: URL!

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

    func testNewDesignIsOffByDefault() {
        let shell = ToMeShellState(defaults: defaults)
        XCTAssertFalse(shell.usesNewDesign)
        XCTAssertTrue(shell.showsSidebar)
        XCTAssertTrue(shell.showsInspector)
    }

    func testLaunchArgumentTurnsNewDesignOn() {
        // Startparameter kommen als Text an.
        defaults.set("YES", forKey: "toMeNewDesign")
        XCTAssertTrue(ToMeShellState(defaults: defaults).usesNewDesign)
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
            }
        }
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
        let model = DocumentViewModel(working: try WorkingDocument(opening: file, sessionStore: nil))
        for language in AppLanguage.allCases {
            Localization.current = language
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = DesignInspector(model: model, save: {}, saveReduced: {})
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
                try save(picture(of: window), "\(language.rawValue)-inspector-\(name)")
            }
        }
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
