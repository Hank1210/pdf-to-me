import DocKit
import SwiftUI
import ToMeKit

/// Inhalt der schwebenden Leiste: je nach Aufgabe Werkzeuge und Farben, beim Platzieren einer Unterschrift deren Knöpfe.
/// Sonst leer; die Taste Escape gehört dann anderen.
struct DesignFloatingBar: View {
    let model: DocumentViewModel
    let tasks: DesignTasks
    /// „Fertig“ beim Anmerken und Schwärzen.
    let done: () -> Void
    let confirmSignature: () -> Void
    let cancelSignature: () -> Void

    private enum Content { case signature, tools, redact }

    private var content: Content? {
        if model.isPlacingSignature { return .signature }
        switch tasks.current {
        case .annotate: return .tools
        case .redact: return .redact
        case .read, .pages: return nil
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            switch content {
            case .signature:
                ToMeFloatingBar {
                    Button(loc("Abbrechen", "Cancel"), action: cancelSignature)
                        .keyboardShortcut(.cancelAction)
                    Button(loc("Unterschrift hinzufügen", "Add Signature"), action: confirmSignature)
                        .buttonStyle(.borderedProminent)
                }
                .transition(.opacity)
            case .tools:
                ToMeFloatingBar {
                    // In einem schmalen Fenster werden die Werkzeuge zum Menü, damit „Fertig“ immer zu sehen ist.
                    ViewThatFits(in: .horizontal) {
                        tools(asMenu: false)
                        tools(asMenu: true)
                    }
                }
                .transition(.opacity)
            case .redact:
                ToMeFloatingBar {
                    Label(AnnotationTool.redact.label, systemImage: AnnotationTool.redact.symbol)
                        .foregroundStyle(.secondary)
                    doneButton
                }
                .transition(.opacity)
            case nil:
                EmptyView()
            }
        }
        .animation(ToMeTokens.fade, value: content)
    }

    private func tools(asMenu: Bool) -> some View {
        HStack(spacing: ToMeTokens.spacing) {
            AnnotationToolPicker(model: model, tools: AnnotationTool.allCases.filter { $0 != .redact }, asMenu: asMenu)
            Divider().frame(height: 18)
            AnnotationColorPicker(model: model)
            Divider().frame(height: 18)
            doneButton
        }
        .fixedSize()
    }

    private var doneButton: some View {
        Button(loc("Fertig", "Done"), action: done)
            .keyboardShortcut(.cancelAction)
    }
}
