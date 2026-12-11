//
//  Destination-ViewMapping.swift
//  MeditateAndNote
//
//  Created by Quasar on 21.07.2025.
//

import SwiftUI

@ViewBuilder func view(for destination: PushDestination) -> some View {
    ContainerView { @MainActor container in
        Group {
            switch destination {
            case .newNote:
                NoteEditorView(viewModel: container.makeNoteEditorViewModel(noteId: nil))
            case .newNoteAfterMeditation:
                NoteEditorView(viewModel: container.makeNoteEditorViewModel(noteId: nil), closesToHome: true)
            case let .noteDetails(noteId):
                NoteEditorView(viewModel: container.makeNoteEditorViewModel(noteId: noteId))
            case .meditation(_ : let meditation):
                MeditationView(viewModel: container.makeMeditationViewModel(for: meditation))
            case let .meditationCompletion(meditation, session):
                MeditationCompletionView(meditation: meditation, session: session)
            case let .guidedReflection(meditation, session):
                ReflectionView(viewModel: container.makeReflectionViewModel(
                    meditation: meditation,
                    session: session
                ))
            case let .reflection(conversationID):
                ReflectionView(viewModel: container.makeReflectionViewModel(conversationID: conversationID))
            case .streakDetail:
                StreakDetailView(
                    insightsViewModel: container.makeInsightsViewModel()
                )
            case .settings:
                SettingsView(
                    animationSettings: container.animationSettings,
                    soundSettings: container.soundSettings,
                    reminderManager: container.reminderManager,
                    container: container
                )
            }
        }
        .analyticsScreen(destination.analyticsScreenName)
        .navigationBarBackButtonHidden(true)
    }
}

@ViewBuilder func view(for destination: SheetDestination) -> some View {
    ContainerView { @MainActor container in
        Group {
            switch destination {
            case .newNote:
                EmptyView()
            case .meditationSettings:
                EmptyView()
            case .timeMeditation:
                EmptyView()
            }
        }
        .analyticsScreen(destination.analyticsScreenName)
        .navigationBarTitleDisplayMode(.inline)
        //    .presentationDetents([.medium, .large])
    }
}

@ViewBuilder func view(for destination: FullScreenDestination) -> some View {
    ContainerView { @MainActor container in
        Group {
            switch destination {
            case .meditationSession(_):
                MeditateSelectView(viewModel: container.makeMeditateSelectViewModel())
            case .fullScreenNote(_):
                EmptyView()
            case let .reader(bookId):
                ReaderView(viewModel: container.makeReaderViewModel(bookId: bookId))
            }}
        .analyticsScreen(destination.analyticsScreenName)
    }
}
