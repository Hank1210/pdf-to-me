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
        /// Autor `/T`.
        var author: String?
        /// Dieselbe Anmerkung als eigene, oder der Grund, warum sie sich nicht bearbeiten lässt.
        var conversion: Result<PageAnnotation, NotEditable> = .failure(.unsupportedKind)
        /// Positionen in `/Annots`: das Popup dieser Anmerkung (`/Popup`), bei einem Popup seine Anmerkung
        /// (`/Parent`), bei einer Antwort die beantwortete Anmerkung (`/IRT`).
        var popup: Int?
        var parent: Int?
        var inReplyTo: Int?
    }

    /// Was über die Anmerkungen einer Quellseite bekannt ist.
    struct PageInfo {
        var entries: [Entry]
        /// Die als eigene übernommenen Anmerkungen (leer, wenn die Liste nicht zu PDFKit passt).
        var takenOver: [TakenOver]

        /// Positionen, die wegen übernommener Anmerkungen entfallen: diese selbst und Popups, die ein anderes Programm
        /// ihnen gegeben hat.
        var replacedByOwn: Set<Int> {
            let own = takenOver.map(\.index)
            return Set(own).union(own.flatMap { SourceAnnotations.popups(of: $0, in: entries) })
        }
    }

    /// Format der mitgeschriebenen Daten.
    struct Embedded: Codable {
        static let currentVersion = 1
        var version: Int
        var annotation: PageAnnotation
    }

    // MARK: Lesen

    /// Alle Einträge von `/Annots` in ihrer Reihenfolge; Einträge, die kein Wörterbuch sind, bleiben leer.
    ///
    /// Beziehungen (Popup, Antwort) erkennt zuerst die Identität der Objekte. Liegen sie in Objekt-Streams, liefert
    /// CoreGraphics für dasselbe Objekt aber verschiedene Wörterbücher; dann zählt der Inhalt (Art, Lage, Text,
    /// Kennung, Autor, Datum), und nur, wenn genau ein Eintrag passt.
    static func entries(of page: CGPDFPage) -> [Entry] {
        guard let dictionary = page.dictionary else { return [] }
        var annots: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &annots), let annots else { return [] }
        var dictionaries: [CGPDFDictionaryRef?] = []
        for index in 0..<CGPDFArrayGetCount(annots) {
            var annotation: CGPDFDictionaryRef?
            dictionaries.append(CGPDFArrayGetDictionary(annots, index, &annotation) ? annotation : nil)
        }
        var positions: [CGPDFDictionaryRef: Int] = [:]
        var byContent: [String: [Int]] = [:]
        for (index, annotation) in dictionaries.enumerated() {
            guard let annotation else { continue }
            if positions[annotation] == nil { positions[annotation] = index }
            byContent[identity(annotation), default: []].append(index)
        }
        func position(_ annotation: CGPDFDictionaryRef, _ key: String) -> Int? {
            var target: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(annotation, key, &target), let target else { return nil }
            if let index = positions[target] { return index }
            guard let candidates = byContent[identity(target)], candidates.count == 1 else { return nil }
            return candidates[0]
        }
        return dictionaries.map { annotation in
            guard let annotation else { return Entry() }
            var entry = entry(annotation)
            entry.popup = position(annotation, "Popup")
            entry.parent = position(annotation, "Parent")
            entry.inReplyTo = position(annotation, "IRT")
            return entry
        }
    }

    /// Inhalt, an dem eine Anmerkung wiedererkannt wird, wenn die Objekt-Identität nicht greift.
    private static func identity(_ annotation: CGPDFDictionaryRef) -> String {
        var subtype: UnsafePointer<CChar>?
        let name = CGPDFDictionaryGetName(annotation, "Subtype", &subtype) ? subtype.map { String(cString: $0) } : nil
        let rect = numbers(annotation, "Rect")?.map { String(format: "%.2f", $0) }.joined(separator: " ")
        return ([name, rect] + ["Contents", "NM", "T", "M", "CreationDate"].map { text(annotation, $0) })
            .map { $0 ?? "" }.joined(separator: "|")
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
        entry.author = text(annotation, "T")
        entry.conversion = AnnotationConversion.convert(annotation, entry)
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
        return (entry.contents ?? "") == (annotation.text ?? "")
    }

    // MARK: Übernehmen

    /// Eine übernommene Anmerkung: Position in `/Annots` der Quellseite und ihre Daten.
    public typealias TakenOver = (index: Int, annotation: PageAnnotation)

    /// Die von PDF to me geschriebenen Anmerkungen einer Seite, die als eigene übernommen werden. Leer, wenn die
    /// Liste nicht zur Anzeige in PDFKit passt.
    static func embedded(_ entries: [Entry], on page: PDFPage) -> [TakenOver] {
        let found = entries.enumerated().compactMap { index, entry in
            entry.embedded.map { (index: index, annotation: $0) }
        }
        guard !found.isEmpty, matches(page.annotations, entries) else { return [] }
        return found
    }

    /// Ob die Anmerkungen einer Seite in PDFKit denen in `/Annots` entsprechen (Anzahl und Art).
    static func matches(_ kit: [PDFAnnotation], _ entries: [Entry]) -> Bool {
        kit.count == entries.count && zip(kit, entries).allSatisfy { $0.type == $1.subtype }
    }

    /// Für eine frisch aus einer Datei geöffnete Seite (Prüfung nach dem Speichern).
    static func embedded(onFreshlyOpened page: PDFPage) -> [TakenOver] {
        page.pageRef.map { embedded(entries(of: $0), on: page) } ?? []
    }

    /// Was über die Anmerkungen einer Seite einer Quelle bekannt ist; `nil`, wenn die Seite keine hat.
    ///
    /// Gelesen wird aus den beim Öffnen gelesenen Bytes, nicht über `PDFPage.pageRef`: Was die Vorschau einer
    /// Seitenkopie hinzufügt, erscheint in PDFKit auch im CoreGraphics-Seitenobjekt des Originals. Das Ergebnis
    /// hängt nur von den Bytes ab und wird je Datei (`sha256`) gemerkt.
    static func info(source: SourceFile, content: LoadedSource.Content?, pageIndex: Int) -> PageInfo? {
        guard case let .pdf(document, data) = content else { return nil }
        if let known = cache.result(source.sha256) { return known[pageIndex] }
        var result: [Int: PageInfo] = [:]
        if let provider = CGDataProvider(data: data as CFData), let file = CGPDFDocument(provider),
           !file.isEncrypted || file.isUnlocked || file.unlockWithPassword(source.password ?? "") {
            for index in 0..<min(file.numberOfPages, document.pageCount) {
                guard let cgPage = file.page(at: index + 1), let page = document.page(at: index) else { continue }
                let entries = entries(of: cgPage)
                guard !entries.isEmpty else { continue }
                result[index] = PageInfo(entries: entries, takenOver: embedded(entries, on: page))
            }
        }
        cache.store(result, for: source.sha256)
        return result[pageIndex]
    }

    /// Die übernommenen Anmerkungen einer Seite einer Quelle.
    public static func embedded(source: SourceFile, content: LoadedSource.Content?, pageIndex: Int) -> [TakenOver] {
        info(source: source, content: content, pageIndex: pageIndex)?.takenOver ?? []
    }

    /// Die Positionen in `/Annots`, deren Anmerkung als eigene übernommen wird. Diese Fassung zeigen weder die
    /// Vorschau noch die gespeicherte Datei; an ihre Stelle tritt die Anmerkung aus dem Plan.
    public static func takenOver(source: SourceFile, content: LoadedSource.Content?, pageIndex: Int) -> [Int] {
        (info(source: source, content: content, pageIndex: pageIndex)?.replacedByOwn ?? []).sorted()
    }

    /// Die Seiten einer geladenen Quelle für den Plan, mit den übernommenen Anmerkungen. Jede bekommt eine neue
    /// Kennung, damit dieselbe Datei auch zweimal im Plan stehen kann.
    public static func pages(of loaded: LoadedSource) -> [PageRef] {
        let source = loaded.source
        return (0..<max(source.pageCount, 0)).map { index in
            let annotations = embedded(source: source, content: loaded.content, pageIndex: index)
                .map { $0.annotation.withNewID(replacing: $0.index) }
            return PageRef(source: source.id, index: index, annotations: annotations)
        }
    }

    // MARK: Löschen

    /// Ob sich eine Anmerkung dieser Art löschen lässt. Links und Formularfelder sind keine Kommentare.
    static func isRemovable(_ subtype: String?) -> Bool {
        guard let subtype else { return false }
        return subtype != "Link" && subtype != "Widget"
    }

    /// Was beim Löschen der Anmerkung an Position `index` alles entfällt: sie selbst, ihr Popup und alle Antworten
    /// darauf (mit deren Popups), sonst blieben verwaiste Antworten stehen. Ein Popup steht für seine Anmerkung.
    /// Übernommene eigene Anmerkungen gehören nicht dazu; sie stehen im Plan. Leer, wenn nichts zu löschen ist.
    static func removal(of index: Int, in info: PageInfo) -> [Int] {
        let own = Set(info.takenOver.map(\.index))
        return thread(of: index, in: info).filter { !own.contains($0) }
    }

    /// Die Popups einer Anmerkung, gleich in welcher Richtung der Verweis steht.
    static func popups(of index: Int, in entries: [Entry]) -> [Int] {
        entries.indices.filter { entries[$0].subtype == "Popup" && entries[$0].parent == index || entries[index].popup == $0 }
    }

    /// Eine Anmerkung mit allen Antworten darauf und allen Popups, auch solche, die als eigene im Plan stehen.
    static func thread(of index: Int, in info: PageInfo) -> [Int] {
        let entries = info.entries
        guard entries.indices.contains(index) else { return [] }
        var start = index
        if entries[index].subtype == "Popup", let parent = entries[index].parent { start = parent }
        guard isRemovable(entries[start].subtype) else { return [] }
        var result = Set<Int>()
        var queue = [start]
        while let current = queue.popLast() {
            guard result.insert(current).inserted else { continue }
            result.formUnion(popups(of: current, in: entries))
            for (other, entry) in entries.enumerated() where entry.inReplyTo == current { queue.append(other) }
        }
        return result.sorted()
    }

    /// Wie `removal(of:in:)` für eine Seite einer Quelle.
    public static func removal(of index: Int, source: SourceFile, content: LoadedSource.Content?,
                               pageIndex: Int) -> [Int] {
        info(source: source, content: content, pageIndex: pageIndex).map { removal(of: index, in: $0) } ?? []
    }

    /// Wie viele der gelöschten Anmerkungen einer Quellseite in der geschriebenen Seite noch stehen. Verglichen wird
    /// nach Art, Lage und Text; gleich aussehende, die bleiben sollen, werden abgezogen.
    static func leftovers(of removed: [Int], in info: PageInfo, written: [Entry]) -> Int {
        func key(_ entry: Entry) -> String {
            let rect = entry.rect.map { r in
                [r.minX, r.minY, r.maxX, r.maxY].map { String(format: "%.1f", $0) }.joined(separator: " ")
            }
            return [entry.subtype ?? "", rect ?? "", entry.contents ?? ""].joined(separator: "|")
        }
        let removedSet = Set(removed)
        let omitted = removedSet.union(info.takenOver.map(\.index))
        var gone: [String: Int] = [:], kept: [String: Int] = [:], present: [String: Int] = [:]
        for (index, entry) in info.entries.enumerated() {
            if removedSet.contains(index) {
                gone[key(entry), default: 0] += 1
            } else if !omitted.contains(index) {
                kept[key(entry), default: 0] += 1
            }
        }
        for entry in written { present[key(entry), default: 0] += 1 }
        return gone.reduce(0) { total, item in
            total + min(item.value, max(0, (present[item.key] ?? 0) - (kept[item.key] ?? 0)))
        }
    }

    /// Ergebnisse je Datei. Klein (nur Seiten mit Anmerkungen, je Anmerkung wenige Angaben), ohne Obergrenze.
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [String: [Int: PageInfo]] = [:]

        func result(_ key: String) -> [Int: PageInfo]? {
            lock.withLock { results[key] }
        }

        func store(_ result: [Int: PageInfo], for key: String) {
            lock.withLock { results[key] = result }
        }
    }

    private static let cache = Cache()

    // MARK: Zuordnung in PDFKit

    /// Ordnet den Anmerkungen einer Quellseite ihre Gegenstücke auf einer Kopie (`PDFPage.copy()`) zu, in derselben
    /// Reihenfolge. Zwei Eigenheiten von PDFKit:
    /// - Zu Notizen ohne eigenes Popup legt es auf der Kopie eines an; solche zusätzlichen Popups werden übersprungen.
    /// - Ein Popup, auf das seine Anmerkung nicht mit `/Popup` verweist (nur das Popup mit `/Parent` auf sie, so
    ///   speichert Vorschau Kommentare zu Markierungen), lässt es auf der Kopie weg; dessen Gegenstück ist `nil`.
    ///
    /// `nil`, wenn die Listen nicht zusammenpassen.
    public static func counterparts(of original: [PDFAnnotation], on copy: [PDFAnnotation]) -> [PDFAnnotation?]? {
        var result: [PDFAnnotation?] = []
        var position = 0
        for annotation in original {
            while position < copy.count, copy[position].type != annotation.type, copy[position].type == "Popup" {
                position += 1
            }
            if position < copy.count, copy[position].type == annotation.type {
                result.append(copy[position])
                position += 1
            } else if annotation.type == "Popup" {
                result.append(nil)
            } else {
                return nil
            }
        }
        // Übrig dürfen nur zusätzliche Popups sein.
        guard copy[position...].allSatisfy({ $0.type == "Popup" }) else { return nil }
        return result
    }

    // MARK: Hilfen

    static func numbers(_ dictionary: CGPDFDictionaryRef, _ key: String) -> [Double]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array else { return nil }
        return numbers(array)
    }

    static func numbers(_ array: CGPDFArrayRef) -> [Double]? {
        var values: [Double] = []
        for index in 0..<CGPDFArrayGetCount(array) {
            var value: CGPDFReal = 0
            guard CGPDFArrayGetNumber(array, index, &value) else { return nil }
            values.append(Double(value))
        }
        return values
    }

    static func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var string: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &string), let string else { return nil }
        return CGPDFStringCopyTextString(string) as String?
    }
}

extension PageAnnotation {
    /// Dieselbe Anmerkung mit neuer Kennung, als Ersatz für die an Position `index` der Quellseite.
    func withNewID(replacing index: Int) -> PageAnnotation {
        var copy = PageAnnotation(kind: kind, color: color, lineWidth: lineWidth, textRotation: textRotation)
        copy.comment = comment
        copy.author = author
        copy.creationDate = creationDate
        copy.modificationDate = modificationDate
        copy.replacesSource = index
        return copy
    }
}
