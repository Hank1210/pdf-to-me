import DocKit
import SwiftUI
import ToMeKit

/// Inspektor des neuen Designs: oben, was zur Aufgabe gehört, darunter immer das Speichern.
/// Alle Knöpfe rufen vorhandene Befehle auf.
struct DesignInspector: View {
    let model: DocumentViewModel
    let tasks: DesignTasks
    /// Schwach: Das Fenster hält diese Ansicht.
    weak var actions: (any DocumentActions)?

    enum Section {
        case form, pages, recognition, tool, save
    }

    /// Die sichtbaren Abschnitte von oben nach unten.
    var sections: [Section] {
        if model.isPlacingSignature { return [.tool, .save] }
        switch tasks.current {
        case .read: return model.formNotice == nil ? [.save] : [.form, .save]
        case .pages: return [.pages, .recognition, .save]
        case .annotate, .redact: return [.tool, .save]
        }
    }

    var body: some View {
        let sections = sections
        ZStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sections, id: \.self) { section in
                        if section != sections.first { Divider() }
                        content(of: section)
                    }
                }
            }
            // Eine andere Aufgabe ist ein anderer Inhalt: überblenden und wieder oben beginnen.
            .id(sections)
            .transition(.opacity)
        }
        .animation(ToMeTokens.fade, value: sections)
    }

    @ViewBuilder private func content(of section: Section) -> some View {
        switch section {
        case .form: form
        case .pages: pages
        case .recognition: recognition
        case .tool: tool
        case .save: save
        }
    }

    // MARK: Abschnitte

    private var form: some View {
        ToMeInspectorSection(title: loc("Formular", "Form")) {
            note(model.formNotice ?? "")
        }
    }

    private var pages: some View {
        ToMeInspectorSection(title: loc("Seiten", "Pages")) {
            note(selection)
                .help(loc("Mehrere Seiten wählen Sie in den Miniaturen mit ⌘ oder ⇧ aus.",
                          "Select several pages in the thumbnails with ⌘ or ⇧."))
            Group {
                button(loc("Nach links drehen", "Rotate Left"), "rotate.left") { actions?.rotateLeft(nil) }
                button(loc("Nach rechts drehen", "Rotate Right"), "rotate.right") { actions?.rotateRight(nil) }
                button(loc("Löschen", "Delete"), "trash") { model.commands?.deletePages(model.targetPageIDs) }
            }
            .disabled(model.pageIDs.isEmpty)
            Group {
                button(loc("Extrahieren …", "Extract…"), "doc.on.doc") { actions?.extractSelectedPages(nil) }
                button(loc("Auswahl drucken …", "Print Selected Pages…"), "printer") { actions?.printSelectedPages(nil) }
            }
            .disabled(!canUseDocument)
            Text(loc("Dokument", "Document"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, ToMeTokens.spacing)
            button(loc("Dateien einfügen …", "Insert Files…"), "doc.badge.plus") { actions?.insertFiles(nil) }
                .help(loc("Fügt PDFs und Bilder hinter der Auswahl ein.", "Inserts PDFs and images after the selection."))
            button(loc("Aufteilen …", "Split…"), "scissors") { actions?.splitDocument(nil) }
                .disabled(!canUseDocument)
        }
    }

    private var recognition: some View {
        ToMeInspectorSection(title: loc("Text erkennen", "Recognize Text")) {
            note(loc("Für gescannte Seiten ohne Text.", "For scanned pages without text."))
            Group {
                button(loc("Ganzes Dokument", "Whole Document"), "text.viewfinder") {
                    actions?.recognizeTextInDocument(nil)
                }
                button(loc("Ausgewählte Seiten", "Selected Pages"), "text.viewfinder") {
                    actions?.recognizeTextOnSelectedPages(nil)
                }
            }
            .disabled(model.pageIDs.isEmpty || model.recognitionProgress != nil)
        }
    }

    private var tool: some View {
        ToMeInspectorSection(title: loc("Werkzeug", "Tool")) {
            if model.isPlacingSignature {
                Label(loc("Unterschrift", "Signature"), systemImage: "signature")
                note(SignatureBar.hint)
            } else {
                Label(model.annotationTool.label, systemImage: model.annotationTool.symbol)
                note(model.annotationHint)
                if tasks.current == .redact {
                    note(loc("In der gespeicherten Kopie fehlt der Inhalt darunter.",
                             "The content underneath is missing from the saved copy."))
                    note(loc("Kommt ein Wort öfter vor? Suchen Sie danach und wählen Sie bei den Treffern "
                                + "„Alle Treffer schwärzen“.",
                             "Does a word appear more than once? Search for it and choose “Redact All Matches” "
                                + "above the results."))
                    button(loc("Suchen …", "Find…"), "magnifyingglass") { actions?.focusSearch(nil) }
                }
            }
        }
    }

    private var save: some View {
        ToMeInspectorSection(title: loc("Speichern", "Save")) {
            note(loc("Gespeichert wird immer eine neue Datei. Ihr Original bleibt unverändert.",
                     "Saving always creates a new file. Your original stays unchanged."))
            Group {
                button(loc("Als Kopie speichern …", "Save as Copy…"), "square.and.arrow.down") { actions?.saveCopy(nil) }
                button(loc("Verkleinert speichern …", "Save Reduced…"), "arrow.down.right.and.arrow.up.left") {
                    actions?.saveReduced(nil)
                }
                .help(loc("Rechnet Bilder auf 150 dpi herunter.", "Reduces images to 150 dpi."))
            }
            .disabled(!canUseDocument)
        }
    }

    // MARK: Bausteine

    /// Wie bei Menü und Toolbar: Solange eine Unterschrift platziert wird, sind Speichern, Aufteilen, Extrahieren und
    /// Drucken gesperrt.
    private var canUseDocument: Bool { !model.pageIDs.isEmpty && !model.isPlacingSignature }

    /// Worauf Drehen, Löschen, Extrahieren und Drucken wirken: die Auswahl, sonst die aktuelle Seite.
    var selection: String {
        let targets = model.targetPageIDs
        guard let first = targets.first, let index = model.pageIDs.firstIndex(of: first) else {
            return loc("Keine Seiten", "No pages")
        }
        if targets.count == 1 { return loc("Seite \(index + 1) ausgewählt", "Page \(index + 1) selected") }
        return loc("\(targets.count) Seiten ausgewählt", "\(targets.count) pages selected")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Symbole sind verschieden breit; mit fester Breite stehen die Texte untereinander.
            Label { Text(title) } icon: { Image(systemName: symbol).frame(width: 18) }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
