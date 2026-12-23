//
//  MeditateButtonComponents.swift
//  MeditateAndNote
//
//  Created by kwazzar on 16.08.2026.
//

import SwiftUI

/// Continuous breathing pulse for `meditateIcon` everywhere it appears
/// (Main screen button, loading hero). Respects Reduce Motion.
private struct BreathingEffect: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathing = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isBreathing ? 1.05 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                    isBreathing = true
                }
            }
    }
}

struct MeditateButtonIcon: View {
    @Environment(ThemeManager.self) private var themeManager
    
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(themeManager.current.accentColor.opacity(0.15 - Double(i) * 0.04), lineWidth: 2)
                    .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
            }
            Circle()
                .fill(
                    RadialGradient(
                        colors: [themeManager.current.accentColor, themeManager.current.accentColor.opacity(0.8), themeManager.current.accentButton.opacity(0.6)],
                        center: .center,
                        startRadius: 20,
                        endRadius: 90
                    )
                )
                .frame(width: 140, height: 140)
                .overlay(
                    Image(systemName: "wind")
                        .font(.system(size: 48, weight: .thin))
                        .foregroundStyle(themeManager.current.buttonText)
                )
                .shadow(color: themeManager.current.accentColor.opacity(0.35), radius: 24, y: 8)
        }
    }
}

extension MainTheme {
    var meditateButtonStyle: MeditateThemeButtonStyle {
        MeditateThemeButtonStyle(theme: self)
    }
    
    var meditateIcon: some View {
        meditateIconContent.modifier(BreathingEffect())
    }

    @ViewBuilder
    private var meditateIconContent: some View {
        switch self {
        case .liquidGlass:
            if #available(iOS 26.0, *) {
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .stroke(accentColor.opacity(0.15 - Double(i) * 0.04), lineWidth: 2)
                            .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
                    }
                    VStack(spacing: 8) {
                        Image(systemName: "wind")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(iconPrimary)
                    }
                    .frame(width: 140, height: 140)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .shadow(color: dividerColor, radius: 20, y: 10)
                }
                
            } else {
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .stroke(accentColor.opacity(0.15 - Double(i) * 0.04), lineWidth: 2)
                            .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
                    }
                    VStack(spacing: 8) {
                        Image(systemName: "wind")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(iconPrimary)
                    }
                    .frame(width: 180, height: 180)
                    .background(
                        Circle()
                            .fill(.ultraThinMaterial)
                            .overlay(
                                Circle()
                                    .stroke(
                                        LinearGradient(
                                            colors: [.white.opacity(0.6), .white.opacity(0.1)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1
                                    )
                            )
                    )
                    .shadow(color: dividerColor, radius: 20, y: 10)
                }
            }
            
        case .breathing:
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(accentColor.opacity(0.15 - Double(i) * 0.04), lineWidth: 2)
                        .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
                }
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [accentColor, accentColor.opacity(0.8), accentButton.opacity(0.6)],
                            center: .center,
                            startRadius: 20,
                            endRadius: 90
                        )
                    )
                    .frame(width: 140, height: 140)
                    .overlay(
                        Image(systemName: "wind")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(buttonText)
                    )
                    .shadow(color: accentColor.opacity(0.35), radius: 24, y: 8)
            }
            
        case .softDawn:
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(accentColor.opacity(0.15 - Double(i) * 0.04), lineWidth: 2)
                        .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
                }
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.98, green: 0.85, blue: 0.75),
                            Color(red: 0.85, green: 0.75, blue: 0.95)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 140, height: 140)
                .overlay(
                    VStack(spacing: 4) {
                        Image(systemName: "wind")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(buttonText)
                    }
                        .foregroundStyle(buttonText)
                )
                .shadow(color: streakIndicator.opacity(0.2), radius: 16, y: 8)
        }
            
        case .darkZen:
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(accentColor.opacity(0.15 - Double(i) * 0.04), lineWidth: 2)
                        .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
                }
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 140, height: 140)
                    .overlay(
                        Image(systemName: "wind")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(buttonText)
                    )
                    .shadow(color: dividerColor, radius: 24, y: 10)
            }
        case .obsidian:
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(Color.white.opacity(0.10 - Double(i) * 0.02), lineWidth: 2)
                        .frame(width: 160 + CGFloat(i * 28), height: 160 + CGFloat(i * 28))
                }
                Circle()
                    .fill(Color.white.opacity(0.06))
                    .frame(width: 140, height: 140)
                    .overlay(
                        Image(systemName: "wind")
                            .font(.system(size: 48, weight: .thin))
                            .foregroundStyle(buttonText)
                    )
                    .shadow(color: dividerColor, radius: 24, y: 10)
            }
        }
    }
}

struct MeditateThemeButtonStyle: ButtonStyle {
    let theme: MainTheme

    func makeBody(configuration: Configuration) -> some View {
        switch theme {
        case .liquidGlass:
            configuration.label

        case .breathing:
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
                .opacity(configuration.isPressed ? 0.85 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)

        case .softDawn:
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
                .opacity(configuration.isPressed ? 0.9 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)

        case .darkZen:
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
                .shadow(
                    color: .white.opacity(configuration.isPressed ? 0.4 : 0.0),
                    radius: configuration.isPressed ? 16 : 0
                )
                .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
        
        case .obsidian:
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
                .opacity(configuration.isPressed ? 0.9 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
        }
    }
}
