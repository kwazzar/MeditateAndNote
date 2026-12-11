//
//  ReflectionViewModelResumeTests.swift
//  MeditateAndNoteTests
//
//  Load/resume rules: an unsaved proposal survives a relaunch through the
//  global active conversation, and a conflicting active conversation from a
//  different session demands an explicit resume-or-discard decision.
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

    /// Drives a fresh conversation to an unsaved proposal.
    private func makeProposalState(
        store: InMemoryReflectionConversationStore,
        notes: NoteManager
    ) async throws -> (vm: ReflectionViewModel, manager: ReflectionManager, conversationID: UUID, proposalBody: String) {
        let reflections = ReflectionManager(store: store, notes: notes)
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "First reflection."))],
            [.completed(ReflectionResponse(callID: "call-2", text: "Second reflection."))],
            [.completed(ReflectionResponse(callID: "call-3", text: "Third reflection."))],
            [.completed(ReflectionResponse(callID: "call-4", text: "Calm body, quiet mind, easy breath."))],
        ])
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
        await vm.send("one")
        await vm.send("two")
        await vm.send("three")
        await vm.requestProposal()

        guard case .conversation(let conversation) = vm.phase, conversation.proposal != nil else {
            XCTFail("expected conversation with proposal, got \(vm.phase)")
            throw ReflectionViewModelHarnessError()
        }
        return (vm, reflections, conversation.id, "Calm body, quiet mind, easy breath.")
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
}

/// Shared harness failure signal.
struct ReflectionViewModelHarnessError: Error {}
