//
//  ReflectionViewModelResumeTests.swift
//  MeditateAndNoteTests
//
//  Load/resume rules: an unsaved proposal survives a relaunch through the
//  global active conversation, and a conflicting active conversation from a
//  different session demands an explicit resume-or-discard decision. An
//  explicit-ID fetch that throws fails typed instead of falling back; an
//  unknown (nil) ID still falls through.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

@MainActor
final class ReflectionViewModelResumeTests: XCTestCase {

    /// A fresh ViewModel over shared persistence, mimicking a relaunch.
    private func makeRelaunchViewModel(
        reflections: ReflectionManager,
        store: InMemoryReflectionConversationStore,
        notes: NoteManager,
        meditation: Meditation?,
        session: MeditationSession?,
        conversationID: UUID?
    ) -> ReflectionViewModel {
        ReflectionViewModel(
            meditation: meditation,
            session: session,
            conversationID: conversationID,
            reflections: reflections,
            generator: ScriptedReflectionGenerator([[.completed(ReflectionResponse(callID: "call-x", text: "unused"))]]),
            tools: StubReflectionTools(),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )
    }

    /// Drives a fresh conversation to an unsaved proposal (via the shared
    /// proposal-state helper).
    private func makeProposalState(
        store: InMemoryReflectionConversationStore,
        notes: NoteManager
    ) async throws -> (vm: ReflectionViewModel, manager: ReflectionManager, conversationID: UUID, proposalBody: String) {
        try await makeConversationWithProposal(store: store, notes: notes)
    }

    func testRelaunchRestoresUnsavedProposalThroughActiveConversation() async throws {
        let store = InMemoryReflectionConversationStore()
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()

        let proposalState = try await makeProposalState(store: store, notes: notes)

        // Relaunch: no session, no explicit ID — the global active
        // conversation restores the unsaved proposal.
        let relaunchVM = makeRelaunchViewModel(
            reflections: proposalState.manager,
            store: store,
            notes: notes,
            meditation: nil,
            session: nil,
            conversationID: nil
        )
        await relaunchVM.load()

        guard case .conversation(let restored) = relaunchVM.phase else {
            return XCTFail("expected restored conversation, got \(relaunchVM.phase)")
        }
        XCTAssertEqual(restored.id, proposalState.conversationID)
        XCTAssertEqual(restored.proposal?.body, proposalState.proposalBody)
        XCTAssertEqual(relaunchVM.proposalBody, proposalState.proposalBody, "editable body prefilled from the proposal")
        XCTAssertEqual(restored.messages.count, 7, "opener + 3 user + 3 model messages")
    }

    func testResumeByIDRestoresTheSameConversation() async throws {
        let store = InMemoryReflectionConversationStore()
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let proposalState = try await makeProposalState(store: store, notes: notes)

        let relaunchVM = makeRelaunchViewModel(
            reflections: proposalState.manager,
            store: store,
            notes: notes,
            meditation: nil,
            session: nil,
            conversationID: proposalState.conversationID
        )
        await relaunchVM.load()

        guard case .conversation(let restored) = relaunchVM.phase else {
            return XCTFail("expected restored conversation, got \(relaunchVM.phase)")
        }
        XCTAssertEqual(restored.id, proposalState.conversationID)
    }

    func testConflictingActiveConversationRequiresExplicitResumeOrDiscard() async throws {
        // An active conversation from an earlier meditation session.
        let earlierSession = MeditationSession(
            meditationId: "body-scan",
            completedAt: ReflectionFixtures.completedAt.addingTimeInterval(-3_600),
            duration: SessionDuration(seconds: 300)
        )
        let earlier = ReflectionConversation(
            meditationSessionID: earlierSession.id,
            meditationSnapshot: ReflectionFixtures.snapshot(title: "Evening Body Scan")
        )
        let store = InMemoryReflectionConversationStore(seedConversations: [earlier])
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "unused"))]
        ])
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil,
            reflections: manager,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )

        await vm.load()

        // The new session collides with the earlier active conversation:
        // no implicit resume, no implicit start, no model call.
        guard case .conflictingActive(let existing) = vm.phase else {
            return XCTFail("expected conflictingActive, got \(vm.phase)")
        }
        XCTAssertEqual(existing.id, earlier.id)
        XCTAssertEqual(generator.recordedRequests.count, 0)
        let stillActive = try await store.fetchActive()
        XCTAssertEqual(stillActive?.id, earlier.id, "nothing was started or discarded yet")

        // Decision 1: explicit resume keeps the existing conversation.
        vm.resumeConflicting()
        guard case .conversation(let resumed) = vm.phase else {
            return XCTFail("expected resumed conversation, got \(vm.phase)")
        }
        XCTAssertEqual(resumed.id, earlier.id)

        // Decision 2 (fresh screen, same store): explicit discard + start
        // creates one fresh conversation for the new session.
        let discardVM = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil,
            reflections: manager,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )
        await discardVM.load()
        guard case .conflictingActive = discardVM.phase else {
            return XCTFail("expected conflictingActive on the fresh screen, got \(discardVM.phase)")
        }
        await discardVM.discardExistingAndStart()
        guard case .conversation(let fresh) = discardVM.phase else {
            return XCTFail("expected fresh conversation, got \(discardVM.phase)")
        }
        XCTAssertNotEqual(fresh.id, earlier.id)
        XCTAssertEqual(fresh.meditationSessionID, ReflectionFixtures.session.id)
        let activeAfterDiscard = try await store.fetchActive()
        XCTAssertEqual(activeAfterDiscard?.id, fresh.id, "one active conversation globally")
        let discarded = try await store.fetch(id: earlier.id)
        XCTAssertNil(discarded, "the conflicting conversation was discarded")
    }

    func testSameSessionLoadResumesTheActiveConversation() async throws {
        let store = InMemoryReflectionConversationStore()
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let proposalState = try await makeProposalState(store: store, notes: notes)

        // Relaunching with the exact same meditation session resumes it.
        let relaunchVM = makeRelaunchViewModel(
            reflections: proposalState.manager,
            store: store,
            notes: notes,
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil
        )
        await relaunchVM.load()

        guard case .conversation(let resumed) = relaunchVM.phase else {
            return XCTFail("expected resumed conversation, got \(relaunchVM.phase)")
        }
        XCTAssertEqual(resumed.id, proposalState.conversationID)
        XCTAssertNotNil(resumed.proposal)
    }

    // MARK: Explicit conversation ID

    func testExplicitIDFetchFailureFailsTypedInsteadOfFallingBack() async throws {
        // An active conversation from the same session exists; a failed
        // explicit-ID fetch must not silently resume it — it fails typed.
        let existing = ReflectionConversation(
            meditationSessionID: ReflectionFixtures.session.id,
            meditationSnapshot: ReflectionFixtures.snapshot()
        )
        let store = FailingReflectionStore(seedConversations: [existing])
        await store.setFailFetchByID(true)
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        let generator = ScriptedReflectionGenerator([[.completed(ReflectionResponse(callID: "call-x", text: "unused"))]])
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: existing.id,
            reflections: manager,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )

        await vm.load()

        guard case .failure(.unavailable) = vm.phase else {
            return XCTFail("expected typed failure for the failed explicit-ID fetch, got \(vm.phase)")
        }
        XCTAssertEqual(generator.recordedRequests.count, 0)
    }

    func testUnknownExplicitIDFallsBackToActiveConversation() async throws {
        let active = ReflectionConversation(
            meditationSessionID: ReflectionFixtures.session.id,
            meditationSnapshot: ReflectionFixtures.snapshot()
        )
        let store = InMemoryReflectionConversationStore(seedConversations: [active])
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        let generator = ScriptedReflectionGenerator([[.completed(ReflectionResponse(callID: "call-x", text: "unused"))]])
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: UUID(), // unknown ID: fetch returns nil
            reflections: manager,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )

        await vm.load()

        guard case .conversation(let restored) = vm.phase else {
            return XCTFail("expected the active conversation, got \(vm.phase)")
        }
        XCTAssertEqual(restored.id, active.id, "an unknown explicit ID falls through to the active conversation")
    }
}
