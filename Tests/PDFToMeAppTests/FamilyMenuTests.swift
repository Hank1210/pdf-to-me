import ToMeKit
import XCTest
@testable import PDFToMeApp

@MainActor
final class FamilyMenuTests: XCTestCase {
    func testMainMenuHasTheFamilyMenuWithAllApps() throws {
        _ = NSApplication.shared
        let menu = try XCTUnwrap(MainMenu.make().items.compactMap { $0.submenu as? ToMeFamilyNSMenu }.first)
        XCTAssertEqual(menu.items.count, ToMeApp.all.count)
    }
}
