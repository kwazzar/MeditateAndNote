//
//  ReflectionManagerTests.swift
//  MeditateAndNoteTests
//
//  Covers the ReflectionManager application-service invariants: one active
//  conversation globally, completed turns only, idempotent save, and bounded
//  saved-reflection excerpts.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class ReflectionManagerTests: XCTestCase {

    // Fixed clock so ordering and no-op assertions are deterministic.
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_760_000_060)
    private let t2 = Date(timeIntervalSince1970: 1_760_000_120)
    private let t3 = Date(timeIntervalSince1970: 1_760_000_180)

    private func makeSnapshot(
        meditationID: MeditationID = "body-scan",
        completedAt: Date = Date(timeIntervalSince1970: 1_760_000_000)
    ) -> ReflectionMeditationSnapshot {
        ReflectionMeditationSnapshot(
            meditationID: meditationID,
            title: "Body Scan",
            category: "mindfulness",
            completedAt: completedAt,
            durationSeconds: 600
        )
    }

    private func savedConversation(
        noteID: NoteID,
        snapshot: ReflectionMeditationSnapshot
    ) throws -> ReflectionConversation {
        var conversation = ReflectionConversation(
            meditationSessionID: SessionID(),
            meditationSnapshot: snapshot
        )
        try conversation.markSaved(noteID: noteID)
        return conversation
    }

    private func makeSUT(
        seedNotes: [Note] = [],
        seedConversations: [ReflectionConversation] = []
    ) async -> (manager: ReflectionManager, store: InMemoryReflectionConversationStore, notes: NoteManager) {
        let store = InMemoryReflectionConversationStore(seedConversations: seedConversations)
        let notes = NoteManager(local: InMemoryNoteDataSource(seedNotes: seedNotes), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        return (manager, store, notes)
    }

    // MARK: - Start / one active conversation globally

    func testStartReusesActiveConversationForSameSession() async throws {
        let (manager, _, _) = await makeSUT()
        let snapshot = makeSnapshot()
        let sessionID = SessionID()

        let first = try await manager.start(snapshot: snapshot, sessionID: sessionID)
        let second = try await manager.start(snapshot: snapshot, sessionID: sessionID)

        XCTAssertEqual(second.id, first.id, "the same session must resume its active conversation")
        let active = try await manager.activeConversation()
        XCTAssertEqual(active?.id, first.id)
    }

    func testStartWithDifferentSessionRequiresExplicitDecision() async throws {
        let (manager, _, _) = await makeSUT()
        _ = try await manager.start(snapshot: makeSnapshot(completedAt: t0), sessionID: SessionID())

        do {
            _ = try await manager.start(
                snapshot: makeSnapshot(meditationID: "breathing", completedAt: t1),
                sessionID: SessionID()
            )
            XCTFail("a second unfinished conversation must be refused")
        } catch let error as ReflectionOperationError {
            XCTAssertEqual(error, .activeConversationExists)
        }
    }

    func testStartKeysBySessionIDNotSnapshotEquality() async throws {
        let (manager, _, _) = await makeSUT()
        let sessionID = SessionID()

        // Same SessionID with a different snapshot still resumes: identity is
        // the exact session, not snapshot equality.
        let first = try await manager.start(snapshot: makeSnapshot(completedAt: t0), sessionID: sessionID)
        let second = try await manager.start(
            snapshot: makeSnapshot(meditationID: "breathing", completedAt: t1),
            sessionID: sessionID
        )
        XCTAssertEqual(second.id, first.id)

        // Same snapshot under a different SessionID must be refused.
        do {
            _ = try await manager.start(snapshot: makeSnapshot(completedAt: t0), sessionID: SessionID())
            XCTFail("a different session must be refused even with an identical snapshot")
        } catch let error as ReflectionOperationError {
            XCTAssertEqual(error, .activeConversationExists)
        }
    }

    // MARK: - Completed turns only

    func testAppendUserAndModelMessagesPersistsCompletedTurnsOnly() async throws {
        let (manager, store, _) = await makeSUT()
        let conversation = try await manager.start(snapshot: makeSnapshot(), sessionID: SessionID())

        _ = try await manager.appendUserMessage(conversationID: conversation.id, text: "I feel calm")
        _ = try await manager.appendModelMessage(
            conversationID: conversation.id, callID: "call-1", text: "What felt easiest?"
        )

        var stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.messages.count, 3, "opener + user + completed model turn")
        XCTAssertEqual(stored?.messages.last?.role, .assistant)
        XCTAssertEqual(stored?.messages.last?.source, .model)
        XCTAssertEqual(stored?.messages.last?.sourceCallID, "call-1")

        // The manager has no API that accepts partial streamed text, and a
        // retried completed response cannot be written twice.
        do {
            _ = try await manager.appendModelMessage(
                conversationID: conversation.id, callID: "call-1", text: "again"
            )
            XCTFail("a duplicate completed response must be rejected")
        } catch let error as ReflectionConversationError {
            XCTAssertEqual(error, .duplicateResponse)
        }
        stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.messages.count, 3, "the rejected retry must leave the transcript untouched")
    }

    // MARK: - Proposal and idempotent save

    func testSetProposalThenMarkSavedIsIdempotent() async throws {
        let (manager, store, notes) = await makeSUT()
        let conversation = try await manager.start(snapshot: makeSnapshot(), sessionID: SessionID())

        _ = try await manager.setProposal(conversationID: conversation.id, body: "I felt my shoulders relax.")
        let noteID = NoteID()
        let saved = try await manager.markSaved(conversationID: conversation.id, noteID: noteID)
        XCTAssertEqual(saved.status, .saved)
        XCTAssertEqual(saved.savedNoteID, noteID)

        // Same note ID: no-op — updatedAt stays, no error, no second note.
        let again = try await manager.markSaved(conversationID: conversation.id, noteID: noteID)
        XCTAssertEqual(again.savedNoteID, noteID)
        XCTAssertEqual(again.updatedAt, saved.updatedAt)
        let stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.savedNoteID, noteID)

        let existingNotes = await notes.currentNotes
        XCTAssertTrue(existingNotes.isEmpty, "markSaved links the note; it must never create one")
    }

    // MARK: - Discard

    func testDiscardRemovesConversationAndCreatesNoNote() async throws {
        let (manager, store, notes) = await makeSUT()
        let conversation = try await manager.start(snapshot: makeSnapshot(), sessionID: SessionID())

        try await manager.discard(conversationID: conversation.id)

        let stored = try await store.fetch(id: conversation.id)
        XCTAssertNil(stored)
        let active = try await manager.activeConversation()
        XCTAssertNil(active)
        let existingNotes = await notes.currentNotes
        XCTAssertTrue(existingNotes.isEmpty, "discarding must never create a Note")

        // Discarding frees the slot: the same session can start fresh.
        let restarted = try await manager.start(snapshot: makeSnapshot(), sessionID: SessionID())
        XCTAssertNotEqual(restarted.id, conversation.id)
    }

    // MARK: - Note deletion cascade

    func testDeleteConversationsForNoteIDsRemovesSavedReflection() async throws {
        let (manager, store, _) = await makeSUT()
        let conversation = try await manager.start(snapshot: makeSnapshot(), sessionID: SessionID())
        let noteID = NoteID(rawValue: conversation.id)
        _ = try await manager.markSaved(conversationID: conversation.id, noteID: noteID)

        try await manager.deleteConversations(forNoteIDs: [noteID])

        let stored = try await store.fetch(id: conversation.id)
        XCTAssertNil(stored, "deleting the Note must remove its linked reflection")
    }

    // MARK: - Saved reflection excerpts

    func testSavedReflectionExcerptsAreBoundedTo500CharactersAndThreeResults() async throws {
        let longText = String(repeating: "calm ", count: 120) // 600 characters
        let note1 = Note(title: "Morning body scan", content: NoteContent(longText), date: t3)
        let note2 = Note(title: "Evening breathing", content: NoteContent("Felt restless, then settled"), date: t2)
        let note3 = Note(title: "Lunch walk reflection", content: NoteContent("Clearer head after walking"), date: t1)
        let note4 = Note(title: "Old scan", content: NoteContent("Tight shoulders released"), date: t0)
        let saved1 = try savedConversation(noteID: note1.id, snapshot: makeSnapshot(completedAt: t3))
        let saved2 = try savedConversation(noteID: note2.id, snapshot: makeSnapshot(completedAt: t2))
        let saved3 = try savedConversation(noteID: note3.id, snapshot: makeSnapshot(completedAt: t1))
        let saved4 = try savedConversation(noteID: note4.id, snapshot: makeSnapshot(completedAt: t0))
        // An active conversation and a saved reflection whose note is gone
        // must both stay out of the excerpts.
        let active = ReflectionConversation(meditationSessionID: SessionID(), meditationSnapshot: makeSnapshot())
        let orphan = try savedConversation(noteID: NoteID(), snapshot: makeSnapshot(completedAt: t2))

        let (manager, _, _) = await makeSUT(
            seedNotes: [note1, note2, note3, note4],
            seedConversations: [saved1, saved2, saved3, saved4, active, orphan]
        )

        let excerpts = try await manager.savedReflectionExcerpts(query: .all, limit: 3)

        XCTAssertEqual(excerpts.count, 3, "at most three results")
        XCTAssertEqual(excerpts.map(\.noteID), [note1.id, note2.id, note3.id], "newest first")
        XCTAssertEqual(excerpts[0].text.count, 500, "excerpt text is truncated to 500 characters")
        XCTAssertEqual(excerpts[1].text, "Felt restless, then settled")
        XCTAssertTrue(excerpts.allSatisfy { $0.text.count <= 500 })
        XCTAssertEqual(excerpts[0].title, "Morning body scan")
        XCTAssertEqual(excerpts[0].date, t3)

        let filtered = try await manager.savedReflectionExcerpts(query: SearchQuery(text: "calm"), limit: 3)
        XCTAssertEqual(filtered.map(\.noteID), [note1.id], "only notes matching the query are returned")
    }
}
