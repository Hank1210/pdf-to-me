import CoreGraphics
import DocKit
import Foundation
import PDFKit
import Vision

/// Findet Suchtreffer auf gescannten Seiten im Bild selbst.
///
/// Die Textebene eines Scans liegt oft neben den Wörtern im Bild; bei gestrecktem Text rechnet PDFKit sogar mit der falschen
/// Breite (gemessen: gut drei Buchstaben daneben). Nach ihr zu schwärzen ließe einen Teil des Wortes stehen.
public enum ScanLocator {
    public struct Job: Sendable {
        let page: PageRef.ID
        let key: String
        let index: Int
        let data: Data
        let password: String?
        /// Treffer in der Textebene.
        let expected: Int
    }

    /// Die Rechtecke der Treffer je Seite, in Seitenkoordinaten. Läuft im Hintergrund.
    static func locate(_ query: String, on jobs: [Job], progress: @Sendable (Int, Int) async -> Void) async throws
        -> [PageRef.ID: [CGRect]] {
        var result: [PageRef.ID: [CGRect]] = [:]
        var documents: [String: PDFDocument] = [:]
        for (number, job) in jobs.enumerated() {
            try Task.checkCancellation()
            if documents[job.key] == nil {
                documents[job.key] = TextRecognitionRun.freshDocument(job.data, password: job.password)
            }
            // Eine Seite, die sich nicht lesen lässt, bekommt keine Fundstellen; das Ergebnis nennt sie.
            if let page = documents[job.key]?.page(at: job.index), let image = TextRecognitionRun.render(page) {
                let boxes = try await runWithTimeout(seconds: TextRecognizer.pageTimeout,
                                                     timeoutError: TextRecognizerError.timedOut) {
                    try Self.boxes(of: query, in: image)
                }
                let bounds = page.bounds(for: .cropBox)
                let size = page.rotation % 180 != 0 ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
                let toPage = CGAffineTransform(scaleX: size.width, y: size.height)
                    .concatenating(page.transform(for: .cropBox).inverted())
                result[job.page] = boxes.map { $0.applying(toPage).standardized }
            }
            await progress(number + 1, jobs.count)
        }
        return result
    }

    /// Kästen der Treffer (0…1, Ursprung unten links) mit etwas Rand. Vision kennt nur die Lage ganzer Wörter; ein Treffer im
    /// Wort überdeckt es ganz.
    private static func boxes(of query: String, in image: CGImage) throws -> [CGRect] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = TextRecognizer.languages
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var result: [CGRect] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            var start = text.startIndex
            while let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                         range: start..<text.endIndex) {
                let box = (try? candidate.boundingBox(for: range))?.boundingBox ?? observation.boundingBox
                // Rand in Bildpunkten gleich groß, nicht in Anteilen von Breite und Höhe.
                let margin = box.height * CGFloat(image.height) * 0.25
                result.append(box.insetBy(dx: -margin / CGFloat(image.width), dy: -box.height * 0.1))
                start = range.upperBound
            }
        }
        return result
    }
}
