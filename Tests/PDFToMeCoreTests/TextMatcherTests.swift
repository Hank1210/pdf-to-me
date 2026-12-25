import XCTest
@testable import PDFToMeCore

/// Was als Treffer der Suche zählt und was nicht.
final class TextMatcherTests: XCTestCase {
    private func found(_ query: String, _ text: String, wholeWords: Bool = false) -> [String] {
        TextMatcher(query).matches(in: text, wholeWords: wholeWords).map { parts in
            parts.map { (text as NSString).substring(with: $0) }.joined(separator: "|")
        }
    }

    func testFindsWhatTheLayoutSplits() {
        XCTAssertEqual(found("Anzahl", "Die ANZAHL, Anzahlung"), ["ANZAHL", "Anzahl"])
        XCTAssertEqual(found("Anzahl", "Die An-\nzahl"), ["An-\nzahl"])
        XCTAssertEqual(found("Anzahl", "Die An\u{ad}\nzahl"), ["An\u{ad}\nzahl"])
        XCTAssertEqual(found("Anzahl", "Die An\nzahl"), ["An\nzahl"], "Weicher Trennstrich fehlt im Text von PDFKit")
        XCTAssertEqual(found("Anzahl", "A n z a h l"), ["A n z a h l"])
        XCTAssertEqual(found("Meyer-Schulz", "Meyer-\nSchulz Meyer-Schulz"), ["Meyer-\nSchulz", "Meyer-Schulz"])
        for text in ["Erika Muster", "Erika\u{a0}Muster", "Erika  Muster", "Erika\nMuster", "ErikaMuster", "Muster, Erika",
                     "E r i k a M u s t e r", "ERIKA MUSTER"] {
            XCTAssertEqual(found("erika muster", text), [text])
        }
        XCTAssertEqual(found("DE1234567890", "IBAN DE12 3456 7890"), ["DE12 3456 7890"])
        XCTAssertEqual(found("DE12 3456 7890", "IBAN DE1234567890"), ["DE1234567890"])
        XCTAssertEqual(found("Müller", "Muller Mu\u{308}ller Mueller"), ["Muller", "Mu\u{308}ller"])
        XCTAssertEqual(found("Strasse", "Straße"), ["Straße"])
        XCTAssertEqual(found("Office", "O\u{fb03}ce"), ["O\u{fb03}ce"])
    }

    func testDoesNotGuess() {
        XCTAssertEqual(found("Anzahl", "an Zahlen, an\nZahlen, an zahlen, An-zahl"), [])
        XCTAssertEqual(found("in der", "Kinder"), [])
        XCTAssertEqual(found("Erika Muster", "Erika ging zu Muster. Muster und Erika"), [])
        XCTAssertEqual(found("Müller", "Mueller"), [])
        XCTAssertEqual(found("an", "a neu"), [])
        XCTAssertEqual(found("  ", "a b"), [])
        XCTAssertEqual(found("a", ""), [])
    }

    func testWholeWords() {
        XCTAssertEqual(found("Anzahl", "Gesamtanzahl, Anzahlung.", wholeWords: true), ["Gesamtanzahl", "Anzahlung"])
        XCTAssertEqual(found("Anzahl", "Die Anzah-\nlungen da", wholeWords: true), ["Anzah-\nlungen"])
        XCTAssertEqual(found("zahlung", "Die An-\nzahlung", wholeWords: true), ["An-\nzahlung"])
        XCTAssertEqual(found("Anzahl", "Anzahl -\nund Anzahl-\nWert", wholeWords: true), ["Anzahl", "Anzahl"])
    }

    /// Steht im Text eine zweite Spalte dazwischen, entscheidet die Lage.
    func testStackedWordsBesideAnotherColumn() {
        let text = "Erika Rechnung\nMuster Datum" as NSString
        func matches(lastX: CGFloat, lastY: CGFloat) -> [[NSRange]] {
            TextMatcher("Erika Muster").matches(in: text as String) { range in
                text.substring(with: range) == "Erika" ? CGRect(x: 60, y: 700, width: 30, height: 14)
                    : CGRect(x: lastX, y: lastY, width: 30, height: 14)
            }
        }
        XCTAssertEqual(matches(lastX: 60, lastY: 682).map { $0.map(text.substring(with:)) }, [["Erika", "Muster"]])
        XCTAssertTrue(matches(lastX: 300, lastY: 682).isEmpty)
        XCTAssertTrue(matches(lastX: 60, lastY: 500).isEmpty)
        XCTAssertTrue(matches(lastX: 60, lastY: 720).isEmpty)
    }
}
