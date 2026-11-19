import XCTest
@testable import PDFToMeCore

/// Eigene Anmerkungen im Plan: anlegen, ändern, entfernen, rückgängig machen, prüfen und sichern.
final class AnnotationModelTests: XCTestCase {
    private var plan: DocumentPlan!

    override func setUpWithError() throws {
        let source = SourceFile(kind: .pdf, displayName: "A.pdf", bookmark: Data([1]),
                                sha256: String(repeating: "a", count: 64), pageCount: 3)
        plan = try DocumentPlan(source: source)
    }

    private var page: PageRef.ID { plan.pages[1].id }

    private func highlight() -> PageAnnotation {
        PageAnnotation(kind: .markup(.highlight, lines: [PageRect(x: 72, y: 700, width: 200, height: 14)]),
                       color: .yellow)
    }

    private func note(_ text: String = "Rückfrage an Herrn Muster") -> PageAnnotation {
        PageAnnotation(kind: .note(at: PagePoint(x: 500, y: 780), text: text), color: .yellow,
                       textRotation: .quarter)
    }

    /// Je eine Anmerkung jeder Art.
    private func everyKind() -> [PageAnnotation] {
        [
            highlight(),
            PageAnnotation(kind: .markup(.underline, lines: [PageRect(x: 72, y: 650, width: 120, height: 12)]),
                           color: .blue, lineWidth: 1),
            PageAnnotation(kind: .markup(.strikeOut, lines: [PageRect(x: 72, y: 600, width: 90, height: 12),
                                                             PageRect(x: 72, y: 585, width: 60, height: 12)]),
                           color: .red),
            note(),
            PageAnnotation(kind: .ink(strokes: [[PagePoint(x: 100, y: 100), PagePoint(x: 150, y: 140)],
                                                [PagePoint(x: 160, y: 100)]]), color: .black, lineWidth: 3),
            PageAnnotation(kind: .shape(.rectangle, rect: PageRect(x: 300, y: 300, width: 100, height: 50)),
                           color: .red),
            PageAnnotation(kind: .shape(.ellipse, rect: PageRect(x: 300, y: 200, width: 80, height: 80)),
                           color: .green),
            PageAnnotation(kind: .textBox(rect: PageRect(x: 72, y: 400, width: 200, height: 40), text: "Erledigt",
                                          fontSize: 14), color: .blue, textRotation: .half),
        ]
    }

    // MARK: Anlegen, ändern, entfernen

    func testAddUndoRedo() throws {
        let annotation = highlight()
        try plan.addAnnotation(annotation, to: page)
        XCTAssertEqual(plan.pages[1].annotations, [annotation])
        XCTAssertTrue(plan.pages[0].annotations.isEmpty)
        try plan.undo()
        XCTAssertTrue(plan.pages[1].annotations.isEmpty)
        try plan.redo()
        XCTAssertEqual(plan.pages[1].annotations, [annotation])
    }

    /// Mehrere Anmerkungen auf einmal sind ein einziger Undo-Schritt, auch nach dem Sichern.
    func testAddingSeveralIsOneStep() throws {
        let first = highlight(), second = highlight()
        try plan.addAnnotations([(first, plan.pages[0].id), (second, plan.pages[2].id)])
        XCTAssertEqual(plan.undoStack.count, 1)
        let decoded = try JSONDecoder().decode(DocumentPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded, plan)
        try plan.undo()
        XCTAssertTrue(plan.pages.allSatisfy { $0.annotations.isEmpty })
        try plan.redo()
        XCTAssertEqual(plan.pages[0].annotations, [first])
        XCTAssertEqual(plan.pages[2].annotations, [second])
        // Ist eine ungültig, entsteht nichts.
        let broken = PageAnnotation(kind: .ink(strokes: []), color: .black)
        XCTAssertThrowsError(try plan.addAnnotations([(highlight(), plan.pages[0].id), (broken, plan.pages[1].id)]))
        XCTAssertEqual(plan.undoStack.count, 1)
    }

    func testRemoveRestoresThePlaceOnUndo() throws {
        let kinds = everyKind()
        for annotation in kinds { try plan.addAnnotation(annotation, to: page) }
        try plan.removeAnnotation(kinds[3].id)
        XCTAssertEqual(plan.pages[1].annotations.map(\.id), kinds.map(\.id).filter { $0 != kinds[3].id })
        try plan.undo()
        XCTAssertEqual(plan.pages[1].annotations, kinds)
        XCTAssertThrowsError(try plan.removeAnnotation(UUID()))
    }

    func testChangeAndUndo() throws {
        let original = note()
        try plan.addAnnotation(original, to: page)
        var changed = original.moved(dx: -20, dy: 10)
        changed.kind = .note(at: PagePoint(x: 480, y: 790), text: "Erledigt am Montag")
        try plan.changeAnnotation(changed)
        XCTAssertEqual(plan.annotation(withID: original.id)?.page.annotations.first, changed)
        try plan.undo()
        XCTAssertEqual(plan.pages[1].annotations, [original])

        // Ohne Änderung kein Schritt.
        let steps = plan.undoStack.count
        try plan.changeAnnotation(original)
        XCTAssertEqual(plan.undoStack.count, steps)
    }

    func testMoved() {
        let moved = everyKind().map { $0.moved(dx: 10, dy: -5) }
        for (before, after) in zip(everyKind(), moved) {
            XCTAssertEqual(after.bounds.minX, before.bounds.minX + 10, accuracy: 0.001)
            XCTAssertEqual(after.bounds.minY, before.bounds.minY - 5, accuracy: 0.001)
            XCTAssertEqual(after.bounds.size, before.bounds.size)
        }
    }

    // MARK: Prüfung

    func testInvalidAnnotationsAreRejected() {
        let invalid: [PageAnnotation] = [
            PageAnnotation(kind: .markup(.highlight, lines: []), color: .yellow),
            PageAnnotation(kind: .markup(.highlight, lines: [PageRect(x: .nan, y: 0, width: 1, height: 1)]),
                           color: .yellow),
            PageAnnotation(kind: .ink(strokes: []), color: .black),
            PageAnnotation(kind: .ink(strokes: [[]]), color: .black),
            PageAnnotation(kind: .shape(.rectangle, rect: PageRect(x: 0, y: 0, width: 0, height: 10)), color: .red),
            PageAnnotation(kind: .textBox(rect: PageRect(x: 0, y: 0, width: 10, height: 10), text: "x", fontSize: 0),
                           color: .red),
            PageAnnotation(kind: .note(at: PagePoint(x: .infinity, y: 0), text: ""), color: .yellow),
            PageAnnotation(kind: .shape(.ellipse, rect: PageRect(x: 0, y: 0, width: 5, height: 5)), color: .red,
                           lineWidth: 0),
            PageAnnotation(kind: .shape(.ellipse, rect: PageRect(x: 0, y: 0, width: 5, height: 5)),
                           color: AnnotationColor(red: 2, green: 0, blue: 0)),
        ]
        for annotation in invalid {
            XCTAssertThrowsError(try plan.addAnnotation(annotation, to: page)) { error in
                XCTAssertEqual(error as? DocumentPlanError, .invalidAnnotation)
            }
        }
        XCTAssertTrue(plan.pages.allSatisfy { $0.annotations.isEmpty })
        XCTAssertFalse(plan.canUndo)
    }

    /// Eine Kennung darf im ganzen Plan nur einmal vorkommen.
    func testDuplicateAnnotationIsRejected() throws {
        let annotation = highlight()
        try plan.addAnnotation(annotation, to: page)
        XCTAssertThrowsError(try plan.addAnnotation(annotation, to: plan.pages[0].id)) { error in
            XCTAssertEqual(error as? DocumentPlanError, .duplicateAnnotation(annotation.id))
        }
        XCTAssertTrue(plan.pages[0].annotations.isEmpty)
    }

    // MARK: Mit Seiten

    func testRemovingAPageKeepsItsAnnotationsForUndo() throws {
        try plan.addAnnotation(highlight(), to: page)
        let annotations = plan.pages[1].annotations
        try plan.remove([page])
        try plan.undo()
        XCTAssertEqual(plan.pages[1].annotations, annotations)
    }

    func testExtractingKeepsAnnotations() throws {
        let kinds = everyKind()
        for annotation in kinds { try plan.addAnnotation(annotation, to: page) }
        let extracted = try plan.extracting([page])
        XCTAssertEqual(extracted.pages.first?.annotations, kinds)
    }

    // MARK: Sichern

    func testEveryKindSurvivesEncoding() throws {
        let kinds = everyKind()
        for annotation in kinds { try plan.addAnnotation(annotation, to: page) }
        try plan.removeAnnotation(kinds[0].id)
        let decoded = try JSONDecoder().decode(DocumentPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded, plan)
        var copy = decoded
        try copy.undo()
        XCTAssertEqual(copy.pages[1].annotations, kinds)
    }

    /// Sitzungen ohne Anmerkungen sehen aus wie in Version 1.1, damit sie dort weiter lesbar bleiben.
    func testPagesWithoutAnnotationsOmitTheField() throws {
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(plan), encoding: .utf8))
        XCTAssertFalse(json.contains("annotations"))
    }

    /// Eine Sitzungsdatei mit unsinnigen Werten wird abgelehnt statt halb übernommen.
    func testDamagedAnnotationInSessionIsRejected() throws {
        try plan.addAnnotation(note(), to: page)
        var json = try XCTUnwrap(String(data: JSONEncoder().encode(plan), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"lineWidth\":2", with: "\"lineWidth\":-1")
        XCTAssertThrowsError(try JSONDecoder().decode(DocumentPlan.self, from: Data(json.utf8)))
    }

    /// Notiztexte werden mit der Sitzung gesichert (Absturzsicherheit, Entscheidung M3 B), Datei bleibt privat.
    func testNoteTextIsSavedInThePrivateSession() throws {
        let corpus = try TestCorpus()
        defer { corpus.remove() }
        let store = SessionStore(directory: corpus.url("Sessions"))
        try plan.addAnnotation(note("Rückruf bis Freitag"), to: page)
        try store.save(plan)
        let loaded = try store.load(plan.id)
        XCTAssertEqual(loaded.pages[1].annotations, plan.pages[1].annotations)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url(for: plan.id).path)[.posixPermissions]
        XCTAssertEqual(mode as? Int, 0o600)
    }
}
