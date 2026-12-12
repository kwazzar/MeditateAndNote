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

                if let reflection = unfinishedReflection {
                    reflectionResumeRow(reflection)
                        .padding(.top, 12)
                }

                Spacer()
            }

            meditateButton
                .scaleEffect(isLandscape ? 0.7 : 1)
        }
        // Re-fetches on this tab's push/pop and on the shared detail flag any
        // other tab flips, so a reflection started or finished on another tab
        // is followed without navigating Home itself.
        .task(id: ReflectionRefreshID(
            path: router.navigationStackPath,
            anyTabDetailPresented: router.parent?.isDetailPresented ?? false
        )) {
            unfinishedReflection = await viewModel.unfinishedReflection()
        }
    }
}

/// Identity for the resume-row refresh (see the `.task(id:)` above).
private struct ReflectionRefreshID: Equatable, Sendable {
    let path: [PushDestination]
    let anyTabDetailPresented: Bool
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
