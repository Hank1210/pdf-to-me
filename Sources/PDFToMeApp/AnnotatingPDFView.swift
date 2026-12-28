import AppKit
import PDFKit
import PDFToMeCore

/// Empfänger der Eingaben aus `AnnotatingPDFView`; das Fenster legt daraus Anmerkungen im Plan an.
@MainActor
protocol AnnotationInput: AnyObject {
    /// Das aktive Werkzeug, `nil` außerhalb des Anmerkungsmodus.
    var activeTool: AnnotationTool? { get }
    var activeColor: AnnotationColor { get }
    /// Eine fertige Anmerkung für eine Seite der Vorschau. Notizen und Textboxen fragen vorher nach dem Text.
    func add(_ annotation: PageAnnotation, on page: PDFPage)
    /// Eine Textauswahl soll markiert, unterstrichen oder durchgestrichen werden.
    func mark(_ selection: PDFSelection, style: PageAnnotation.MarkupStyle)
    /// Eine Textauswahl oder ein aufgezogenes Rechteck soll geschwärzt werden.
    func redact(_ selection: PDFSelection)
    func redact(_ rect: CGRect, on page: PDFPage)
    /// Menü einer Schwärzung.
    func menu(for redaction: Redaction) -> NSMenu?
    /// Ob eine Anmerkung ausgewählt ist, eigene oder aus der Datei.
    var hasAnnotationSelection: Bool { get }
    /// Wählt eine eigene Anmerkung aus, `nil` hebt die Auswahl auf.
    func selectAnnotation(_ id: PageAnnotation.ID?)
    /// Wählt die oberste löschbare Anmerkung aus der Datei an einem Punkt der Seite aus. `false`, wenn dort keine ist.
    func selectSourceAnnotation(at point: CGPoint, on page: PDFPage) -> Bool
    /// Der lesbare Text eines Kommentars oder einer Notiz an einem Punkt der Seite, `nil`, wenn dort keiner ist.
    func comment(at point: CGPoint, on page: PDFPage) -> AnnotationComment?
    /// Die ausgewählte Anmerkung aus der Datei als eigene, zum Verschieben; `nil`, wenn sie sich nicht bearbeiten lässt.
    func editableSelectedSourceAnnotation() -> (annotation: PageAnnotation, shown: PDFAnnotation)?
    /// Die ausgewählte Anmerkung wurde verschoben; `annotation` ist ihre neue Fassung.
    func moveSelectedAnnotation(to annotation: PageAnnotation)
    /// Doppelklick oder „Bearbeiten“: den Text oder Kommentar einer Anmerkung bearbeiten.
    func editText(of selection: AnnotationSelection)
    /// Doppelklick: den Text oder Kommentar der ausgewählten Anmerkung bearbeiten.
    func editTextOfSelectedAnnotation()
    func deleteSelectedAnnotation()
}

/// Empfänger der Klicks auf Formularfelder; `FormFiller` trägt daraus Werte in den Plan ein.
@MainActor
protocol FormInput: AnyObject {
    /// Das ausfüllbare Feld an einem Punkt der Seite.
    func field(at point: CGPoint, on page: PDFPage) -> FormFieldRef?
    /// Klick auf ein Feld: Eingabe beginnen, Kästchen umschalten oder Auswahl zeigen.
    func click(_ ref: FormFieldRef)
    /// Tabulator ohne laufende Eingabe. `false`, wenn das Dokument keine Textfelder hat.
    func beginWithTab(backwards: Bool) -> Bool
    /// Übernimmt eine laufende Eingabe.
    func finishEditing()
}

/// Empfänger der Klicks rund um Unterschriften.
@MainActor
protocol SignatureInput: AnyObject {
    /// Eine Unterschrift wird gerade platziert; Klicks auf die Seite setzen sie an eine andere Stelle.
    var isPlacingSignature: Bool { get }
    func movePlacedSignature(to point: CGPoint)
    /// Menü einer gesetzten Unterschrift. `nil`, wenn sie sich gerade nicht entfernen lässt.
    func menu(for signature: PlacedSignature) -> NSMenu?
}

/// `PDFView` mit Zeichenwerkzeugen. Ohne Anmerkungsmodus verhält sie sich wie eine normale `PDFView`.
///
/// Gezeichnet wird in Seitenkoordinaten (`convert(_:to:)`); so stimmt das Ergebnis bei jeder Drehung und jedem
/// Zoom. Während des Ziehens zeigt eine vorläufige `PreviewAnnotation` das Ergebnis; erst beim Loslassen entsteht
/// die Anmerkung im Plan (ein Undo-Schritt).
final class AnnotatingPDFView: PDFView {
    weak var input: AnnotationInput?
    weak var form: FormInput?
    weak var signing: SignatureInput?

    /// Liegt über der Seite (schwebende Leiste); dort gilt der normale Zeiger.
    weak var coveringView: NSView?
    /// Platz zum Weiterscrollen, damit eine schwebende Leiste das Ende der letzten Seite nicht verdeckt.
    var bottomSpace: CGFloat = 0 {
        didSet {
            guard bottomSpace != oldValue, let scrollView = documentView?.enclosingScrollView else { return }
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets.bottom = bottomSpace
            scrollView.scrollerInsets.bottom = -bottomSpace
            // Fällt der Platz weg, nicht unter dem Ende stehen bleiben.
            let clip = scrollView.contentView
            clip.scroll(to: clip.constrainBoundsRect(clip.bounds).origin)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    /// Standardgröße einer Textbox, wenn nur geklickt statt gezogen wurde, in Punkt der Anzeige.
    private static let defaultTextBox = CGSize(width: 200, height: 40)

    private var draftPage: PDFPage?
    private var draftPoints: [CGPoint] = []
    private var draftStartInView: CGPoint = .zero
    private var draftAnnotation: PreviewAnnotation?

    /// Verschieben einer ausgewählten Anmerkung: das Original (bei einer aus der Datei ihre bearbeitbare Fassung), was
    /// die Vorschau dafür anzeigt, und der Startpunkt.
    private var moving: (annotation: PageAnnotation, shown: PDFAnnotation, page: PDFPage, start: CGPoint)?
    /// Auf eine Anmerkung geklickt: Der Kommentar erscheint erst beim Loslassen, wenn nicht gezogen wurde.
    private var pendingComment: CGPoint?

    private var commentPopover: NSPopover?
    /// Der Klick galt einem Formularfeld; PDFKit bekommt auch Ziehen und Loslassen nicht zu sehen.
    private var ignoresMouse = false
    /// Mit dem Werkzeug „Schwärzen“ wird gerade Text ausgewählt.
    private var selectsForRedaction = false

    // MARK: Maus

    override func mouseDown(with event: NSEvent) {
        ignoresMouse = false
        selectsForRedaction = false
        let location = convert(event.locationInWindow, from: nil)
        if signing?.isPlacingSignature == true {
            ignoresMouse = true
            signing?.movePlacedSignature(to: location)
            return
        }
        // Vor dem Übernehmen bestimmen: Danach ist die Vorschau neu.
        let clickedField = field(at: location)
        form?.finishEditing()
        // Unter einer Schwärzung ist nichts mehr anzuklicken, nur sie selbst.
        if [nil, .select, .redact].contains(input?.activeTool), showRedactionMenu(at: location) { return }
        guard let tool = input?.activeTool else {
            // Lesen: Ein Klick auf einen Kommentar zeigt seinen Text.
            if showComment(at: location) { return }
            if let clickedField {
                ignoresMouse = true
                form?.click(clickedField)
                return
            }
            if showSignatureMenu(at: location) { return }
            passMouseDown(event)
            return
        }
        if let style = tool.markupStyle {
            // Normale Textauswahl; je nach macOS-Version endet sie schon in `super.mouseDown`.
            passMouseDown(event)
            if NSEvent.pressedMouseButtons & 1 == 0 { finishMarkup(style) }
            return
        }
        if tool == .select {
            selectOrBeginMove(with: event)
            return
        }
        // Schwärzen: über Text wie Markieren, sonst (oder mit ⌥) ein Rechteck. Links nie an PDFKit geben, es würde ihnen folgen.
        if tool == .redact, !event.modifierFlags.contains(.option) {
            let area = areaOfInterest(for: location)
            if area.contains(.textArea), !area.contains(.linkArea) {
                selectsForRedaction = true
                passMouseDown(event)
                if NSEvent.pressedMouseButtons & 1 == 0 { finishRedactionSelection() }
                return
            }
        }
        guard tool.draws || tool == .redact else {
            passMouseDown(event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return }
        draftPage = page
        draftStartInView = point
        draftPoints = [convert(point, to: page)]
        if tool == .note {
            let notePoint = draftPoints[0]
            resetDraft()
            input?.add(PageAnnotation(kind: .note(at: PagePoint(notePoint), text: ""), color: input?.activeColor
                                      ?? .yellow, textRotation: Self.rotation(of: page)), on: page)
            return
        }
        updateDraft(final: false)
    }

    override func mouseDragged(with event: NSEvent) {
        if ignoresMouse { return }
        if let moving {
            let point = convert(convert(event.locationInWindow, from: nil), to: moving.page)
            showMove(dx: point.x - moving.start.x, dy: point.y - moving.start.y)
            return
        }
        guard let page = draftPage else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(convert(event.locationInWindow, from: nil), to: page)
        // Freihand: nur Punkte mit sichtbarem Abstand, damit Striche nicht unnötig groß werden.
        if input?.activeTool == .ink, let last = draftPoints.last, hypot(point.x - last.x, point.y - last.y) < 1 {
            return
        }
        draftPoints.append(point)
        updateDraft(final: false)
    }

    override func mouseUp(with event: NSEvent) {
        if ignoresMouse {
            ignoresMouse = false
            return
        }
        let commentPoint = pendingComment
        pendingComment = nil
        if let moving {
            let point = convert(convert(event.locationInWindow, from: nil), to: moving.page)
            let moved = finishMove(dx: point.x - moving.start.x, dy: point.y - moving.start.y)
            if !moved, let commentPoint { _ = showComment(at: commentPoint) }
            return
        }
        if let commentPoint {
            _ = showComment(at: commentPoint)
            return
        }
        if let style = input?.activeTool?.markupStyle {
            super.mouseUp(with: event)
            finishMarkup(style)
            return
        }
        if selectsForRedaction {
            super.mouseUp(with: event)
            finishRedactionSelection()
            return
        }
        guard let page = draftPage else {
            super.mouseUp(with: event)
            return
        }
        let annotation = makeAnnotation(final: true)
        resetDraft()
        if input?.activeTool == .redact {
            if case let .shape(_, rect)? = annotation?.kind { input?.redact(rect.cgRect, on: page) }
            return
        }
        if let annotation { input?.add(annotation, on: page) }
    }

    // MARK: Formularfelder

    private func field(at viewPoint: CGPoint) -> FormFieldRef? {
        guard let page = page(for: viewPoint, nearest: false) else { return nil }
        return form?.field(at: convert(viewPoint, to: page), on: page)
    }

    /// Gibt den Klick an PDFKit weiter, außer auf Formularfelder: PDFKits eigene Eingabe landet nicht im Plan und ginge
    /// beim Speichern verloren. Schaltflächen (z. B. „Nächste Seite“) dürfen beim Lesen wirken, aber nicht das
    /// Formular leeren.
    private func passMouseDown(_ event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        if let page = page(for: viewPoint, nearest: false) {
            let point = convert(viewPoint, to: page)
            let widget = page.annotations.last { $0.type == "Widget" && $0.shouldDisplay && $0.bounds.contains(point) }
            if let widget {
                let isButton = widget.widgetFieldType == .button && widget.widgetControlType == .pushButtonControl
                if !isButton || widget.action is PDFActionResetForm || input?.activeTool != nil {
                    ignoresMouse = true
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    // MARK: Gesetzte Unterschriften

    private func signatureMenu(at viewPoint: CGPoint) -> NSMenu? {
        guard let page = page(for: viewPoint, nearest: false),
              let hit = page.previewSignature(at: convert(viewPoint, to: page))
        else { return nil }
        return signing?.menu(for: hit.signature)
    }

    /// Klick auf eine gesetzte Unterschrift: Sie lässt sich nur entfernen, nicht verschieben.
    private func showSignatureMenu(at viewPoint: CGPoint) -> Bool {
        guard let menu = signatureMenu(at: viewPoint) else { return false }
        ignoresMouse = true
        menu.popUp(positioning: nil, at: viewPoint, in: self)
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        return redactionMenu(at: point) ?? signatureMenu(at: point) ?? super.menu(for: event)
    }

    // MARK: Schwärzungen

    private func redactionMenu(at viewPoint: CGPoint) -> NSMenu? {
        guard let page = page(for: viewPoint, nearest: false),
              let hit = page.previewRedaction(at: convert(viewPoint, to: page))
        else { return nil }
        return input?.menu(for: hit.redaction)
    }

    private func showRedactionMenu(at viewPoint: CGPoint) -> Bool {
        guard let menu = redactionMenu(at: viewPoint) else { return false }
        ignoresMouse = true
        menu.popUp(positioning: nil, at: viewPoint, in: self)
        return true
    }

    private func finishRedactionSelection() {
        guard selectsForRedaction else { return }
        selectsForRedaction = false
        guard let selection = currentSelection, !(selection.string ?? "").isEmpty else { return }
        clearSelection()
        input?.redact(selection)
    }

    // MARK: Kommentare lesen

    /// Zeigt den Text eines Kommentars an der Stelle in einem kleinen Fenster. `false`, wenn dort keiner ist.
    private func showComment(at viewPoint: CGPoint) -> Bool {
        guard let page = page(for: viewPoint, nearest: false),
              let comment = input?.comment(at: convert(viewPoint, to: page), on: page)
        else { return false }
        commentPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = CommentViewController(comment) { [weak self, weak popover] selection in
            popover?.close()
            // Erst nach dem Klick: Der Dialog ist modal.
            DispatchQueue.main.async { self?.input?.editText(of: selection) }
        }
        popover.show(relativeTo: convert(comment.bounds, from: page), of: self, preferredEdge: .maxY)
        commentPopover = popover
        return true
    }

    // MARK: Auswählen und Verschieben

    private func selectOrBeginMove(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        guard let page = page(for: viewPoint, nearest: false) else {
            input?.selectAnnotation(nil)
            super.mouseDown(with: event)
            return
        }
        let pagePoint = convert(viewPoint, to: page)
        guard let hit = page.previewAnnotation(at: pagePoint) else {
            if input?.selectSourceAnnotation(at: pagePoint, on: page) == true {
                if event.clickCount == 2 {
                    commentPopover?.close()
                    input?.editTextOfSelectedAnnotation()
                    return
                }
                pendingComment = viewPoint
                if let source = input?.editableSelectedSourceAnnotation() {
                    moving = (source.annotation, source.shown, page, pagePoint)
                }
                return
            }
            // Daneben geklickt: Auswahl aufheben, sonst normale Textauswahl.
            input?.selectAnnotation(nil)
            if showSignatureMenu(at: viewPoint) { return }
            passMouseDown(event)
            return
        }
        input?.selectAnnotation(hit.annotation.id)
        if event.clickCount == 2 {
            commentPopover?.close()
            input?.editTextOfSelectedAnnotation()
            return
        }
        pendingComment = viewPoint
        moving = (hit.annotation, hit, page, convert(viewPoint, to: page))
    }

    /// Zeigt die Anmerkung während des Ziehens an der neuen Stelle.
    private func showMove(dx: CGFloat, dy: CGFloat) {
        guard let moving else { return }
        // Ein Zittern der Hand beim Klicken ist noch kein Ziehen.
        guard draftAnnotation != nil || hypot(dx, dy) * scaleFactor >= 3 else { return }
        moving.page.removeAnnotation(draftAnnotation ?? moving.shown)
        let moved = PreviewAnnotation(moving.annotation.moved(dx: dx, dy: dy), isSelected: true)
        moving.page.addAnnotation(moved)
        draftAnnotation = moved
        annotationsChanged(on: moving.page)
    }

    /// Übernimmt die neue Stelle. `false` nach einem bloßen Klick, der nur auswählt.
    private func finishMove(dx: CGFloat, dy: CGFloat) -> Bool {
        guard let moving else { return false }
        self.moving = nil
        guard let draftAnnotation else { return false }
        moving.page.removeAnnotation(draftAnnotation)
        moving.page.addAnnotation(moving.shown)
        self.draftAnnotation = nil
        annotationsChanged(on: moving.page)
        guard hypot(dx, dy) >= 0.5 else { return true }
        input?.moveSelectedAnnotation(to: moving.annotation.moved(dx: dx, dy: dy))
        return true
    }

    override func keyDown(with event: NSEvent) {
        // Rückschritt oder Entf löscht die ausgewählte Anmerkung.
        if input?.hasAnnotationSelection == true, [51, 117].contains(event.keyCode),
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            input?.deleteSelectedAnnotation()
            return
        }
        // Tabulator: ins erste Formularfeld statt in PDFKits eigene Eingabe.
        if event.keyCode == 48, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           input?.activeTool == nil,
           form?.beginWithTab(backwards: event.modifierFlags.contains(.shift)) == true {
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Entwurf

    private func updateDraft(final: Bool) {
        guard let page = draftPage else { return }
        if let draftAnnotation { page.removeAnnotation(draftAnnotation) }
        draftAnnotation = nil
        if let annotation = makeAnnotation(final: final) {
            let preview = PreviewAnnotation(annotation)
            page.addAnnotation(preview)
            draftAnnotation = preview
        }
        annotationsChanged(on: page)
    }

    private func resetDraft() {
        if let draftAnnotation, let draftPage {
            draftPage.removeAnnotation(draftAnnotation)
            annotationsChanged(on: draftPage)
        }
        draftAnnotation = nil
        draftPage = nil
        draftPoints = []
    }

    /// Die Anmerkung aus den bisherigen Punkten. `nil`, wenn (noch) nichts Sinnvolles entsteht.
    private func makeAnnotation(final: Bool) -> PageAnnotation? {
        guard let tool = input?.activeTool, let page = draftPage, let first = draftPoints.first else { return nil }
        let color = input?.activeColor ?? .yellow
        let last = draftPoints.last ?? first
        let dragged = CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                             width: abs(last.x - first.x), height: abs(last.y - first.y))
        switch tool {
        case .ink:
            return PageAnnotation(kind: .ink(strokes: [draftPoints.map(PagePoint.init)]), color: color)
        case .redact:
            guard dragged.width >= 2, dragged.height >= 2 else { return nil }
            return PageAnnotation(kind: .shape(.rectangle, rect: PageRect(dragged)), color: .black)
        case .rectangle, .ellipse:
            guard dragged.width >= 4, dragged.height >= 4 else { return nil }
            return PageAnnotation(kind: .shape(tool == .rectangle ? .rectangle : .ellipse, rect: PageRect(dragged)),
                                  color: color)
        case .textBox:
            var rect = dragged
            if rect.width < 20 || rect.height < 12 {
                guard final else { return nil }
                // Nur geklickt: Standardgröße, in Richtung der Anzeige aufgezogen.
                let size = Self.defaultTextBox
                let inView = CGRect(x: draftStartInView.x, y: draftStartInView.y - size.height * scaleFactor,
                                    width: size.width * scaleFactor, height: size.height * scaleFactor)
                rect = convert(inView, to: page).standardized
            }
            return PageAnnotation(kind: .textBox(rect: PageRect(rect), text: "", fontSize: 14), color: color,
                                  textRotation: Self.rotation(of: page))
        default:
            return nil
        }
    }

    private func finishMarkup(_ style: PageAnnotation.MarkupStyle) {
        guard let selection = currentSelection, !(selection.string ?? "").isEmpty else { return }
        input?.mark(selection, style: style)
        clearSelection()
    }

    /// Die Drehung, mit der die Seite gerade angezeigt wird (eigene Drehung der Quelle plus Plan).
    static func rotation(of page: PDFPage) -> Rotation {
        Rotation(degrees: page.rotation) ?? .none
    }

    // MARK: Zeiger

    override func setCursorFor(_ area: PDFAreaOfInterest) {
        if let coveringView, let window,
           coveringView.bounds.contains(coveringView.convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            NSCursor.arrow.set()
        } else {
            super.setCursorFor(area)
        }
    }

    override func resetCursorRects() {
        if input?.activeTool?.draws == true {
            addCursorRect(bounds, cursor: .crosshair)
        } else {
            super.resetCursorRects()
        }
    }
}
