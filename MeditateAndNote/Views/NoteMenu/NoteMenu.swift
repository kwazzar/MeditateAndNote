//
//  NoteMenu.swift
//  MeditateAndNote
//
//  Created by Quasar on 28.11.2025.
//

import SwiftUI
import Observation
import MeditateAndNoteCore

struct NoteMenu: View {
    @State var viewModel: NoteMenuViewModel
    @State var searchState: SearchState
    /// Plain `let`, not `@State`: the VM is an @Observable reference type
    /// owned by AppContainer — the view only reads it, so the latest passed
    /// value must always win (no first-render staleness).
    let insightsViewModel: NoteInsightsViewModel?
    @Environment(Router.self) private var router
    @Environment(ThemeManager.self) private var themeManager

    @State private var isScrolling = false
    @State private var isScrollingDown = false
    @FocusState private var isSearchFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    init(viewModel: NoteMenuViewModel, insightsViewModel: NoteInsightsViewModel? = nil) {
        self.viewModel = viewModel
        self.searchState = viewModel.searchState
        self.insightsViewModel = insightsViewModel
    }
    
    var body: some View {
        GeometryReader { geo in
            ScrollDetector(isScrolling: $isScrolling, isScrollingDown: $isScrollingDown) {
                LazyVStack {
                    if let insightsViewModel {
                        NoteInsightsSection(viewModel: insightsViewModel)
                    }
                    ForEach(displayedNotes) { note in
                        NoteCard(
                            note: note,
                            toNoteAction: { note in
                                router.navigate(to: .push(.noteDetails(noteId: note.id)))
                            }
                        )
                    }
                }
                .padding(.top, 52)
                .padding()
            }
            .frame(height: geo.size.height)
            .clipped()
        }
        .frame(maxWidth: HomeLayout.contentWidth)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            ZStack {
                searchBar
                    .opacity(isSearchCollapsed ? 0 : 1)
                    .allowsHitTesting(!isSearchCollapsed)
                    .accessibilityHidden(isSearchCollapsed)
                if isSearchCollapsed {
                    HStack {
                        Spacer()
                        searchButton
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isSearchCollapsed)
            .padding(.horizontal)
            .frame(maxWidth: HomeLayout.contentWidth)
            .safeAreaPadding(.top, isLandscape ? 24 : 0)
        }
        .overlay(alignment: .bottomTrailing) {
            addNoteButton
                .opacity(isScrolling ? 0 : 1)
                .scaleEffect(isScrolling ? 0.6 : 1)
                .padding(.bottom, isLandscape ? 52 : 80)
                .padding(.trailing, 26)
                .allowsHitTesting(!isScrolling)
                .animation(.easeInOut(duration: 0.2),
                           value: isScrolling)
        }
        .task {
            await viewModel.loadIfNeeded()
        }
        .background(themeManager.current.mainBackground)
    }
}

private extension NoteMenu {
    var displayedNotes: [Note] {
        viewModel.searchState.displayedItems
    }

    var isSearchCollapsed: Bool {
        isScrollingDown && !isSearchFocused && viewModel.searchState.searchText == .all
    }

    var searchButton: some View {
        Button(action: {
            isScrollingDown = false
            isSearchFocused = true
        }) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(themeManager.current.textPrimary)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(.ultraThinMaterial)
                        .shadow(color: .gray.opacity(0.3), radius: 5)
                )
                .overlay(
                    Circle()
                        .strokeBorder(themeManager.current.dividerColor, lineWidth: 1)
                )
        }
        .accessibilityLabel("Search notes")
        .accessibilityIdentifier("collapsedSearchButton")
    }
    
    var addNoteButton: some View {
        Button(action: {
            router.navigate(to: .push(.newNote))
        }) {
            
            HStack {
                Text("Add Note")
                    .font(.headline)
                    .foregroundColor(themeManager.current.textPrimary)
                    .frame(height: 40)
                    .padding(5)
            }
            .padding(.horizontal, 10)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .shadow(color: .gray.opacity(0.3),
                            radius: 5)
            )
            .overlay(
                Capsule()
                    .strokeBorder(themeManager.current.dividerColor,
                                  lineWidth: 1)
            )
        }
    }
    
    var searchBar: some View {
        SearchBar(
            titleSearch: "Search notes...",
            searchText: Binding(
                get: { viewModel.searchState.searchText.text },
                set: { newText in
                    viewModel.updateSearch(newText)
                }
            ),
            focus: $isSearchFocused,
            onClose: {
                viewModel.updateSearch("")
            }
        )
    }
}

#Preview("Portrait Preview", traits: .portrait) {
    NoteMenu(viewModel: AppContainer().makeNoteMenuViewModel())
        .environment(ThemeManager())
        .environment(Router.previewRouter())
}

#Preview("Landscape Preview", traits: .landscapeLeft) {
    NoteMenu(viewModel: AppContainer().makeNoteMenuViewModel())
        .environment(ThemeManager())
        .environment(Router.previewRouter())
}
