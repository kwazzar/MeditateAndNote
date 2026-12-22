//
//  ReflectionToolTests.swift
//  MeditateAndNoteTests
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class ReflectionToolTests: XCTestCase {
    private let before = Date(timeIntervalSince1970: 1_760_000_000)

    func testPracticeSummaryExcludesCurrentSessionAndBoundsWindowTo30Days() async throws {
        let manager = CoreDataManager(inMemory: true)
        let sessions = CoreDataSessionStore(manager: manager)
        let currentSessionID = SessionID()
        let windowStart = before.addingTimeInterval(-30 * 24 * 60 * 60)

        await sessions.save(makeSession(at: windowStart, seconds: 61))
        await sessions.save(makeSession(at: before.addingTimeInterval(-1), seconds: 59))
        await sessions.save(makeSession(at: windowStart.addingTimeInterval(-1), seconds: 600))
        await sessions.save(makeSession(at: before, seconds: 600))
        await sessions.save(makeSession(id: currentSessionID, at: before.addingTimeInterval(-60), seconds: 600))

        let streaks = StubStreakActivityStore(snapshot: StreakSnapshot(
            activities: [], currentStreak: 7, longestStreak: 9
        ))
        let practice = CoreDataPracticeHistoryProvider(sessions: sessions, streaks: streaks)
        let reflections = SavedReflectionHistorySpy()
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: practice,
            reflectionHistory: reflections,
            sessionID: currentSessionID,
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )

        let result = try await coordinator.execute(ReflectionToolRequest(
            callID: "summary-call",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 1))
        ))

        XCTAssertEqual(result, .practiceSummary(PracticeSummary(
            sessionCount: 2,
            totalMinutes: 2,
            currentStreakDays: 7
        )))
        let reflectionCallCount = await reflections.callCount
        XCTAssertEqual(reflectionCallCount, 0)
    }

    func testFindReflectionsReadsOnlySavedReflectionNotes() async throws {
        let newestOrdinaryNote = Note(title: "Calm but ordinary", content: "not linked", date: before)
        let savedNewer = Note(title: "Evening scan", content: "I felt calm afterwards", date: before.addingTimeInterval(-60))
        let savedOlder = Note(title: "Calm morning", content: "A quiet start", date: before.addingTimeInterval(-120))
        let missingNoteID = NoteID()
        let conversations = [
            try savedConversation(noteID: savedNewer.id),
            try savedConversation(noteID: savedOlder.id),
            try savedConversation(noteID: missingNoteID),
            ReflectionConversation(meditationSessionID: SessionID(), meditationSnapshot: snapshot())
        ]
        let history = await makeSavedHistory(
            notes: [newestOrdinaryNote, savedNewer, savedOlder],
            conversations: conversations
        )
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: PracticeHistorySpy(),
            reflectionHistory: history,
            sessionID: SessionID(),
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )

        let result = try await coordinator.execute(ReflectionToolRequest(
            callID: "find-call",
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(query: "calm", limit: 3))
        ))

        guard case let .reflections(excerpts) = result else {
            return XCTFail("expected reflection excerpts, got \(result)")
        }
        XCTAssertEqual(excerpts.map(\.noteID), [savedNewer.id, savedOlder.id])
        XCTAssertFalse(excerpts.contains { $0.noteID == newestOrdinaryNote.id || $0.noteID == missingNoteID })
    }

    func testFindReflectionsCapsResultsAtThreeAndTextAt500Characters() async throws {
        let longText = String(repeating: "a", count: 600)
        let notes = (0..<4).map { index in
            Note(
                title: NoteTitle("Reflection \(index)"),
                content: NoteContent(longText),
                date: before.addingTimeInterval(TimeInterval(-index))
            )
        }
        let history = await makeSavedHistory(
            notes: notes,
            conversations: try notes.map { try savedConversation(noteID: $0.id) }
        )
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: PracticeHistorySpy(),
            reflectionHistory: history,
            sessionID: SessionID(),
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )
        let tooLongQuery = String(repeating: "a", count: 120) + "b"

        let result = try await coordinator.execute(ReflectionToolRequest(
            callID: "bounded-find-call",
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(query: tooLongQuery, limit: 99))
        ))

        guard case let .reflections(excerpts) = result else {
            return XCTFail("expected reflection excerpts, got \(result)")
        }
        XCTAssertEqual(excerpts.count, 3)
        XCTAssertEqual(excerpts.map(\.noteID), notes.prefix(3).map(\.id))
        XCTAssertEqual(excerpts.map(\.text.count), [500, 500, 500])

        let lowerBoundResult = try await coordinator.execute(ReflectionToolRequest(
            callID: "lower-bound-find-call",
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(query: nil, limit: 0))
        ))
        guard case let .reflections(lowerBoundExcerpts) = lowerBoundResult else {
            return XCTFail("expected reflection excerpts, got \(lowerBoundResult)")
        }
        XCTAssertEqual(lowerBoundExcerpts.count, 1)
    }

    func testValidRawPracticeSummaryArgumentsReachProvider() async throws {
        let practice = PracticeHistorySpy()
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: practice,
            reflectionHistory: SavedReflectionHistorySpy(),
            sessionID: SessionID(),
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )
        let payloads = [
            #"{"callID":"summary-empty","tool":"practiceSummary","arguments":{}}"#,
            #"{"callID":"summary-fixed","tool":"practiceSummary","arguments":{"daysBack":30}}"#
        ]

        for json in payloads {
            let request = try ReflectionToolCoordinator.decodeRequest(from: Data(json.utf8))
            XCTAssertEqual(request.arguments, .practiceSummary(PracticeSummaryQuery(daysBack: 30)))
            let result = try await coordinator.execute(request)
            XCTAssertEqual(result, .practiceSummary(PracticeSummary(
                sessionCount: 0,
                totalMinutes: 0,
                currentStreakDays: 0
            )))
        }
        let practiceCallCount = await practice.callCount
        XCTAssertEqual(practiceCallCount, 2)
    }

    func testValidRawFindReflectionsArgumentsReachProvider() async throws {
        let note = Note(title: "Calm morning", content: "A quiet start", date: before)
        let history = await makeSavedHistory(
            notes: [note],
            conversations: [try savedConversation(noteID: note.id)]
        )
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: PracticeHistorySpy(),
            reflectionHistory: history,
            sessionID: SessionID(),
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )
        let json = #"{"callID":"find-call","tool":"findReflections","arguments":{"query":"calm","limit":1},"thoughtSignature":"opaque-signature"}"#

        let request = try ReflectionToolCoordinator.decodeRequest(from: Data(json.utf8))
        XCTAssertEqual(request.arguments, .findReflections(FindReflectionsQuery(query: "calm", limit: 1)))
        XCTAssertEqual(request.thoughtSignature, "opaque-signature")
        let result = try await coordinator.execute(request)

        XCTAssertEqual(result, .reflections([ReflectionExcerpt(
            noteID: note.id,
            title: "Calm morning",
            date: before,
            text: "A quiet start"
        )]))
    }

    func testUnknownToolOrMalformedArgumentsAreRejected() async {
        let reflections = SavedReflectionHistorySpy()
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: PracticeHistorySpy(),
            reflectionHistory: reflections,
            sessionID: SessionID(),
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )

        await assertProtocolInvalid("""
        {"callID":"","tool":"practiceSummary","arguments":{"daysBack":30}}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"deleteNote","arguments":{}}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":"30"}}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":true}}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":29}}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":null}}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":30},"extra":true}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":30},"thoughtSignature":""}
        """, coordinator: coordinator)
        await assertProtocolInvalid("""
        {"callID":"call","tool":"practiceSummary","arguments":{"daysBack":30},"thoughtSignature":42}
        """, coordinator: coordinator)

        do {
            _ = try await coordinator.execute(ReflectionToolRequest(
                callID: "mismatched-call",
                tool: .practiceSummary,
                arguments: .findReflections(FindReflectionsQuery(query: nil, limit: 1))
            ))
            XCTFail("mismatched tool and arguments must be rejected")
        } catch ReflectionGenerationError.protocolInvalid(_) {
            // Expected.
        } catch {
            XCTFail("expected protocolInvalid, got \(error)")
        }
        let reflectionCallCount = await reflections.callCount
        XCTAssertEqual(reflectionCallCount, 0)
    }

    func testInjectedSourceNoteIDDoesNotReachPersistence() async {
        let reflections = SavedReflectionHistorySpy()
        let practice = PracticeHistorySpy()
        let coordinator = ReflectionToolCoordinator(
            practiceHistory: practice,
            reflectionHistory: reflections,
            sessionID: SessionID(),
            now: { Date(timeIntervalSince1970: 1_760_000_000) }
        )
        let injectedID = UUID().uuidString

        await assertProtocolInvalid("""
        {"callID":"injection-call","tool":"findReflections","arguments":{"query":"calm","limit":1,"noteID":"\(injectedID)"}}
        """, coordinator: coordinator)

        let reflectionCallCount = await reflections.callCount
        let practiceCallCount = await practice.callCount
        XCTAssertEqual(reflectionCallCount, 0)
        XCTAssertEqual(practiceCallCount, 0)
    }

    private func makeSession(
        id: SessionID = SessionID(),
        at date: Date,
        seconds: TimeInterval
    ) -> MeditationSession {
        MeditationSession(
            id: id,
            meditationId: MeditationID(rawValue: "body-scan"),
            completedAt: date,
            duration: SessionDuration(seconds: seconds)
        )
    }

    private func snapshot() -> ReflectionMeditationSnapshot {
        ReflectionMeditationSnapshot(
            meditationID: "body-scan",
            title: "Body Scan",
            category: "mindfulness",
            completedAt: before,
            durationSeconds: 600
        )
    }

    private func savedConversation(noteID: NoteID) throws -> ReflectionConversation {
        var conversation = ReflectionConversation(
            meditationSessionID: SessionID(),
            meditationSnapshot: snapshot()
        )
        try conversation.setProposal(body: "Draft for note")
        try conversation.markSaved(noteID: noteID)
        return conversation
    }

    private func makeSavedHistory(
        notes: [Note],
        conversations: [ReflectionConversation]
    ) async -> SavedReflectionHistoryProvider {
        let store = InMemoryReflectionConversationStore(seedConversations: conversations)
        let notesManager = NoteManager(
            local: InMemoryNoteDataSource(seedNotes: notes),
            eventBus: DomainEventBus()
        )
        await notesManager.refresh()
        return SavedReflectionHistoryProvider(reflections: ReflectionManager(
            store: store,
            notes: notesManager
        ))
    }

    private func assertProtocolInvalid(
        _ json: String,
        coordinator: ReflectionToolCoordinator,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            let request = try ReflectionToolCoordinator.decodeRequest(from: Data(json.utf8))
            _ = try await coordinator.execute(request)
            XCTFail("expected protocolInvalid for \(json)", file: file, line: line)
        } catch ReflectionGenerationError.protocolInvalid(_) {
            // Expected.
        } catch {
            XCTFail("expected protocolInvalid, got \(error)", file: file, line: line)
        }
    }
}

private final class StubStreakActivityStore: StreakActivityStore {
    private let snapshot: StreakSnapshot?

    init(snapshot: StreakSnapshot?) {
        self.snapshot = snapshot
    }

    func load() -> StreakSnapshot? { snapshot }
    func save(_ snapshot: StreakSnapshot) async {}
}

private actor PracticeHistorySpy: PracticeHistoryProvidable {
    private(set) var callCount = 0

    func summary(excludingSessionID: SessionID, before: Date, daysBack: Int) async throws -> PracticeSummary {
        callCount += 1
        return PracticeSummary(sessionCount: 0, totalMinutes: 0, currentStreakDays: 0)
    }
}

private actor SavedReflectionHistorySpy: SavedReflectionHistoryProvidable {
    private(set) var callCount = 0

    func find(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt] {
        callCount += 1
        return []
    }
}
