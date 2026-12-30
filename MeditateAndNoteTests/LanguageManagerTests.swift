import XCTest
@testable import MeditateAndNote

@MainActor
final class LanguageManagerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "LanguageManagerTests_\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        try await super.setUp()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func testResolvedCodeMapsSystem() {
        XCTAssertEqual(AppLanguage.system.resolvedCode(preferredLanguages: ["uk-UA"]), "uk")
        XCTAssertEqual(AppLanguage.system.resolvedCode(preferredLanguages: ["ru-RU", "en"]), "ru")
        XCTAssertEqual(AppLanguage.system.resolvedCode(preferredLanguages: ["pl-PL"]), "en")
        XCTAssertEqual(AppLanguage.system.resolvedCode(preferredLanguages: []), "en")
        XCTAssertEqual(AppLanguage.uk.resolvedCode(preferredLanguages: ["en"]), "uk")
    }

    func testSelectionPersists() {
        let m = LanguageManager(defaults: defaults, preferredLanguages: { ["en"] })
        m.selection = .ru
        XCTAssertEqual(defaults.string(forKey: "app.language"), "ru")
        let reloaded = LanguageManager(defaults: defaults, preferredLanguages: { ["en"] })
        XCTAssertEqual(reloaded.selection, .ru)
        XCTAssertEqual(reloaded.resolvedCode, "ru")
        XCTAssertEqual(reloaded.locale.identifier, "ru")
    }

    func testUnknownStoredFallsBackToSystem() {
        defaults.set("xx", forKey: LanguageManager.storageKey)
        let m = LanguageManager(defaults: defaults, preferredLanguages: { ["uk-UA"] })
        XCTAssertEqual(m.selection, .system)
        XCTAssertEqual(m.resolvedCode, "uk")
    }
}
