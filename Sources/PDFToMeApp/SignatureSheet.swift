import AppKit
import DocKit
import PDFToMeCore
import SwiftUI
import UniformTypeIdentifiers

/// Die zuletzt benutzte Unterschrift. Nur im Arbeitsspeicher, bis die App beendet wird (PRIVACY.md).
@MainActor
enum SignatureMemory {
    static var last: SignatureArtwork?
}

/// Dialog „Unterschrift“: zeichnen, aus einem Bild oder die zuletzt benutzte. Platziert wird danach auf der Seite.
struct SignatureSheet: View {
    enum Mode: Hashable { case last, draw, image }

    /// Strichstärke auf der Zeichenfläche in Punkt.
    private static let lineWidth: CGFloat = 2.5
    private static let padSize = CGSize(width: 480, height: 180)

    let onPlace: (SignatureArtwork) -> Void
    let onCancel: () -> Void

    @State private var mode: Mode = SignatureMemory.last == nil ? .draw : .last
    @State private var strokes: [[CGPoint]] = []
    @State private var isBlue = false
    @State private var image: SignatureImage?
    @State private var removesPaper = true
    @State private var imageArtwork: SignatureArtwork?
    @State private var problem: String?

    private var color: CGColor {
        isBlue ? CGColor(srgbRed: 0.05, green: 0.15, blue: 0.6, alpha: 1) : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    }

    private var artwork: SignatureArtwork? {
        switch mode {
        case .last: SignatureMemory.last
        case .draw: try? SignatureArtwork(strokes: strokes, color: color, lineWidth: Self.lineWidth)
        case .image: imageArtwork
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(loc("Unterschrift hinzufügen", "Add Signature")).font(.headline)
            Text(loc("Die Unterschrift ist ein Bild auf der Seite, keine digitale Signatur mit Zertifikat. PDF to me "
                     + "behält sie nur im Arbeitsspeicher, bis Sie die App beenden.",
                     "The signature is an image on the page, not a digital signature with a certificate. PDF to me "
                     + "keeps it in memory only, until you quit the app."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker(loc("Art", "Type"), selection: $mode) {
                if SignatureMemory.last != nil { Text(loc("Zuletzt verwendet", "Last Used")).tag(Mode.last) }
                Text(loc("Zeichnen", "Draw")).tag(Mode.draw)
                Text(loc("Bild", "Image")).tag(Mode.image)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch mode {
                case .last: ArtworkPreview(artwork: SignatureMemory.last)
                case .draw: SignaturePad(strokes: $strokes, color: color, lineWidth: Self.lineWidth)
                case .image: ArtworkPreview(artwork: imageArtwork)
                }
            }
            .frame(width: Self.padSize.width, height: Self.padSize.height)
            .overlay { if mode == .image, imageArtwork == nil { emptyImage } }
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.4)))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            controls.frame(minHeight: 24)

            HStack {
                Spacer()
                Button(loc("Abbrechen", "Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(loc("Auf der Seite platzieren", "Place on Page")) {
                    if let artwork { onPlace(artwork) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(artwork == nil)
            }
        }
        // Feste Breite: Ohne sie wird das Fenster des Dialogs viel zu hoch.
        .frame(width: Self.padSize.width)
        .padding(20)
        .onChange(of: removesPaper) { updateImage() }
    }

    @ViewBuilder private var controls: some View {
        switch mode {
        case .last:
            EmptyView()
        case .draw:
            HStack {
                Picker(loc("Farbe", "Color"), selection: $isBlue) {
                    Text(loc("Schwarz", "Black")).tag(false)
                    Text(loc("Blau", "Blue")).tag(true)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .fixedSize()
                Spacer()
                Button(loc("Letzten Strich löschen", "Delete Last Stroke")) { strokes.removeLast() }
                    .disabled(strokes.isEmpty)
                Button(loc("Alles löschen", "Clear")) { strokes = [] }
                    .disabled(strokes.isEmpty)
            }
        case .image:
            HStack {
                Toggle(loc("Papierhintergrund entfernen", "Remove paper background"), isOn: $removesPaper)
                    .disabled(image == nil || image?.hasTransparency == true)
                Spacer()
                Button(loc("Bild wählen …", "Choose Image…"), action: chooseImage)
            }
        }
    }

    private var emptyImage: some View {
        Text(problem ?? loc("Am besten geht dunkle Tinte auf hellem Papier.", "Dark ink on light paper works best."))
            .font(.callout)
            // Die Fläche ist immer weiß, auch im Dunkelmodus.
            .foregroundStyle(Color(white: 0.35))
            .multilineTextAlignment(.center)
            .padding()
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = loc("Wählen", "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let loaded = try SignatureImage(url: url)
            image = loaded
            // Schon freigestellt: nichts zu entfernen.
            removesPaper = !loaded.hasTransparency
            updateImage()
        } catch {
            image = nil
            imageArtwork = nil
            problem = error.localizedDescription
        }
    }

    private func updateImage() {
        guard let image else { return }
        do {
            imageArtwork = try image.artwork(removingBackground: removesPaper)
            problem = nil
        } catch {
            imageArtwork = nil
            problem = error.localizedDescription
        }
    }
}

// MARK: - Zeichenfläche

private struct SignaturePad: NSViewRepresentable {
    @Binding var strokes: [[CGPoint]]
    let color: CGColor
    let lineWidth: CGFloat

    func makeNSView(context: Context) -> SignaturePadView { SignaturePadView() }

    func updateNSView(_ view: SignaturePadView, context: Context) {
        view.strokes = strokes
        view.color = color
        view.lineWidth = lineWidth
        view.onChange = { strokes = $0 }
        view.needsDisplay = true
    }
}

/// Weiße Fläche mit Grundlinie. Koordinaten mit Ursprung unten links, wie `SignatureArtwork` sie erwartet.
final class SignaturePadView: NSView {
    var strokes: [[CGPoint]] = []
    var color = CGColor(gray: 0, alpha: 1)
    var lineWidth: CGFloat = 2.5
    var onChange: (([[CGPoint]]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(loc("Zeichenfläche für die Unterschrift", "Drawing area for the signature"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        strokes.append([point(event)])
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !strokes.isEmpty else { return }
        let point = point(event)
        if let last = strokes[strokes.count - 1].last, hypot(point.x - last.x, point.y - last.y) < 1 { return }
        strokes[strokes.count - 1].append(point)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { onChange?(strokes) }

    /// Über den Rand hinaus gezeichnet: am Rand bleiben, wie auf dem Papier zu sehen.
    private func point(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let area = bounds.insetBy(dx: lineWidth, dy: lineWidth)
        return CGPoint(x: min(max(point.x, area.minX), area.maxX), y: min(max(point.y, area.minY), area.maxY))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.setFillColor(CGColor(gray: 0.8, alpha: 1))
        context.fill(CGRect(x: 24, y: 50, width: bounds.width - 48, height: 1))
        SignatureArtwork.draw(strokes, color: color, lineWidth: lineWidth, in: context)
    }
}

private struct ArtworkPreview: NSViewRepresentable {
    let artwork: SignatureArtwork?

    func makeNSView(context: Context) -> ArtworkView { ArtworkView() }

    func updateNSView(_ view: ArtworkView, context: Context) {
        view.artwork = artwork
        view.needsDisplay = true
    }

    final class ArtworkView: NSView {
        var artwork: SignatureArtwork?

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(bounds)
            guard let artwork else { return }
            let area = bounds.insetBy(dx: 16, dy: 16)
            let scale = min(area.width / artwork.size.width, area.height / artwork.size.height)
            let size = CGSize(width: artwork.size.width * scale, height: artwork.size.height * scale)
            artwork.draw(in: CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                    width: size.width, height: size.height), context: context)
        }
    }
}
