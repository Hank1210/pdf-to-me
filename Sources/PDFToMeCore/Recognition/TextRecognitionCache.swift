import DocKit
import Foundation

/// Ergebnisse der Texterkennung, nur im Arbeitsspeicher.
///
/// Schlüssel ist die Seite einer Quelle (Prüfsumme der Datei und Seitenindex), nicht die `PageRef`: Dieselbe Seite
/// mehrfach im Dokument wird nur einmal erkannt, und die Drehung spielt keine Rolle, weil die Textebene im
/// Koordinatensystem der Originalseite liegt. Nichts davon wird auf die Festplatte geschrieben (README,
/// PRIVACY.md: keine Dokumentinhalte in den Daten zur Wiederherstellung).
public final class TextRecognitionCache: @unchecked Sendable {
    public struct Key: Hashable, Sendable {
        public let sha256: String
        public let pageIndex: Int
        /// Geschwärzte Seiten sehen anders aus und haben einen anderen Text als die der Quelle (`RedactedPage.variant`).
        let variant: String

        public init(sha256: String, pageIndex: Int) {
            self.init(sha256: sha256, pageIndex: pageIndex, variant: "")
        }

        init(sha256: String, pageIndex: Int, variant: String) {
            self.sha256 = sha256
            self.pageIndex = pageIndex
            self.variant = variant
        }

        public init(source: SourceFile, page: PageRef) {
            self.init(sha256: source.sha256, pageIndex: page.index, variant: RedactedPage.variant(of: page))
        }
    }

    private let lock = NSLock()
    private var results: [Key: RecognizedPage] = [:]
    private var redacted: [Key: RedactedPage] = [:]

    public init() {}

    public subscript(key: Key) -> RecognizedPage? {
        get { lock.withLock { results[key] } }
        set { lock.withLock { results[key] = newValue } }
    }

    /// Bilder geschwärzter Seiten, damit Speichern und Drucken sie nicht noch einmal zeichnen.
    func redactedPage(_ key: Key) -> RedactedPage? { lock.withLock { redacted[key] } }

    func store(_ page: RedactedPage, for key: Key) { lock.withLock { redacted[key] = page } }

    /// Verwirft Bilder und Texte geschwärzter Seiten, die es so nicht mehr im Plan gibt.
    func discardOutdatedRedactions(_ plan: DocumentPlan) {
        let current = Set(plan.pages.compactMap { page in plan.source(of: page).map { Key(source: $0, page: page) } })
        lock.withLock {
            redacted = redacted.filter { current.contains($0.key) }
            results = results.filter { $0.key.variant.isEmpty || current.contains($0.key) }
        }
    }

    public var count: Int { lock.withLock { results.count } }

    /// Seiten aus dem Plan, die vorgemerkt sind, aber noch kein Ergebnis haben, z. B. nach einem Neustart.
    /// Jede Seite einer Quelle erscheint nur einmal.
    public func missingKeys(in plan: DocumentPlan) -> [Key] {
        var seen = Set<Key>()
        return plan.pages.compactMap { page -> Key? in
            guard page.needsRecognition, let source = plan.source(of: page) else { return nil }
            let key = Key(source: source, page: page)
            guard self[key] == nil, seen.insert(key).inserted else { return nil }
            return key
        }
    }

    public func removeAll() {
        lock.withLock { results.removeAll(); redacted.removeAll() }
    }
}
