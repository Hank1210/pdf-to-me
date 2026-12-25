import CoreGraphics
import XCTest
@testable import PDFToMeCore

final class SignaturePlacementTests: XCTestCase {
    private let box = CGRect(x: 50, y: 80, width: 400, height: 600)

    /// Seitenverhältnis 2:1.
    private func artwork() throws -> SignatureArtwork {
        try SignatureArtwork(strokes: [[CGPoint(x: 10, y: 10), CGPoint(x: 190, y: 90)]],
                             color: CGColor(gray: 0, alpha: 1), lineWidth: 10)
    }

    func testStartsUprightInUsualSizeOnThePage() throws {
        for rotation in Rotation.allCases {
            let placement = SignaturePlacement(try artwork(), center: CGPoint(x: 250, y: 380), box: box, rotation: rotation)
            let turned = rotation == .quarter || rotation == .threeQuarters
            XCTAssertEqual(placement.rect.width / placement.rect.height, turned ? 0.5 : 2, accuracy: 0.001)
            XCTAssertEqual(placement.center.x, 250, accuracy: 0.001)
            XCTAssertEqual(placement.center.y, 380, accuracy: 0.001)
            XCTAssertLessThanOrEqual(max(placement.rect.width, placement.rect.height), 180.001)
        }
        let corner = SignaturePlacement(try artwork(), center: .zero, box: box, rotation: .none)
        XCTAssertEqual(corner.rect.origin, box.origin)
    }

    func testMovingStaysOnThePage() throws {
        var placement = SignaturePlacement(try artwork(), center: CGPoint(x: 250, y: 380), box: box, rotation: .none)
        let size = placement.rect.size
        for point in [CGPoint(x: -900, y: 5_000), CGPoint(x: 900, y: -900), CGPoint(x: 200, y: 300)] {
            placement.move(centerTo: point)
            XCTAssertTrue(box.insetBy(dx: -0.001, dy: -0.001).contains(placement.rect))
            XCTAssertEqual(placement.rect.size, size)
        }
        XCTAssertEqual(placement.center, CGPoint(x: 200, y: 300))
    }

    func testResizingKeepsAspectAnchorAndPage() throws {
        for (right, up) in [(true, true), (true, false), (false, true), (false, false)] {
            for pull in [-500, -40, 30, 2_000] as [CGFloat] {
                var placement = SignaturePlacement(try artwork(), center: CGPoint(x: 250, y: 380), box: box, rotation: .none)
                let old = placement.rect
                // Die gezogene Ecke; gegenüber liegt die feste.
                let corner = CGPoint(x: right ? old.maxX : old.minX, y: up ? old.maxY : old.minY)
                let anchor = CGPoint(x: right ? old.minX : old.maxX, y: up ? old.minY : old.maxY)
                placement.resize(anchor: anchor, to: CGPoint(x: corner.x + (right ? pull : -pull), y: corner.y))
                let rect = placement.rect
                XCTAssertEqual(rect.width / rect.height, 2, accuracy: 0.001)
                XCTAssertEqual(right ? rect.minX : rect.maxX, anchor.x, accuracy: 0.001)
                XCTAssertEqual(up ? rect.minY : rect.maxY, anchor.y, accuracy: 0.001)
                XCTAssertTrue(box.insetBy(dx: -0.001, dy: -0.001).contains(rect))
                XCTAssertGreaterThanOrEqual(rect.width, SignaturePlacement.minimumLength - 0.001)
                if pull == 30 { XCTAssertEqual(rect.width, old.width + 30, accuracy: 0.001) }
            }
        }
    }

    func testOtherPageAndTurnedPageKeepTheShownSize() throws {
        var placement = SignaturePlacement(try artwork(), center: CGPoint(x: 250, y: 380), box: box, rotation: .none)
        let size = placement.rect.size
        placement.move(centerTo: placement.center, box: box, rotation: .quarter)
        XCTAssertEqual(placement.rect.size, CGSize(width: size.height, height: size.width))
        XCTAssertEqual(placement.center, CGPoint(x: 250, y: 380))
        placement.move(centerTo: CGPoint(x: 20, y: 20), box: CGRect(x: 0, y: 0, width: 80, height: 60), rotation: .none)
        XCTAssertEqual(placement.rect.width / placement.rect.height, 2, accuracy: 0.001)
        XCTAssertTrue(CGRect(x: -0.001, y: -0.001, width: 80.002, height: 60.002).contains(placement.rect))
    }
}
