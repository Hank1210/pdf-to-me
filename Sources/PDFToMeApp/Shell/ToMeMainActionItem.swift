import AppKit

/// Die Hauptaktion in der Toolbar, in der Systemakzentfarbe. Ab macOS 26 mit dem Stil des Systems, davor als Knopf.
final class ToMeMainActionItem: NSToolbarItem {
    /// Ob die Aktion gerade möglich ist. Bei Einträgen mit eigener Ansicht fragt macOS nicht selbst nach.
    var isAllowed: () -> Bool = { true }

    func configure(symbol: String, label: String, help: String, target: AnyObject, action: Selector,
                   systemStyle: Bool = true) {
        self.label = label
        paletteLabel = label
        toolTip = help
        visibilityPriority = .high
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        if systemStyle, #available(macOS 26.0, *) {
            self.image = image
            isBordered = true
            style = .prominent
        } else {
            let button = NSButton(image: image, target: target, action: action)
            button.bezelStyle = .texturedRounded
            button.bezelColor = .controlAccentColor
            button.setAccessibilityLabel(label)
            view = button
            let menuItem = NSMenuItem(title: label, action: action, keyEquivalent: "")
            menuItem.target = target
            menuFormRepresentation = menuItem
        }
        self.target = target
        self.action = action
    }

    override func validate() { isEnabled = isAllowed() }
}
