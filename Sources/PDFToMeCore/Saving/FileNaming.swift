import DocKit
import Foundation

/// Dateinamen für gespeicherte Dateien. Nie überschreibend: Ist ein Name vergeben, wird nummeriert.
public enum FileNaming {
    /// Die Kennzeichnungen bearbeiteter und verkleinerter Dateien in beiden Sprachen; beim erneuten Bearbeiten werden
    /// sie erkannt.
    static let editedMarkers = ["bearbeitet", "edited", "verkleinert", "reduced"]

    /// Name ohne Endung für die bearbeitete Fassung, z. B. `Vertrag.pdf` → `Vertrag (bearbeitet)`.
    ///
    /// Ist die Datei schon eine bearbeitete Fassung (`Vertrag (bearbeitet).pdf` oder `Vertrag (bearbeitet) 2.pdf`),
    /// bleibt es bei einer Kennzeichnung; die Nummer ergibt sich beim Speichern.
    public static func editedBaseName(forOriginal fileName: String) -> String {
        "\(stem(of: fileName)) (\(loc("bearbeitet", "edited")))"
    }

    /// Name ohne Endung für die verkleinerte Fassung, z. B. `Scan.pdf` → `Scan (verkleinert)`. Eine vorhandene
    /// Kennzeichnung (bearbeitet oder verkleinert) wird ersetzt, nicht verdoppelt.
    public static func reducedBaseName(forOriginal fileName: String) -> String {
        "\(stem(of: fileName)) (\(loc("verkleinert", "reduced")))"
    }

    /// Kennzeichnungen geschwärzter Dateien. Beim weiteren Bearbeiten bleiben sie stehen: Die Datei ist weiterhin
    /// geschwärzt, z. B. `Vertrag (geschwärzt) (bearbeitet)`.
    static let redactedMarkers = ["geschwärzt", "redacted", "geschwärzt, verkleinert", "redacted, reduced"]

    /// Name ohne Endung für die geschwärzte Fassung, z. B. `Vertrag.pdf` → `Vertrag (geschwärzt)`. Eine vorhandene
    /// Kennzeichnung wird ersetzt, nicht verdoppelt.
    public static func redactedBaseName(forOriginal fileName: String, reduced: Bool = false) -> String {
        let marker = loc("geschwärzt", "redacted") + (reduced ? ", " + loc("verkleinert", "reduced") : "")
        return "\(withoutRedactedMarker(stem(of: fileName))) (\(marker))"
    }

    /// `stem` ohne Kennzeichnung als geschwärzt, für Namen, die selbst eine bekommen.
    static func withoutRedactedMarker(_ stem: String) -> String {
        withoutMarker(stem, redactedMarkers)
    }

    /// Name ohne Endung und ohne eine vorhandene Kennzeichnung als bearbeitet oder verkleinert (samt Nummer).
    static func stem(of fileName: String) -> String {
        withoutMarker((fileName as NSString).deletingPathExtension, editedMarkers)
    }

    private static func withoutMarker(_ base: String, _ markers: [String]) -> String {
        // Dateinamen können Umlaute zerlegt enthalten („a“ und Trema).
        let base = base.precomposedStringWithCanonicalMapping
        let markers = markers.joined(separator: "|")
        let pattern = "^(.+) \\((?:\(markers))\\)(?: \\d+)?$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: base, range: NSRange(base.startIndex..., in: base)),
              let range = Range(match.range(at: 1), in: base)
        else { return base }
        return String(base[range])
    }

    /// Die Kandidaten in Reihenfolge: `Name.pdf`, `Name 2.pdf`, `Name 3.pdf` …
    public static func candidate(baseName: String, number: Int, pathExtension: String = "pdf") -> String {
        number <= 1 ? "\(baseName).\(pathExtension)" : "\(baseName) \(number).\(pathExtension)"
    }
}
