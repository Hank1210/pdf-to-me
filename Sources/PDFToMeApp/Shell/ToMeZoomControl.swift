import SwiftUI

/// Zoom in der Statusleiste: kleiner, Stufe wählen, größer. Texte, Werte und Aktionen liefert die App; so passt es auch
/// zu Ansichten, die ihren Zoom selbst verwalten.
struct ToMeZoomControl: View {
    struct Texts {
        let zoom: String
        let zoomIn: String
        let zoomOut: String
        let fit: String
    }

    let level: Double
    let steps: [Double]
    let canZoomIn: Bool
    let canZoomOut: Bool
    let texts: Texts
    let zoomIn: () -> Void
    let zoomOut: () -> Void
    let fit: () -> Void
    let use: (Double) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: zoomOut) { Label(texts.zoomOut, systemImage: "minus.magnifyingglass") }
                .help(texts.zoomOut)
                .disabled(!canZoomOut)
            Menu {
                Button(texts.fit, action: fit)
                Divider()
                ForEach(steps, id: \.self) { step in
                    Button { use(step) } label: { Text(verbatim: Self.percent(step)) }
                }
            } label: {
                Text(verbatim: Self.percent(level)).monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(minWidth: 48)
            .help(texts.zoom)
            .accessibilityLabel(texts.zoom)
            .accessibilityValue(Self.percent(level))
            Button(action: zoomIn) { Label(texts.zoomIn, systemImage: "plus.magnifyingglass") }
                .help(texts.zoomIn)
                .disabled(!canZoomIn)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .fixedSize()
    }

    static func percent(_ level: Double) -> String { "\(Int((level * 100).rounded())) %" }
}
