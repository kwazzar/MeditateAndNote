//
//  MainViewModelTests.swift
//  MeditateAndNoteTests
//
//  Created by Quasar on 04.09.2026.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class MainViewModelTests: XCTestCase {

    private func makeService(_ meditations: [Meditation]) -> MeditationService {
        StubMeditationService(meditations: meditations)
    }

    private func makeStore(lastSelected: MeditationID? = nil) -> MeditationSelectionStore {
        let suite = "MainViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = MeditationSelectionStore(defaults: defaults)
        store.lastSelectedID = lastSelected
        return store
    }

    private func testMeditation() -> Meditation {
        Meditation(id: "m1", title: MeditationTitle("Test"), breathingStyle: .box)
    }

    // MARK: - lastSelectedMeditation

    func testLastSelectedMeditation_noSelection_returnsNil() {
        let vm = MainViewModel(
            meditationService: makeService([testMeditation()]),
            selectionStore: makeStore(lastSelected: nil)
        )

        XCTAssertNil(vm.lastSelectedMeditation())
    }

    func testLastSelectedMeditation_matchedID_returnsMeditation() {
        let vm = MainViewModel(
            meditationService: makeService([testMeditation()]),
            selectionStore: makeStore(lastSelected: "m1")
        )

        XCTAssertEqual(vm.lastSelectedMeditation(), testMeditation())
    }

    func testLastSelectedMeditation_unknownID_returnsNil() {
        let vm = MainViewModel(
            meditationService: makeService([testMeditation()]),
            selectionStore: makeStore(lastSelected: "missing")
        )

        XCTAssertNil(vm.lastSelectedMeditation(), "An orphaned selection id yields no meditation")
    }

    // MARK: - unfinishedReflection

    func testHomeShowsOnlyTheSingleUnfinishedReflection() async throws {
        // Two active rows in persistence: Home must surface exactly one —
        // the most recently touched. A saved conversation is not unfinished.
        let older = ReflectionConversation(
            meditationSessionID: SessionID(rawValue: UUID()),
            meditationSnapshot: ReflectionMeditationSnapshot(
                meditationID: "body-scan",
                title: "Older",
                category: "Mindfulness",
                completedAt: .now,
                durationSeconds: 600
            )
        )
        var newer = ReflectionConversation(
            meditationSessionID: SessionID(rawValue: UUID()),
            meditationSnapshot: ReflectionMeditationSnapshot(
                meditationID: "body-scan",
                title: "Newer",
                category: "Mindfulness",
                completedAt: .now,
                durationSeconds: 600
            )
        )
        try newer.appendUserMessage("Still going")
        var saved = ReflectionConversation(
            meditationSessionID: SessionID(rawValue: UUID()),
            meditationSnapshot: ReflectionMeditationSnapshot(
                meditationID: "body-scan",
                title: "Saved",
                category: "Mindfulness",
                completedAt: .now,
                durationSeconds: 600
            )
        )
        try saved.setProposal(body: "Draft")
        try saved.markSaved(noteID: NoteID(rawValue: UUID()))
        let store = InMemoryReflectionConversationStore(seedConversations: [older, newer, saved])

        let vm = MainViewModel(
            meditationService: makeService([testMeditation()]),
            selectionStore: makeStore(lastSelected: nil),
            reflections: ReflectionManager(
                store: store,
                notes: NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
            )
        )

        let unfinished = await vm.unfinishedReflection()

        XCTAssertEqual(unfinished?.id, newer.id, "exactly the single unfinished conversation is shown")
        XCTAssertNotEqual(unfinished?.id, saved.id, "a saved conversation is not unfinished")
    }

    // MARK: - Cross-tab resume row

    private func makeReflections(
        store: InMemoryReflectionConversationStore
    ) -> (vm: MainViewModel, manager: ReflectionManager) {
        let manager = ReflectionManager(
            store: store,
            notes: NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        )
        let vm = MainViewModel(
            meditationService: makeService([testMeditation()]),
            selectionStore: makeStore(lastSelected: nil),
            reflections: manager
        )
        return (vm, manager)
    }

    private func snapshot(_ title: String) -> ReflectionMeditationSnapshot {
        ReflectionMeditationSnapshot(
            meditationID: "body-scan",
            title: title,
            category: "Mindfulness",
            completedAt: .now,
            durationSeconds: 600
        )
    }

    /// Home fetched before the Meditations tab created the conversation; the
    /// next fetch — re-run when any tab's navigation/detail state changes —
    /// must surface it.
    func testUnfinishedReflectionStartedOnAnotherTabAppearsOnHomeAfterRefresh() async throws {
        let store = InMemoryReflectionConversationStore()
        let (vm, manager) = makeReflections(store: store)

        let before = await vm.unfinishedReflection()
        XCTAssertNil(before, "no row before another tab starts a reflection")

        _ = try await manager.start(snapshot: snapshot("Cross-tab"), sessionID: SessionID())

        let after = await vm.unfinishedReflection()
        XCTAssertNotNil(after, "the row follows a reflection started on another tab")
    }

    /// A conversation consumed (saved) or deleted on another tab disappears on
    /// the next fetch, and repeated fetches keep returning nil instead of
    /// leaving a stale row that retries forever.
    func testConsumedOrDeletedUnfinishedReflectionDisappearsFromHomeWithoutRetry() async throws {
        let saved = ReflectionConversation(
            meditationSessionID: SessionID(),
            meditationSnapshot: snapshot("Saved")
        )
        var discarded = ReflectionConversation(
            meditationSessionID: SessionID(),
            meditationSnapshot: snapshot("Discarded")
        )
        try discarded.appendUserMessage("Still thinking")  // most recently touched
        let store = InMemoryReflectionConversationStore(seedConversations: [saved, discarded])
        let (vm, manager) = makeReflections(store: store)

        let row = await vm.unfinishedReflection()
        XCTAssertEqual(row?.id, discarded.id, "the single unfinished conversation is shown")

        // Consumed on the other tab: saved into a note.
        _ = try await manager.setProposal(conversationID: saved.id, body: "Draft")
        _ = try await manager.markSaved(conversationID: saved.id, noteID: NoteID())
        let afterSave = await vm.unfinishedReflection()
        XCTAssertEqual(afterSave?.id, discarded.id, "a saved conversation is no longer unfinished")

        // Deleted on the other tab: discarded.
        try await manager.discard(conversationID: discarded.id)
        let afterDiscard = await vm.unfinishedReflection()
        XCTAssertNil(afterDiscard, "a deleted conversation drops the row")

        let again = await vm.unfinishedReflection()
        XCTAssertNil(again, "no permanently failing retry")
    }
}

// MARK: - Test double

private struct StubMeditationService: MeditationService {
    let meditations: [Meditation]

    func getMeditations() -> [Meditation] { meditations }
}