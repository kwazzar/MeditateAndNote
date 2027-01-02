//
//  SearchBar.swift
//  MeditateAndNote
//
//  Created by Quasar on 28.11.2025.
//

import SwiftUI

struct SearchBar: View {
    @State private var isSearching: Bool = false
    @Environment(ThemeManager.self) private var themeManager
    var titleSearch: String
    var searchText: Binding<String>
    var focus: FocusState<Bool>.Binding
    var onClose: () -> Void

    private var isActive: Bool {
        focus.wrappedValue || !searchText.wrappedValue.isEmpty
    }
    
    var body: some View {
        VStack {
            HStack {
                TextField(titleSearch, text: searchText)
                    .focused(focus)
                    .padding(10)
                    .background(isActive ? AnyShapeStyle(.thickMaterial) : AnyShapeStyle(.ultraThinMaterial))
                    .cornerRadius(8)
                    .padding(.horizontal, 2)
                    .innerStroke(cornerRadius: 8,
                                 lineWidth: 2,
                                 color: themeManager.current.dividerColor,
                                 inset: 1)
                    .onTapGesture {
                        isSearching = true
                    }
                
                if focus.wrappedValue {
                    Button(action: {
                        focus.wrappedValue = false
                        isSearching = false
                        onClose()
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(themeManager.current.textSecondary)
                            .padding()
                    }
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("searchClearButton")
                }
            }
        }
        .animation(.easeInOut, value: focus.wrappedValue)
    }
}

struct SearchBar_Previews: PreviewProvider {
    struct PreviewWrapper: View {
        @FocusState private var isFocused: Bool
        @State private var searchText = ""
        
        var body: some View {
            SearchBar(titleSearch: "Search items...", searchText: $searchText, focus: $isFocused) {
                // Action when close button is pressed
                print("Search closed")
            }
        }
    }
    
    static var previews: some View {
        PreviewWrapper()
            .background(.blue)
            .previewLayout(.sizeThatFits) // Adjust the layout for better visibility in previews
            .padding() // Add padding for aesthetics in preview
    }
}
