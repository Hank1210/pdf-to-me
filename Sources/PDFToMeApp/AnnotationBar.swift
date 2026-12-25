import DocKit
import PDFToMeCore
import SwiftUI

/// Die Leiste über der Seite, solange Anmerkungen bearbeitet werden: Werkzeug, Farbe, Fertig.
struct AnnotationBar: View {
    @Bindable var model: DocumentViewModel
    let done: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Picker(loc("Werkzeug", "Tool"), selection: $model.annotationTool) {
                ForEach(AnnotationTool.allCases) { tool in
                    Image(systemName: tool.symbol)
                        .help(tool.label)
                        .accessibilityLabel(tool.label)
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Divider().frame(height: 18)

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
