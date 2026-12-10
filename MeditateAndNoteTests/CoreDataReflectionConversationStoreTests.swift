//
//  CoreDataReflectionConversationStoreTests.swift
//  MeditateAndNoteTests
//
//  Round-trip persistence of ReflectionConversation through Core Data.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class CoreDataReflectionConversationStoreTests: XCTestCase {

    private var manager: CoreDataManager!
    private var sut: CoreDataReflectionConversationStore!

    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_760_000_060)
    private let t2 = Date(timeIntervalSince1970: 1_760_000_120)
    private let t3 = Date(timeIntervalSince1970: 1_760_000_180)

    override func setUp() {
        super.setUp()
        manager = CoreDataManager(inMemory: true)
        sut = CoreDataReflectionConversationStore(manager: manager)
    }

    override func tearDown() {
        sut = nil
        manager = nil
        super.tearDown()
    }

    private func makeConversation(sessionID: SessionID = SessionID()) -> ReflectionConversation {
        ReflectionConversation(
            meditationSessionID: sessionID,
            meditationSnapshot: ReflectionMeditationSnapshot(
                meditationID: "body-scan",
                title: "Body Scan",
                category: "mindfulness",
                completedAt: t0,
                durationSeconds: 600
            )
        )
    }

    private func makeSavedConversation(noteID: NoteID = NoteID()) throws -> ReflectionConversation {
        var conversation = makeConversation()
        try conversation.markSaved(noteID: noteID, at: t3)
        return conversation
    }

    func testSaveAndFetchReflectionRoundTripsMessagesToolTracesAndProposal() async throws {
        var conversation = makeConversation()
        try conversation.appendUserMessage("I feel calm", at: t1)
        try conversation.recordToolTrace(
            ReflectionToolTrace(
                callID: "tool-1",
                tool: .practiceSummary,
                arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30)),
                result: .practiceSummary(
                    PracticeSummary(sessionCount: 2, totalMinutes: 20, currentStreakDays: 3)
                ),
                sourceNoteIDs: [NoteID()]
            ),
            at: t1
        )
        try conversation.appendModelMessage(callID: "call-1", text: "What felt easiest?", at: t2)
        try conversation.setProposal(body: "I felt my shoulders relax.", at: t3)

        try await sut.save(conversation)

        let fetched = try await sut.fetch(id: conversation.id)
        XCTAssertEqual(fetched, conversation)
        XCTAssertEqual(fetched?.messages.count, 3)
        XCTAssertEqual(fetched?.toolTraces.count, 1)
        XCTAssertEqual(fetched?.proposal?.body, "I felt my shoulders relax.")
    }

    func testFetchActiveReturnsOnlyActiveConversation() async throws {
        var olderActive = makeConversation()
        try olderActive.appendUserMessage("Older", at: t1)
        var latestActive = makeConversation()
        try latestActive.appendUserMessage("Latest", at: t2)
        let saved = try makeSavedConversation()

        try await sut.save(olderActive)
        try await sut.save(saved)
        try await sut.save(latestActive)

        let active = try await sut.fetchActive()
        XCTAssertEqual(active?.id, latestActive.id)
        XCTAssertEqual(active?.status, .active)
        XCTAssertNotEqual(active?.id, saved.id)
    }

    func testFetchSavedNoteIDsReturnsLinkedConversationOnly() async throws {
        let linkedNoteID = NoteID()
        let linked = try makeSavedConversation(noteID: linkedNoteID)
        let other = try makeSavedConversation()
        let active = makeConversation()
        try await sut.save(linked)
        try await sut.save(other)
        try await sut.save(active)

        let fetched = try await sut.fetch(savedNoteIDs: [linkedNoteID, NoteID()])

        XCTAssertEqual(fetched.map(\.id), [linked.id])
        XCTAssertEqual(fetched.first?.savedNoteID, linkedNoteID)
    }

    func testSessionIDUniquenessPreventsSecondConversation() throws {
        let entity = try XCTUnwrap(
            manager.container.managedObjectModel.entitiesByName[CDEntity.reflectionConversation]
        )

        let hasIDConstraint = entity.uniquenessConstraints.contains { constraint in
            constraint.contains { $0 as? String == "id" }
        }
        let hasSessionConstraint = entity.uniquenessConstraints.contains { constraint in
            constraint.contains { $0 as? String == "meditationSessionID" }
        }
        XCTAssertTrue(hasIDConstraint, "CDReflectionConversation must declare id as unique")
        XCTAssertTrue(
            hasSessionConstraint,
            "CDReflectionConversation must declare meditationSessionID as unique"
        )
    }

    func testDeleteActiveAndSavedConversations() async throws {
        let active = makeConversation()
        let savedNoteID = NoteID()
        let saved = try makeSavedConversation(noteID: savedNoteID)
        try await sut.save(active)
        try await sut.save(saved)

        try await sut.delete(id: active.id)
        let deletedActive = try await sut.fetch(id: active.id)
        let remainingSaved = try await sut.fetch(id: saved.id)
        XCTAssertNil(deletedActive)
        XCTAssertNotNil(remainingSaved)

        try await sut.delete(id: saved.id)
        let deletedSaved = try await sut.fetch(id: saved.id)
        XCTAssertNil(deletedSaved)

        try await sut.save(active)
        try await sut.save(saved)
        try await sut.deleteAll()
        let activeAfterDeleteAll = try await sut.fetch(id: active.id)
        let savedAfterDeleteAll = try await sut.fetch(id: saved.id)
        let linkedAfterDeleteAll = try await sut.fetch(savedNoteIDs: [savedNoteID])
        XCTAssertNil(activeAfterDeleteAll)
        XCTAssertNil(savedAfterDeleteAll)
        XCTAssertTrue(linkedAfterDeleteAll.isEmpty)
    }
}
