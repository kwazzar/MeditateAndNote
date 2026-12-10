//
//  PracticeHistoryProvider.swift
//  MeditateAndNote
//

import Foundation
import MeditateAndNoteCore

public protocol PracticeHistoryProvidable: Sendable {
    func summary(excludingSessionID: SessionID, before: Date, daysBack: Int) async throws -> PracticeSummary
}

public final class CoreDataPracticeHistoryProvider: PracticeHistoryProvidable {
    private let sessions: CoreDataSessionStore
    private let streaks: any StreakActivityStore

    init(sessions: CoreDataSessionStore, streaks: any StreakActivityStore) {
        self.sessions = sessions
        self.streaks = streaks
    }

    public func summary(
        excludingSessionID: SessionID,
        before: Date,
        daysBack: Int
    ) async throws -> PracticeSummary {
        let interval = DateInterval(
            start: before.addingTimeInterval(-TimeInterval(daysBack) * 86_400),
            end: before
        )
        let sessions = await sessions.sessions(in: interval, excluding: excludingSessionID)
        let seconds = sessions.reduce(0) { $0 + $1.duration.seconds }
        return PracticeSummary(
            sessionCount: sessions.count,
            totalMinutes: Int((seconds / 60).rounded(.down)),
            currentStreakDays: streaks.load()?.currentStreak ?? 0
        )
    }
}
