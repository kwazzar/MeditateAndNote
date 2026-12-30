//
//  TimeMeditationSheet.swift
//  MeditateAndNote
//
//  Created by Quasar on 05.08.2025.
//

import SwiftUI
import MeditateAndNoteCore

struct TimeMeditationSheet: View {
    @Environment(Router.self) private var router
    @Environment(ThemeManager.self) private var themeManager
    @State private var selectedDuration: MeditationDuration = .threeMin
    let onSelection: (MeditationDuration) -> Void

    var body: some View {
        VStack(spacing: 5) {
            Spacer().frame(height: 72)

            Picker("Duration", selection: $selectedDuration) {
                ForEach(MeditationDuration.allCases) { duration in
                    Text(LocalizedStringKey(duration.englishLabel))
                        .tag(duration)
                }
            }
            .pickerStyle(WheelPickerStyle())
            .colorScheme(themeManager.current.colorScheme)
            .frame(height: 150)
            .frame(maxWidth: 720)
            .clipped()

            Text("Select Duration")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(themeManager.current.textPrimary)
                .padding(.top, 25)

            Button(action: {
                onSelection(selectedDuration)
            }) {
                Text("Start Meditation")
                    .font(.headline)
                    .foregroundColor(themeManager.current.buttonText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(themeManager.current.accentButton)
                    .cornerRadius(12)
            }
            .padding(.horizontal)
            .padding(.bottom, 16)
        }
        .padding(.bottom)
        .background(
            CustomTopRoundedShape()
                .fill(themeManager.current.toolbarBackground)
        )
        .clipShape(CustomTopRoundedShape())
    }
}

// MARK: - Custom Shape
fileprivate struct CustomTopRoundedShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: 140)) // left
        path.addQuadCurve(to: CGPoint(x: rect.width, y: 140),
                          control: CGPoint(x: rect.width / 2, y: -10)) // up
        path.addLine(to: CGPoint(x: rect.width, y: rect.height)) // right
        path.closeSubpath()
        return path
    }
}

// MARK: - Extension for English Labels
extension MeditationDuration {
    var englishLabel: String {
        switch self {
        case .oneMin:
            return "1 minute"
        case .threeMin:
            return "3 minutes"
        case .fiveMin:
            return "5 minutes"
        case .tenMin:
            return "10 minutes"
        case .twentyMin:
            return "20 minutes"
        }
    }
}
