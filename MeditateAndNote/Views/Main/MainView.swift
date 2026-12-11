//
//  MainView.swift
//  MeditateAndNote
//
//  Created by Quasar on 21.02.2025.
//

import SwiftUI
import MeditateAndNoteCore

struct MainView: View {
    @State var viewModel: MainViewModel
    @Environment(Router.self) private var router
    @Environment(ThemeManager.self) private var themeManager
    @Environment(StreakTracker.self) private var streakTracker
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var unfinishedReflection: ReflectionConversation?

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    var body: some View {
        ZStack {
            themeManager.current.mainBackground

            VStack {
                StreakHeaderView(streakTracker: streakTracker)
                    .padding(.horizontal, 16)
                    .padding(.top, isLandscape ? 20 : 8)

                // Re-runs on every push/pop, so the row follows a finished
                // reflection when the screen is dismissed.
                if let reflection = unfinishedReflection {
                    reflectionResumeRow(reflection)
                        .padding(.top, 12)
                }

                Spacer()
            }

            meditateButton
                .scaleEffect(isLandscape ? 0.7 : 1)
        }
        .task(id: router.navigationStackPath) {
            unfinishedReflection = await viewModel.unfinishedReflection()
        }
    }
}

// MARK: - Extension
private extension MainView {
    /// One non-intrusive row for the single unfinished reflection.
    private func reflectionResumeRow(_ reflection: ReflectionConversation) -> some View {
        Button {
            router.navigate(to: .push(.reflection(conversationID: reflection.id)))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: reflection.proposal == nil
                    ? "bubble.left.and.bubble.right"
                    : "pencil.line")
                Text(reflection.proposal == nil ? "Continue reflection" : "Finish reflection")
            }
            .font(.subheadline.weight(.medium))
            .foregroundColor(themeManager.current.textPrimary)
            .frame(height: 40)
            .padding(5)
            .padding(.horizontal, 10)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .shadow(color: .gray.opacity(0.3), radius: 5)
            )
            .overlay(
                Capsule()
                    .strokeBorder(themeManager.current.dividerColor, lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    var settingsButton: some View {
        Button(action: {
            router.navigate(to: .push(.settings))
        }) {
            HStack(spacing: 6) {
                Text("Settings")
                    .font(.headline)
            }
            .foregroundColor(themeManager.current.textPrimary)
            .frame(height: 40)
            .padding(5)
            .padding(.horizontal, 10)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .shadow(color: .gray.opacity(0.3), radius: 5)
            )
            .overlay(
                Capsule()
                    .strokeBorder(themeManager.current.dividerColor, lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    var meditateButton: some View {
        Button(action: {
            if let meditation = viewModel.lastSelectedMeditation() {
                router.navigate(to: .push(.meditation(meditation)))
            }
        }) {
            themeManager.current.meditateIcon
        }
        .buttonStyle(themeManager.current.meditateButtonStyle)
    }
}

#Preview("Portrait", traits: .portrait) {
    MainView(viewModel: MainViewModel(
        meditationService: SampleMeditationService(),
        selectionStore: MeditationSelectionStore()
    ))
    .environment(Router.previewRouter())
    .environment(ThemeManager())
    .environment(StreakTracker())
}

#Preview("Landscape", traits: .landscapeLeft) {
    MainView(viewModel: MainViewModel(
        meditationService: SampleMeditationService(),
        selectionStore: MeditationSelectionStore()
    ))
    .environment(Router.previewRouter())
    .environment(ThemeManager())
    .environment(StreakTracker())
}
