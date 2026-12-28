import AppKit
import SwiftUI

/// Das Fenster-Gerüst für Apps mit AppKit-Fenstern: Seitenleiste, Arbeitsfläche mit Statusleiste, Inspektor.
/// Der Inspektor kann fehlen; ohne `state` wird nicht gemerkt, was ausgeblendet ist.
/// Dieselben Bereiche und Maße wie `ToMeWindow` in Apps mit SwiftUI-Fenstern. Die Toolbar gehört dem Fenster.
final class ToMeSplitViewController: NSSplitViewController {
    private let state: ToMeShellState?
    private var observers: [NSKeyValueObservation] = []

    init(state: ToMeShellState?, sidebar: NSViewController, canvas: NSView, status: some View, inspector: AnyView?,
         autosaveName: String) {
        self.state = state
        super.init(nibName: nil, bundle: nil)

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = ToMeTokens.sidebarWidth.lowerBound
        sidebarItem.maximumThickness = ToMeTokens.sidebarWidth.upperBound
        sidebarItem.preferredThicknessFraction = ToMeTokens.idealSidebarWidth / ToMeTokens.defaultWindow.width
        sidebarItem.canCollapse = true

        let canvasItem = NSSplitViewItem(viewController: Self.canvasController(canvas, status: status))
        canvasItem.minimumThickness = ToMeTokens.minimumCanvasWidth

        [sidebarItem, canvasItem].forEach(addSplitViewItem)
        if let inspector {
            let controller = NSHostingController(rootView: inspector)
            // Die Größe gibt das Fenster vor, nicht der Inhalt.
            controller.sizingOptions = []
            let item = NSSplitViewItem(inspectorWithViewController: controller)
            item.minimumThickness = ToMeTokens.inspectorWidth.lowerBound
            item.maximumThickness = ToMeTokens.inspectorWidth.upperBound
            item.canCollapse = true
            addSplitViewItem(item)
        }
        splitView.autosaveName = autosaveName
        restorePanes()
        // Als Bedingung statt `minSize`: gilt so auch für Fenster, die macOS mit alter Größe wiederherstellt.
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: ToMeTokens.minimumWindow.width).isActive = true
        view.heightAnchor.constraint(greaterThanOrEqualToConstant: ToMeTokens.minimumWindow.height).isActive = true
    }

    private var inspectorItem: NSSplitViewItem? { splitViewItems.first { $0.behavior == .inspector } }

    private func restorePanes() {
        guard let state else { return }
        splitViewItems[0].isCollapsed = !state.showsSidebar
        inspectorItem?.isCollapsed = !state.showsInspector
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard let state, observers.isEmpty else { return }
        // Beim ersten Layout stellt macOS die gemerkte Teilung her und blendet dabei alles wieder ein. Deshalb erst jetzt
        // beobachten und die gemerkte Sichtbarkeit noch einmal setzen.
        restorePanes()
        observers = [splitViewItems[0].observe(\.isCollapsed) { item, _ in
            MainActor.assumeIsolated { state.showsSidebar = !item.isCollapsed }
        }]
        if let inspectorItem {
            observers.append(inspectorItem.observe(\.isCollapsed) { item, _ in
                MainActor.assumeIsolated { state.showsInspector = !item.isCollapsed }
            })
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func showInspector() {
        guard let inspectorItem, inspectorItem.isCollapsed else { return }
        inspectorItem.animator().isCollapsed = false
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
