import CryptoKit
import Foundation
import PDFKit
import QPDFKit

/// Trägt die Formularwerte eines Plans in die Kopie einer Quelle im Arbeitsspeicher ein.
///
/// Vorschau und gespeicherte Datei benutzen dasselbe Verfahren: Der Writer kopiert die Seiten aus der ausgefüllten
/// Kopie, und die Vorschau zeigt dieselbe Kopie mit PDFKit. Die Quelldatei und ihre Bytes bleiben unverändert.
enum FormFilling {
    /// Setzt alle Werte einer Quelle, die im Composer schon den Index `index` hat.
    static func apply(_ source: SourceFile, content: LoadedSource.Content?, composer: OpaquePointer,
                      index: Int32) throws {
        guard !source.formValues.isEmpty else { return }
        guard let form = FormReader.info(source: source, content: content) else { throw FormError.unknownField }
        for (name, value) in source.formValues.sorted(by: { $0.key < $1.key }) {
            guard let field = form.field(named: name) else { throw FormError.unknownField }
            guard field.accepts(value) else { throw FormError.invalidValue }
            switch value {
            case let .text(text):
                try setText([text], asArray: false, field, value, composer, index)
            case let .choice(values):
                try setText(values, asArray: values.count > 1, field, value, composer, index)
            case let .state(state):
                for widget in field.widgets where widget.needsAppearance {
                    try setAppearance(field, widget, value, button: true, composer, index)
                }
                // Erst die ausgeschalteten: Der letzte Aufruf bestimmt den Wert des Felds.
                for isOn in [false, true] {
                    for widget in field.widgets where (state != nil && widget.onState == state) == isOn {
                        try call { qk_set_button(composer, index, Int32(widget.page), Int32(widget.index),
                                                 isOn ? 1 : 0, $0, $1) }
                    }
                }
            }
        }
    }

    private static func setText(_ values: [String], asArray: Bool, _ field: FormField, _ value: FormValue,
                                _ composer: OpaquePointer, _ index: Int32) throws {
        let strings = values.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let pointers = strings.map { $0.map { UnsafePointer($0) } }
        for widget in field.widgets {
            try call { qk_set_field_text(composer, index, Int32(widget.page), Int32(widget.index), pointers,
                                         Int32(pointers.count), asArray ? 1 : 0, $0, $1) }
            try setAppearance(field, widget, value, button: false, composer, index)
        }
    }

    private static func setAppearance(_ field: FormField, _ widget: FormField.Widget, _ value: FormValue, button: Bool,
                                      _ composer: OpaquePointer, _ index: Int32) throws {
        let data = try FormFieldPDF.appearance(of: field, widget: widget, value: value)
        try data.withUnsafeBytes { bytes in
            try call { qk_set_widget_appearance(composer, index, Int32(widget.page), Int32(widget.index),
                                                bytes.baseAddress, bytes.count, button ? 1 : 0, $0, $1) }
        }
    }

    // MARK: Vorschau

    /// Die Inhalte für die Vorschau: Quellen mit eingetragenen Werten zeigen ihre ausgefüllte Kopie. Die Bytes bleiben
    /// die der Quelle.
    static func filled(_ plan: DocumentPlan, contents: SourceContents) throws -> SourceContents {
        var result = contents
        for source in plan.sourcesInUse where !source.formValues.isEmpty {
            guard case let .pdf(_, data) = contents[source.id] else { continue }
            result[source.id] = .pdf(try document(source, content: contents[source.id], data: data), data: data)
        }
        return result
    }

    private static func document(_ source: SourceFile, content: LoadedSource.Content?, data: Data) throws -> PDFDocument {
        let key = try cacheKey(source)
        if let known = cache.document(key) { return known }
        guard let composer = qk_composer_new() else { throw FormError.fillingFailed(reason: "memory") }
        defer { qk_composer_free(composer) }
        var index: Int32 = -1
        try data.withUnsafeBytes { bytes in
            try call { qk_add_source(composer, bytes.baseAddress, bytes.count, source.password, nil, &index, $0, $1) }
        }
        try apply(source, content: content, composer: composer, index: index)
        var bytes: UnsafeMutableRawPointer?
        var length = 0
        try call { qk_copy_source(composer, index, &bytes, &length, $0, $1) }
        guard let bytes else { throw FormError.fillingFailed(reason: "memory") }
        guard let document = PDFDocument(data: Data(bytesNoCopy: bytes, count: length, deallocator: .free)),
              document.pageCount == source.pageCount
        else { throw FormError.fillingFailed(reason: "preview") }
        cache.store(document, for: key)
        return document
    }

    /// Prüfsumme über Datei und Werte; der Schlüssel selbst enthält keine Eingaben.
    private static func cacheKey(_ source: SourceFile) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let values = try encoder.encode(source.formValues)
        return source.sha256 + SHA256.hash(data: values).map { String(format: "%02x", $0) }.joined()
    }

    /// Hält ausgefüllte Kopien nur, solange eine Vorschau sie benutzt (`AssembledDocument`): Nach dem Schließen bleibt
    /// nichts im Speicher.
    private final class Cache: @unchecked Sendable {
        private struct Weak { weak var document: PDFDocument? }
        private let lock = NSLock()
        private var documents: [String: Weak] = [:]

        func document(_ key: String) -> PDFDocument? { lock.withLock { documents[key]?.document } }

        func store(_ document: PDFDocument, for key: String) {
            lock.withLock {
                documents = documents.filter { $0.value.document != nil }
                documents[key] = Weak(document: document)
            }
        }
    }

    private static let cache = Cache()

    private static func call(_ body: (UnsafeMutablePointer<CChar>, Int) -> QKStatus) throws {
        var buffer = [CChar](repeating: 0, count: 1024)
        let status = buffer.withUnsafeMutableBufferPointer { body($0.baseAddress!, $0.count) }
        guard status == QK_OK else { throw FormError.fillingFailed(reason: String(cString: buffer)) }
    }
}
