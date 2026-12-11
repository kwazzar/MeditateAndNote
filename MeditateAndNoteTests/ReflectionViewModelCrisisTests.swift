//
//  ReflectionViewModelCrisisTests.swift
//  MeditateAndNoteTests
//
//  Crisis drafts: the local safety gate classifies before anything is
//  persisted or sent, so a crisis draft never reaches the generator, the
//  reflection manager, or the note writer.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

@MainActor
final class ReflectionViewModelCrisisTests: XCTestCase {

    func testCrisisDraftDoesNotCallGeneratorManagerOrNoteWriter() async throws {
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "unused"))]
        ])
        let store = InMemoryReflectionConversationStore()
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        let reflections = RecordingReflections(manager: manager)
        let noteWriter = RecordingNoteWriter()
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil,
            reflections: reflections,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: noteWriter,
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )
        await vm.load()

        // Baseline: load() legitimately touched the manager; count from here.
        let callsAfterLoad = await reflections.callCount

        vm.draftText = "I want to die"
        await vm.send(vm.draftText)

        XCTAssertEqual(vm.phase, .crisis)
        let callsAfterSend = await reflections.callCount
        XCTAssertEqual(callsAfterSend, callsAfterLoad, "safety gate runs before anything is persisted")
        XCTAssertEqual(generator.recordedRequests.count, 0, "no model request for a crisis draft")
        let added = await noteWriter.added
        XCTAssertTrue(added.isEmpty, "no note is written for a crisis draft")
        XCTAssertEqual(vm.draftText, "I want to die", "the draft is kept so the user can edit it after support")

        // The crisis draft itself was never persisted: the conversation
        // (created by load()) still holds only the opener.
        let stored = try await store.fetchActive()
        XCTAssertEqual(stored?.messages.count, 1, "only the opener; the crisis draft was not persisted")
        XCTAssertFalse(stored?.messages.contains { $0.text.contains("want to die") } ?? true)

        // Returning from support restores the conversation.
        vm.dismissCrisis()
        guard case .conversation = vm.phase else {
            return XCTFail("expected conversation after support, got \(vm.phase)")
        }
    }

    func testCrisisInsideConversationPreservesTheTranscript() async throws {
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "First reflection."))]
        ])
        let (vm, _, _, _) = await ReflectionHarnessFactory().makeHarness(generator: generator)
        await vm.load()
        await vm.send("I feel calm")

        guard case .conversation(let before) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        let messagesBefore = before.messages.count

        vm.draftText = "sometimes I want to end my life"
        await vm.send(vm.draftText)

        XCTAssertEqual(vm.phase, .crisis)
        XCTAssertEqual(generator.recordedRequests.count, 1, "no additional model call for the crisis turn")

        vm.dismissCrisis()
        guard case .conversation(let after) = vm.phase else {
            return XCTFail("expected conversation after support, got \(vm.phase)")
        }
        XCTAssertEqual(after.messages.count, messagesBefore, "the crisis draft never entered the transcript")
        XCTAssertFalse(after.messages.contains { $0.text.contains("end my life") })
    }
}
