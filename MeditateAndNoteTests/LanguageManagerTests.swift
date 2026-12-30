import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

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

    func testPluralCategoryUkrainianRussian() {
        XCTAssertEqual(Plural.category(count: 1, language: "uk"), .one)
        XCTAssertEqual(Plural.category(count: 2, language: "uk"), .few)
        XCTAssertEqual(Plural.category(count: 5, language: "uk"), .many)
        XCTAssertEqual(Plural.category(count: 21, language: "ru"), .one)
        XCTAssertEqual(Plural.category(count: 11, language: "ru"), .many)
        XCTAssertEqual(Plural.category(count: 1, language: "en"), .one)
        XCTAssertEqual(Plural.category(count: 2, language: "en"), .other)
    }

    func testAIPromptLanguageCodeCodable() {
        let p = AIPrompt(instructions: "Test", noteID: NoteID(rawValue: UUID()), context: NoteContent("ctx"), languageCode: "uk")
        let data = try! JSONEncoder().encode(p)
        let decoded = try! JSONDecoder().decode(AIPrompt.self, from: data)
        XCTAssertEqual(decoded.languageCode, "uk")
    }

    func testAIPromptLegacyDecodeDefaultsToEnglish() {
        // Simulate old JSON without languageCode field
        let legacy = """
        {"instructions":"Test","noteID":"\(UUID().uuidString)","context":"ctx","maxSuggestions":5}
        """.data(using: .utf8)!
        let decoded = try! JSONDecoder().decode(AIPrompt.self, from: legacy)
        XCTAssertEqual(decoded.languageCode, "en")
    }

    func testAIDraftRemoteProtocolSystemInstructionsContainsLanguage() {
        let p = AIPrompt(instructions: "Test", noteID: NoteID(rawValue: UUID()), context: NoteContent("ctx"), languageCode: "uk")
        let sys = AIDraftRemoteProtocol.systemInstructions(for: p)
        XCTAssertTrue(sys.contains("Respond in Ukrainian."))
        let p2 = AIPrompt(instructions: "Test", noteID: NoteID(rawValue: UUID()), context: NoteContent("ctx"), languageCode: "ru")
        let sys2 = AIDraftRemoteProtocol.systemInstructions(for: p2)
        XCTAssertTrue(sys2.contains("Respond in Russian."))
        let p3 = AIPrompt(instructions: "Test", noteID: NoteID(rawValue: UUID()), context: NoteContent("ctx"), languageCode: "de")
        let sys3 = AIDraftRemoteProtocol.systemInstructions(for: p3)
        XCTAssertTrue(sys3.contains("Respond in English."))
    }

    func testAIDraftRemoteProtocolDefaultRequestLocalization() {
        XCTAssertEqual(AIDraftRemoteProtocol.defaultRequest(isGrounded: true, languageCode: "uk"), "Дай ідеї, як продовжити цю нотатку")
        XCTAssertEqual(AIDraftRemoteProtocol.defaultRequest(isGrounded: false, languageCode: "uk"), "Я ще нічого не написав — постав мені запитання, щоб почати")
        XCTAssertEqual(AIDraftRemoteProtocol.defaultRequest(isGrounded: true, languageCode: "ru"), "Дай идеи, как продолжить эту заметку")
        XCTAssertEqual(AIDraftRemoteProtocol.defaultRequest(isGrounded: true, languageCode: "en"), "Give me ideas to continue this note")
    }

    func testNoteInsightRemoteProtocolSystemInstructionsContainsLanguage() {
        let sys = NoteInsightRemoteProtocol.systemInstructions(languageCode: "uk")
        XCTAssertTrue(sys.contains("Respond in Ukrainian."))
        let sys2 = NoteInsightRemoteProtocol.systemInstructions(languageCode: "ru")
        XCTAssertTrue(sys2.contains("Respond in Russian."))
        let sys3 = NoteInsightRemoteProtocol.systemInstructions(languageCode: "de")
        XCTAssertTrue(sys3.contains("Respond in English."))
    }

    func testReflectionGenerationRequestLanguageCodeCodable() {
        let r = ReflectionGenerationRequest(
            conversationID: UUID(),
            snapshot: ReflectionMeditationSnapshot(meditationID: MeditationID(rawValue: UUID().uuidString), title: "t", category: "c", completedAt: Date(), durationSeconds: 60),
            mode: .followUp,
            messages: [],
            toolTraces: [],
            modelFollowUpCount: 0,
            languageCode: "uk"
        )
        let data = try! JSONEncoder().encode(r)
        let decoded = try! JSONDecoder().decode(ReflectionGenerationRequest.self, from: data)
        XCTAssertEqual(decoded.languageCode, "uk")
    }

    func testReflectionGenerationRequestLegacyDecodeDefaultsToEnglish() {
        let legacy = """
        {"conversationID":"\(UUID().uuidString)","snapshot":{"meditationID":"\(UUID().uuidString)","title":"t","category":"c","completedAt":0,"durationSeconds":60},"mode":"followUp","messages":[],"toolTraces":[],"modelFollowUpCount":0}
        """.data(using: .utf8)!
        let decoded = try! JSONDecoder().decode(ReflectionGenerationRequest.self, from: legacy)
        XCTAssertEqual(decoded.languageCode, "en")
    }

    func testUnknownStoredFallsBackToSystem() {
        defaults.set("xx", forKey: LanguageManager.storageKey)
        let m = LanguageManager(defaults: defaults, preferredLanguages: { ["uk-UA"] })
        XCTAssertEqual(m.selection, .system)
        XCTAssertEqual(m.resolvedCode, "uk")
    }
}
