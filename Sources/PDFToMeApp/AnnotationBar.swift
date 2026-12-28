import DocKit
import PDFToMeCore
import SwiftUI

/// Die Leiste über der Seite, solange Anmerkungen bearbeitet werden: Werkzeug, Farbe, Fertig.
struct AnnotationBar: View {
    let model: DocumentViewModel
    let done: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AnnotationToolPicker(model: model, tools: AnnotationTool.allCases)

            Divider().frame(height: 18)

            AnnotationColorPicker(model: model)
                // Schwärzungen sind immer schwarz.
                .disabled(model.annotationTool == .redact)
                .opacity(model.annotationTool == .redact ? 0.3 : 1)

            Spacer()

            Text(model.annotationHint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button(loc("Fertig", "Done"), action: done)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

/// Auswahl des Werkzeugs, als Segmente mit Symbolen oder platzsparend als Menü mit Namen.
struct AnnotationToolPicker: View {
    @Bindable var model: DocumentViewModel
    let tools: [AnnotationTool]
    var asMenu = false

    var body: some View {
        if asMenu {
            Picker(loc("Werkzeug", "Tool"), selection: $model.annotationTool) {
                ForEach(tools) { tool in Label(tool.label, systemImage: tool.symbol).tag(tool) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        } else {
            Picker(loc("Werkzeug", "Tool"), selection: $model.annotationTool) {
                ForEach(tools) { tool in
                    Image(systemName: tool.symbol)
                        .help(tool.label)
                        .accessibilityLabel(tool.label)
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// Die Farben für Anmerkungen; färbt auch eine ausgewählte Anmerkung um.
struct AnnotationColorPicker: View {
    let model: DocumentViewModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AnnotationPalette.colors, id: \.name) { entry in
                let selected = model.annotationColor == entry.color
                Button {
                    model.annotationColor = entry.color
                    model.onColorPicked?(entry.color)
                } label: {
                    Circle()
                        .fill(Color(.sRGB, red: entry.color.red, green: entry.color.green,
                                    blue: entry.color.blue))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.9 : 0.2),
                                                       lineWidth: selected ? 2 : 1))
                }
                .buttonStyle(.plain)
                .help(entry.name)
                .accessibilityLabel(entry.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
