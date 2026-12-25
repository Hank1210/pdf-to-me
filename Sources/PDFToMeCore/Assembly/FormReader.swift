import CoreGraphics
import Foundation
import PDFKit

/// Liest die ausfüllbaren Formularfelder einer Quelle mit CoreGraphics, aus den beim Öffnen gelesenen Bytes.
///
/// Ein Feld ist nur ausfüllbar, wenn es im Formularverzeichnis steht (`FormFields`). Angaben wie Art, Wert und
/// Schrift können an übergeordneten Feldern stehen und werden von dort geerbt.
public enum FormReader {
    /// Das Formular einer Quelle; `nil`, wenn sie keine PDF oder nicht lesbar ist. Das Ergebnis hängt nur von den Bytes
    /// ab und wird je Datei (`sha256`) gemerkt.
    public static func info(source: SourceFile, content: LoadedSource.Content?) -> FormInfo? {
        guard case let .pdf(_, data) = content else { return nil }
        if let known = cache.result(source.sha256) { return known }
        guard let provider = CGDataProvider(data: data as CFData), let file = CGPDFDocument(provider),
              !file.isEncrypted || file.isUnlocked || file.unlockWithPassword(source.password ?? "")
        else { return nil }
        let info = info(of: file)
        cache.store(info, for: source.sha256)
        return info
    }

    static func info(of file: CGPDFDocument) -> FormInfo {
        var info = FormInfo()
        guard let catalog = file.catalog, let form = dictionary(catalog, "AcroForm") else { return info }
        info.hasScripts = array(form, "CO").map { CGPDFArrayGetCount($0) > 0 } ?? false
            || dictionary(catalog, "Names").flatMap { dictionary($0, "JavaScript") } != nil
        if let fields = array(form, "Fields") { info.isSigned = containsSignature(fields, type: nil, depth: 0) }

        let registered = FormFields.names(in: file)
        var positions: [String: Int] = [:]
        var widgetCount = 0
        for pageIndex in 0..<file.numberOfPages {
            guard let page = file.page(at: pageIndex + 1) else { continue }
            for (index, widget) in widgets(of: page) {
                widgetCount += 1
                if inherited(widget, "AA") != nil { info.hasScripts = true }
                guard let field = field(widget, page: pageIndex, index: index, form: form),
                      registered.contains(field.name)
                else { continue }
                guard let position = positions[field.name] else {
                    positions[field.name] = info.fields.count
                    info.fields.append(field)
                    continue
                }
                // Gleicher Name, andere Art: ein Fehler in der Datei; das spätere Feld bleibt unberührt.
                guard sameKind(info.fields[position].kind, field.kind) else { continue }
                info.fields[position].widgets += field.widgets
                if info.fields[position].value.isEmpty { info.fields[position].value = field.value }
                if field.isRequired { info.fields[position].isRequired = true }
            }
        }
        var xfa: CGPDFObjectRef?
        info.isXFAOnly = widgetCount == 0 && CGPDFDictionaryGetObject(form, "XFA", &xfa)
        return info
    }

    /// Die ausfüllbaren Felder einer Seite, je Widget eines (für die Prüfung nach dem Speichern).
    static func fields(on page: CGPDFPage) -> [FormField] {
        let form = page.document?.catalog.flatMap { dictionary($0, "AcroForm") }
        return widgets(of: page).compactMap { field($0.widget, page: 0, index: $0.index, form: form) }
    }

    // MARK: Ein Widget

    private static func widgets(of page: CGPDFPage) -> [(index: Int, widget: CGPDFDictionaryRef)] {
        guard let annotations = page.dictionary.flatMap({ array($0, "Annots") }) else { return [] }
        return (0..<CGPDFArrayGetCount(annotations)).compactMap { index in
            var annotation: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annotations, index, &annotation), let annotation,
                  name(annotation, "Subtype") == "Widget"
            else { return nil }
            return (index, annotation)
        }
    }

    /// Das Feld zu einem Widget mit nur diesem Widget; `nil`, wenn es sich nicht ausfüllen lässt.
    private static func field(_ widget: CGPDFDictionaryRef, page: Int, index: Int,
                              form: CGPDFDictionaryRef?) -> FormField? {
        guard let box = SourceAnnotations.numbers(widget, "Rect"), box.count == 4 else { return nil }
        let rect = CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]).standardized
        // Versteckt (Bit 2) oder nicht am Bildschirm (Bit 6).
        let hidden = integer(widget, "F") & (1 << 1 | 1 << 5) != 0
        let flags = inheritedInteger(widget, "Ff") ?? 0
        func flag(_ bit: Int) -> Bool { flags & (1 << (bit - 1)) != 0 }
        let name = fullName(widget)
        guard !hidden, !flag(1), !name.isEmpty, rect.width > 1, rect.height > 1 else { return nil }

        var place = FormField.Widget(page: page, index: index, rect: rect)
        place.style = style(widget, form: form)
        let kind: FormField.Kind, value: FormValue
        var maxLength: Int?
        var comb = false
        switch inheritedName(widget, "FT") {
        case "Tx":
            guard !flag(14), !flag(21) else { return nil }   // Passwort, Dateiauswahl
            kind = .text(multiline: flag(13))
            value = .text(inherited(widget, "V").flatMap(text) ?? "")
            maxLength = inheritedInteger(widget, "MaxLen").flatMap { $0 > 0 ? $0 : nil }
            comb = flag(25) && !flag(13) && maxLength != nil
        case "Btn":
            guard !flag(17) else { return nil }   // Schaltfläche
            place.onState = onState(widget)
            if place.onState == nil {
                // Optionsfelder ohne Bild lassen sich nicht auseinanderhalten.
                guard !flag(16) else { return nil }
                place.onState = "Yes"
                place.needsAppearance = true
            }
            kind = flag(16) ? .radio(canBeOff: !flag(15)) : .checkbox
            let state = self.name(widget, "AS") ?? inheritedName(widget, "V")
            let isOn = place.needsAppearance ? state != nil && state != "Off" : state == place.onState
            value = .state(isOn ? place.onState : nil)
        case "Ch":
            var options: [FormField.Option] = []
            if let object = inherited(widget, "Opt"), let list = array(object) {
                options = (0..<CGPDFArrayGetCount(list)).compactMap { option(list, $0) }
            }
            let combo = flag(18)
            kind = .choice(options: options, editable: combo && flag(19), multiple: !combo && flag(22), list: !combo)
            if let object = inherited(widget, "V") {
                if let list = array(object) {
                    value = .choice((0..<CGPDFArrayGetCount(list)).compactMap { position in
                        var item: CGPDFObjectRef?
                        return CGPDFArrayGetObject(list, position, &item) ? item.flatMap(text) : nil
                    })
                } else {
                    value = .choice(text(object).flatMap { $0.isEmpty ? nil : [$0] } ?? [])
                }
            } else {
                value = .choice([])
            }
        default:
            return nil
        }
        return FormField(name: name, label: inherited(widget, "TU").flatMap(text), kind: kind, value: value,
                         maxLength: maxLength, comb: comb, isRequired: flag(2), widgets: [place])
    }

    private static func sameKind(_ a: FormField.Kind, _ b: FormField.Kind) -> Bool {
        switch (a, b) {
        case (.text, .text), (.checkbox, .checkbox), (.radio, .radio), (.choice, .choice): true
        default: false
        }
    }

    /// Der Zustand „an“: der erste Eintrag in `/AP /N` außer `Off`, in derselben Reihenfolge wie in der Brücke.
    private static func onState(_ widget: CGPDFDictionaryRef) -> String? {
        guard let normal = dictionary(widget, "AP").flatMap({ dictionary($0, "N") }) else { return nil }
        var keys: [[UInt8]] = []
        CGPDFDictionaryApplyBlock(normal, { key, _, _ in
            keys.append(Array(UnsafeBufferPointer(start: key, count: strlen(key))).map { UInt8(bitPattern: $0) })
            return true
        }, nil)
        return keys.filter { $0 != Array("Off".utf8) }.min { $0.lexicographicallyPrecedes($1) }.map(string)
    }

    private static func option(_ list: CGPDFArrayRef, _ index: Int) -> FormField.Option? {
        var pair: CGPDFArrayRef?
        if CGPDFArrayGetArray(list, index, &pair), let pair {
            var value: CGPDFStringRef?, label: CGPDFStringRef?
            guard CGPDFArrayGetString(pair, 0, &value), let value, CGPDFArrayGetString(pair, 1, &label), let label
            else { return nil }
            return FormField.Option(value: string(value), label: string(label))
        }
        var single: CGPDFStringRef?
        guard CGPDFArrayGetString(list, index, &single), let single else { return nil }
        return FormField.Option(value: string(single), label: string(single))
    }

    private static func containsSignature(_ fields: CGPDFArrayRef, type: String?, depth: Int) -> Bool {
        guard depth < 32 else { return false }
        return (0..<CGPDFArrayGetCount(fields)).contains { index in
            var field: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(fields, index, &field), let field else { return false }
            let type = name(field, "FT") ?? type
            if type == "Sig", dictionary(field, "V") != nil { return true }
            return array(field, "Kids").map { containsSignature($0, type: type, depth: depth + 1) } ?? false
        }
    }

    // MARK: Aussehen

    private static func style(_ widget: CGPDFDictionaryRef, form: CGPDFDictionaryRef?) -> FormFieldStyle {
        var style = FormFieldStyle()
        let formObject = { (key: String) -> CGPDFObjectRef? in
            var object: CGPDFObjectRef?
            guard let form, CGPDFDictionaryGetObject(form, key, &object) else { return nil }
            return object
        }
        if let appearance = (inherited(widget, "DA") ?? formObject("DA")).flatMap(text) {
            let tokens = appearance.split(whereSeparator: \.isWhitespace).map(String.init)
            func values(before index: Int, _ count: Int) -> [CGFloat]? {
                guard index >= count else { return nil }
                let values = tokens[(index - count)..<index].compactMap { Double($0).map { CGFloat($0) } }
                return values.count == count ? rgb(values) : nil
            }
            for (index, token) in tokens.enumerated() {
                switch token {
                case "Tf" where index >= 2:
                    let resource = String(tokens[index - 2].dropFirst())
                    let fonts = form.flatMap { dictionary($0, "DR") }.flatMap { dictionary($0, "Font") }
                    let base = fonts.flatMap { dictionary($0, resource) }.flatMap { name($0, "BaseFont") }
                    style.fontName = systemFont(base ?? resource)
                    style.fontSize = max(0, Double(tokens[index - 1]).map { CGFloat($0) } ?? 0)
                case "g": style.textColor = values(before: index, 1) ?? style.textColor
                case "rg": style.textColor = values(before: index, 3) ?? style.textColor
                case "k": style.textColor = values(before: index, 4) ?? style.textColor
                default: break
                }
            }
        }
        let alignment = (inherited(widget, "Q") ?? formObject("Q")).flatMap(integer)
        style.alignment = alignment.flatMap(FormFieldStyle.Alignment.init) ?? .left
        if let look = dictionary(widget, "MK") {
            style.background = SourceAnnotations.numbers(look, "BG").flatMap { rgb($0.map { CGFloat($0) }) }
            style.borderColor = SourceAnnotations.numbers(look, "BC").flatMap { rgb($0.map { CGFloat($0) }) }
            style.rotation = Rotation(degrees: integer(look, "R")) ?? .none
            if let symbol = SourceAnnotations.text(look, "CA"), !symbol.isEmpty { style.symbol = symbol }
        }
        if let border = dictionary(widget, "BS") {
            var width: CGPDFReal = 1
            if CGPDFDictionaryGetNumber(border, "W", &width) { style.borderWidth = max(0, width) }
            style.border = switch name(border, "S") {
            case "D": .dashed
            case "U": .underline
            default: .solid
            }
        } else if let border = SourceAnnotations.numbers(widget, "Border"), border.count >= 3 {
            style.borderWidth = max(0, CGFloat(border[2]))
        }
        return style
    }

    private static func rgb(_ values: [CGFloat]) -> [CGFloat]? {
        let values = values.map { min(1, max(0, $0)) }
        switch values.count {
        case 1: return [values[0], values[0], values[0]]
        case 3: return values
        case 4: return values[0..<3].map { (1 - $0) * (1 - values[3]) }
        default: return nil
        }
    }

    /// Eine Schrift, die es auf jedem Mac gibt und die der angegebenen nahekommt.
    private static func systemFont(_ name: String) -> String {
        let name = name.lowercased()
        let bold = name.contains("bold") || ["hebo", "cobo", "tibo"].contains(name)
        let italic = name.contains("italic") || name.contains("oblique")
        if name.hasPrefix("co") || name.contains("courier") {
            return "Courier" + (bold ? "-Bold" : "") + (italic ? (bold ? "Oblique" : "-Oblique") : "")
        }
        if name.contains("times") || name.hasPrefix("ti") {
            return bold ? (italic ? "Times-BoldItalic" : "Times-Bold") : (italic ? "Times-Italic" : "Times-Roman")
        }
        return "Helvetica" + (bold ? "-Bold" : "") + (italic ? (bold ? "Oblique" : "-Oblique") : "")
    }

    // MARK: Lesen und Erben

    /// Ein Eintrag des Widgets oder des nächsten übergeordneten Felds, das ihn hat.
    private static func inherited(_ widget: CGPDFDictionaryRef, _ key: String) -> CGPDFObjectRef? {
        for node in chain(widget) {
            var object: CGPDFObjectRef?
            if CGPDFDictionaryGetObject(node, key, &object), let object { return object }
        }
        return nil
    }

    private static func inheritedName(_ widget: CGPDFDictionaryRef, _ key: String) -> String? {
        chain(widget).lazy.compactMap { name($0, key) }.first
    }

    private static func inheritedInteger(_ widget: CGPDFDictionaryRef, _ key: String) -> Int? {
        inherited(widget, key).flatMap(integer)
    }

    /// Das Widget und seine übergeordneten Felder, von innen nach außen.
    private static func chain(_ widget: CGPDFDictionaryRef) -> [CGPDFDictionaryRef] {
        var result = [widget]
        while result.count < 32, let parent = dictionary(result[result.count - 1], "Parent") { result.append(parent) }
        return result
    }

    private static func fullName(_ widget: CGPDFDictionaryRef) -> String {
        chain(widget).reversed().compactMap { SourceAnnotations.text($0, "T") }.joined(separator: ".")
    }

    private static func dictionary(_ parent: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(parent, key, &value) ? value : nil
    }

    private static func array(_ parent: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(parent, key, &value) ? value : nil
    }

    private static func array(_ object: CGPDFObjectRef) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        return CGPDFObjectGetValue(object, .array, &value) ? value : nil
    }

    private static func integer(_ parent: CGPDFDictionaryRef, _ key: String) -> Int {
        var value: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(parent, key, &value) ? value : 0
    }

    private static func integer(_ object: CGPDFObjectRef) -> Int? {
        var value: CGPDFInteger = 0
        return CGPDFObjectGetValue(object, .integer, &value) ? value : nil
    }

    private static func name(_ parent: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(parent, key, &value), let value else { return nil }
        return string(value)
    }

    /// Text aus einem String, einem Stream (lange Werte) oder einem Namen.
    private static func text(_ object: CGPDFObjectRef) -> String? {
        var value: CGPDFStringRef?
        if CGPDFObjectGetValue(object, .string, &value), let value { return string(value) }
        var stream: CGPDFStreamRef?
        if CGPDFObjectGetValue(object, .stream, &stream), let stream {
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
            if data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
            return String(data: data, encoding: .isoLatin1)
        }
        var name: UnsafePointer<CChar>?
        if CGPDFObjectGetValue(object, .name, &name), let name { return string(name) }
        return nil
    }

    private static func string(_ value: CGPDFStringRef) -> String {
        // Zeilenumbrüche einheitlich: PDF-Programme schreiben \r oder \r\n.
        ((CGPDFStringCopyTextString(value) as String?) ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func string(_ name: UnsafePointer<CChar>) -> String {
        string(Array(UnsafeBufferPointer(start: name, count: strlen(name))).map { UInt8(bitPattern: $0) })
    }

    /// Namen sind Bytes ohne festgelegte Kodierung; ältere Programme schreiben Umlaute als Latin-1.
    private static func string(_ bytes: [UInt8]) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [String: FormInfo] = [:]
        func result(_ key: String) -> FormInfo? { lock.withLock { results[key] } }
        func store(_ result: FormInfo, for key: String) { lock.withLock { results[key] = result } }
    }

    private static let cache = Cache()
}
