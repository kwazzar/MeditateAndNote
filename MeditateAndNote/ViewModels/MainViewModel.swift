//
//  MainViewModel.swift
//  MeditateAndNote
//
//  Created by Quasar on 21.02.2025.
//

import SwiftUI
import Observation
import MeditateAndNoteCore

// Home tab: resolves the last selected meditation and streak display.
// Note-list responsibilities live in NoteMenuViewModel (Notes tab).
@Observable
final class MainViewModel {
    private let meditationService: MeditationService
    private let selectionStore: MeditationSelectionStore
    /// Read side of the reflection manager; nil in previews (no resume row).
    private let reflections: (any ReflectionProvidable)?

    init(meditationService: MeditationService,
         selectionStore: MeditationSelectionStore,
         reflections: (any ReflectionProvidable)? = nil) {
        self.meditationService = meditationService
        self.selectionStore = selectionStore
        self.reflections = reflections
    }

    func lastSelectedMeditation() -> Meditation? {
        guard let id = selectionStore.lastSelectedID else { return nil }
        return meditationService.getMeditations().first(where: { $0.id == id })
    }

    /// Home resume row: the single unfinished (unsaved) reflection, or nil.
    func unfinishedReflection() async -> ReflectionConversation? {
        guard let reflections else { return nil }
        return try? await reflections.activeConversation()
    }
}
