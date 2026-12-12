//
//  ReflectionConversationTests.swift
//  MeditateAndNoteTests
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class ReflectionConversationTests: XCTestCase {

    // Fixed clock so updatedAt/no-op assertions are deterministic.
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_760_000_060)
    private let t2 = Date(timeIntervalSince1970: 1_760_000_120)
    private let t3 = Date(timeIntervalSince1970: 1_760_000_180)

    private let sessionID = SessionID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)

    private func makeSnapshot() -> ReflectionMeditationSnapshot {
        ReflectionMeditationSnapshot(
            meditationID: "body-scan",
            title: "Body Scan",
            category: "mindfulness",
            completedAt: t0,
            durationSeconds: 600
        )
    }

    private func makeConversation() -> ReflectionConversation {
        ReflectionConversation(meditationSessionID: sessionID, meditationSnapshot: makeSnapshot())
    }

    private func trace(callID: String) -> ReflectionToolTrace {
        ReflectionToolTrace(
            callID: callID,
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30)),
            result: .practiceSummary(PracticeSummary(sessionCount: 2, totalMinutes: 20, currentStreakDays: 3)),
            sourceNoteIDs: []
        )
    }

    private func assertThrows(
        _ expected: ReflectionConversationError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ expression: () throws -> Void
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertEqual(error as? ReflectionConversationError, expected, file: file, line: line)
        }
    }

    // MARK: - Opener, user message, model message, tool trace, proposal

    func testConversationStoresOpenerUserModelAndProposal() async throws {
        var conversation = makeConversation()

        // The fixed opener is an app-sourced assistant message.
        XCTAssertEqual(conversation.messages.count, 1)
        let opener = conversation.messages[0]
        XCTAssertEqual(opener.role, .assistant)
        XCTAssertEqual(opener.source, .app)
        XCTAssertNil(opener.sourceCallID)
        XCTAssertEqual(opener.text, "How do you feel after this practice?")
        XCTAssertEqual(conversation.status, .active)
        XCTAssertNil(conversation.proposal)
        XCTAssertNil(conversation.savedNoteID)

        // maxModelFollowUps is pinned at 3; the opener does not count.
        XCTAssertEqual(ReflectionConversation.maxModelFollowUps, 3)

        try conversation.appendUserMessage("I feel calm", at: t1)
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertEqual(conversation.messages.last?.role, .user)
        XCTAssertEqual(conversation.updatedAt, t1)

        try conversation.recordToolTrace(trace(callID: "tool-1"), at: t2)
        XCTAssertEqual(conversation.toolTraces.count, 1)
        XCTAssertEqual(conversation.toolTraces.first?.callID, "tool-1")
        // A trace counts as activity: updatedAt moves, no message is added.
        XCTAssertEqual(conversation.updatedAt, t2)
        XCTAssertEqual(conversation.messages.count, 2)

        try conversation.appendModelMessage(callID: "call-1", text: "What felt easiest?", at: t2)
        XCTAssertEqual(conversation.messages.count, 3)
        XCTAssertEqual(conversation.messages.last?.role, .assistant)
        XCTAssertEqual(conversation.messages.last?.source, .model)
        XCTAssertEqual(conversation.messages.last?.sourceCallID, "call-1")
        XCTAssertEqual(conversation.updatedAt, t2)

        try conversation.setProposal(body: "I felt my shoulders relax.", at: t3)
        XCTAssertEqual(conversation.proposal?.body, "I felt my shoulders relax.")
        XCTAssertEqual(conversation.proposal?.createdAt, t3)
        XCTAssertEqual(conversation.updatedAt, t3)
    }

    // MARK: - Follow-up limit

    func testFourthModelFollowUpIsRejected() async throws {
        var conversation = makeConversation()
        for index in 1...ReflectionConversation.maxModelFollowUps {
            try conversation.appendModelMessage(callID: "call-\(index)", text: "Question \(index)", at: t1)
        }
        XCTAssertEqual(conversation.messages.count, 1 + ReflectionConversation.maxModelFollowUps)

        assertThrows(.followUpLimitReached) {
            try conversation.appendModelMessage(callID: "call-4", text: "One more?", at: t2)
        }
        XCTAssertEqual(conversation.messages.count, 4)
        XCTAssertEqual(conversation.updatedAt, t1, "A rejected append must not touch updatedAt")
    }

    // MARK: - Duplicate model call ID

    func testDuplicateModelCallIDIsRejected() async throws {
        var conversation = makeConversation()
        try conversation.appendModelMessage(callID: "call-1", text: "First", at: t1)

        assertThrows(.duplicateResponse) {
            try conversation.appendModelMessage(callID: "call-1", text: "Second", at: t2)
        }
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertEqual(conversation.messages.last?.text, "First")
        XCTAssertEqual(conversation.updatedAt, t1)
    }

    // MARK: - Cancellation never persists partial output

    func testCancelledPartialTextIsNotPersisted() async throws {
        var conversation = makeConversation()
        try conversation.appendUserMessage("Today was heavy", at: t1)

        // A stream that yields a partial delta and is then cancelled.
        let partialDelta = "I hear that "
        let stream = AsyncThrowingStream<ReflectionStreamEvent, Error> { continuation in
            continuation.yield(.textDelta(partialDelta))
            continuation.finish(throwing: CancellationError())
        }

        var receivedDeltas: [String] = []
        do {
            for try await event in stream {
                if case let .textDelta(text) = event {
                    receivedDeltas.append(text)
                }
            }
            XCTFail("Expected the cancelled stream to throw")
        } catch is CancellationError {
            // Expected: the ViewModel abandons the turn; only completed
            // responses are ever handed to the aggregate.
        }

        XCTAssertEqual(receivedDeltas, [partialDelta])
        // The aggregate offers no API to persist deltas, so the partial text
        // has no entry point and the cancelled turn left no message.
        XCTAssertEqual(conversation.messages.count, 2)
        XCTAssertFalse(conversation.messages.contains { $0.text.contains(partialDelta) })
        XCTAssertEqual(conversation.messages.last?.role, .user)

        // The retry after cancellation appends exactly one completed message.
        try conversation.appendModelMessage(callID: "call-retry", text: "Thanks for sharing that.")
        XCTAssertEqual(conversation.messages.count, 3)
        XCTAssertEqual(conversation.messages.last?.text, "Thanks for sharing that.")
        XCTAssertEqual(conversation.messages.last?.sourceCallID, "call-retry")
    }

    // MARK: - Proposal overwrite while active

    func testLatestProposalWinsWhileActive() async throws {
        var conversation = makeConversation()
        try conversation.setProposal(body: "First draft", at: t1)
        try conversation.setProposal(body: "Second draft", at: t2)
        XCTAssertEqual(conversation.proposal?.body, "Second draft")
        XCTAssertEqual(conversation.status, .active)
    }

    // MARK: - Invariants: proposal required to save, unique tool traces

    func testDuplicateToolTraceCallIDIsRejected() async throws {
        var conversation = makeConversation()
        try conversation.recordToolTrace(trace(callID: "tool-1"), at: t1)

        assertThrows(.duplicateToolTrace) {
            try conversation.recordToolTrace(trace(callID: "tool-1"), at: t2)
        }
        XCTAssertEqual(conversation.toolTraces.count, 1)
        XCTAssertEqual(conversation.updatedAt, t1, "a rejected trace must not touch updatedAt")

        // A different callID still records.
        try conversation.recordToolTrace(trace(callID: "tool-2"), at: t2)
        XCTAssertEqual(conversation.toolTraces.map(\.callID), ["tool-1", "tool-2"])
    }

    func testMarkSavedWithoutProposalIsRejected() async throws {
        var conversation = makeConversation()
        let noteID = NoteID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)

        assertThrows(.missingProposal) {
            try conversation.markSaved(noteID: noteID, at: t1)
        }
        XCTAssertEqual(conversation.status, .active)
        XCTAssertNil(conversation.savedNoteID)
        XCTAssertEqual(conversation.updatedAt, conversation.createdAt)

        // With a proposal the same save succeeds.
        try conversation.setProposal(body: "Draft", at: t1)
        try conversation.markSaved(noteID: noteID, at: t2)
        XCTAssertEqual(conversation.status, .saved)
    }

    // MARK: - Proposal save is idempotent

    func testProposalBecomesSavedIdempotently() async throws {
        var conversation = makeConversation()
        try conversation.setProposal(body: "I felt my shoulders relax.", at: t1)

        let savedNoteID = NoteID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
        try conversation.markSaved(noteID: savedNoteID, at: t2)
        XCTAssertEqual(conversation.status, .saved)
        XCTAssertEqual(conversation.savedNoteID, savedNoteID)
        XCTAssertEqual(conversation.updatedAt, t2)

        // Same note ID: a no-op — updatedAt and state stay untouched.
        try conversation.markSaved(noteID: savedNoteID, at: t3)
        XCTAssertEqual(conversation.status, .saved)
        XCTAssertEqual(conversation.savedNoteID, savedNoteID)
        XCTAssertEqual(conversation.updatedAt, t2)

        // Different note ID: rejected.
        assertThrows(.differentSavedNote) {
            try conversation.markSaved(
                noteID: NoteID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!),
                at: t3
            )
        }

        // A saved conversation rejects another proposal and further messages.
        assertThrows(.conversationSaved) {
            try conversation.setProposal(body: "Another body", at: t3)
        }
        assertThrows(.conversationSaved) {
            try conversation.appendUserMessage("More", at: t3)
        }
        XCTAssertEqual(conversation.proposal?.body, "I felt my shoulders relax.")
        XCTAssertEqual(conversation.messages.count, 1)
    }
}
