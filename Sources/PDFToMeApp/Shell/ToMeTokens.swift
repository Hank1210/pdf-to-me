import CoreGraphics

/// Maße des Fenster-Gerüsts, gleich in allen to-me-Apps. Farben kommen nur vom System.
enum ToMeTokens {
    static let minimumWindow = CGSize(width: 1100, height: 640)
    static let defaultWindow = CGSize(width: 1280, height: 800)
    static let minimumCanvasWidth: CGFloat = 480
    static let sidebarWidth: ClosedRange<CGFloat> = 180...320
    static let idealSidebarWidth: CGFloat = 200
    static let inspectorWidth: ClosedRange<CGFloat> = 260...400
    static let idealInspectorWidth: CGFloat = 280
    static let statusBarHeight: CGFloat = 26
    static let spacing: CGFloat = 8
}
