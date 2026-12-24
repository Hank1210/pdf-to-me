import CoreGraphics
import CoreText
import Foundation

/// Übersetzt eine eigene Anmerkung (`PageAnnotation`) in ein PDF-Anmerkungswörterbuch und ein Erscheinungsbild.
///
/// Das Erscheinungsbild ist eine einseitige PDF in der Größe von `/Rect`, gezeichnet mit CoreGraphics; qpdf
/// übernimmt sie als `/AP /N`. So sieht die Anmerkung in jedem Programm gleich aus, auch in solchen, die selbst
/// kein Erscheinungsbild erzeugen. Alle Koordinaten sind die der Quellseite.
///
/// Das Wörterbuch enthält keinen Autor und kein Datum: Es soll nichts über die Person verraten, die gespeichert hat.
public enum AnnotationPDF {
    /// Deckkraft einer Markierung: hell genug, dass der Text darunter gut lesbar bleibt.
    static let highlightOpacity: CGFloat = 0.4

    /// Größe des Notizsymbols in Punkt (siehe `PageAnnotation.bounds`).
    static let noteIconSize: CGFloat = 20

    /// App-eigener Schlüssel mit den genauen Daten der Anmerkung (UTF-8-JSON, `SourceAnnotations.Embedded`).
    /// Damit wird sie beim erneuten Öffnen wieder eine eigene, bearbeitbare Anmerkung. Er enthält nichts, was
    /// nicht ohnehin in der Anmerkung steht.
    static let dataKey = "PDFToMe_Data"

    struct Entry {
        /// Wörterbuch in PDF-Schreibweise, ohne `/AP` und `/P` (die setzt die Brücke).
        let dictionary: String
        /// Einseitige PDF, MediaBox = Größe von `/Rect`.
        let appearance: Data
    }

    static func entry(for annotation: PageAnnotation) throws -> Entry {
        let rect = Self.rect(for: annotation)
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { throw AnnotationPDFError.emptyAppearance }
        return Entry(dictionary: dictionary(for: annotation, rect: rect),
                     appearance: try appearance(for: annotation, rect: rect))
    }

    /// `/Rect` der geschriebenen Anmerkung: ihre Fläche, auf ganze Punkt gerundet, mit einem Punkt Rand.
    static func rect(for annotation: PageAnnotation) -> CGRect {
        annotation.bounds.integral.insetBy(dx: -1, dy: -1)
    }

    // MARK: Wörterbuch

    static func dictionary(for annotation: PageAnnotation, rect: CGRect) -> String {
        let color = annotation.color
        var entries = [
            "/Type /Annot",
            "/Rect [\(numbers(rect.minX, rect.minY, rect.maxX, rect.maxY))]",
            "/C [\(numbers(color.red, color.green, color.blue))]",
            "/CA \(number(color.alpha))",
            "/F 4",   // drucken
            "/NM \(text(annotation.id.uuidString))",
        ]
        var stored = annotation
        stored.replacesSource = nil   // gilt nur im Plan
        let embedded = SourceAnnotations.Embedded(version: SourceAnnotations.Embedded.currentVersion,
                                                  annotation: stored)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let json = try? encoder.encode(embedded) {
            entries.append("/\(dataKey) <\(json.map { String(format: "%02X", $0) }.joined())>")
        }
        if let content = annotation.text { entries.append("/Contents \(text(content))") }
        if let author = annotation.author { entries.append("/T \(text(author))") }
        if let date = annotation.creationDate { entries.append("/CreationDate \(dateText(date))") }
        if let date = annotation.modificationDate { entries.append("/M \(dateText(date))") }
        let border = "/BS << /W \(number(annotation.lineWidth)) /S /S >>"
        switch annotation.kind {
        case let .markup(style, lines):
            let subtype = switch style {
            case .highlight: "/Highlight"
            case .underline: "/Underline"
            case .strikeOut: "/StrikeOut"
            }
            entries.append("/Subtype \(subtype)")
            // Je Zeile vier Punkte: oben links, oben rechts, unten links, unten rechts (wie Acrobat).
            let quads = lines.map(\.cgRect).map {
                numbers($0.minX, $0.maxY, $0.maxX, $0.maxY, $0.minX, $0.minY, $0.maxX, $0.minY)
            }
            entries.append("/QuadPoints [\(quads.joined(separator: " "))]")
        case .note:
            entries += ["/Subtype /Text", "/Name /Comment", "/Open false"]
        case let .ink(strokes):
            let list = strokes.map { "[\($0.map { numbers($0.x, $0.y) }.joined(separator: " "))]" }
            entries += ["/Subtype /Ink", "/InkList [\(list.joined(separator: " "))]", border]
        case let .shape(style, _):
            entries += ["/Subtype \(style == .rectangle ? "/Square" : "/Circle")", border]
        case let .textBox(_, _, fontSize):
            entries += [
                "/Subtype /FreeText",
                "/DA \(text("/Helv \(number(fontSize)) Tf \(numbers(color.red, color.green, color.blue)) rg"))",
            ]
            if annotation.textRotation != .none { entries.append("/Rotate \(annotation.textRotation.degrees)") }
        }
        return "<< \(entries.joined(separator: " ")) >>"
    }

    /// Ein Datum in PDF-Schreibweise; reines ASCII, damit andere Programme es als Datum erkennen.
    static func dateText(_ date: String) -> String {
        guard date.utf8.allSatisfy({ (0x20..<0x7F).contains($0) }) else { return text(date) }
        return "<" + date.utf8.map { String(format: "%02X", $0) }.joined() + ">"
    }

    /// Ein Zeitpunkt in PDF-Schreibweise, in UTC: verrät keine Zeitzone.
    static func pdfDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "'D:'yyyyMMddHHmmss'Z'"
        return formatter.string(from: date)
    }

    /// Text als UTF-16BE mit Byte-Order-Mark in Hex-Schreibweise: sicher für jedes Zeichen, ohne Maskieren.
    static func text(_ string: String) -> String {
        var bytes: [UInt8] = [0xFE, 0xFF]
        for unit in string.utf16 { bytes += [UInt8(unit >> 8), UInt8(unit & 0xFF)] }
        return "<" + bytes.map { String(format: "%02X", $0) }.joined() + ">"
    }

    private static func number(_ value: some BinaryFloatingPoint) -> String {
        String(format: "%.3f", Double(value))
    }

    private static func numbers(_ values: Double...) -> String {
        values.map(number).joined(separator: " ")
    }

    private static func numbers(_ values: CGFloat...) -> String {
        values.map(number).joined(separator: " ")
    }

    // MARK: Erscheinungsbild

    static func appearance(for annotation: PageAnnotation, rect: CGRect) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: rect.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw AnnotationPDFError.emptyAppearance }
        context.beginPDFPage(nil)
        // Ab hier in Koordinaten der Seite zeichnen.
        context.translateBy(x: -rect.minX, y: -rect.minY)
        draw(annotation, in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// Zeichnet die Anmerkung in Koordinaten der Quellseite. Dieselbe Zeichnung dient dem gespeicherten
    /// Erscheinungsbild und der Vorschau (`PreviewAnnotation`), damit beide gleich aussehen.
    public static func draw(_ annotation: PageAnnotation, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let color = annotation.color
        let cgColor = CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        context.setStrokeColor(cgColor)
        context.setFillColor(cgColor)
        context.setLineWidth(annotation.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.kind {
        case let .markup(style, lines):
            for line in lines.map(\.cgRect) {
                switch style {
                case .highlight:
                    // Halbtransparent, damit der Text darunter lesbar bleibt. Nicht über den Mischmodus
                    // „Multiplizieren“: Die PDFView zeichnet Anmerkungen auf einer eigenen Ebene ohne den Text
                    // darunter, dort würde die Farbe deckend.
                    context.setFillColor(cgColor.copy(alpha: cgColor.alpha * highlightOpacity) ?? cgColor)
                    context.fill(line)
                case .underline, .strikeOut:
                    let thickness = max(0.75, line.height * 0.07)
                    let y = style == .underline ? line.minY + thickness : line.midY
                    context.setLineWidth(thickness)
                    context.move(to: CGPoint(x: line.minX, y: y))
                    context.addLine(to: CGPoint(x: line.maxX, y: y))
                    context.strokePath()
                }
            }
        case let .note(point, _):
            let icon = CGRect(x: point.x, y: point.y - noteIconSize, width: noteIconSize, height: noteIconSize)
                .insetBy(dx: 1, dy: 1)
            context.addPath(CGPath(roundedRect: icon, cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.fillPath()
            context.setStrokeColor(CGColor(gray: 0.2, alpha: 1))
            context.setLineWidth(1)
            context.addPath(CGPath(roundedRect: icon, cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.strokePath()
            for row in 1...3 {
                let y = icon.maxY - CGFloat(row) * icon.height / 4
                context.move(to: CGPoint(x: icon.minX + 4, y: y))
                context.addLine(to: CGPoint(x: icon.maxX - 4, y: y))
            }
            context.strokePath()
        case let .ink(strokes):
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                context.move(to: first.cgPoint)
                if stroke.count == 1 {
                    context.addLine(to: first.cgPoint)   // ein Punkt: runde Kappe ergibt einen Tupfer
                } else {
                    for point in stroke.dropFirst() { context.addLine(to: point.cgPoint) }
                }
                context.strokePath()
            }
        case let .shape(style, shapeRect):
            let inner = shapeRect.cgRect
            switch style {
            case .rectangle: context.stroke(inner)
            case .ellipse: context.strokeEllipse(in: inner)
            }
        case let .textBox(boxRect, content, fontSize):
            drawText(content, fontSize: fontSize, color: cgColor, in: boxRect.cgRect,
                     rotation: annotation.textRotation, context: context)
        }
    }

    /// Dieselbe Textbox, in Leserichtung nach unten vergrößert, bis ihr ganzer Text hineinpasst. Andere Programme
    /// setzen Text enger; ohne das fiele nach dem Umwandeln die letzte Zeile weg.
    static func fittingText(_ annotation: PageAnnotation) -> PageAnnotation {
        guard case let .textBox(box, string, fontSize) = annotation.kind, !string.isEmpty else { return annotation }
        let turned = annotation.textRotation == .quarter || annotation.textRotation == .threeQuarters
        let width = (turned ? box.height : box.width) - 4, height = (turned ? box.width : box.height) - 4
        guard width > 0 else { return annotation }
        let attributed = NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String):
                CTFontCreateWithName("Helvetica" as CFString, CGFloat(fontSize), nil),
        ])
        let needed = CTFramesetterSuggestFrameSizeWithConstraints(
            CTFramesetterCreateWithAttributedString(attributed), CFRange(location: 0, length: 0), nil,
            CGSize(width: width, height: .greatestFiniteMagnitude), nil).height
        let extra = Double(needed.rounded(.up)) + 1 - height
        guard extra > 0 else { return annotation }
        var rect = box
        switch annotation.textRotation {
        case .none: (rect.y, rect.height) = (box.y - extra, box.height + extra)
        case .quarter: rect.width += extra
        case .half: rect.height += extra
        case .threeQuarters: (rect.x, rect.width) = (box.x - extra, box.width + extra)
        }
        var result = annotation
        result.kind = .textBox(rect: rect, text: string, fontSize: fontSize)
        return result
    }

    /// Text im Kasten, so gedreht, dass er aufrecht steht, wenn die Seite mit `rotation` angezeigt wird.
    static func drawText(_ string: String, fontSize: Double, color: CGColor, in rect: CGRect, rotation: Rotation,
                         context: CGContext) {
        let turned = rotation == .quarter || rotation == .threeQuarters
        let frameSize = turned ? CGSize(width: rect.height, height: rect.width) : rect.size
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        // Die Anzeige dreht im Uhrzeigersinn; der Text wird in Seitenkoordinaten gegen den Uhrzeigersinn gedreht.
        context.rotate(by: CGFloat(rotation.degrees) * .pi / 180)
        context.translateBy(x: -frameSize.width / 2, y: -frameSize.height / 2)
        let font = CTFontCreateWithName("Helvetica" as CFString, CGFloat(fontSize), nil)
        let attributed = NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(origin: .zero, size: frameSize).insetBy(dx: 2, dy: 2), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}

enum AnnotationPDFError: Error {
    case emptyAppearance
}
