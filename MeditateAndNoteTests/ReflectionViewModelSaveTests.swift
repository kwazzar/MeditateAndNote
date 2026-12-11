//
//  ReflectionViewModelSaveTests.swift
//  MeditateAndNoteTests
//
//  Saving the note proposal: one deterministic Note per conversation, no
//  second note or second noteCreated event on a second save, no note while
//  the proposal is unapproved, and a new proposal never overwrites user
//  edits to the proposal body.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

/// Thread-safe count of `.noteCreated` domain events.
final class ReflectionNoteCreatedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

@MainActor
final class ReflectionViewModelSaveTests: XCTestCase {

    private struct HarnessError: Error {}

    struct ProposalHarness {
        let vm: ReflectionViewModel
        let reflections: ReflectionManager
        let store: InMemoryReflectionConversationStore
        let notes: NoteManager
        let eventBus: DomainEventBus
        let noteCreatedCounter: ReflectionNoteCreatedCounter
        let conversationID: UUID
        let proposalBody: String
    }

    /// Drives a fresh conversation to an unsaved proposal, then hands the
    /// whole harness to the save tests.
    func makeProposalHarness(
        proposalBody: String = "Calm body, quiet mind, easy breath.",
        extraProposalBodies: [String] = []
    ) async throws -> ProposalHarness {
        let store = InMemoryReflectionConversationStore()
        let eventBus = DomainEventBus()
        let counter = ReflectionNoteCreatedCounter()
        eventBus.subscribe { event in
            if case .noteCreated = event { counter.increment() }
        }
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: eventBus)
        await notes.refresh()
        let reflections = ReflectionManager(store: store, notes: notes)
        var scripts: [[ScriptedReflectionGenerator.Step]] = [
            [.completed(ReflectionResponse(callID: "call-1", text: "First reflection."))],
            [.completed(ReflectionResponse(callID: "call-2", text: "Second reflection."))],
            [.completed(ReflectionResponse(callID: "call-3", text: "Third reflection."))],
            [.completed(ReflectionResponse(callID: "call-4", text: proposalBody))],
        ]
        for (offset, body) in extraProposalBodies.enumerated() {
            scripts.append([.completed(ReflectionResponse(callID: "proposal-\(offset + 5)", text: body))])
        }
        let generator = ScriptedReflectionGenerator(scripts)
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil,
            reflections: reflections,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )
        await vm.load()

        // Three follow-ups, then the proposal request.
        await vm.send("one")
        await vm.send("two")
        await vm.send("three")
        await vm.requestProposal()

        guard case .conversation(let conversation) = vm.phase, conversation.proposal != nil else {
            XCTFail("expected conversation with proposal, got \(vm.phase)")
            throw HarnessError()
        }
        return ProposalHarness(
            vm: vm,
            reflections: reflections,
            store: store,
            notes: notes,
            eventBus: eventBus,
            noteCreatedCounter: counter,
            conversationID: conversation.id,
            proposalBody: proposalBody
        )
    }

    func testSaveCreatesOneNoteWithDeterministicConversationID() async throws {
        let harness = try await makeProposalHarness()

        try await harness.vm.saveProposal()

        let notes = await harness.notes.currentNotes
        XCTAssertEqual(notes.count, 1)
        let note = try XCTUnwrap(notes.first)
        XCTAssertEqual(note.id, NoteID(rawValue: harness.conversationID), "note ID is the conversation ID")
        XCTAssertEqual(note.title, NoteTitle("Reflection · Body Scan"))
        XCTAssertEqual(note.content, NoteContent(harness.proposalBody))

        let active = try await harness.reflections.activeConversation()
        XCTAssertNil(active, "no active conversation after save")
        let saved = try await harness.reflections.conversation(id: harness.conversationID)
        XCTAssertEqual(saved?.status, .saved)
        XCTAssertEqual(saved?.savedNoteID, note.id)

        guard case .conversation(let conversation) = harness.vm.phase else {
            return XCTFail("expected conversation phase after save, got \(harness.vm.phase)")
        }
        XCTAssertEqual(conversation.status, .saved)
    }

    func testSecondSaveDoesNotCreateSecondNoteOrSecondNoteCreatedEvent() async throws {
        let harness = try await makeProposalHarness()

        try await harness.vm.saveProposal()
        try await harness.vm.saveProposal()

        let notes = await harness.notes.currentNotes
        XCTAssertEqual(notes.count, 1, "still exactly one note")
        XCTAssertEqual(harness.noteCreatedCounter.value, 1, "one noteCreated event total")
    }

    func testProposalWithoutApprovalCreatesNoNote() async throws {
        let harness = try await makeProposalHarness()

        let notes = await harness.notes.currentNotes
        XCTAssertTrue(notes.isEmpty, "no note before the user approves")
        XCTAssertEqual(harness.noteCreatedCounter.value, 0)
    }

    // MARK: Proposal adoption vs. user edits

    func testNewProposalAdoptionPreservesEditedProposalBody() async throws {
        let harness = try await makeProposalHarness()
        let edited = "My own edited words."
        harness.vm.proposalBody = edited

        // A second proposal (another "Draft a note") must not clobber the edit.
        await harness.vm.requestProposal()

        XCTAssertEqual(harness.vm.proposalBody, edited, "the user's edits survive a new proposal")
        let stored = try await harness.store.fetch(id: harness.conversationID)
        XCTAssertNotNil(stored?.proposal, "the new proposal was still adopted into the conversation")
    }

    func testUneditedProposalBodyIsReplacedByNewProposal() async throws {
        let harness = try await makeProposalHarness(extraProposalBodies: ["A sharper draft."])

        await harness.vm.requestProposal()

        XCTAssertEqual(
            harness.vm.proposalBody,
            "A sharper draft.",
            "an untouched body still follows the newest proposal"
        )
    }
}
