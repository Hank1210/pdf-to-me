import CoreGraphics

/// Eine Unterschrift, die gerade platziert wird und noch nicht im Plan steht: Stelle und Größe in Seitenkoordinaten.
/// Sie steht in der Anzeige aufrecht, behält ihr Seitenverhältnis und bleibt auf der Seite.
public struct SignaturePlacement: Equatable, Sendable {
    /// Kleinste Länge der längeren Seite in Punkt.
    public static let minimumLength: CGFloat = 24

    public let artwork: SignatureArtwork
    /// Der sichtbare Bereich der Seite.
    public private(set) var box: CGRect
    /// Die Drehung, mit der die Seite angezeigt wird.
    public private(set) var rotation: Rotation
    public private(set) var rect: CGRect

    /// Übliche Größe einer Unterschrift, mittig um einen Punkt der Seite.
    public init(_ artwork: SignatureArtwork, center: CGPoint, box: CGRect, rotation: Rotation) {
        self.artwork = artwork
        self.box = box
        self.rotation = rotation
        let shown = Self.turned(box.size, rotation)
        let scale = min(min(180, shown.width * 0.4) / artwork.size.width,
                        min(90, shown.height * 0.25) / artwork.size.height)
        let size = CGSize(width: artwork.size.width * scale, height: artwork.size.height * scale)
        rect = CGRect(origin: center, size: Self.turned(size, rotation))
        move(centerTo: center)
    }

    public var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    public mutating func move(centerTo center: CGPoint) {
        let x = min(max(center.x - rect.width / 2, box.minX), box.maxX - rect.width)
        let y = min(max(center.y - rect.height / 2, box.minY), box.maxY - rect.height)
        rect.origin = CGPoint(x: x, y: y)
    }

    /// Auf eine andere Seite, oder dieselbe Seite wurde gedreht. Die angezeigte Größe bleibt, soweit sie passt.
    public mutating func move(centerTo center: CGPoint, box: CGRect, rotation: Rotation) {
        let size = Self.turned(Self.turned(rect.size, self.rotation), rotation)
        self.box = box
        self.rotation = rotation
        let scale = min(1, box.width / size.width, box.height / size.height)
        rect.size = CGSize(width: size.width * scale, height: size.height * scale)
        move(centerTo: center)
    }

    /// Zieht eine Ecke zu einem Punkt; die gegenüberliegende Ecke `anchor` bleibt stehen.
    public mutating func resize(anchor: CGPoint, to point: CGPoint) {
        let (left, down) = (anchor.x > rect.midX, anchor.y > rect.midY)
        // Hinter die feste Ecke gezogen: so klein wie möglich, nicht gespiegelt.
        let width = max(0, left ? anchor.x - point.x : point.x - anchor.x)
        let height = max(0, down ? anchor.y - point.y : point.y - anchor.y)
        let room = CGSize(width: left ? anchor.x - box.minX : box.maxX - anchor.x,
                          height: down ? anchor.y - box.minY : box.maxY - anchor.y)
        let largest = min(room.width / rect.width, room.height / rect.height)
        let smallest = Self.minimumLength / max(rect.width, rect.height)
        let scale = min(max(width / rect.width, height / rect.height, smallest), largest)
        let size = CGSize(width: rect.width * scale, height: rect.height * scale)
        rect = CGRect(x: left ? anchor.x - size.width : anchor.x, y: down ? anchor.y - size.height : anchor.y,
                      width: size.width, height: size.height)
    }

    private static func turned(_ size: CGSize, _ rotation: Rotation) -> CGSize {
        rotation == .quarter || rotation == .threeQuarters ? CGSize(width: size.height, height: size.width) : size
    }
}
