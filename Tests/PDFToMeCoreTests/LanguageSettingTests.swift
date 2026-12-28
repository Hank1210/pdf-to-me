import DocKit
import PDFToMeCore
import XCTest

final class LanguageSettingTests: XCTestCase {
    private let suite = "PDFToMeLanguageTests"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testFollowsTheFirstSystemLanguage() {
        let setting = LanguageSetting(defaults: defaults)
        XCTAssertNil(setting.choice)
        XCTAssertEqual(setting.effective(preferred: ["de-AT", "en"]), .de)
        XCTAssertEqual(setting.effective(preferred: ["en-US", "de"]), .en)
        XCTAssertEqual(setting.effective(preferred: ["fr-FR", "de-DE"]), .en)
        XCTAssertEqual(setting.effective(preferred: []), .en)
    }

    func testChoiceIsRememberedAndCanBeTakenBack() {
        LanguageSetting(defaults: defaults).choice = .de
        let next = LanguageSetting(defaults: defaults)
        XCTAssertEqual(next.choice, .de)
        XCTAssertEqual(next.effective(preferred: ["fr"]), .de)
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String], ["de"])
        next.choice = nil
        XCTAssertNil(LanguageSetting(defaults: defaults).choice)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
    }
}
