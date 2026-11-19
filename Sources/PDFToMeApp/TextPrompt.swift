import AppKit
import DocKit

/// Fragt einen mehrzeiligen Text ab, z. B. für Notizen und Textboxen. `nil` bei Abbruch oder leerem Text.
@MainActor
enum TextPrompt {
    static func ask(title: String, initial: String = "", confirm: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 110))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.bounds)
        text.isRichText = false
        text.font = .systemFont(ofSize: NSFont.systemFontSize)
        text.string = initial
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: loc("Abbrechen", "Cancel"))
        alert.window.initialFirstResponder = text
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
