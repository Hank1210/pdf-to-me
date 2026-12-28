import DocKit
import SwiftUI

/// Inhalt der schwebenden Leiste: je nach Aufgabe Werkzeuge und Farben, beim Platzieren einer Unterschrift deren Knöpfe.
/// Sonst leer; die Taste Escape gehört dann anderen.
struct DesignFloatingBar: View {
    let model: DocumentViewModel
    let tasks: DesignTasks
    /// „Fertig“ beim Anmerken und Schwärzen.
    let done: () -> Void
    let confirmSignature: () -> Void
    let cancelSignature: () -> Void

    var body: some View {
        if model.isPlacingSignature {
            ToMeFloatingBar {
                Button(loc("Abbrechen", "Cancel"), action: cancelSignature)
                    .keyboardShortcut(.cancelAction)
                Button(loc("Unterschrift hinzufügen", "Add Signature"), action: confirmSignature)
                    .buttonStyle(.borderedProminent)
            }
        } else if tasks.current == .annotate {
            ToMeFloatingBar {
                // In einem schmalen Fenster werden die Werkzeuge zum Menü, damit „Fertig“ immer zu sehen ist.
                ViewThatFits(in: .horizontal) {
                    tools(asMenu: false)
                    tools(asMenu: true)
                }
            }
        } else if tasks.current == .redact {
            ToMeFloatingBar {
                Label(AnnotationTool.redact.label, systemImage: AnnotationTool.redact.symbol)
                    .foregroundStyle(.secondary)
                doneButton
            }
        }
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
