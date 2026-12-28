import AppKit
import Observation

/// Zuletzt verwendete Dateien. Die App speichert nichts selbst: macOS führt die Liste und merkt sich den Zugriff.
@MainActor @Observable
final class ToMeRecents {
    /// Woher die Liste kommt; in Tests ein Ersatz, damit sie die echte Liste nicht verändern.
    struct Store {
        var load: @MainActor () -> [URL] = { [] }
        var note: @MainActor (URL) -> Void = { _ in }
        var clear: @MainActor () -> Void = {}

        static var system: Store {
            Store(load: { NSDocumentController.shared.recentDocumentURLs },
                  note: { NSDocumentController.shared.noteNewRecentDocumentURL($0) },
                  clear: { NSDocumentController.shared.clearRecentDocuments(nil) })
        }
    }

    private(set) var urls: [URL] = []
    private let store: Store

    init(store: Store = Store()) { self.store = store }

    func reload() { urls = store.load() }

    func note(_ url: URL) {
        store.note(url)
        // macOS nimmt den Eintrag unter Umständen erst später auf; hier steht er sofort oben.
        urls = [url] + urls.filter { $0.standardizedFileURL.path != url.standardizedFileURL.path }
    }

    func clear() {
        store.clear()
        urls = []
    }
}
