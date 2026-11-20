import AppKit

/// Text einer Notiz oder eines Kommentars an einer Stelle der Seite, zum Lesen.
struct AnnotationComment {
    var author: String?
    var text: String
    /// Fläche der Anmerkung in Seitenkoordinaten, daran zeigt das Fenster.
    var bounds: CGRect
}

/// Kleines Fenster mit dem Text eines Kommentars. Eigene Anzeige statt der Popups von PDFKit: Die zeigen auf
/// kopierten Seiten oft keinen Text (ARCHITECTURE.md, 20.11.2026).
final class CommentViewController: NSViewController {
    private let comment: AnnotationComment
    private static let width: CGFloat = 320
    private static let maxTextHeight: CGFloat = 320

    init(_ comment: AnnotationComment) {
        self.comment = comment
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        if let author = comment.author {
            let label = NSTextField(labelWithString: author)
            label.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label)
        }

        // Auswählbar und kopierbar, aber nicht bearbeitbar; lange Texte scrollen.
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 10))
        textView.string = comment.text
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 20
        let height = min(ceil(used) + 2, Self.maxTextHeight)
        textView.frame.size.height = max(used, height)

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = used > Self.maxTextHeight
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        stack.addArrangedSubview(scroll)
        view = stack
    }
}
