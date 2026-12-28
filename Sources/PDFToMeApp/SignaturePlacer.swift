import AppKit
import DocKit
import PDFKit
import PDFToMeCore
import SwiftUI

/// Platziert eine Unterschrift auf der Seite: verschieben, Größe ändern, bestätigen oder abbrechen. Bis zur Bestätigung
/// steht nichts im Plan. Stelle und Größe rechnet der Core (`SignaturePlacement`).
@MainActor
final class SignaturePlacer {
    private weak var pdfView: PDFView?
    private let model: DocumentViewModel
    private var placement: SignaturePlacement?
    private var pageID: PageRef.ID?
    private var overlay: SignatureOverlay?
    private var observers: [NSObjectProtocol] = []

    /// Bestätigt: `false`, wenn weiter platziert werden soll.
    var onConfirm: ((PlacedSignature, PageRef.ID) -> Bool)?

    init(pdfView: PDFView, model: DocumentViewModel) {
        self.pdfView = pdfView
        self.model = model
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    var isPlacing: Bool { placement != nil }

    /// Vor allem, was speichert oder druckt: `false` mit Signalton, solange eine Unterschrift nicht bestätigt ist.
    func finished() -> Bool {
        if isPlacing { NSSound.beep() }
        return !isPlacing
    }

    // MARK: Beginnen und Beenden

    /// Zeigt die Unterschrift in der Mitte des sichtbaren Teils der aktuellen Seite.
    func begin(_ artwork: SignatureArtwork) {
        end()
        guard let pdfView else { return }
        let middle = CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
        guard let page = pdfView.page(for: middle, nearest: true) ?? pdfView.currentPage,
              let id = model.working.preview.pageID(of: page) else { return }
        placement = SignaturePlacement(artwork, center: pdfView.convert(middle, to: page),
                                       box: page.bounds(for: pdfView.displayBox), rotation: rotation(page))
        pageID = id
        let overlay = SignatureOverlay(artwork, placer: self)
        pdfView.clipsToBounds = true
        pdfView.addSubview(overlay)
        self.overlay = overlay
        observers = pdfView.observeGeometry { [weak self] in self?.layout() }
        model.isPlacingSignature = true
        layout()
        focus()
    }

    func end() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let hadFocus = overlay?.window?.firstResponder === overlay
        overlay?.removeFromSuperview()
        if hadFocus, let pdfView { pdfView.window?.makeFirstResponder(pdfView) }
        overlay = nil
        placement = nil
        pageID = nil
        model.isPlacingSignature = false
    }

    func confirm() {
        guard let placement, let pageID, let page = page() else { return }
        let signature = model.working.signature(placement.artwork, at: placement.rect, on: page)
        if onConfirm?(signature, pageID) != false { end() } else { focus() }
    }

    func focus() {
        if let overlay { overlay.window?.makeFirstResponder(overlay) }
    }

    /// Nach einer neuen Vorschau: Die Seite kann gedreht, verschoben oder weg sein.
    func previewDidChange() {
        guard placement != nil else { return }
        guard let page = page(), let pdfView else {
            end()
            return
        }
        let box = page.bounds(for: pdfView.displayBox)
        if let placement, placement.box != box || placement.rotation != rotation(page) {
            self.placement?.move(centerTo: placement.center, box: box, rotation: rotation(page))
        }
        layout()
    }

    // MARK: Bewegen

    /// Die Mitte an einen Punkt der `PDFView`, auch auf eine andere Seite.
    func move(centerTo point: CGPoint) {
        guard let pdfView, let page = pdfView.page(for: point, nearest: true),
              let id = model.working.preview.pageID(of: page) else { return }
        placement?.move(centerTo: pdfView.convert(point, to: page), box: page.bounds(for: pdfView.displayBox),
                        rotation: rotation(page))
        pageID = id
        layout()
    }

    /// Zieht eine Ecke; `anchor` und `point` in Koordinaten der `PDFView`.
    func resize(anchor: CGPoint, to point: CGPoint) {
        guard let pdfView, let page = page() else { return }
        placement?.resize(anchor: pdfView.convert(anchor, to: page), to: pdfView.convert(point, to: page))
        layout()
    }

    /// Pfeiltasten: in Punkt der Anzeige.
    func nudge(dx: CGFloat, dy: CGFloat) {
        guard let pdfView, let rect = viewRect() else { return }
        let point = CGPoint(x: rect.midX + dx * pdfView.scaleFactor, y: rect.midY + dy * pdfView.scaleFactor)
        guard let page = page() else { return }
        placement?.move(centerTo: pdfView.convert(point, to: page))
        layout()
    }

    // MARK: Lage

    private func rotation(_ page: PDFPage) -> Rotation { AnnotatingPDFView.rotation(of: page) }

    private func page() -> PDFPage? {
        pageID.flatMap(model.pageIDs.firstIndex(of:)).flatMap(model.page(at:))
    }

    private func viewRect() -> CGRect? {
        guard let pdfView, let page = page(), let placement else { return nil }
        return pdfView.convert(placement.rect, from: page)
    }

    private func layout() {
        guard let rect = viewRect() else { return }
        overlay?.frame = rect.insetBy(dx: -SignatureOverlay.margin, dy: -SignatureOverlay.margin)
        overlay?.needsDisplay = true
        if let overlay { overlay.window?.invalidateCursorRects(for: overlay) }
    }
}

extension PDFView {
    /// Meldet Scrollen, Zoomen und Größenänderungen, für Ansichten, die über einer Seite liegen.
    @MainActor
    func observeGeometry(_ changed: @escaping @MainActor () -> Void) -> [NSObjectProtocol] {
        var sources: [(Notification.Name, Any)] = [(.PDFViewScaleChanged, self), (.PDFViewDisplayModeChanged, self)]
        if let clip = documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            sources += [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, clip)]
        }
        return sources.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
                MainActor.assumeIsolated { changed() }
            }
        }
    }
}

// MARK: - Rahmen auf der Seite

/// Die Unterschrift mit gestricheltem Rahmen und Eckgriffen über der Seite.
final class SignatureOverlay: NSView {
    static let margin: CGFloat = 6

    private let artwork: SignatureArtwork
    private weak var placer: SignaturePlacer?
    /// Beim Ziehen: feste Ecke (nur bei Größenänderung) und Abstand der Maus zur bewegten Stelle, in der `PDFView`.
    private var drag: (anchor: CGPoint?, offset: CGSize)?

    init(_ artwork: SignatureArtwork, placer: SignaturePlacer) {
        self.artwork = artwork
        self.placer = placer
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(loc("Unterschrift, noch nicht hinzugefügt", "Signature, not added yet"))
        setAccessibilityHelp(loc("Pfeiltasten verschieben, Eingabe fügt hinzu, Escape bricht ab.",
                                 "Arrow keys move, Return adds, Escape cancels."))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var content: CGRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

    private var corners: [CGPoint] {
        let rect = content
        return [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        artwork.draw(in: content, context: context)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.stroke(content)
        context.setLineDash(phase: 0, lengths: [])
        for corner in corners {
            let handle = CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillEllipse(in: handle)
            context.strokeEllipse(in: handle)
        }
    }

    // MARK: Maus

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        for corner in corners { addCursorRect(handleArea(corner), cursor: .crosshair) }
    }

    private func handleArea(_ corner: CGPoint) -> CGRect {
        // Bei sehr kleinen Unterschriften bleibt die Mitte zum Verschieben frei.
        let reach = min(9, max(4, min(content.width, content.height) / 3))
        return CGRect(x: corner.x - reach, y: corner.y - reach, width: reach * 2, height: reach * 2)
    }

    override func mouseDown(with event: NSEvent) {
        guard let superview else { return }
        window?.makeFirstResponder(self)
        let point = superview.convert(event.locationInWindow, from: nil)
        let local = convert(point, from: superview)
        if let index = corners.firstIndex(where: { handleArea($0).contains(local) }) {
            let corner = convert(corners[index], to: superview)
            drag = (convert(corners[(index + 2) % 4], to: superview),
                    CGSize(width: corner.x - point.x, height: corner.y - point.y))
        } else {
            drag = (nil, CGSize(width: frame.midX - point.x, height: frame.midY - point.y))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let superview else { return }
        let mouse = superview.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: mouse.x + drag.offset.width, y: mouse.y + drag.offset.height)
        if let anchor = drag.anchor { placer?.resize(anchor: anchor, to: point) } else { placer?.move(centerTo: point) }
    }

    override func mouseUp(with event: NSEvent) { drag = nil }

    override func scrollWheel(with event: NSEvent) {
        if let scrollView = (superview as? PDFView)?.documentView?.enclosingScrollView {
            scrollView.scrollWheel(with: event)
        }
    }

    // MARK: Tastatur

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 36, 76: placer?.confirm()
        case 53: placer?.end()
        case 123: placer?.nudge(dx: -step, dy: 0)
        case 124: placer?.nudge(dx: step, dy: 0)
        case 125: placer?.nudge(dx: 0, dy: -step)
        case 126: placer?.nudge(dx: 0, dy: step)
        default: super.keyDown(with: event)
        }
    }
}

// MARK: - Leiste

/// Die Leiste über der Seite, solange eine Unterschrift platziert wird.
struct SignatureBar: View {
    let model: DocumentViewModel
    let confirm: () -> Void
    let cancel: () -> Void

    static var hint: String {
        loc("Ziehen oder Klicken verschiebt, die Ecken ändern die Größe.", "Drag or click to move, drag a corner to resize.")
    }

    var body: some View {
        // Ohne Inhalt, solange nichts platziert wird: Die Taste Escape gehört dann anderen.
        if model.isPlacingSignature {
            HStack(spacing: 10) {
                Image(systemName: "signature")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(Self.hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(loc("Abbrechen", "Cancel"), action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(loc("Unterschrift hinzufügen", "Add Signature"), action: confirm)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }
}
