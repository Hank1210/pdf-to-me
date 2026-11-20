import CoreGraphics
import Foundation
import PDFKit

/// Die Anmerkungen einer Quellseite, wie sie in `/Annots` stehen, gelesen mit CoreGraphics.
///
/// PDFKit gibt app-eigene Schlüssel nicht heraus, führt die Anmerkungen einer Seite aber in derselben Reihenfolge
/// wie `/Annots`, auch Popups und unbekannte Arten. Eine Anmerkung wird deshalb über ihre Position erkannt; ob die
/// Liste zu PDFKit passt, prüfen Anzahl und Art. Passt sie nicht, wird auf der Seite nichts übernommen.
///
/// Von PDF to me geschriebene Anmerkungen tragen ihre genauen Daten mit (`AnnotationPDF.dataKey`). Beim Öffnen
/// werden sie wieder eigene, bearbeitbare Anmerkungen im Plan; die Fassung in der Quelle wird dann weder angezeigt
/// noch geschrieben (`takenOver`).
public enum SourceAnnotations {
    struct Entry {
        var subtype: String?
        var rect: CGRect?
        var contents: String?
        var color: [Double]?
        /// Kennung `/NM`.
        var name: String?
        /// Die mitgeschriebene Anmerkung, nur wenn sie gültig ist und noch zum Wörterbuch passt.
        var embedded: PageAnnotation?
    }

    /// Format der mitgeschriebenen Daten.
    struct Embedded: Codable {
        static let currentVersion = 1
        var version: Int
        var annotation: PageAnnotation
    }

    // MARK: Lesen

    /// Alle Einträge von `/Annots` in ihrer Reihenfolge; Einträge, die kein Wörterbuch sind, bleiben leer.
    static func entries(of page: CGPDFPage) -> [Entry] {
        guard let dictionary = page.dictionary else { return [] }
        var annots: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &annots), let annots else { return [] }
        return (0..<CGPDFArrayGetCount(annots)).map { index in
            var annotation: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annots, index, &annotation), let annotation else { return Entry() }
            return entry(annotation)
        }
    }

    private static func entry(_ annotation: CGPDFDictionaryRef) -> Entry {
        var entry = Entry()
        var subtype: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(annotation, "Subtype", &subtype), let subtype {
            entry.subtype = String(cString: subtype)
        }
        entry.rect = numbers(annotation, "Rect").flatMap { values in
            values.count == 4
                ? CGRect(x: values[0], y: values[1], width: values[2] - values[0], height: values[3] - values[1])
                    .standardized
                : nil
        }
        entry.color = numbers(annotation, "C")
        entry.contents = text(annotation, "Contents")
        entry.name = text(annotation, "NM")
        var data: CGPDFStringRef?
        if CGPDFDictionaryGetString(annotation, AnnotationPDF.dataKey, &data), let data,
           let bytes = CGPDFStringGetBytePtr(data) {
            let json = Data(bytes: bytes, count: CGPDFStringGetLength(data))
            if let embedded = try? JSONDecoder().decode(Embedded.self, from: json),
               embedded.version == Embedded.currentVersion, embedded.annotation.isValid,
               matches(embedded.annotation, entry) {
                entry.embedded = embedded.annotation
            }
        }
        return entry
    }

    /// Ob die mitgeschriebenen Daten noch zum Wörterbuch passen. Wurde die Anmerkung in einem anderen Programm
    /// verschoben, umgefärbt oder im Text geändert, gilt sie als fremd: Sonst würde diese Änderung beim Öffnen
    /// still zurückgenommen.
    static func matches(_ annotation: PageAnnotation, _ entry: Entry) -> Bool {
        let expected = AnnotationPDF.rect(for: annotation)
        guard let rect = entry.rect,
              abs(rect.minX - expected.minX) < 0.01, abs(rect.minY - expected.minY) < 0.01,
              abs(rect.maxX - expected.maxX) < 0.01, abs(rect.maxY - expected.maxY) < 0.01
        else { return false }
        let color = annotation.color
        guard let written = entry.color, written.count == 3,
              zip(written, [color.red, color.green, color.blue]).allSatisfy({ abs($0 - $1) < 0.001 })
        else { return false }
        switch annotation.kind {
        case let .note(_, text), let .textBox(_, text, _):
            return (entry.contents ?? "") == text
        default:
            return entry.contents == nil
        }
    }

    // MARK: Übernehmen

    /// Eine übernommene Anmerkung: Position in `/Annots` der Quellseite und ihre Daten.
    public typealias TakenOver = (index: Int, annotation: PageAnnotation)

    /// Die von PDF to me geschriebenen Anmerkungen einer Seite, die als eigene übernommen werden. `cgPage` muss die
    /// Seite unverändert aus der Datei zeigen. Leer, wenn die Liste nicht zur Anzeige in PDFKit passt.
    static func embedded(on page: PDFPage, reading cgPage: CGPDFPage) -> [TakenOver] {
        let entries = entries(of: cgPage)
        let found = entries.enumerated().compactMap { index, entry in
            entry.embedded.map { (index: index, annotation: $0) }
        }
        guard !found.isEmpty else { return [] }
        let kit = page.annotations
        guard kit.count == entries.count, zip(kit, entries).allSatisfy({ $0.type == $1.subtype }) else { return [] }
        return found
    }

    /// Wie `embedded(on:reading:)` für eine frisch aus einer Datei geöffnete Seite (Prüfung nach dem Speichern).
    static func embedded(onFreshlyOpened page: PDFPage) -> [TakenOver] {
        page.pageRef.map { embedded(on: page, reading: $0) } ?? []
    }

    /// Die übernommenen Anmerkungen einer Seite einer Quelle.
    ///
    /// Gelesen wird aus den beim Öffnen gelesenen Bytes, nicht über `PDFPage.pageRef`: Was die Vorschau einer
    /// Seitenkopie hinzufügt, erscheint in PDFKit auch im CoreGraphics-Seitenobjekt des Originals. Das Ergebnis
    /// hängt nur von den Bytes ab und wird je Datei (`sha256`) gemerkt.
    public static func embedded(source: SourceFile, content: LoadedSource.Content?, pageIndex: Int) -> [TakenOver] {
        guard case let .pdf(document, data) = content else { return [] }
        if let known = cache.result(source.sha256) { return known[pageIndex] ?? [] }
        var result: [Int: [TakenOver]] = [:]
        if let provider = CGDataProvider(data: data as CFData), let file = CGPDFDocument(provider),
           !file.isEncrypted || file.isUnlocked || file.unlockWithPassword(source.password ?? "") {
            for index in 0..<min(file.numberOfPages, document.pageCount) {
                guard let cgPage = file.page(at: index + 1), let page = document.page(at: index) else { continue }
                let found = embedded(on: page, reading: cgPage)
                if !found.isEmpty { result[index] = found }
            }
        }
        cache.store(result, for: source.sha256)
        return result[pageIndex] ?? []
    }

    /// Die Positionen in `/Annots`, deren Anmerkung als eigene übernommen wird. Diese Fassung zeigen weder die
    /// Vorschau noch die gespeicherte Datei; an ihre Stelle tritt die Anmerkung aus dem Plan.
    public static func takenOver(source: SourceFile, content: LoadedSource.Content?, pageIndex: Int) -> [Int] {
        embedded(source: source, content: content, pageIndex: pageIndex).map(\.index)
    }

    /// Die Seiten einer geladenen Quelle für den Plan, mit den übernommenen Anmerkungen. Jede bekommt eine neue
    /// Kennung, damit dieselbe Datei auch zweimal im Plan stehen kann.
    public static func pages(of loaded: LoadedSource) -> [PageRef] {
        let source = loaded.source
        return (0..<max(source.pageCount, 0)).map { index in
            let annotations = embedded(source: source, content: loaded.content, pageIndex: index)
                .map { $0.annotation.withNewID() }
            return PageRef(source: source.id, index: index, annotations: annotations)
        }
    }

    /// Ergebnisse je Datei. Klein (nur Seiten mit übernommenen Anmerkungen), deshalb ohne Obergrenze.
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [String: [Int: [TakenOver]]] = [:]

        func result(_ key: String) -> [Int: [TakenOver]]? {
            lock.withLock { results[key] }
        }

        func store(_ result: [Int: [TakenOver]], for key: String) {
            lock.withLock { results[key] = result }
        }
    }

    private static let cache = Cache()

    // MARK: Zuordnung in PDFKit

    /// Ordnet den Anmerkungen einer Quellseite ihre Gegenstücke auf einer Kopie (`PDFPage.copy()`) zu, in derselben
    /// Reihenfolge. PDFKit legt auf der Kopie zu Notizen ohne eigenes Popup eines an; solche zusätzlichen Popups
    /// werden übersprungen. `nil`, wenn die Listen nicht zusammenpassen.
    public static func counterparts(of original: [PDFAnnotation], on copy: [PDFAnnotation]) -> [PDFAnnotation]? {
        var result: [PDFAnnotation] = []
        var position = 0
        for annotation in original {
            while position < copy.count, copy[position].type != annotation.type, copy[position].type == "Popup" {
                position += 1
            }
            guard position < copy.count, copy[position].type == annotation.type else { return nil }
            result.append(copy[position])
            position += 1
        }
        // Übrig dürfen nur zusätzliche Popups sein.
        guard copy[position...].allSatisfy({ $0.type == "Popup" }) else { return nil }
        return result
    }

    // MARK: Hilfen

    private static func numbers(_ dictionary: CGPDFDictionaryRef, _ key: String) -> [Double]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array else { return nil }
        var values: [Double] = []
        for index in 0..<CGPDFArrayGetCount(array) {
            var value: CGPDFReal = 0
            guard CGPDFArrayGetNumber(array, index, &value) else { return nil }
            values.append(Double(value))
        }
        return values
    }

    private static func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var string: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &string), let string else { return nil }
        return CGPDFStringCopyTextString(string) as String?
    }
}

extension PageAnnotation {
    /// Dieselbe Anmerkung mit neuer Kennung.
    func withNewID() -> PageAnnotation {
        PageAnnotation(kind: kind, color: color, lineWidth: lineWidth, textRotation: textRotation)
    }
}
