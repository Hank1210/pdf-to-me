import CoreGraphics
import CoreText
import Foundation

/// Zeichnet das Erscheinungsbild eines ausgefüllten Formularfelds als einseitige PDF in der Größe des Felds.
///
/// qpdf kann das nur für ASCII-Text und ohne Ausrichtung. Farben, Rahmen, Schriftgröße und Ausrichtung kommen aus der
/// Datei; die Schrift ist die ähnlichste, die jeder Mac hat.
public enum FormFieldPDF {
    /// Kleinste Schrift bei automatischer Größe.
    static let minimumFontSize: CGFloat = 4

    static func appearance(of field: FormField, widget: FormField.Widget, value: FormValue) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: widget.rect.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw AnnotationPDFError.emptyAppearance }
        context.beginPDFPage(nil)
        let style = widget.style
        let turned = style.rotation == .quarter || style.rotation == .threeQuarters
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        // Gegen den Uhrzeigersinn, wie bei gedrehten Textboxen (`AnnotationPDF.drawText`).
        context.translateBy(x: box.midX, y: box.midY)
        context.rotate(by: CGFloat(style.rotation.degrees) * .pi / 180)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        drawBox(field, style, size, context)
        context.clip(to: CGRect(origin: .zero, size: size).insetBy(dx: inset(style), dy: inset(style)))
        switch field.kind {
        case let .text(multiline):
            let text = field.displayText(value)
            if multiline { drawLines(text, style, size, context) } else { drawLine(text, field, style, size, context) }
        case let .choice(options, _, _, list):
            guard case let .choice(selected) = value else { break }
            if list { drawList(options, selected, style, size, context) }
            else { drawLine(field.displayText(value), field, style, size, context) }
        case .checkbox, .radio:
            drawSymbol(style, size, context)
        }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// Schrift und Größe, mit der ein Text in dem Feld steht; auch für das Eingabefeld der Oberfläche.
    public static func font(of field: FormField, widget: FormField.Widget, text: String) -> CTFont {
        let style = widget.style
        let turned = style.rotation == .quarter || style.rotation == .threeQuarters
        let size = turned ? CGSize(width: widget.rect.height, height: widget.rect.width) : widget.rect.size
        if case .text(multiline: true) = field.kind { return linesFont(text, style, size) }
        return lineFont(text, field, style, size)
    }

    // MARK: Rahmen

    private static func inset(_ style: FormFieldStyle) -> CGFloat {
        style.borderColor == nil ? 0 : style.borderWidth
    }

    /// Abstand des Texts vom Rand.
    private static func padding(_ style: FormFieldStyle) -> CGFloat {
        inset(style) + 2
    }

    private static func drawBox(_ field: FormField, _ style: FormFieldStyle, _ size: CGSize, _ context: CGContext) {
        if let background = style.background {
            context.setFillColor(color(background))
            context.fill(CGRect(origin: .zero, size: size))
        }
        guard let border = style.borderColor, style.borderWidth > 0 else { return }
        context.saveGState()
        context.setStrokeColor(color(border))
        context.setLineWidth(style.borderWidth)
        if style.border == .dashed { context.setLineDash(phase: 0, lengths: [3, 3]) }
        let half = style.borderWidth / 2
        if style.border == .underline {
            context.move(to: CGPoint(x: 0, y: half))
            context.addLine(to: CGPoint(x: size.width, y: half))
            context.strokePath()
        } else {
            context.stroke(CGRect(origin: .zero, size: size).insetBy(dx: half, dy: half))
        }
        if field.comb, let count = field.maxLength, count > 1 {
            for index in 1..<count {
                let x = size.width * CGFloat(index) / CGFloat(count)
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    // MARK: Text

    private static func lineFont(_ text: String, _ field: FormField, _ style: FormFieldStyle, _ size: CGSize) -> CTFont {
        guard style.fontSize == 0 else { return font(style, style.fontSize) }
        let base = font(style, 100)
        let height = (CTFontGetAscent(base) + CTFontGetDescent(base)) / 100
        var points = max(1, size.height - 2 * inset(style) - 2) / height
        if !field.comb {
            let width = CTLineGetTypographicBounds(line(text, base, style), nil, nil, nil) / 100
            if width > 0 { points = min(points, (size.width - 2 * padding(style)) / width) }
        }
        return font(style, max(minimumFontSize, points))
    }

    private static func drawLine(_ text: String, _ field: FormField, _ style: FormFieldStyle, _ size: CGSize,
                                 _ context: CGContext) {
        guard !text.isEmpty else { return }
        let font = lineFont(text, field, style, size)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let baseline = (size.height - ascent - descent) / 2 + descent
        if field.comb, let count = field.maxLength {
            let cell = size.width / CGFloat(count)
            let characters = Array(text.prefix(count))
            let first = switch style.alignment {
            case .left: 0
            case .center: (count - characters.count) / 2
            case .right: count - characters.count
            }
            for (offset, character) in characters.enumerated() {
                let line = line(String(character), font, style)
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                context.textPosition = CGPoint(x: cell * (CGFloat(first + offset) + 0.5) - width / 2, y: baseline)
                CTLineDraw(line, context)
            }
            return
        }
        let line = line(text, font, style)
        let free = size.width - 2 * padding(style) - CTLineGetTypographicBounds(line, nil, nil, nil)
        // Zu langer Text beginnt immer links, damit sein Anfang lesbar bleibt.
        let shift = switch style.alignment {
        case .left: CGFloat(0)
        case .center: max(0, free / 2)
        case .right: max(0, free)
        }
        context.textPosition = CGPoint(x: padding(style) + shift, y: baseline)
        CTLineDraw(line, context)
    }

    private static func linesFont(_ text: String, _ style: FormFieldStyle, _ size: CGSize) -> CTFont {
        guard style.fontSize == 0 else { return font(style, style.fontSize) }
        var points: CGFloat = 12
        while points > minimumFontSize {
            let needed = CTFramesetterSuggestFrameSizeWithConstraints(
                CTFramesetterCreateWithAttributedString(attributed(text, font(style, points), style)),
                CFRange(location: 0, length: 0), nil,
                CGSize(width: size.width - 2 * padding(style), height: .greatestFiniteMagnitude), nil).height
            if needed <= size.height - 2 * padding(style) { break }
            points -= 0.5
        }
        return font(style, points)
    }

    private static func drawLines(_ text: String, _ style: FormFieldStyle, _ size: CGSize, _ context: CGContext) {
        guard !text.isEmpty else { return }
        let setter = CTFramesetterCreateWithAttributedString(attributed(text, linesFont(text, style, size), style))
        let margin = padding(style)
        // Nach unten offen und beschnitten: Eine halb sichtbare Zeile ist ehrlicher als eine fehlende.
        let depth = max(size.height, 1) * 20
        let area = CGRect(x: margin, y: size.height - margin - depth, width: max(1, size.width - 2 * margin), height: depth)
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: area, transform: nil),
                                             nil), context)
    }

    private static func drawList(_ options: [FormField.Option], _ selected: [String], _ style: FormFieldStyle,
                                 _ size: CGSize, _ context: CGContext) {
        let font = font(style, style.fontSize == 0 ? 12 : style.fontSize)
        let ascent = CTFontGetAscent(font), height = ascent + CTFontGetDescent(font) + 1
        let visible = max(1, Int((size.height - 2 * inset(style)) / height))
        // Der erste gewählte Eintrag ist immer zu sehen.
        let chosen = options.firstIndex { selected.contains($0.value) } ?? 0
        let first = chosen < visible ? 0 : min(chosen, max(0, options.count - visible))
        var top = size.height - inset(style)
        for option in options.dropFirst(first) {
            guard top > 0 else { break }
            if selected.contains(option.value) {
                context.setFillColor(color([0.6, 0.757, 0.855]))
                context.fill(CGRect(x: 0, y: top - height, width: size.width, height: height))
            }
            context.textPosition = CGPoint(x: padding(style), y: top - ascent)
            CTLineDraw(line(option.label, font, style), context)
            top -= height
        }
    }

    // MARK: Kästchen

    private static func drawSymbol(_ style: FormFieldStyle, _ size: CGSize, _ context: CGContext) {
        let symbols = ["4": "\u{2714}", "l": "\u{25CF}", "8": "\u{2718}", "u": "\u{25C6}", "n": "\u{25A0}",
                       "H": "\u{2605}"]
        let points = style.fontSize == 0 ? min(size.width, size.height) * 0.8 : style.fontSize
        let font = CTFontCreateWithName("ZapfDingbatsITC" as CFString, points, nil)
        let line = line(symbols[style.symbol] ?? "\u{2714}", font, style)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: size.width / 2 - bounds.midX, y: size.height / 2 - bounds.midY)
        CTLineDraw(line, context)
    }

    // MARK: Hilfen

    private static func font(_ style: FormFieldStyle, _ size: CGFloat) -> CTFont {
        CTFontCreateWithName(style.fontName as CFString, size, nil)
    }

    private static func line(_ text: String, _ font: CTFont, _ style: FormFieldStyle) -> CTLine {
        CTLineCreateWithAttributedString(attributed(text, font, style))
    }

    private static func attributed(_ text: String, _ font: CTFont, _ style: FormFieldStyle) -> NSAttributedString {
        var alignment: CTTextAlignment = switch style.alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        let paragraph = withUnsafePointer(to: &alignment) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        return NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(style.textColor),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ])
    }

    private static func color(_ rgb: [CGFloat]) -> CGColor {
        CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
    }
}
