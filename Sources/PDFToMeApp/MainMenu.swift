import AppKit
import DocKit
import PDFToMeCore
import ToMeKit

/// Aktionen der Dokumentfenster. Menüeinträge schicken sie an die Responder-Kette (Ziel `nil`);
/// `DocumentWindowController` setzt sie um.
@objc protocol DocumentActions {
    func focusSearch(_ sender: Any?)
    func showThumbnails(_ sender: Any?)
    func showOutline(_ sender: Any?)
    func resetZoom(_ sender: Any?)
    func zoomToFit(_ sender: Any?)
    func toggleTwoPages(_ sender: Any?)
    func saveCopy(_ sender: Any?)
    func saveReduced(_ sender: Any?)
    func splitDocument(_ sender: Any?)
    func extractSelectedPages(_ sender: Any?)
    func insertFiles(_ sender: Any?)
    func rotateLeft(_ sender: Any?)
    func rotateRight(_ sender: Any?)
    func printSelectedPages(_ sender: Any?)
    func recognizeTextInDocument(_ sender: Any?)
    func recognizeTextOnSelectedPages(_ sender: Any?)
    func toggleAnnotationTools(_ sender: Any?)
    func addSignature(_ sender: Any?)
    func showRedactTool(_ sender: Any?)
}

/// Das Hauptmenü, im Code aufgebaut (die App hat keine Nib-Dateien). Alle Texte zweisprachig über `loc`.
@MainActor
enum MainMenu {
    /// Nur im neuen Design zu sehen; die bisherige Oberfläche hat keinen Inspektor.
    private(set) static weak var inspectorItem: NSMenuItem?

    static func make() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(viewMenu()))
        main.addItem(submenu(pagesMenu()))
        main.addItem(submenu(goMenu()))
        main.addItem(submenu(ToMeFamilyNSMenu(title: loc("to-me-Familie", "to-me Family"), family: ToMeFamily(),
                                              learnMore: loc("Mehr erfahren", "Learn More"))))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: loc("Hilfe", "Help"))
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    // MARK: Menüs

    private static func appMenu() -> NSMenu {
        let name = AppIdentity.name
        let menu = NSMenu(title: name)
        menu.addItem(item(loc("Über \(name)", "About \(name)"),
                          #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        menu.addItem(item(loc("Einstellungen …", "Settings…"), #selector(AppDelegate.showSettings(_:)), ","))
        menu.addItem(.separator())
        let services = NSMenu(title: loc("Dienste", "Services"))
        menu.addItem(submenu(services))
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        menu.addItem(item(loc("\(name) ausblenden", "Hide \(name)"), #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item(loc("Andere ausblenden", "Hide Others"),
                          #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item(loc("Alle einblenden", "Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item(loc("\(name) beenden", "Quit \(name)"), #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: loc("Ablage", "File"))
        menu.addItem(item(loc("Öffnen …", "Open…"), #selector(NSDocumentController.openDocument(_:)), "o"))
        // AppKit erkennt das Menü „Zuletzt benutzt“ an dem Eintrag mit `clearRecentDocuments:` und füllt es selbst.
        let recent = NSMenu(title: loc("Zuletzt benutzt", "Open Recent"))
        recent.addItem(item(loc("Einträge löschen", "Clear Menu"),
                            #selector(NSDocumentController.clearRecentDocuments(_:))))
        menu.addItem(submenu(recent))
        menu.addItem(.separator())
        menu.addItem(item(loc("Schließen", "Close"), #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(item(loc("Als Kopie speichern …", "Save as Copy…"), #selector(DocumentActions.saveCopy(_:)), "s"))
        menu.addItem(item(loc("Verkleinert speichern …", "Save Reduced…"), #selector(DocumentActions.saveReduced(_:)),
                          "s", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item(loc("Papierformat …", "Page Setup…"), #selector(NSDocument.runPageLayout(_:)), "p",
                          [.command, .shift]))
        menu.addItem(item(loc("Drucken …", "Print…"), #selector(NSDocument.printDocument(_:)), "p"))
        menu.addItem(item(loc("Auswahl drucken …", "Print Selected Pages…"),
                          #selector(DocumentActions.printSelectedPages(_:)), "p", [.command, .option]))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: loc("Bearbeiten", "Edit"))
        // Titel wie „Widerrufen: Drehen“ setzt AppKit aus dem Aktionsnamen des Undo-Managers.
        menu.addItem(item(loc("Widerrufen", "Undo"), Selector(("undo:")), "z"))
        menu.addItem(item(loc("Wiederholen", "Redo"), Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item(loc("Ausschneiden", "Cut"), #selector(NSText.cut(_:)), "x"))
        menu.addItem(item(loc("Kopieren", "Copy"), #selector(NSText.copy(_:)), "c"))
        menu.addItem(item(loc("Einsetzen", "Paste"), #selector(NSText.paste(_:)), "v"))
        menu.addItem(item(loc("Alles auswählen", "Select All"), #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())
        menu.addItem(item(loc("Suchen …", "Find…"), #selector(DocumentActions.focusSearch(_:)), "f"))
        menu.addItem(.separator())
        menu.addItem(item(loc("Unterschrift hinzufügen …", "Add Signature…"),
                          #selector(DocumentActions.addSignature(_:))))
        menu.addItem(item(loc("Schwärzen", "Redact"), #selector(DocumentActions.showRedactTool(_:))))
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: loc("Darstellung", "View"))
        menu.addItem(item(loc("Miniaturen", "Thumbnails"), #selector(DocumentActions.showThumbnails(_:)), "1",
                          [.command, .option]))
        menu.addItem(item(loc("Inhaltsverzeichnis", "Table of Contents"),
                          #selector(DocumentActions.showOutline(_:)), "2", [.command, .option]))
        menu.addItem(item(loc("Seitenleiste ein-/ausblenden", "Toggle Sidebar"),
                          #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]))
        let inspector = item(loc("Inspektor ein-/ausblenden", "Toggle Inspector"),
                             #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .control])
        inspector.isHidden = !AppShell.state.usesNewDesign
        menu.addItem(inspector)
        inspectorItem = inspector
        menu.addItem(.separator())
        menu.addItem(item(loc("Vergrößern", "Zoom In"), #selector(PDFViewZoom.zoomIn(_:)), "+"))
        menu.addItem(item(loc("Verkleinern", "Zoom Out"), #selector(PDFViewZoom.zoomOut(_:)), "-"))
        menu.addItem(item(loc("Originalgröße", "Actual Size"), #selector(DocumentActions.resetZoom(_:)), "0"))
        menu.addItem(item(loc("An Fenster anpassen", "Zoom to Fit"), #selector(DocumentActions.zoomToFit(_:)), "9"))
        menu.addItem(.separator())
        menu.addItem(item(loc("Zwei Seiten", "Two Pages"), #selector(DocumentActions.toggleTwoPages(_:))))
        menu.addItem(item(loc("Anmerkungswerkzeuge", "Annotation Tools"),
                          #selector(DocumentActions.toggleAnnotationTools(_:)), "a", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item(loc("Vollbild", "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f",
                          [.command, .control]))
        return menu
    }

    private static func pagesMenu() -> NSMenu {
        let menu = NSMenu(title: loc("Seiten", "Pages"))
        menu.addItem(item(loc("Nach links drehen", "Rotate Left"), #selector(DocumentActions.rotateLeft(_:)), "l"))
        menu.addItem(item(loc("Nach rechts drehen", "Rotate Right"), #selector(DocumentActions.rotateRight(_:)), "r"))
        menu.addItem(.separator())
        let delete = item(loc("Seiten löschen", "Delete Pages"), #selector(NSText.delete(_:)),
                          String(Character(UnicodeScalar(NSBackspaceCharacter)!)))
        menu.addItem(delete)
        menu.addItem(.separator())
        menu.addItem(item(loc("Dateien einfügen …", "Insert Files…"), #selector(DocumentActions.insertFiles(_:)),
                          "i", [.command, .option]))
        menu.addItem(item(loc("Seiten extrahieren …", "Extract Pages…"),
                          #selector(DocumentActions.extractSelectedPages(_:)), "e", [.command, .option]))
        menu.addItem(item(loc("Aufteilen …", "Split…"), #selector(DocumentActions.splitDocument(_:)), "t",
                          [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item(loc("Text erkennen", "Recognize Text"), #selector(DocumentActions.recognizeTextInDocument(_:))))
        menu.addItem(item(loc("Text auf ausgewählten Seiten erkennen", "Recognize Text on Selected Pages"),
                          #selector(DocumentActions.recognizeTextOnSelectedPages(_:))))
        return menu
    }

    private static func goMenu() -> NSMenu {
        let menu = NSMenu(title: loc("Gehe zu", "Go"))
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        menu.addItem(item(loc("Vorherige Seite", "Previous Page"), #selector(PDFViewZoom.goToPreviousPage(_:)),
                          up, [.command, .option]))
        menu.addItem(item(loc("Nächste Seite", "Next Page"), #selector(PDFViewZoom.goToNextPage(_:)),
                          down, [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item(loc("Erste Seite", "First Page"), #selector(PDFViewZoom.goToFirstPage(_:)),
                          up, [.command]))
        menu.addItem(item(loc("Letzte Seite", "Last Page"), #selector(PDFViewZoom.goToLastPage(_:)),
                          down, [.command]))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: loc("Fenster", "Window"))
        menu.addItem(item(loc("Im Dock ablegen", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item(loc("Zoomen", "Zoom"), #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item(loc("Alle nach vorne bringen", "Bring All to Front"),
                          #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    // MARK: Hilfen

    private static func item(
        _ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        return item
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

/// Selektoren, die `PDFView` selbst umsetzt; `DocumentWindowController` leitet sie weiter, wenn der Fokus in der
/// Seitenleiste liegt.
@objc protocol PDFViewZoom {
    func zoomIn(_ sender: Any?)
    func zoomOut(_ sender: Any?)
    func goToPreviousPage(_ sender: Any?)
    func goToNextPage(_ sender: Any?)
    func goToFirstPage(_ sender: Any?)
    func goToLastPage(_ sender: Any?)
}
