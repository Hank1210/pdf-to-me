import CoreGraphics
import Foundation
import PDFKit

/// Findet einen Suchbegriff auch dort, wo ihn das Layout zerlegt: getrennt am Zeilenende, über einen Umbruch, gesperrt,
/// Vor- und Nachname untereinander oder als „Nachname, Vorname“. Groß- und Kleinschreibung und Akzente zählen nicht.
/// Andere Schreibweisen („Mueller“ statt „Müller“) rät er nicht.
struct TextMatcher {
    private struct Unit {
        let value: UInt32
        /// Stelle in der Zeichenkette (UTF-16).
        let start: Int
        let end: Int
        let isUppercase: Bool
        let isAlphanumeric: Bool

        var isBreak: Bool { value == TextMatcher.lineBreak }
        var isSpace: Bool { value == TextMatcher.space || isBreak }
    }

    private static let space: UInt32 = 0x20, lineBreak: UInt32 = 0x0A, hyphen: UInt32 = 0x2D, comma: UInt32 = 0x2C

    private let words: [[UInt32]]
    /// Wörter wie eine IBAN, die oft in Gruppen stehen.
    private let isNumber: [Bool]

    init(_ query: String) {
        let units = Self.units(of: query as NSString)
        words = units.split(whereSeparator: \.isSpace).map { $0.map(\.value) }
        isNumber = words.map { word in word.count >= 6 && word.filter { (0x30...0x39).contains($0) }.count >= 4 }
    }

    var isEmpty: Bool { words.isEmpty }

    // MARK: Suchen

    func isFound(in text: String) -> Bool { !matches(in: text).isEmpty }

    /// Die Treffer, jeder aus einem oder (bei untereinander stehenden Wörtern) mehreren Bereichen, in Textreihenfolge.
    /// `wholeWords` erweitert sie auf ganze Wörter. `rect` liefert die Lage eines Bereichs, y nach oben; ohne sie werden
    /// Wörter untereinander nur gefunden, wenn sie auch im Text aufeinander folgen.
    func matches(in text: String, wholeWords: Bool = false, rect: ((NSRange) -> CGRect?)? = nil) -> [[NSRange]] {
        guard let first = words.first?.first else { return [] }
        let units = Self.units(of: text as NSString)
        var result: [[Range<Int>]] = []
        var index = 0
        while index < units.count {
            if units[index].value == first || (words.count == 2 && units[index].value == words[1][0]),
               let end = end(from: index, in: units) ?? reversedEnd(from: index, in: units) {
                result.append([index..<end])
                index = end
            } else {
                index += 1
            }
        }
        if words.count > 1, let rect { result += stacked(in: units, besides: result.flatMap { $0 }, rect: rect) }
        return result.sorted { $0[0].lowerBound < $1[0].lowerBound }.map { parts in
            parts.map { part in
                let part = wholeWords ? Self.wholeWords(part, in: units) : part
                return NSRange(location: units[part.lowerBound].start,
                               length: units[part.upperBound - 1].end - units[part.lowerBound].start)
            }
        }
    }

    /// Ende der Wortfolge ab `start`, `nil` ohne Treffer.
    private func end(from start: Int, in units: [Unit]) -> Int? {
        var index = start
        for (number, word) in words.enumerated() {
            if number > 0 {
                let before = units[index - 1]
                let afterSpace = Self.skipSpaces(from: index, in: units).index
                guard afterSpace < units.count else { return nil }
                // Manche PDFs verlieren das Leerzeichen („ErikaMuster“); „in der“ darf trotzdem nicht in „Kinder“ stecken.
                let next = units[afterSpace]
                guard afterSpace > index || (next.isUppercase && !before.isUppercase) || Self.isDigit(next) || Self.isDigit(before)
                else { return nil }
                index = afterSpace
            }
            guard let end = end(of: word, isNumber: isNumber[number], from: index, in: units)
            else { return nil }
            index = end
        }
        return index
    }

    private func end(of word: [UInt32], isNumber: Bool, from start: Int, in units: [Unit]) -> Int? {
        var index = start, gaps = 0
        for (number, value) in word.enumerated() {
            guard index < units.count else { return nil }
            if number > 0 {
                if units[index].value == Self.hyphen, value != Self.hyphen {
                    // „An-“ am Zeilenende, „zahl“ in der nächsten Zeile.
                    let next = Self.skipSpaces(from: index + 1, in: units)
                    guard next.hasBreak else { return nil }
                    index = next.index
                } else if units[index].isSpace {
                    let next = Self.skipSpaces(from: index, in: units)
                    // Weiche Trennstriche gibt PDFKit nicht aus; ein Umbruch mitten im Wort zählt deshalb auch ohne Strich.
                    // „an“ und „Zahl“ in der nächsten Zeile sind dagegen zwei Wörter.
                    let continues = next.index < units.count && (!units[next.index].isUppercase || units[index - 1].isUppercase)
                    if !(next.hasBreak && (word[number - 1] == Self.hyphen || (word.count >= 5 && continues))) { gaps += 1 }
                    index = next.index
                }
                guard index < units.count else { return nil }
            }
            guard units[index].value == value else { return nil }
            index += 1
        }
        // Lücken nur, wenn das ganze Wort gesperrt ist („A n z a h l“), nicht bei „an Zahlen“.
        return gaps == 0 || isNumber || (word.count >= 4 && gaps == word.count - 1) ? index : nil
    }

    /// „Muster, Erika“ für „Erika Muster“.
    private func reversedEnd(from start: Int, in units: [Unit]) -> Int? {
        guard words.count == 2, let comma = end(of: words[1], isNumber: false, from: start, in: units), comma < units.count,
              units[comma].value == Self.comma, start == 0 || !units[start - 1].isAlphanumeric
        else { return nil }
        guard let end = end(of: words[0], isNumber: false, from: Self.skipSpaces(from: comma + 1, in: units).index, in: units),
              end == units.count || !units[end].isAlphanumeric
        else { return nil }
        return end
    }

    /// Wörter, die linksbündig direkt untereinander stehen, auch wenn im Text eine zweite Spalte dazwischenkommt.
    private func stacked(in units: [Unit], besides found: [Range<Int>], rect: (NSRange) -> CGRect?) -> [[Range<Int>]] {
        let places = words.map { word -> [(range: Range<Int>, rect: CGRect)] in
            units.indices.compactMap { index in
                guard units[index].value == word[0], index == 0 || !units[index - 1].isAlphanumeric,
                      let end = end(of: word, isNumber: false, from: index, in: units),
                      end == units.count || !units[end].isAlphanumeric,
                      !found.contains(where: { $0.overlaps(index..<end) }),
                      let rect = rect(NSRange(location: units[index].start, length: units[end - 1].end - units[index].start)),
                      rect.height > 0
                else { return nil }
                return (index..<end, rect)
            }
        }
        guard places.allSatisfy({ !$0.isEmpty }) else { return [] }
        return places[0].compactMap { first in
            var parts = [first.range], above = first.rect
            for candidates in places.dropFirst() {
                let below = candidates.filter { candidate in
                    let distance = above.midY - candidate.rect.midY
                    return abs(candidate.rect.minX - above.minX) <= above.height && distance > above.height * 0.5
                        && distance <= above.height * 2.5
                }.max { $0.rect.midY < $1.rect.midY }
                guard let below else { return nil }
                parts.append(below.range)
                above = below.rect
            }
            return parts
        }
    }

    // MARK: Ganze Wörter

    private static func wholeWords(_ range: Range<Int>, in units: [Unit]) -> Range<Int> {
        var lower = range.lowerBound, upper = range.upperBound
        if units[lower].isAlphanumeric {
            while let next = continued(from: lower, step: -1, in: units) { lower = next }
        }
        if units[upper - 1].isAlphanumeric {
            while let next = continued(from: upper - 1, step: 1, in: units) { upper = next + 1 }
        }
        return lower..<upper
    }

    /// Das nächste Zeichen desselben Wortes, auch über eine Trennung am Zeilenende hinweg.
    private static func continued(from index: Int, step: Int, in units: [Unit]) -> Int? {
        var next = index + step
        guard units.indices.contains(next) else { return nil }
        if units[next].isAlphanumeric { return next }
        var hasBreak = false, hasHyphen = false
        while units.indices.contains(next), units[next].isSpace || (units[next].value == hyphen && !hasHyphen) {
            hasBreak = hasBreak || units[next].isBreak
            hasHyphen = hasHyphen || units[next].value == hyphen
            next += step
        }
        guard hasBreak, hasHyphen, units.indices.contains(next), units[next].isAlphanumeric else { return nil }
        // Der Strich muss am Wort hängen: „Anzah-“, nicht „Anzahl -“; danach geht es klein weiter.
        let edge = step > 0 ? index + 1 : next + 1
        let following = step > 0 ? next : index
        return units[edge].value == hyphen && !units[following].isUppercase ? next : nil
    }

    // MARK: Zeichen

    private static func isDigit(_ unit: Unit) -> Bool { (0x30...0x39).contains(unit.value) }

    private static func skipSpaces(from start: Int, in units: [Unit]) -> (index: Int, hasBreak: Bool) {
        var index = start, hasBreak = false
        while index < units.count, units[index].isSpace {
            hasBreak = hasBreak || units[index].isBreak
            index += 1
        }
        return (index, hasBreak)
    }

    /// Zeichen ohne Groß- und Kleinschreibung, Akzente und Ligaturen; ein Zeichen kann mehrere ergeben („ß“ → „ss“).
    private static func units(of text: NSString) -> [Unit] {
        var buffer = [unichar](repeating: 0, count: text.length)
        text.getCharacters(&buffer, range: NSRange(location: 0, length: text.length))
        var result: [Unit] = []
        result.reserveCapacity(buffer.count)
        var index = 0
        while index < buffer.count {
            let unit = UInt32(buffer[index])
            if unit < 0x80, index + 1 == buffer.count || buffer[index + 1] < 0x300 {
                let upper = (0x41...0x5A).contains(unit), lower = (0x61...0x7A).contains(unit)
                let value: UInt32 = upper ? unit + 0x20 : (0x0A...0x0D).contains(unit) ? lineBreak : unit == 0x09 ? space : unit
                result.append(Unit(value: value, start: index, end: index + 1, isUppercase: upper,
                                   isAlphanumeric: upper || lower || (0x30...0x39).contains(unit)))
                index += 1
                continue
            }
            let range = text.rangeOfComposedCharacterSequence(at: index)
            let original = text.substring(with: range)
            let isUppercase = original.first?.isUppercase == true
            for scalar in folded(original).unicodeScalars {
                result.append(Unit(value: scalar.value, start: range.location, end: range.location + range.length,
                                   isUppercase: isUppercase, isAlphanumeric: CharacterSet.alphanumerics.contains(scalar)))
            }
            index = range.location + range.length
        }
        return result
    }

    private static func folded(_ character: String) -> String {
        switch character {
        case "\u{2028}", "\u{2029}", "\u{85}": return "\n"
        case "\u{ad}", "\u{2010}", "\u{2011}": return "-"
        case "\u{200b}", "\u{200c}", "\u{200d}", "\u{2060}", "\u{feff}": return ""
        default: break
        }
        if character.allSatisfy(\.isNewline) { return "\n" }
        if character.allSatisfy(\.isWhitespace) { return " " }
        return character.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "ß", with: "ss")
    }
}

extension TextMatcher {
    /// Die Treffer im Dokument als Auswahl, Seite für Seite. Über einen Seitenwechsel hinweg wird nicht gesucht.
    func selections(in document: PDFDocument, wholeWords: Bool = false) -> [PDFSelection] {
        guard !isEmpty else { return [] }
        return (0..<document.pageCount).flatMap { index -> [PDFSelection] in
            guard let page = document.page(at: index), let text = page.string, !text.isEmpty else { return [] }
            let toView = page.transform(for: .cropBox)
            let found = matches(in: text, wholeWords: wholeWords) { range in
                page.selection(for: range).map { $0.bounds(for: page).applying(toView) }
            }
            return found.compactMap { parts in
                let selections = parts.compactMap(page.selection(for:))
                guard let first = selections.first else { return nil }
                selections.dropFirst().forEach(first.add)
                return first
            }
        }
    }
}
