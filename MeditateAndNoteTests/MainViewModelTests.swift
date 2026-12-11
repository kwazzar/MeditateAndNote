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
}

// MARK: - Test double

private struct StubMeditationService: MeditationService {
    let meditations: [Meditation]

    func getMeditations() -> [Meditation] { meditations }
}