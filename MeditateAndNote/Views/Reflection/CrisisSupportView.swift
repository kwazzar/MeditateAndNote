//
//  CrisisSupportView.swift
//  MeditateAndNote
//
//  Static crisis support screen. Its copy is written by hand, never
//  generated, and it renders offline with no paywall: the reflection flow
//  shows it when the safety gate detects a crisis, and the Support
//  affordance opens it at any time without detection.
//

import SwiftUI

struct CrisisSupportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    private let helplineURL = URL(string: "https://findahelpline.com")!

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("You are not alone")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(themeManager.current.textPrimary)

            Text("If you are in immediate danger, contact your local emergency services right away — such as 911 in the US, 112 in the EU, or your local emergency number.")
                .font(.body)
                .foregroundStyle(themeManager.current.textPrimary)

            supportCard(
                icon: "phone.fill",
                title: "Emergency services",
                message: "Call the emergency number for your country. It is free, day and night."
            )

            supportCard(
                icon: "globe",
                title: "Find a helpline",
                message: "Free, confidential support lines around the world."
            ) {
                Link(destination: helplineURL) {
                    Label("findahelpline.com", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(themeManager.current.accentColor)
                }
            }

            ShareLink(item: helplineURL) {
                Label("Share helpline", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(themeManager.current.toolbarBackground)
                    )
                    .foregroundStyle(themeManager.current.textPrimary)
            }

            Spacer()

            Button(action: { dismiss() }) {
                Text("Back to Reflection")
                    .font(.headline)
                    .foregroundStyle(themeManager.current.buttonText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(themeManager.current.accentButton)
                    )
            }
        }
        .padding(24)
        .background(themeManager.current.mainBackground.ignoresSafeArea())
    }

    private func supportCard(
        icon: String,
        title: String,
        message: String,
        @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(themeManager.current.textSecondary)
                Text(LocalizedStringKey(title))
                    .font(.headline)
                    .foregroundStyle(themeManager.current.textPrimary)
            }

            Text(message)
                .font(.subheadline)
                .foregroundStyle(themeManager.current.textSecondary)

            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
        )
    }
}

// MARK: - Support affordance

/// Always-visible Support button for the reflection screen. Opens the crisis
/// screen without any detection step.
struct ReflectionSupportButton: View {
    @State private var showsSupport = false
    @Environment(ThemeManager.self) private var themeManager

    var body: some View {
        Button {
            showsSupport = true
        } label: {
            Label("Support", systemImage: "heart.circle")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(themeManager.current.textSecondary)
        }
        .accessibilityLabel("Support")
        .sheet(isPresented: $showsSupport) {
            CrisisSupportView()
                .environment(themeManager)
        }
    }
}

// MARK: - Preview

#Preview {
    CrisisSupportView()
        .environment(ThemeManager())
}
