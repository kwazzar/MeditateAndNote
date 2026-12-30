//
//  StreakHeaderView.swift
//  MeditateAndNote
//

import SwiftUI
import MeditateAndNoteCore

struct StreakHeaderView: View {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(Router.self) private var router
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(LanguageManager.self) private var languageManager
    let streakTracker: StreakTracker

    private var isLandscape: Bool { verticalSizeClass == .compact }

    private var last7Days: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today)
        }
    }

    private var showNoteReminder: Bool {
        let todayActivity = streakTracker.activity(for: Date())
        return todayActivity.hasMeditation && !todayActivity.hasNote
    }

    var body: some View {
        VStack(spacing: isLandscape ? 4 : 8) {
            Button {
                router.navigate(to: .push(.streakDetail))
            } label: {
        HStack(spacing: isLandscape ? 10 : 0) {
                    streakNumberSection
                        .frame(minWidth: isLandscape ? 56 : 72)

                    Rectangle()
                        .fill(themeManager.current.dividerColor)
                        .frame(width: 0.5, height: isLandscape ? 32 : 44)

                    dayCellsSection
                        .padding(.leading, 12)
                }
                .padding(.horizontal, isLandscape ? 12 : 14)
                .padding(.vertical, isLandscape ? 10 : 12)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.ultraThinMaterial)
                )
            }
            .buttonStyle(.plain)

            if showNoteReminder {
                noteReminderBanner
            }
        }
        .scaleEffect(isLandscape ? 0.85 : 1, anchor: .top)
    }

    // MARK: - Streak Number

    private var dayLabel: String {
        let count = streakTracker.currentStreak
        let category = Plural.category(count: count, language: languageManager.resolvedCode)
        return String(localized: "day_\(category.rawValue)", bundle: languageManager.localizedBundle)
    }

    private var streakNumberSection: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(streakTracker.isTodayComplete ? themeManager.current.streakSuccess : themeManager.current.textSecondary)

                Text("\(streakTracker.currentStreak)")
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(themeManager.current.textPrimary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: streakTracker.currentStreak)
            }

            Text(dayLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(themeManager.current.textSecondary)
        }
    }

    // MARK: - 7 Day Cells

    private var dayCellsSection: some View {
        HStack(spacing: 0) {
            ForEach(last7Days, id: \.self) { day in
                let activity = streakTracker.activity(for: day)

                DayCellView(
                    date: day,
                    hasMeditation: activity.hasMeditation,
                    hasNote: activity.hasNote,
                    isToday: Calendar.current.isDateInToday(day),
                    showPartialIndicatorForRecentDays: true,
                    onTap: {}
                )
                .frame(maxWidth: isLandscape ? nil : .infinity)
            }
        }
    }

    // MARK: - Note Reminder

    private var noteReminderBanner: some View {
        Button(action: {
            router.navigate(to: .push(.newNote))
        }) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .medium))

                Text("Write a note to complete today's streak")
                    .font(.subheadline)
                    .fontWeight(.medium)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(themeManager.current.streakIndicator)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(themeManager.current.streakIndicator.opacity(0.1))
            )
        }
        .buttonStyle(.plain)
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.snappy(duration: 0.3), value: showNoteReminder)
    }
}
