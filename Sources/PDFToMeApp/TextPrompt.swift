import AppKit
import DocKit

/// Fragt einen mehrzeiligen Text ab, z. B. für Notizen und Textboxen. `nil` bei Abbruch oder leerem Text; mit
/// `allowsEmpty` ist auch ein leerer Text eine Antwort (Kommentar entfernen).
@MainActor
enum TextPrompt {
    static func ask(title: String, initial: String = "", confirm: String, allowsEmpty: Bool = false) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 110))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let size = scroll.contentSize
        let text = NSTextView(frame: NSRect(origin: .zero, size: size))
        text.isRichText = false
        text.font = .systemFont(ofSize: NSFont.systemFontSize)
        text.string = initial
        // Etwas Innenabstand, damit Text und Cursor nicht am Rand kleben.
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.minSize = NSSize(width: 0, height: size.height)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: loc("Abbrechen", "Cancel"))
        // Das Textfeld soll sofort aktiv sein (blinkender Cursor). NSAlert setzt beim Öffnen selbst einen
        // Fokus; deshalb erst setzen, wenn der Dialog läuft.
        alert.layout()
        alert.window.initialFirstResponder = text
        RunLoop.main.perform(inModes: [.modalPanel]) {
            alert.window.makeFirstResponder(text)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty && !allowsEmpty ? nil : value
    }
}
