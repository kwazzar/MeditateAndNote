//
//  ReflectionScopeTests.swift
//  MeditateAndNoteTests
//
//  Locks the production wiring: the scope reacts only to `.noteDeleted`
//  (deleting exactly the conversations linked to that note), and its
//  generator is the cloud service behind the endpoint gate — never a
//  silent fallback provider.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

@MainActor
final class ReflectionScopeTests: XCTestCase {

    private let snapshot = ReflectionMeditationSnapshot(
        meditationID: "body-scan",
        title: "Body Scan",
        category: "Mindfulness",
        completedAt: .now,
        durationSeconds: 600
    )

    private func makeScope(
        store: any ReflectionConversationStore = InMemoryReflectionConversationStore(),
        endpoint: String = "https://reflection.example/api/reflection"
    ) -> ReflectionScope {
        let manager = CoreDataManager(inMemory: true)
        return ReflectionScope(
            notes: NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus()),
            store: store,
            sessions: CoreDataSessionStore(manager: manager),
            streaks: CoreDataStreakStore(manager: manager),
            endpoint: endpoint,
            tokenProvider: StubReflectionTokenProvider()
        )
    }

    private func savedConversation(sessionID: SessionID, noteID: NoteID) throws -> ReflectionConversation {
        var conversation = ReflectionConversation(
            meditationSessionID: sessionID,
            meditationSnapshot: snapshot
        )
        try conversation.setProposal(body: "Draft for note")
        try conversation.markSaved(noteID: noteID)
        return conversation
    }

    // MARK: - Event routing

    func testScopeHandlesOnlyNoteDeleted() {
        let note = Note()
        let noteID = note.id
        let session = MeditationSession(
            meditationId: MeditationID(rawValue: "1"),
            completedAt: .now,
            duration: SessionDuration(seconds: 60)
        )

        XCTAssertTrue(ReflectionScope.handles(.noteDeleted(noteID)))

        XCTAssertFalse(ReflectionScope.handles(.noteCreated(note)))
        XCTAssertFalse(ReflectionScope.handles(.noteUpdated(note)))
        XCTAssertFalse(ReflectionScope.handles(.meditationCompleted(session)))
        XCTAssertFalse(ReflectionScope.handles(.meditationStarted(MeditationID(rawValue: "1"))))
        XCTAssertFalse(ReflectionScope.handles(.aiDraftGenerated(noteID: noteID, sessionID: UUID())))
        XCTAssertFalse(ReflectionScope.handles(.aiDraftMetric(event: .generationStarted(warmCold: true))))
        XCTAssertFalse(ReflectionScope.handles(.noteInsightsUpdated([noteID])))
        XCTAssertFalse(ReflectionScope.handles(.subscriptionChanged(.none)))
        XCTAssertFalse(ReflectionScope.handles(.bookImported(format: .epub)))
        XCTAssertFalse(ReflectionScope.handles(.readerOpened(bookID: BookID(rawValue: UUID()))))
        XCTAssertFalse(ReflectionScope.handles(.bookmarkCreated(type: .page)))
        XCTAssertFalse(ReflectionScope.handles(.streakExtended(currentDays: 3)))
        XCTAssertFalse(ReflectionScope.handles(.streakBroken(previousDays: 3)))
    }

    func testNoteDeletedDeletesOnlyLinkedReflectionConversation() async throws {
        let deletedNoteID = NoteID(rawValue: UUID())
        let keptNoteID = NoteID(rawValue: UUID())
        let linked = try savedConversation(sessionID: SessionID(rawValue: UUID()), noteID: deletedNoteID)
        let otherSaved = try savedConversation(sessionID: SessionID(rawValue: UUID()), noteID: keptNoteID)
        let unsaved = ReflectionConversation(
            meditationSessionID: SessionID(rawValue: UUID()),
            meditationSnapshot: snapshot
        )
        let store = InMemoryReflectionConversationStore(seedConversations: [linked, otherSaved, unsaved])
        let scope = makeScope(store: store)

        await scope.handle(.noteDeleted(deletedNoteID))

        let linkedAfter = try await store.fetch(id: linked.id)
        let otherAfter = try await store.fetch(id: otherSaved.id)
        let unsavedAfter = try await store.fetch(id: unsaved.id)
        XCTAssertNil(linkedAfter, "the conversation linked to the deleted note is deleted")
        XCTAssertNotNil(otherAfter, "conversations linked to other notes stay")
        XCTAssertNotNil(unsavedAfter, "the unsaved conversation stays")
    }

    // MARK: - Generator selection (cloud default, endpoint gate)

    func testFactoryUsesCloudGeneratorWhenEndpointConfigured() {
        let scope = makeScope(endpoint: "https://reflection.example/api/reflection")

        XCTAssertTrue(scope.generator is CloudReflectionService)
    }

    func testFactoryIsUnavailableWhenEndpointIsEmpty() async throws {
        let scope = makeScope(endpoint: "")
        let request = ReflectionGenerationRequest(
            conversationID: UUID(),
            snapshot: snapshot,
            mode: .followUp,
            messages: [],
            toolTraces: [],
            modelFollowUpCount: 0
        )

        do {
            for try await _ in scope.generator.stream(request) {
                XCTFail("no event is expected from an unconfigured endpoint")
            }
            XCTFail("expected a typed unavailability failure")
        } catch let error as ReflectionGenerationError {
            XCTAssertEqual(error, .unavailable)
        }
    }
}

// MARK: - Test double

private struct StubReflectionTokenProvider: ReflectionAuthTokenProviding {
    func token() async throws -> String { "stub-token" }
}
