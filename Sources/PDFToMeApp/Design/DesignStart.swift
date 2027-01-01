import AppKit
import DocKit
import PDFToMeCore
import SwiftUI
import ToMeKit

/// Das Startfenster im neuen Design: „Zuletzt benutzt“ als Seitenleiste, in der Mitte der leere Zustand.
/// Ohne Inspektor, denn ohne Dokument gibt es nichts einzustellen.
@MainActor
enum DesignStart {
    static func makeWindow(model: StartModel, recents: ToMeRecents, open: @escaping ([URL]) -> Void,
                           choose: @escaping () -> Void) -> NSWindow {
        let sidebar = NSHostingController(rootView: ToMeRecentList(
            recents: recents, title: loc("Zuletzt benutzt", "Recent"),
            emptyText: loc("Noch keine Dateien", "No files yet"), clearTitle: loc("Liste leeren", "Clear List"),
            symbol: "doc.text", open: { open([$0]) }))
        sidebar.sizingOptions = []
        let canvas = NSHostingView(rootView: StartCanvas(open: open, choose: choose))
        canvas.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: ToMeTokens.defaultWindow),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.title = AppIdentity.name
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Ohne gemerkten Zustand: Wer die Miniaturen ausblendet, soll hier trotzdem seine Dateien sehen.
        window.contentViewController = ToMeSplitViewController(
            state: nil, sidebar: sidebar, canvas: canvas, status: StartStatus(model: model), inspector: nil,
            autosaveName: "ToMeStartSplitView")
        let toolbar = NSToolbar(identifier: "ToMeStartToolbar")
        toolbar.delegate = StartToolbar.shared
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.setContentSize(ToMeTokens.defaultWindow)
        window.center()
        window.setFrameAutosaveName("ToMeStartWindow")
        return window
    }
}

/// Nur die Taste für die Seitenleiste.
private final class StartToolbar: NSObject, NSToolbarDelegate {
    @MainActor static let shared = StartToolbar()

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    /// Ohne diese Methode zeigt macOS gar keine Einträge; die beiden hier baut es selbst.
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { nil }
}

private struct StartCanvas: View {
    let open: ([URL]) -> Void
    let choose: () -> Void
    @State private var isTargeted = false

    var body: some View {
        ToMeEmptyState(icon: NSApp.applicationIconImage, name: AppIdentity.name, claim: AppIdentity.claim,
                       text: loc("PDF hierher ziehen", "Drop a PDF here"),
                       buttonTitle: loc("Datei wählen …", "Choose File…"), action: choose)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                open(urls)
                return true
            } isTargeted: { isTargeted = $0 }
            .overlay { if isTargeted { Rectangle().strokeBorder(Color.accentColor, lineWidth: 4).transition(.opacity) } }
            .animation(ToMeTokens.fade, value: isTargeted)
    }
}

private struct StartStatus: View {
    let model: StartModel

    var body: some View {
        ToMeStatusBar(badge: .local) {
            if let message = model.message {
                Image(systemName: "info.circle").accessibilityHidden(true)
                Text(message).truncationMode(.tail).help(message)
            }
        } trailing: {}
            .animation(ToMeTokens.fade, value: model.message)
    }
}
