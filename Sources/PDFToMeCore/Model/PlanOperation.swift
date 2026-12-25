import Foundation

/// Eine umkehrbare Änderung an einem `DocumentPlan`.
///
/// Jede Operation enthält genug Daten, um sie rückgängig zu machen, ohne den Ausgangszustand neu zu berechnen.
/// Operationen entstehen nur über die Methoden von `DocumentPlan` (`insert`, `remove`, `move`, `rotate`,
/// `recognizeText`, `addAnnotation` …), damit
/// ihre Daten zum Plan passen. Sie liegen in den Undo- und Redo-Stapeln und werden mit der Sitzung gesichert.
public indirect enum PlanOperation: Codable, Hashable, Sendable {
    /// Seiten an `position` einfügen; `addedSources` sind dabei neu hinzugekommene Quellen (Zusammenführen).
    case insert(pages: [PageRef], position: Int, addedSources: [SourceFile])
    /// Seiten entfernen. `positions` sind ihre Positionen vorher, aufsteigend und parallel zu `pages`.
    case remove(pages: [PageRef], positions: [Int])
    /// Seiten verschieben. `from` sind ihre Positionen vorher (aufsteigend, parallel zu `ids`), `to` die
    /// Einfügestelle in der Liste vorher (0…Anzahl, „vor der Seite an `to`“).
    case move(ids: [PageRef.ID], from: [Int], to: Int)
    /// Seiten im Uhrzeigersinn drehen.
    case rotate(ids: [PageRef.ID], by: Rotation)
    /// Seiten eine Textebene aus der Texterkennung geben. Enthält nur Seiten, die vorher keine bekommen sollten.
    case recognizeText(ids: [PageRef.ID])
    /// Die Vormerkung für die Texterkennung zurücknehmen, z. B. beim Abbrechen. Gegenstück zu `recognizeText`.
    case stopRecognizingText(ids: [PageRef.ID])
    /// Eine eigene Anmerkung oben auf eine Seite legen.
    case addAnnotation(page: PageRef.ID, annotation: PageAnnotation)
    /// Eine eigene Anmerkung entfernen; `index` ist ihre Stelle in `PageRef.annotations` vorher.
    case removeAnnotation(page: PageRef.ID, annotation: PageAnnotation, index: Int)
    /// Eine eigene Anmerkung ändern (verschieben, Text, Farbe). `old` und `new` haben dieselbe Kennung.
    case changeAnnotation(page: PageRef.ID, old: PageAnnotation, new: PageAnnotation)
    /// Mehrere Operationen als ein Schritt, z. B. eine Markierung über mehrere Seiten.
    case group([PlanOperation])
    /// Anmerkungen der Quellseite löschen (Positionen in `/Annots`, aufsteigend, noch nicht gelöscht).
    case removeSourceAnnotations(page: PageRef.ID, indices: [Int])
    /// Ein Formularfeld einer Quelle ausfüllen. `nil` heißt: der Wert aus der Datei.
    case setFormValue(source: SourceFile.ID, field: String, old: FormValue?, new: FormValue?)

    /// Eine Unterschrift oben auf eine Seite setzen.
    case placeSignature(page: PageRef.ID, signature: PlacedSignature)
    /// Eine Unterschrift entfernen; `index` ist ihre Stelle in `PageRef.signatures` vorher.
    case removeSignature(page: PageRef.ID, signature: PlacedSignature, index: Int)
    /// Eine Schwärzung auf einer Seite markieren.
    case addRedaction(page: PageRef.ID, redaction: Redaction)
    /// Eine Schwärzung wieder entfernen; `index` ist ihre Stelle in `PageRef.redactions` vorher.
    case removeRedaction(page: PageRef.ID, redaction: Redaction, index: Int)

    // MARK: Anwenden und Umkehren

    // Beide Funktionen prüfen, ob die Operation zum Zustand passt, und werfen sonst. Sie arbeiten auf Kopien,
    // die erst nach erfolgreicher Prüfung übernommen werden (siehe `DocumentPlan.perform`).

    func apply(sources: inout [SourceFile], pages: inout [PageRef]) throws {
        try checkShape()
        switch self {
        case let .insert(newPages, position, addedSources):
            guard (0...pages.count).contains(position) else {
                throw DocumentPlanError.positionOutOfRange(position: position, count: pages.count)
            }
            sources.append(contentsOf: addedSources)
            pages.insert(contentsOf: newPages, at: position)

        case let .remove(removed, positions):
            try Self.check(removed.map(\.id), at: positions, in: pages)
            for position in positions.reversed() {
                pages.remove(at: position)
            }

        case let .move(ids, from, to):
            guard (0...pages.count).contains(to) else {
                throw DocumentPlanError.positionOutOfRange(position: to, count: pages.count)
            }
            try Self.check(ids, at: from, in: pages)
            let moved = from.map { pages[$0] }
            for position in from.reversed() {
                pages.remove(at: position)
            }
            let target = to - from.filter { $0 < to }.count
            pages.insert(contentsOf: moved, at: target)

        case let .rotate(ids, rotation):
            try Self.rotate(ids, by: rotation, in: &pages)

        case let .recognizeText(ids):
            try Self.setRecognizesText(ids, from: false, to: true, in: &pages)

        case let .stopRecognizingText(ids):
            try Self.setRecognizesText(ids, from: true, to: false, in: &pages)

        case let .addAnnotation(page, annotation):
            try Self.withPage(page, in: &pages) { $0.annotations.append(annotation) }

        case let .removeAnnotation(page, annotation, index):
            try Self.withPage(page, in: &pages) { ref in
                guard ref.annotations.indices.contains(index), ref.annotations[index] == annotation else {
                    throw DocumentPlanError.historyMismatch
                }
                ref.annotations.remove(at: index)
            }

        case let .changeAnnotation(page, old, new):
            try Self.replace(old, with: new, on: page, in: &pages)

        case let .group(operations):
            for operation in operations { try operation.apply(sources: &sources, pages: &pages) }

        case let .removeSourceAnnotations(page, indices):
            try Self.withPage(page, in: &pages) { ref in
                guard Set(ref.removedSourceAnnotations).isDisjoint(with: indices) else {
                    throw DocumentPlanError.historyMismatch
                }
                ref.removedSourceAnnotations = (ref.removedSourceAnnotations + indices).sorted()
            }

        case let .setFormValue(source, field, old, new):
            try Self.setFormValue(field, of: source, from: old, to: new, in: &sources)

        case let .placeSignature(page, signature):
            try Self.withPage(page, in: &pages) { $0.signatures.append(signature) }

        case let .removeSignature(page, signature, index):
            try Self.withPage(page, in: &pages) { ref in
                guard ref.signatures.indices.contains(index), ref.signatures[index] == signature else {
                    throw DocumentPlanError.historyMismatch
                }
                ref.signatures.remove(at: index)
            }

        case let .addRedaction(page, redaction):
            try Self.withPage(page, in: &pages) { $0.redactions.append(redaction) }

        case let .removeRedaction(page, redaction, index):
            try Self.withPage(page, in: &pages) { ref in
                guard ref.redactions.indices.contains(index), ref.redactions[index] == redaction else {
                    throw DocumentPlanError.historyMismatch
                }
                ref.redactions.remove(at: index)
            }
        }
    }

    func revert(sources: inout [SourceFile], pages: inout [PageRef]) throws {
        try checkShape()
        switch self {
        case let .insert(newPages, position, addedSources):
            let range = position..<(position + newPages.count)
            try Self.check(newPages.map(\.id), at: Array(range), in: pages)
            pages.removeSubrange(range)
            // Hinzugefügte Quellen stehen am Ende der Liste.
            let addedIDs = addedSources.map(\.id)
            guard sources.suffix(addedIDs.count).map(\.id) == addedIDs else {
                throw DocumentPlanError.historyMismatch
            }
            sources.removeLast(addedIDs.count)

        case let .remove(removed, positions):
            for (page, position) in zip(removed, positions) {
                guard position <= pages.count else { throw DocumentPlanError.historyMismatch }
                pages.insert(page, at: position)
            }

        case let .move(ids, from, to):
            let target = to - from.filter { $0 < to }.count
            let range = target..<(target + ids.count)
            try Self.check(ids, at: Array(range), in: pages)
            let moved = Array(pages[range])
            pages.removeSubrange(range)
            for (page, position) in zip(moved, from) {
                guard position <= pages.count else { throw DocumentPlanError.historyMismatch }
                pages.insert(page, at: position)
            }

        case let .rotate(ids, rotation):
            try Self.rotate(ids, by: rotation.inverse, in: &pages)

        case let .recognizeText(ids):
            try Self.setRecognizesText(ids, from: true, to: false, in: &pages)

        case let .stopRecognizingText(ids):
            try Self.setRecognizesText(ids, from: false, to: true, in: &pages)

        case let .addAnnotation(page, annotation):
            try Self.withPage(page, in: &pages) { ref in
                guard ref.annotations.last == annotation else { throw DocumentPlanError.historyMismatch }
                ref.annotations.removeLast()
            }

        case let .removeAnnotation(page, annotation, index):
            try Self.withPage(page, in: &pages) { ref in
                guard index <= ref.annotations.count else { throw DocumentPlanError.historyMismatch }
                ref.annotations.insert(annotation, at: index)
            }

        case let .changeAnnotation(page, old, new):
            try Self.replace(new, with: old, on: page, in: &pages)

        case let .group(operations):
            for operation in operations.reversed() { try operation.revert(sources: &sources, pages: &pages) }

        case let .removeSourceAnnotations(page, indices):
            try Self.withPage(page, in: &pages) { ref in
                guard Set(indices).isSubset(of: ref.removedSourceAnnotations) else {
                    throw DocumentPlanError.historyMismatch
                }
                ref.removedSourceAnnotations.removeAll(where: indices.contains)
            }

        case let .setFormValue(source, field, old, new):
            try Self.setFormValue(field, of: source, from: new, to: old, in: &sources)

        case let .placeSignature(page, signature):
            try Self.withPage(page, in: &pages) { ref in
                guard ref.signatures.last == signature else { throw DocumentPlanError.historyMismatch }
                ref.signatures.removeLast()
            }

        case let .removeSignature(page, signature, index):
            try Self.withPage(page, in: &pages) { ref in
                guard (0...ref.signatures.count).contains(index) else { throw DocumentPlanError.historyMismatch }
                ref.signatures.insert(signature, at: index)
            }

        case let .addRedaction(page, redaction):
            try Self.withPage(page, in: &pages) { ref in
                guard ref.redactions.last == redaction else { throw DocumentPlanError.historyMismatch }
                ref.redactions.removeLast()
            }

        case let .removeRedaction(page, redaction, index):
            try Self.withPage(page, in: &pages) { ref in
                guard (0...ref.redactions.count).contains(index) else { throw DocumentPlanError.historyMismatch }
                ref.redactions.insert(redaction, at: index)
            }
        }
    }

    /// Dieselbe Operation, in der eine darin gespeicherte Quelle geändert ist (Passwort, Bookmark).
    func updatingSource(_ id: SourceFile.ID, _ change: (inout SourceFile) -> Void) -> PlanOperation {
        if case let .group(operations) = self {
            return .group(operations.map { $0.updatingSource(id, change) })
        }
        guard case let .insert(pages, position, addedSources) = self else { return self }
        let updated = addedSources.map { source -> SourceFile in
            var source = source
            if source.id == id { change(&source) }
            return source
        }
        return .insert(pages: pages, position: position, addedSources: updated)
    }

    /// Dieselbe Operation ohne Unterschriften, deren Bild fehlt; `nil`, wenn nichts übrig bleibt.
    func withoutLostSignatures() -> PlanOperation? {
        switch self {
        case let .placeSignature(_, signature), let .removeSignature(_, signature, _):
            return signature.artwork == nil ? nil : self
        case let .insert(pages, position, addedSources):
            return .insert(pages: pages.map { $0.withoutLostSignatures() }, position: position,
                           addedSources: addedSources)
        case let .remove(pages, positions):
            return .remove(pages: pages.map { $0.withoutLostSignatures() }, positions: positions)
        case let .group(operations):
            let kept = operations.compactMap { $0.withoutLostSignatures() }
            return kept.isEmpty ? nil : .group(kept)
        default:
            return self
        }
    }

    // MARK: Hilfen

    /// Prüft die innere Form, bevor etwas angewendet wird: gleich viele Kennungen wie Positionen, Positionen
    /// streng aufsteigend. Gesicherte Operationen stammen aus einer Datei und könnten beschädigt sein.
    private func checkShape() throws {
        let (count, positions): (Int, [Int])
        switch self {
        case .insert, .rotate, .recognizeText, .stopRecognizingText, .addAnnotation, .removeAnnotation, .group,
             .setFormValue, .placeSignature, .removeSignature, .addRedaction, .removeRedaction:
            return   // eine Gruppe prüft jede ihrer Operationen beim Anwenden
        case let .changeAnnotation(_, old, new):
            guard old.id == new.id else { throw DocumentPlanError.historyMismatch }
            return
        case let .removeSourceAnnotations(_, indices):
            guard !indices.isEmpty, PageRef.isAscending(indices) else { throw DocumentPlanError.historyMismatch }
            return
        case let .remove(pages, from):
            (count, positions) = (pages.count, from)
        case let .move(ids, from, _):
            (count, positions) = (ids.count, from)
        }
        guard count == positions.count, zip(positions, positions.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw DocumentPlanError.historyMismatch
        }
    }

    /// Prüft, ob an den Positionen genau diese Seiten stehen.
    private static func check(_ ids: [PageRef.ID], at positions: [Int], in pages: [PageRef]) throws {
        guard ids.count == positions.count,
              zip(ids, positions).allSatisfy({ pages.indices.contains($1) && pages[$1].id == $0 })
        else { throw DocumentPlanError.historyMismatch }
    }

    private static func rotate(_ ids: [PageRef.ID], by rotation: Rotation, in pages: inout [PageRef]) throws {
        for id in ids {
            guard let position = pages.firstIndex(where: { $0.id == id }) else {
                throw DocumentPlanError.unknownPage(id)
            }
            pages[position].rotation = pages[position].rotation.rotated(by: rotation)
        }
    }

    /// Ändert den Wert nur, wenn er dem erwarteten Stand entspricht.
    private static func setFormValue(_ field: String, of source: SourceFile.ID, from old: FormValue?,
                                     to new: FormValue?, in sources: inout [SourceFile]) throws {
        guard let index = sources.firstIndex(where: { $0.id == source }) else {
            throw DocumentPlanError.unknownSourceID(source)
        }
        guard sources[index].formValues[field] == old else { throw DocumentPlanError.historyMismatch }
        sources[index].formValues[field] = new
    }

    private static func withPage(
        _ id: PageRef.ID, in pages: inout [PageRef], _ change: (inout PageRef) throws -> Void
    ) throws {
        guard let position = pages.firstIndex(where: { $0.id == id }) else { throw DocumentPlanError.unknownPage(id) }
        try change(&pages[position])
    }

    /// Ersetzt eine Anmerkung nur, wenn sie genau dem erwarteten Stand entspricht.
    private static func replace(
        _ expected: PageAnnotation, with new: PageAnnotation, on page: PageRef.ID, in pages: inout [PageRef]
    ) throws {
        try withPage(page, in: &pages) { ref in
            guard let index = ref.annotations.firstIndex(where: { $0.id == expected.id }),
                  ref.annotations[index] == expected
            else { throw DocumentPlanError.historyMismatch }
            ref.annotations[index] = new
        }
    }

    /// Ändert das Merkmal nur, wenn jede Seite den erwarteten Wert hat; sonst passt die Operation nicht zum Plan.
    private static func setRecognizesText(
        _ ids: [PageRef.ID], from old: Bool, to new: Bool, in pages: inout [PageRef]
    ) throws {
        for id in ids {
            guard let position = pages.firstIndex(where: { $0.id == id }) else {
                throw DocumentPlanError.unknownPage(id)
            }
            guard pages[position].recognizesText == old else { throw DocumentPlanError.historyMismatch }
            pages[position].recognizesText = new
        }
    }
}
