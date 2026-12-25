import CoreGraphics
import DocKit
import Foundation
import PDFKit
import QPDFKit

/// Prüft eine geschriebene Datei darauf, dass vom Geschwärzten nichts übrig ist. Liest sie dafür selbst neu ein.
///
/// Je geschwärzter Seite: Flächen sind schwarz, darunter steht kein Text, die Seite hat keinen Text außer dem auf dem
/// geschwärzten Bild erkannten und besteht nur aus Bild, Unterschriften und Anmerkungen. In der ganzen Datei: kein Strom mit
/// dem alten Seiteninhalt, keine Angaben wie Titel oder Autor.
enum RedactionCheck {
    /// Hellster erlaubter Wert in einer Fläche (0…255); Spielraum für JPEG.
    static let blackLimit: UInt8 = 64

    /// `plan` ist der angewendete Plan (`Redacting.applied`). `textLayers` ist `nil`, wenn ohne Textebenen geschrieben wurde.
    static func failures(of url: URL, plan: DocumentPlan, contents: SourceContents, password: String?,
                         textLayers: TextRecognitionCache?) -> [VerificationFailure] {
        guard plan.hasRedactions else { return [] }
        guard let written = PDFDocument(url: url) else { return [.cannotOpen] }
        if written.isLocked {
            guard let password, written.unlock(withPassword: password) else { return [.wrongPassword] }
        }
        guard written.pageCount == plan.pages.count else {
            return [.pageCount(expected: plan.pages.count, actual: written.pageCount)]
        }
        var failures: [VerificationFailure] = []
        for (index, ref) in plan.pages.enumerated() where !ref.redactions.isEmpty {
            guard let page = written.page(at: index), let content = page.pageRef else { return [.cannotOpen] }
            if !hasOnlyImage(content, signatures: ref.keptSignatures.count) {
                failures.append(.redactedPageNotCleared(page: index + 1))
            }
            if !ref.redactedAreas.allSatisfy({ isBlack($0, on: content) }) {
                failures.append(.redactionNotBlack(page: index + 1))
            }
            // Anmerkungen haben eigenen Text; hier zählt nur der Seiteninhalt. `written` gehört nur dieser Prüfung.
            page.annotations.forEach(page.removeAnnotation)
            let recognized = plan.source(of: ref).flatMap { textLayers?[TextRecognitionCache.Key(source: $0, page: ref)] }
            if hasText(under: ref.redactedAreas, on: page)
                || !isContained(page.string ?? "", in: (recognized?.lines ?? []).map(\.text).joined()) {
                failures.append(.redactedTextPresent(page: index + 1))
            }
        }
        let attributes = written.documentAttributes ?? [:]
        let personal: [PDFDocumentAttribute] = [.titleAttribute, .authorAttribute, .subjectAttribute, .keywordsAttribute]
        if personal.contains(where: { attributes[$0] != nil }) { failures.append(.metadataPresent) }
        switch clearedContent(in: url, plan: plan, contents: contents, password: password) {
        case 0?: break
        case let count?: failures.append(.redactedContentPresent(count: count))
        case nil: failures.append(.notReadableByQPDF)
        }
        return failures
    }

    // MARK: Einzelne Prüfungen

    private static let allowedKeys: Set<String> = ["Type", "Parent", "MediaBox", "CropBox", "Rotate", "UserUnit", "Annots",
                                                   "Contents", "Resources"]

    /// Die Seite besteht nur aus dem Bild und den darübergelegten Unterschriften.
    static func hasOnlyImage(_ page: CGPDFPage, signatures: Int) -> Bool {
        guard let dictionary = page.dictionary, keys(of: dictionary).isSubset(of: allowedKeys) else { return false }
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
              keys(of: resources) == ["XObject"],
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects
        else { return false }
        return (1...(1 + signatures)).contains(keys(of: objects).count)
    }

    private static func keys(of dictionary: CGPDFDictionaryRef) -> Set<String> {
        var result = Set<String>()
        CGPDFDictionaryApplyBlock(dictionary, { key, _, _ in
            result.insert(String(cString: key))
            return true
        }, nil)
        return result
    }

    /// Zeichnet den Seiteninhalt an der Stelle der Fläche und prüft jeden Bildpunkt. Der äußerste Rand zählt nicht: Dort
    /// mischen Verkleinern und JPEG die Nachbarn ein.
    static func isBlack(_ area: CGRect, on page: CGPDFPage) -> Bool {
        let visible = area.intersection(page.getBoxRect(.cropBox))
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return true }   // nicht auf der Seite
        let inner = visible.insetBy(dx: min(1, visible.width / 4), dy: min(1, visible.height / 4))
        let scale = min(3, 2000 / max(inner.width, inner.height))
        let width = max(1, Int(inner.width * scale)), height = max(1, Int(inner.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return false }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / inner.width, y: CGFloat(height) / inner.height)
        context.translateBy(x: -inner.minX, y: -inner.minY)
        context.drawPDFPage(page)
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        for pixel in 0..<(width * height) where (0..<3).contains(where: { bytes[pixel * 4 + $0] > blackLimit }) {
            return false
        }
        return true
    }

    /// Ob ein Zeichen mit seiner Mitte in einer Fläche liegt.
    static func hasText(under areas: [CGRect], on page: PDFPage) -> Bool {
        let text = (page.string ?? "") as NSString
        for index in 0..<min(page.numberOfCharacters, text.length) {
            guard let scalar = Unicode.Scalar(text.character(at: index)),
                  !CharacterSet.whitespacesAndNewlines.contains(scalar) else { continue }
            let bounds = page.characterBounds(at: index)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            if areas.contains(where: { $0.contains(center) }) { return true }
        }
        return false
    }

    /// Ob jedes Zeichen von `text` mindestens so oft in `known` vorkommt. Die Reihenfolge kann PDFKit anders lesen.
    static func isContained(_ text: String, in known: String) -> Bool {
        var counts: [Unicode.Scalar: Int] = [:]
        for scalar in scalars(known) { counts[scalar, default: 0] += 1 }
        for scalar in scalars(text) {
            guard let left = counts[scalar], left > 0 else { return false }
            counts[scalar] = left - 1
        }
        return true
    }

    private static func scalars(_ text: String) -> [Unicode.Scalar] {
        text.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0)
        }
    }

    /// Wie viele Ströme der Datei noch Inhalt geschwärzter Seiten enthalten; `nil`, wenn sich das nicht prüfen lässt.
    private static func clearedContent(in url: URL, plan: DocumentPlan, contents: SourceContents,
                                       password: String?) -> Int? {
        guard let composer = qk_composer_new() else { return nil }
        defer { qk_composer_free(composer) }
        var error = [CChar](repeating: 0, count: 1024)
        var indices: [SourceFile.ID: Int32] = [:]
        for source in plan.sourcesInUse {
            let data: Data
            switch contents[source.id] {
            case let .pdf(_, bytes)?: data = bytes
            case let .image(image, orientation)?:
                guard let page = try? ImagePage.pdfData(image, orientation: orientation) else { return nil }
                data = page
            case nil: return nil
            }
            var index: Int32 = -1
            let status = data.withUnsafeBytes { bytes in
                qk_add_source(composer, bytes.baseAddress, bytes.count, source.kind == .pdf ? source.password : nil, "",
                              &index, &error, error.count)
            }
            guard status == QK_OK else { return nil }
            indices[source.id] = index
        }
        for page in plan.pages {
            guard let index = indices[page.source] else { return nil }
            qk_add_page(composer, index, Int32(page.index), 0)
            if !page.redactions.isEmpty { qk_clear_last_page(composer) }
        }
        var found: Int32 = 0
        guard qk_find_cleared_content(composer, url.path, password, &found, &error, error.count) == QK_OK else { return nil }
        return Int(found)
    }
}
