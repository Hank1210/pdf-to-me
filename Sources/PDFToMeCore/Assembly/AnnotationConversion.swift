import CoreGraphics
import DocKit
import Foundation

/// Warum sich eine Anmerkung aus einer Datei nicht bearbeiten, nur löschen lässt. Lieber das, als beim Bearbeiten
/// still etwas zu verlieren, das PDF to me nicht darstellen kann.
public enum NotEditable: Error, Equatable, Sendable {
    /// Eine Art, die PDF to me nicht kennt (z. B. Stempel, Linie, Dateianhang).
    case unsupportedKind
    /// Kein Kommentar, sondern ein Status („Akzeptiert“) zu einem.
    case status
    case locked
    case filled
    case border
    case formattedText
    /// Eine schräg oder senkrecht laufende Textmarkierung.
    case slanted
    /// Nötige Angaben fehlen oder sind unbrauchbar.
    case incomplete

    public var message: String {
        switch self {
        case .unsupportedKind:
            loc("Diese Art von Anmerkung kann PDF to me nicht bearbeiten.",
                "PDF to me cannot edit this kind of annotation.")
        case .status:
            loc("Das ist ein Status zu einem Kommentar, kein bearbeitbarer Text.",
                "This is the status of a comment, not editable text.")
        case .locked:
            loc("Die Anmerkung ist in der Datei gesperrt.", "The annotation is locked in the file.")
        case .filled:
            loc("Nicht bearbeitbar: Die Füllung ginge verloren.", "Not editable: its fill would be lost.")
        case .border:
            loc("Nicht bearbeitbar: Die Linienart oder der Rahmen ginge verloren.",
                "Not editable: its line style or border would be lost.")
        case .formattedText:
            loc("Nicht bearbeitbar: Die Textformatierung ginge verloren.",
                "Not editable: its text formatting would be lost.")
        case .slanted:
            loc("Nicht bearbeitbar: Die Markierung verläuft nicht waagerecht.",
                "Not editable: the markup is not horizontal.")
        case .incomplete:
            loc("Nicht bearbeitbar: In der Datei fehlen Angaben zu dieser Anmerkung.",
                "Not editable: the file lacks details about this annotation.")
        }
    }
}

/// Übersetzt eine Anmerkung aus einem anderen Programm in eine eigene (Schritt 3e). Das Aussehen folgt dem Stil von
/// PDF to me; Inhalt, Lage, Farbe, Deckkraft, Strichstärke, Autor und Erstellungsdatum bleiben.
enum AnnotationConversion {
    static func convert(_ dictionary: CGPDFDictionaryRef, _ entry: SourceAnnotations.Entry)
        -> Result<PageAnnotation, NotEditable> {
        do {
            var annotation = try annotation(dictionary, entry)
            // Acrobat trennt Zeilen mit einem Wagenrücklauf.
            annotation.text = entry.contents?.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            annotation.author = entry.author.flatMap { $0.isEmpty ? nil : $0 }
            annotation.creationDate = SourceAnnotations.text(dictionary, "CreationDate")
            guard annotation.isValid else { throw NotEditable.incomplete }
            return .success(annotation)
        } catch let reason as NotEditable {
            return .failure(reason)
        } catch {
            return .failure(.incomplete)
        }
    }

    private static func annotation(_ dictionary: CGPDFDictionaryRef, _ entry: SourceAnnotations.Entry) throws
        -> PageAnnotation {
        let kinds: Set = ["Highlight", "Underline", "StrikeOut", "Text", "FreeText", "Ink", "Square", "Circle"]
        guard let subtype = entry.subtype, kinds.contains(subtype) else { throw NotEditable.unsupportedKind }
        if has(dictionary, "State") || has(dictionary, "StateModel") { throw NotEditable.status }
        // ReadOnly, Locked, LockedContents.
        let flags = Int(number(dictionary, "F") ?? 0)
        if flags & (1 << 6 | 1 << 7 | 1 << 9) != 0 { throw NotEditable.locked }
        // Unsichtbar oder an eine Ebene gebunden: Der Ersatz wäre immer sichtbar.
        if flags & (1 << 1 | 1 << 5) != 0 || has(dictionary, "OC") { throw NotEditable.incomplete }
        guard let rect = entry.rect else { throw NotEditable.incomplete }
        let rich = [text(dictionary, "RC"), text(dictionary, "DS")].compactMap { $0 }.joined(separator: " ")
        if hasFormatting(rich, freeText: subtype == "FreeText") { throw NotEditable.formattedText }
        let opacity = min(max(number(dictionary, "CA") ?? 1, 0), 1)

        switch subtype {
        case "Highlight", "Underline", "StrikeOut":
            guard let color = color(entry.color, opacity) else { throw NotEditable.incomplete }
            let style: PageAnnotation.MarkupStyle = switch subtype {
            case "Highlight": .highlight
            case "Underline": .underline
            default: .strikeOut
            }
            return PageAnnotation(kind: .markup(style, lines: try lines(dictionary, style: style)), color: color,
                                  lineWidth: 1)
        case "Text":
            let corner = PagePoint(x: rect.minX, y: rect.maxY)
            // Ohne Farbe: gelb, wie eine neue Notiz.
            var color = color(entry.color, opacity) ?? .yellow
            color.alpha = opacity
            return PageAnnotation(kind: .note(at: corner, text: entry.contents ?? ""), color: color)
        case "Ink":
            guard let color = color(entry.color, opacity) else { throw NotEditable.incomplete }
            let width = try lineWidth(dictionary)
            return PageAnnotation(kind: .ink(strokes: try strokes(dictionary)), color: color, lineWidth: width)
        case "Square", "Circle":
            if !(SourceAnnotations.numbers(dictionary, "IC") ?? []).isEmpty { throw NotEditable.filled }
            guard let color = color(entry.color, opacity) else { throw NotEditable.incomplete }
            let width = try lineWidth(dictionary)
            var inner = rect
            if let margins = SourceAnnotations.numbers(dictionary, "RD") {
                guard margins.count == 4 else { throw NotEditable.incomplete }
                inner = CGRect(x: rect.minX + margins[0], y: rect.minY + margins[1],
                               width: rect.width - margins[0] - margins[2],
                               height: rect.height - margins[1] - margins[3])
            }
            // Die Linie liegt innerhalb von /Rect.
            guard inner.width > width, inner.height > width else { throw NotEditable.incomplete }
            return PageAnnotation(kind: .shape(subtype == "Square" ? .rectangle : .ellipse,
                                               rect: PageRect(inner.insetBy(dx: width / 2, dy: width / 2))),
                                  color: color, lineWidth: width)
        default:
            return try textBox(dictionary, entry, rect: rect, opacity: opacity)
        }
    }

    // MARK: Textbox

    private static func textBox(_ dictionary: CGPDFDictionaryRef, _ entry: SourceAnnotations.Entry, rect: CGRect,
                                opacity: Double) throws -> PageAnnotation {
        // Sprechblase mit Zeigerlinie.
        if has(dictionary, "CL") { throw NotEditable.unsupportedKind }
        // Zentriert oder rechtsbündig.
        if (number(dictionary, "Q") ?? 0) != 0 { throw NotEditable.formattedText }
        guard let appearance = text(dictionary, "DA") else { throw NotEditable.incomplete }
        let words = appearance.split(whereSeparator: \.isWhitespace).map(String.init)
        func operands(_ name: String, _ count: Int) -> [Double]? {
            guard let end = words.lastIndex(of: name), end >= count else { return nil }
            let values = words[(end - count)..<end].compactMap(Double.init)
            return values.count == count ? values : nil
        }
        guard let end = words.lastIndex(of: "Tf"), end >= 2, let size = Double(words[end - 1]), size > 0 else {
            throw NotEditable.incomplete
        }
        let font = words[end - 2].lowercased()
        if ["bold", "italic", "oblique", "hebo", "heob", "hebi"].contains(where: font.contains) {
            throw NotEditable.formattedText
        }
        guard let color = color(operands("rg", 3) ?? operands("k", 4) ?? operands("g", 1) ?? [0], opacity) else {
            throw NotEditable.incomplete
        }
        // /C ist bei Textboxen der Hintergrund. Einige Programme schreiben dort die Textfarbe (auch PDF to me).
        if let background = Self.color(entry.color, opacity), background != color { throw NotEditable.filled }
        if let border = try border(dictionary), border > 0 { throw NotEditable.border }
        guard let rotation = Rotation(degrees: Int(number(dictionary, "Rotate") ?? 0)) else {
            throw NotEditable.slanted
        }
        guard let content = entry.contents, !content.isEmpty else { throw NotEditable.incomplete }
        return PageAnnotation(kind: .textBox(rect: PageRect(rect), text: content, fontSize: size), color: color,
                              textRotation: rotation)
    }

    /// Ob formatierter Text (`/RC`, `/DS`) mehr enthält als schlichten Text. Acrobat schreibt `/RC` auch zu ganz
    /// gewöhnlichen Kommentaren.
    static func hasFormatting(_ rich: String, freeText: Bool) -> Bool {
        guard !rich.isEmpty else { return false }
        let patterns = [
            "<(b|i|u|s|strong|em|sup|sub|a)[ >]", "font-weight\\s*:\\s*(bold|[6-9]00)", "font-style\\s*:\\s*(italic|oblique)",
            "text-decoration\\s*:\\s*[^;\"']*(underline|line-through)", "vertical-align\\s*:\\s*(super|sub|[-+0-9])",
        ] + (freeText ? ["text-align\\s*:\\s*(center|right|justify)", "font\\s*:[^;\"']*\\b(bold|italic|oblique)\\b"] : [])
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        if patterns.contains(where: { rich.range(of: $0, options: options) != nil }) { return true }
        guard freeText else { return false }
        // Mehrere Farben oder Größen im selben Kasten.
        return ["[^-]color\\s*:\\s*([^;\"']+)", "font-size\\s*:\\s*([^;\"']+)"].contains { pattern in
            guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
                return false
            }
            let all = expression.matches(in: rich, range: NSRange(rich.startIndex..., in: rich)).compactMap {
                Range($0.range(at: 1), in: rich).map { rich[$0].lowercased().trimmingCharacters(in: .whitespaces) }
            }
            return Set(all).count > 1
        }
    }

    // MARK: Geometrie

    /// Ein Rechteck je Zeile aus `/QuadPoints`.
    private static func lines(_ dictionary: CGPDFDictionaryRef, style: PageAnnotation.MarkupStyle) throws
        -> [PageRect] {
        guard let values = SourceAnnotations.numbers(dictionary, "QuadPoints"), !values.isEmpty,
              values.count % 8 == 0 else { throw NotEditable.incomplete }
        return try stride(from: 0, to: values.count, by: 8).map { start in
            let points = stride(from: start, to: start + 8, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
            let xs = points.map(\.x), ys = points.map(\.y)
            let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            guard box.width > 0, box.height > 0 else { throw NotEditable.incomplete }
            // Achsenparallel: Jeder Punkt liegt an einer Ecke der umgebenden Fläche.
            let straight = points.allSatisfy {
                min($0.x - box.minX, box.maxX - $0.x) < 1 && min($0.y - box.minY, box.maxY - $0.y) < 1
            }
            // Die ersten beiden Punkte liegen in jeder üblichen Reihenfolge entlang der Schrift.
            let horizontal = abs(points[1].x - points[0].x) > abs(points[1].y - points[0].y)
            guard straight, horizontal || style == .highlight else { throw NotEditable.slanted }
            return PageRect(box)
        }
    }

    private static func strokes(_ dictionary: CGPDFDictionaryRef) throws -> [[PagePoint]] {
        var list: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "InkList", &list), let list else { throw NotEditable.incomplete }
        return try (0..<CGPDFArrayGetCount(list)).map { index in
            var stroke: CGPDFArrayRef?
            guard CGPDFArrayGetArray(list, index, &stroke), let stroke,
                  let values = SourceAnnotations.numbers(stroke), !values.isEmpty, values.count % 2 == 0
            else { throw NotEditable.incomplete }
            return stride(from: 0, to: values.count, by: 2).map { PagePoint(x: values[$0], y: values[$0 + 1]) }
        }
    }

    // MARK: Linien und Farben

    private static func lineWidth(_ dictionary: CGPDFDictionaryRef) throws -> Double {
        let width = try border(dictionary) ?? 1
        guard width > 0 else { throw NotEditable.incomplete }
        return width
    }

    /// Strichstärke aus `/BS` oder `/Border`, `nil` ohne Angabe. Wirft bei gestrichelten, plastischen oder
    /// wolkenförmigen Linien.
    private static func border(_ dictionary: CGPDFDictionaryRef) throws -> Double? {
        var effect: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(dictionary, "BE", &effect), let effect, name(effect, "S") == "C" {
            throw NotEditable.border
        }
        var style: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(dictionary, "BS", &style), let style {
            if let kind = name(style, "S"), kind != "S" { throw NotEditable.border }
            return number(style, "W") ?? 1
        }
        var border: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Border", &border), let border else { return nil }
        var width: CGPDFReal = 0, dash: CGPDFArrayRef?
        guard CGPDFArrayGetNumber(border, 2, &width) else { return nil }
        if width > 0, CGPDFArrayGetArray(border, 3, &dash), let dash, CGPDFArrayGetCount(dash) > 0 {
            throw NotEditable.border
        }
        return Double(width)
    }

    /// Grau, RGB oder CMYK als sRGB; `nil` ohne Farbe.
    static func color(_ values: [Double]?, _ alpha: Double) -> AnnotationColor? {
        guard let values else { return nil }
        let c = values.map { min(max($0, 0), 1) }
        switch c.count {
        case 1: return AnnotationColor(red: c[0], green: c[0], blue: c[0], alpha: alpha)
        case 3: return AnnotationColor(red: c[0], green: c[1], blue: c[2], alpha: alpha)
        case 4:
            return AnnotationColor(red: (1 - c[0]) * (1 - c[3]), green: (1 - c[1]) * (1 - c[3]),
                                   blue: (1 - c[2]) * (1 - c[3]), alpha: alpha)
        default: return nil
        }
    }

    // MARK: Hilfen

    private static func has(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
        var object: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(dictionary, key, &object)
    }

    private static func number(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Double? {
        var value: CGPDFReal = 0
        return CGPDFDictionaryGetNumber(dictionary, key, &value) ? Double(value) : nil
    }

    private static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(dictionary, key, &value) ? value.map { String(cString: $0) } : nil
    }

    /// Text aus einem String oder Stream (`/RC` darf beides sein).
    private static func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        if let string = SourceAnnotations.text(dictionary, key) { return string }
        var stream: CGPDFStreamRef?, format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(dictionary, key, &stream), let stream,
              let data = CGPDFStreamCopyData(stream, &format) else { return nil }
        return String(decoding: data as Data, as: UTF8.self)
    }
}
