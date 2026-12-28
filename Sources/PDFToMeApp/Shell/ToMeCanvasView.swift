import AppKit
import SwiftUI

/// Arbeitsfläche für Apps mit AppKit-Fenstern: der Inhalt und darüber, unten in der Mitte, die schwebende Leiste.
final class ToMeCanvasView: NSView {
    let bar: NSView

    init(content: NSView, bar: some View) {
        self.bar = FloatingHost(rootView: bar)
        super.init(frame: .zero)
        for part in [content, self.bar] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        // In schmalen Fenstern bekommt die Leiste weniger Breite, statt das Fenster aufzuziehen.
        self.bar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            self.bar.centerXAnchor.constraint(equalTo: centerXAnchor),
            self.bar.bottomAnchor.constraint(equalTo: bottomAnchor),
            self.bar.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -2 * ToMeTokens.spacing),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Über der Leiste gilt der normale Zeiger, nicht der des Inhalts darunter.
    private final class FloatingHost<Content: View>: NSHostingView<Content> {
        required init(rootView: Content) {
            super.init(rootView: rootView)
            sizingOptions = [.intrinsicContentSize]
            safeAreaRegions = []
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    }
}
