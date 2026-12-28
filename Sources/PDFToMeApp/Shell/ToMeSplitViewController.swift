import AppKit
import SwiftUI

/// Das Fenster-Gerüst für Apps mit AppKit-Fenstern: Seitenleiste, Arbeitsfläche mit Statusleiste, Inspektor.
/// Dieselben Bereiche und Maße wie `ToMeWindow` in Apps mit SwiftUI-Fenstern. Die Toolbar gehört dem Fenster.
final class ToMeSplitViewController: NSSplitViewController {
    private let state: ToMeShellState
    private var observers: [NSKeyValueObservation] = []

    init(state: ToMeShellState, sidebar: NSViewController, canvas: NSView, status: some View, inspector: some View,
         autosaveName: String) {
        self.state = state
        super.init(nibName: nil, bundle: nil)

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = ToMeTokens.sidebarWidth.lowerBound
        sidebarItem.maximumThickness = ToMeTokens.sidebarWidth.upperBound
        sidebarItem.canCollapse = true

        let canvasItem = NSSplitViewItem(viewController: Self.canvasController(canvas, status: status))
        canvasItem.minimumThickness = ToMeTokens.minimumCanvasWidth

        let inspectorController = NSHostingController(rootView: inspector)
        // Die Größe gibt das Fenster vor, nicht der Inhalt.
        inspectorController.sizingOptions = []
        let inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorController)
        inspectorItem.minimumThickness = ToMeTokens.inspectorWidth.lowerBound
        inspectorItem.maximumThickness = ToMeTokens.inspectorWidth.upperBound
        inspectorItem.canCollapse = true

        [sidebarItem, canvasItem, inspectorItem].forEach(addSplitViewItem)
        splitView.autosaveName = autosaveName
        sidebarItem.isCollapsed = !state.showsSidebar
        inspectorItem.isCollapsed = !state.showsInspector
        // Als Bedingung statt `minSize`: gilt so auch für Fenster, die macOS mit alter Größe wiederherstellt.
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: ToMeTokens.minimumWindow.width).isActive = true
        view.heightAnchor.constraint(greaterThanOrEqualToConstant: ToMeTokens.minimumWindow.height).isActive = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard observers.isEmpty else { return }
        // Beim ersten Layout stellt macOS die gemerkte Teilung her und blendet dabei alles wieder ein. Deshalb erst jetzt
        // beobachten und die gemerkte Sichtbarkeit noch einmal setzen.
        let sidebar = splitViewItems[0], inspector = splitViewItems[2]
        sidebar.isCollapsed = !state.showsSidebar
        inspector.isCollapsed = !state.showsInspector
        observers = [
            sidebar.observe(\.isCollapsed) { [weak self] item, _ in
                MainActor.assumeIsolated { self?.state.showsSidebar = !item.isCollapsed }
            },
            inspector.observe(\.isCollapsed) { [weak self] item, _ in
                MainActor.assumeIsolated { self?.state.showsInspector = !item.isCollapsed }
            },
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func showInspector() {
        guard splitViewItems[2].isCollapsed else { return }
        splitViewItems[2].animator().isCollapsed = false
    }

    private static func canvasController(_ canvas: NSView, status: some View) -> NSViewController {
        let bar = NSHostingView(rootView: status)
        bar.sizingOptions = []
        // Unten im Fenster gibt es keinen Rand, den die Leiste freihalten müsste.
        bar.safeAreaRegions = []
        // Grenze zur Toolbar: Hell ginge eine weiße Seite sonst in sie über. Die Linie des Systems erscheint nur, wenn
        // Inhalt unter die Toolbar scrollt.
        let line = NSBox()
        line.boxType = .separator
        let view = NSView()
        for part in [canvas, bar, line] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            part.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            part.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            // Unter der Toolbar beginnen: Helle Inhalte schienen sonst durch und machten sie im Dunkelmodus unlesbar.
            line.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            canvas.topAnchor.constraint(equalTo: line.bottomAnchor),
            canvas.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: ToMeTokens.statusBarHeight),
        ])
        let controller = NSViewController()
        controller.view = view
        return controller
    }
}
