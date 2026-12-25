import AppKit
import DocKit
import PDFKit
import PDFToMeCore

/// Formularfelder im Fenster ausfüllen: Klick, Tastatur und das Eingabefeld über der Seite. Werte und Regeln liegen im
/// Core (`WorkingDocument.fill`).
///
/// PDFKits eigene Felder werden nicht benutzt; ihre Eingaben stünden nicht im Plan. Eine laufende Eingabe wird erst beim
/// Verlassen des Felds ein Undo-Schritt. Alles, was das Dokument ändert, speichert, druckt oder schließt, ruft vorher
/// `finishEditing`.
@MainActor
final class FormFiller: NSObject, FormInput, NSTextViewDelegate {
    /// Das offene Eingabefeld.
    private struct Editor {
        let ref: FormFieldRef
        let field: FormField
        let widget: FormField.Widget
        let initial: String
        let frame: FieldFrame
        let scroll: FieldScrollView
        let text: NSTextView
        let undoManager: UndoManager
    }

    private weak var pdfView: PDFView?
    private weak var document: PDFToMeDocument?
    private let model: DocumentViewModel
    private var editor: Editor?
    private var observers: [NSObjectProtocol] = []
    /// Signierte Quellen, bei denen schon gewarnt wurde.
    private var confirmedSigned: Set<SourceFile.ID> = []
    private var pickedItem: Int?

    init(pdfView: PDFView, model: DocumentViewModel, document: PDFToMeDocument) {
        self.pdfView = pdfView
        self.model = model
        self.document = document
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private var working: WorkingDocument { model.working }

    /// Ob gerade Text im Eingabefeld steht, der noch nicht im Plan ist.
    var hasPendingInput: Bool { editor.map { $0.text.string != $0.initial } ?? false }

    // MARK: Vorschau

    /// Hinterlegt nach einer neuen Vorschau alle ausfüllbaren Felder.
    func previewDidChange() {
        for (index, id) in model.pageIDs.enumerated() {
            let fields = working.formFields(on: id)
            guard !fields.isEmpty, let page = model.page(at: index) else { continue }
            for case let old as FieldHighlight in page.annotations { page.removeAnnotation(old) }
            for item in fields { page.addAnnotation(FieldHighlight(item.widget.rect)) }
            pdfView?.annotationsChanged(on: page)
        }
        placeEditor()
    }

    // MARK: Klick und Tabulator

    func field(at point: CGPoint, on page: PDFPage) -> FormFieldRef? {
        guard let id = working.preview.pageID(of: page) else { return nil }
        return working.formFields(on: id).last { $0.widget.rect.contains(point) }?.ref
    }

    func click(_ ref: FormFieldRef) {
        guard let (field, _) = working.formField(ref), confirmSigned(ref) else { return }
        switch field.kind {
        case .text:
            begin(ref)
        case .checkbox, .radio:
            if let value = working.toggledValue(of: ref) { fill(ref, with: value) }
        case .choice:
            choose(ref, field)
        }
    }

    func beginWithTab(backwards: Bool) -> Bool {
        guard let ref = working.nextTextField(after: nil, backwards: backwards, page: model.currentPageIndex)
        else { return false }
        if confirmSigned(ref) { begin(ref) }
        return true
    }

    private func fill(_ ref: FormFieldRef, with value: FormValue) {
        guard value != working.value(of: ref) else { return }
        document?.perform(loc("Feld ausfüllen", "Fill In Field")) { try $0.fill(ref, with: value) }
    }

    /// Warnt einmal je signierter Datei. `false` bei Abbruch.
    private func confirmSigned(_ ref: FormFieldRef) -> Bool {
        guard let source = working.plan.page(withID: ref.page)?.source, working.form(of: source)?.isSigned == true,
              !confirmedSigned.contains(source)
        else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = loc("Dieses Dokument ist digital signiert.", "This document is digitally signed.")
        alert.informativeText = loc(
            "Die gespeicherte Kopie hat danach keine gültige Signatur mehr. Ihr Original bleibt unverändert und signiert.",
            "The saved copy will no longer have a valid signature. Your original stays unchanged and signed.")
        alert.addButton(withTitle: loc("Trotzdem ausfüllen", "Fill In Anyway"))
        alert.addButton(withTitle: loc("Abbrechen", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        confirmedSigned.insert(source)
        return true
    }

    // MARK: Auswahlfelder

    private func choose(_ ref: FormFieldRef, _ field: FormField) {
        guard case let .choice(options, editable, multiple, _) = field.kind, let pdfView,
              let rect = viewRect(of: ref) else { return }
        var selected: [String] = []
        if case let .choice(values)? = working.value(of: ref) { selected = values }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, tag: Int, on: Bool = false) {
            let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        let emptyTag = -1, otherTag = -2
        for (index, option) in options.enumerated() where !option.label.isEmpty {
            add(option.label, tag: index, on: selected.contains(option.value))
        }
        menu.addItem(.separator())
        if editable { add(loc("Anderer Wert …", "Other Value…"), tag: otherTag) }
        add(loc("Keine Auswahl", "No Selection"), tag: emptyTag, on: selected.allSatisfy(\.isEmpty))
        pickedItem = nil
        menu.popUp(positioning: nil, at: CGPoint(x: rect.minX, y: pdfView.isFlipped ? rect.maxY : rect.minY), in: pdfView)
        // `popUp` kehrt erst nach der Wahl zurück.
        guard let picked = pickedItem else { return }
        switch picked {
        case emptyTag:
            fill(ref, with: .choice([]))
        case otherTag:
            begin(ref)
        default:
            let value = options[picked].value
            guard multiple else { return fill(ref, with: .choice([value])) }
            let kept = selected.contains(value) ? selected.filter { $0 != value } : selected + [value]
            fill(ref, with: .choice(options.map(\.value).filter(kept.contains)))
        }
    }

    @objc private func pick(_ sender: NSMenuItem) { pickedItem = sender.tag }

    // MARK: Eingabefeld

    private func begin(_ ref: FormFieldRef) {
        finishEditing()
        guard let pdfView, let (field, widget) = working.formField(ref) else { return }
        show(ref)
        let isMultiline = field.kind == .text(multiline: true)
        let initial = working.value(of: ref).map(field.displayText) ?? ""

        let scroll = FieldScrollView()
        scroll.pageScrollView = pdfView.documentView?.enclosingScrollView
        scroll.borderType = .noBorder
        let frame = FieldFrame()
        // Die Seite ist hell, auch wenn das Fenster dunkel ist.
        frame.appearance = NSAppearance(named: .aqua)
        frame.addSubview(scroll)
        scroll.hasVerticalScroller = isMultiline
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let text = NSTextView(usingTextLayoutManager: false)
        text.isRichText = false
        text.allowsUndo = true
        text.usesFindBar = false
        // Im Formular steht genau, was getippt wurde.
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticDataDetectionEnabled = false
        text.isAutomaticTextCompletionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        let style = widget.style
        let color = Self.color(style.textColor) ?? .black
        text.textColor = color
        text.insertionPointColor = color
        text.backgroundColor = style.background.flatMap(Self.color) ?? .white
        text.textContainer?.lineFragmentPadding = 0
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = !isMultiline
        text.textContainer?.widthTracksTextView = isMultiline
        text.autoresizingMask = isMultiline ? [.width] : []
        if !isMultiline {
            text.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        }
        text.string = initial
        text.delegate = self
        text.setAccessibilityLabel(field.label ?? field.name)
        scroll.documentView = text

        editor = Editor(ref: ref, field: field, widget: widget, initial: initial, frame: frame, scroll: scroll, text: text,
                        undoManager: UndoManager())
        pdfView.clipsToBounds = true
        pdfView.addSubview(frame)
        observe(pdfView)
        placeEditor()
        pdfView.window?.makeFirstResponder(text)
        text.selectAll(nil)
        // Nach einer neuen Vorschau ordnet PDFKit die Seiten erst später endgültig an.
        DispatchQueue.main.async { [weak self] in
            self?.show(ref)
            self?.placeEditor()
        }
    }

    func finishEditing() { close(applying: true) }

    /// Schließt das Eingabefeld. Zuerst abmelden: Entfernen und Übernehmen lösen selbst wieder Meldungen aus.
    private func close(applying: Bool) {
        guard let editor else { return }
        self.editor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        editor.text.delegate = nil
        let hadFocus = editor.text.window?.firstResponder === editor.text
        let typed = editor.text.string
        editor.frame.removeFromSuperview()
        if hadFocus, let pdfView { pdfView.window?.makeFirstResponder(pdfView) }
        if applying, typed != editor.initial { fill(editor.ref, with: editor.field.value(forTyped: typed)) }
    }

    private func move(backwards: Bool) {
        guard let ref = editor?.ref else { return }
        finishEditing()
        guard let next = working.nextTextField(after: ref, backwards: backwards), confirmSigned(next) else { return }
        begin(next)
    }

    // MARK: Lage

    private func page(of ref: FormFieldRef) -> PDFPage? {
        model.pageIDs.firstIndex(of: ref.page).flatMap(model.page(at:))
    }

    private func viewRect(of ref: FormFieldRef) -> CGRect? {
        guard let pdfView, let page = page(of: ref), let (_, widget) = working.formField(ref) else { return nil }
        return pdfView.convert(widget.rect, from: page)
    }

    /// Blättert zum Feld, wenn es nicht ganz zu sehen ist.
    private func show(_ ref: FormFieldRef) {
        guard let pdfView, let page = page(of: ref), let (_, widget) = working.formField(ref),
              let rect = viewRect(of: ref), !pdfView.safeAreaRect.contains(rect)
        else { return }
        pdfView.go(to: widget.rect.insetBy(dx: -20, dy: -40), on: page)
    }

    /// Legt das Eingabefeld genau über das Feld, auch nach Scrollen und Zoomen.
    private func placeEditor() {
        guard let editor else { return }
        guard let rect = viewRect(of: editor.ref) else {
            // Die Seite gibt es nicht mehr.
            close(applying: false)
            return
        }
        let area = editor.widget.rect.width * editor.widget.rect.height
        let scale = area > 0 ? sqrt(rect.width * rect.height / area) : 1
        let base = FormFieldPDF.font(of: editor.field, widget: editor.widget, text: editor.text.string)
        let font = CTFontCreateCopyWithAttributes(base, max(4, CTFontGetSize(base) * scale), nil, nil) as NSFont
        // Etwas höhere Zeilen: AppKit schneidet sonst die Punkte von „Ä“ und „Ü“ in der obersten Zeile ab.
        let line = ((editor.text.layoutManager?.defaultLineHeight(for: font) ?? font.pointSize * 1.2) * 1.2).rounded(.up)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        editor.text.font = font
        editor.text.defaultParagraphStyle = paragraph
        editor.text.typingAttributes[.paragraphStyle] = paragraph
        editor.text.textStorage?.addAttribute(.paragraphStyle, value: paragraph,
                                              range: NSRange(location: 0, length: editor.text.textStorage?.length ?? 0))
        // Quer liegende und sehr kleine Felder bleiben beschreibbar.
        var frame = rect
        frame.size.width = max(frame.width, 60)
        if frame.height < line + 4 { frame = frame.insetBy(dx: 0, dy: (frame.height - line - 4) / 2) }
        editor.frame.frame = frame.insetBy(dx: -FieldFrame.width, dy: -FieldFrame.width)
        editor.scroll.frame = editor.frame.bounds.insetBy(dx: FieldFrame.width, dy: FieldFrame.width)
        let isMultiline = editor.field.kind == .text(multiline: true)
        editor.text.textContainerInset = NSSize(
            width: 2 * scale, height: isMultiline ? 2 * scale : max(0, (frame.height - line) / 2))
        editor.text.minSize = frame.size
        if isMultiline { editor.text.frame.size.width = editor.scroll.contentSize.width }
        editor.text.sizeToFit()
    }

    private func observe(_ pdfView: PDFView) {
        var sources: [(Notification.Name, Any)] = [(.PDFViewScaleChanged, pdfView),
                                                   (.PDFViewDisplayModeChanged, pdfView)]
        if let clip = pdfView.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            sources += [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, clip)]
        }
        observers = sources.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeEditor() }
            }
        }
    }

    private static func color(_ rgb: [CGFloat]) -> NSColor? {
        guard rgb.count == 3 else { return nil }
        return NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
    }

    // MARK: NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? { editor?.undoManager }

    func textDidChange(_ notification: Notification) {
        // Bei „Größe automatisch“ schrumpft die Schrift mit der Länge des Texts.
        if editor?.widget.style.fontSize == 0 { placeEditor() }
        // Punkte großer Umlaute ragen über die Zeile; AppKit zeichnet beim Tippen sonst nur die Zeile neu.
        editor?.text.needsDisplay = true
    }

    func textDidEndEditing(_ notification: Notification) {
        // Mitten im Fokuswechsel nicht selbst den Fokus oder die Ansicht ändern; erst danach übernehmen.
        let text = notification.object as? NSTextView
        DispatchQueue.main.async { [weak self] in
            if let self, let editor = self.editor, editor.text === text { self.finishEditing() }
        }
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        // Während einer Eingabemethode (z. B. Japanisch) nicht eingreifen; gekürzt wird beim Übernehmen.
        guard let editor, let replacement = replacementString, !textView.hasMarkedText() else { return true }
        var allowed = replacement
        if editor.field.kind != .text(multiline: true) {
            allowed = allowed.components(separatedBy: .newlines).joined(separator: " ")
        }
        if let maxLength = editor.field.maxLength {
            let rest = (textView.string as NSString).replacingCharacters(in: range, with: "")
            allowed = String(allowed.prefix(max(0, maxLength - rest.count)))
        }
        guard allowed != replacement else { return true }
        if allowed.count < replacement.count { NSSound.beep() }
        if !allowed.isEmpty { textView.insertText(allowed, replacementRange: range) }
        return false
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            move(backwards: false)
        case #selector(NSResponder.insertBacktab(_:)):
            move(backwards: true)
        case #selector(NSResponder.insertNewline(_:)) where editor?.field.kind != .text(multiline: true):
            finishEditing()
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSStandardKeyBindingResponding.complete(_:)):
            close(applying: false)
        default:
            return false
        }
        return true
    }
}

/// Rahmen in der Akzentfarbe um das Feld, in das gerade getippt wird.
private final class FieldFrame: NSView {
    static let width: CGFloat = 2

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        bounds.fill()
    }
}

/// Das Eingabefeld scrollt nur, wenn sein Text nicht hineinpasst; sonst scrollt die Seite darunter weiter.
private final class FieldScrollView: NSScrollView {
    weak var pageScrollView: NSScrollView?

    override func scrollWheel(with event: NSEvent) {
        if let documentView, documentView.frame.height > contentSize.height + 1 {
            super.scrollWheel(with: event)
        } else {
            pageScrollView?.scrollWheel(with: event)
        }
    }
}
