import AppKit
import DocKit
import PDFToMeCore
import SwiftUI

/// Das Einstellungsfenster (⌘,) mit Reitern in der Werkzeugleiste, wie in macOS üblich.
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()

    private var window: NSWindow?

    func show() {
        let window = self.window ?? Self.makeWindow(shell: AppShell.state)
        if self.window == nil { window.center() }
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    static func makeWindow(shell: ToMeShellState, language: LanguageSetting = LanguageSetting()) -> NSWindow {
        let general = NSHostingController(rootView: GeneralSettings(shell: shell, setting: language))
        general.title = loc("Allgemein", "General")
        let item = NSTabViewItem(viewController: general)
        item.label = loc("Allgemein", "General")
        item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(item)
        // Sonst nimmt der Reiter eine Standardgröße an, viel höher als der Inhalt.
        let size = general.view.fittingSize
        general.preferredContentSize = size
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.setContentSize(size)
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        return window
    }
}

private struct GeneralSettings: View {
    @Bindable var shell: ToMeShellState
    let setting: LanguageSetting
    @State private var language: AppLanguage?

    init(shell: ToMeShellState, setting: LanguageSetting) {
        self.shell = shell
        self.setting = setting
        _language = State(initialValue: setting.choice)
    }

    var body: some View {
        Form {
            Section {
                Picker(loc("Sprache", "Language"), selection: $language) {
                    Text(loc("Wie System (Standard)", "Same as system (default)")).tag(AppLanguage?.none)
                    ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.displayName).tag(Optional($0)) }
                }
            } footer: {
                hint(loc("Die Sprache wechselt nach einem Neustart der App.",
                         "The language changes after you restart the app."))
            }
            Section {
                Toggle(loc("Neues Design (Vorschau)", "New design (preview)"), isOn: $shell.usesNewDesign)
            } footer: {
                hint(loc("Gilt für Dokumente, die Sie danach öffnen.", "Applies to documents that you open afterwards."))
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: language) { setting.choice = language }
        .onChange(of: shell.usesNewDesign) { MainMenu.inspectorItem?.isHidden = !shell.usesNewDesign }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}
