import AppKit

/// Segment-Schalter in der Toolbar, das AppKit-Gegenstück zu `ToMeSegmentedControl`. Anders als `NSToolbarItemGroup`
/// macht er die Segmente nur so breit wie ihren Text und klappt nicht zu einem Menü zusammen.
final class ToMeSegmentedItem: NSToolbarItem {
    struct Segment {
        let title: String
        let help: String
    }

    let control = NSSegmentedControl()
    private var current: () -> Int = { 0 }
    private var isAllowed: () -> Bool = { true }
    private var select: (Int) -> Void = { _ in }

    /// `current` und `isAllowed` liefern den Stand der App; der Schalter merkt sich selbst nichts.
    func configure(label: String, segments: [Segment], current: @escaping () -> Int, isAllowed: @escaping () -> Bool,
                   select: @escaping (Int) -> Void) {
        self.current = current
        self.isAllowed = isAllowed
        self.select = select
        self.label = label
        paletteLabel = label
        visibilityPriority = .high
        control.trackingMode = .selectOne
        control.segmentDistribution = .fit
        control.segmentCount = segments.count
        // Vorgelesen wird die Zelle, nicht die Ansicht.
        control.cell?.setAccessibilityLabel(label)
        control.target = self
        control.action = #selector(clicked(_:))
        let menu = NSMenu(title: label)
        menu.autoenablesItems = false
        for (index, segment) in segments.enumerated() {
            control.setLabel(segment.title, forSegment: index)
            control.setToolTip(segment.help, forSegment: index)
            let item = NSMenuItem(title: segment.title, action: #selector(chosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        view = control
        // Für das Überlaufmenü, falls Seitenleiste und Inspektor sehr breit gezogen sind.
        let overflow = NSMenuItem(title: label, action: nil, keyEquivalent: "")
        overflow.submenu = menu
        menuFormRepresentation = overflow
        validate()
    }

    /// Zeigt den Stand der App. macOS ruft das auch selbst regelmäßig auf.
    override func validate() {
        let index = current()
        isEnabled = isAllowed()
        if control.selectedSegment != index { control.selectedSegment = index }
        for item in menuFormRepresentation?.submenu?.items ?? [] {
            item.state = item.tag == index ? .on : .off
            item.isEnabled = isEnabled
        }
    }

    @objc private func clicked(_ sender: NSSegmentedControl) { choose(sender.selectedSegment) }
    @objc private func chosen(_ sender: NSMenuItem) { choose(sender.tag) }

    private func choose(_ index: Int) {
        if isAllowed() { select(index) }
        // Lehnt die App den Wechsel ab, bleibt das bisherige Segment markiert.
        validate()
    }
}
