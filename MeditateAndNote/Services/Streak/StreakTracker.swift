//
//  StreakTracker.swift
//  MeditateAndNote
//

import Foundation
import Observation
import MeditateAndNoteCore

// MARK: - ActivityHistory

struct ActivityHistory {
    let noteDates: [Date]
    let meditationDates: [Date]

    init(noteDates: [Date] = [], meditationDates: [Date] = []) {
        self.noteDates = noteDates
        self.meditationDates = meditationDates
    }
}

// MARK: - StreakEngine (pure domain logic)

struct StreakEngine {
    /// UTC calendar for day arithmetic on UTC-midnight day keys.
    private let calendar: Calendar
    private(set) var dailyActivities: [Date: DailyActivity] = [:]
    private(set) var currentStreak: Int = 0
    private(set) var longestStreak: Int = 0
    private(set) var lastCountedDay: Date?

    init(calendar: Calendar, snapshot: StreakSnapshot? = nil) {
        // Day keys are UTC-midnight; use UTC calendar for all day arithmetic.
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        self.calendar = utcCal
        if let snapshot {
            dailyActivities = Dictionary(
                snapshot.activities.map { ($0.date, $0) },
                uniquingKeysWith: { current, next in
                    DailyActivity(
                        date: current.date,
                        hasMeditation: current.hasMeditation || next.hasMeditation,
                        hasNote: current.hasNote || next.hasNote
                    )
                }
            )
            currentStreak = snapshot.currentStreak
            longestStreak = snapshot.longestStreak
            lastCountedDay = snapshot.lastCountedDay
        }
    }

    var snapshot: StreakSnapshot {
        StreakSnapshot(
            activities: Array(dailyActivities.values),
            currentStreak: currentStreak,
            longestStreak: longestStreak,
            lastCountedDay: lastCountedDay
        )
    }

    mutating func markNoteCreated(on date: Date) {
        let key = DailyActivity.normalizedDayKey(for: date)
        ensureActivityExists(for: key)
        // Update the existing activity or create new one with the original date.
        if var existing = dailyActivities[key] {
            existing.markNote(at: date)
            dailyActivities[key] = existing
        } else {
            dailyActivities[key] = DailyActivity(date: date, hasMeditation: false, hasNote: true, noteTime: date)
        }
        updateStreak(today: key)
    }

    mutating func markMeditationCompleted(on date: Date) {
        let key = DailyActivity.normalizedDayKey(for: date)
        ensureActivityExists(for: key)
        if var existing = dailyActivities[key] {
            existing.markMeditation(at: date)
            dailyActivities[key] = existing
        } else {
            dailyActivities[key] = DailyActivity(date: date, hasMeditation: true, hasNote: false, meditationTime: date)
        }
        updateStreak(today: key)
    }

    mutating func checkStreakBreak(now: Date = .now) {
        let today = DailyActivity.normalizedDayKey(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        let yesterdayComplete = yesterday.flatMap { dailyActivities[$0] }?.isComplete ?? false
        let todayComplete = dailyActivities[today]?.isComplete ?? false

        if !yesterdayComplete && !todayComplete {
            currentStreak = 0
            lastCountedDay = nil
        }
    }

    mutating func recalculate(_ history: ActivityHistory) {
        var activities: [Date: DailyActivity] = [:]

        for raw in history.noteDates {
            let key = DailyActivity.normalizedDayKey(for: raw)
            if activities[key] == nil {
                activities[key] = DailyActivity(date: raw, hasMeditation: false, hasNote: false)
            }
            activities[key]?.markNote(at: raw)
        }

        for raw in history.meditationDates {
            let key = DailyActivity.normalizedDayKey(for: raw)
            if activities[key] == nil {
                activities[key] = DailyActivity(date: raw, hasMeditation: false, hasNote: false)
            }
            activities[key]?.markMeditation(at: raw)
        }

        dailyActivities = activities
        longestStreak = 0
        currentStreak = 0

        let sortedDays = activities.keys.sorted()
        var running = 0

        for day in sortedDays {
            let complete = activities[day]?.isComplete ?? false
            if complete {
                if running == 0 {
                    running = 1
                } else {
                    let prevDay = calendar.date(byAdding: .day, value: -1, to: day)
                    if prevDay.flatMap({ activities[$0] })?.isComplete ?? false {
                        running += 1
                    } else {
                        running = 1
                    }
                }
                longestStreak = max(longestStreak, running)
            } else {
                running = 0
            }
        }

        currentStreak = running
        if currentStreak > longestStreak { longestStreak = currentStreak }
        lastCountedDay = sortedDays.last(where: { activities[$0]?.isComplete ?? false })
    }

    func activity(for date: Date) -> DailyActivity {
        let key = startOfDay(date)
        return dailyActivities[key] ?? DailyActivity(date: key, hasMeditation: false, hasNote: false)
    }

    func isTodayComplete(now: Date = .now) -> Bool {
        activity(for: now).isComplete
    }

    private mutating func updateStreak(today: Date) {
        guard dailyActivities[today]?.isComplete ?? false else { return }
        guard lastCountedDay != today else { return }

        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        let yesterdayComplete = yesterday.flatMap { dailyActivities[$0] }?.isComplete ?? false

        currentStreak = (yesterdayComplete && currentStreak > 0) ? currentStreak + 1 : 1
        if currentStreak > longestStreak { longestStreak = currentStreak }
        lastCountedDay = today
    }

    private mutating func ensureActivityExists(for date: Date) {
        guard dailyActivities[date] == nil else { return }
        dailyActivities[date] = DailyActivity(date: date, hasMeditation: false, hasNote: false)
    }

    private func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }
}

// MARK: - StreakTracker (observable adapter over the domain engine)

@Observable
final class StreakTracker: StreakSnapshotProvidable {

    /// The domain engine is the single source of truth; these computed
    /// properties are derived projections, so there is no second copy of
    /// streak state that could drift out of sync.
    var currentStreak: Int { engine.currentStreak }
    var longestStreak: Int { engine.longestStreak }
    var snapshot: StreakSnapshot { engine.snapshot }

    var totalCompleteDays: Int {
        engine.dailyActivities.values.filter(\.isComplete).count
    }

    private var engine: StreakEngine
    private let store: StreakActivityStore
    private let eventBus: DomainEventPublisher

    convenience init(calendar: Calendar = .current,
                     defaults: UserDefaults = .standard) {
        self.init(calendar: calendar, store: UserDefaultsStreakStore(defaults: defaults), eventBus: DomainEventBus.shared)
    }

    init(calendar: Calendar, store: StreakActivityStore, eventBus: DomainEventPublisher = DomainEventBus.shared) {
        self.store = store
        self.eventBus = eventBus
        self.engine = StreakEngine(calendar: calendar, snapshot: store.load())
        engine.checkStreakBreak()
    }

    // MARK: - Public API

    func markNoteCreated(date: Date = .now) async {
        await apply { $0.markNoteCreated(on: date) }
    }

    func markMeditationCompleted(date: Date = .now) async {
        await apply { $0.markMeditationCompleted(on: date) }
    }

    func fullRecalculation(_ history: ActivityHistory) async {
        await apply {
            $0.recalculate(history)
        }
    }

    /// Rechecks the streak for days missed while the app was backgrounded.
    /// `checkStreakBreak` otherwise runs only in `init`; a long-lived process
    /// that is simply resumed from the background would keep showing a stale
    /// streak. Idempotent and cheap — safe to call on every foreground.
    func refreshStreakState(now: Date = .now) async {
        await apply { $0.checkStreakBreak(now: now) }
    }

    func activity(for date: Date) -> DailyActivity {
        engine.activity(for: date)
    }

    /// Snapshot of a single calendar day for the day-detail sheet. Goes
    /// through the engine so `startOfDay` normalization matches the rest
    /// of the streak surface.
    func dayDetail(for date: Date) -> StreakDayDetail {
        let activity = engine.activity(for: date)
        return StreakDayDetail(
            date: activity.date,
            state: activity.coreDayState,
            meditationTime: activity.meditationTime,
            noteTime: activity.noteTime
        )
    }

    var isTodayComplete: Bool {
        engine.isTodayComplete()
    }

    // MARK: - Private

    private func apply(_ mutation: (inout StreakEngine) -> Void) async {
        let oldStreak = engine.currentStreak
        var next = engine
        mutation(&next)
        let newStreak = next.currentStreak

        if newStreak > oldStreak && newStreak > 0 {
            eventBus.publish(.streakExtended(currentDays: newStreak))
        } else if oldStreak > 0 && newStreak == 0 {
            eventBus.publish(.streakBroken(previousDays: oldStreak))
        }

        engine = next
        await persist()
    }

    private func persist() async {
        await store.save(engine.snapshot)
    }
}

// MARK: - Domain Event Subscription

extension StreakTracker {
    /// Exhaustive switch: adding a new DomainEvent case breaks compilation here,
    /// forcing an explicit streak decision for it.
    func handle(_ event: DomainEvent) async {
        switch event {
        case let .noteCreated(note):
            await markNoteCreated(date: note.date)

        case .noteUpdated, .noteDeleted:
            break

        case let .meditationCompleted(session):
            await markMeditationCompleted(date: session.completedAt)

        case .meditationStarted, .aiDraftGenerated, .aiDraftMetric, .noteInsightsUpdated, .subscriptionChanged, .bookImported, .readerOpened, .bookmarkCreated, .streakExtended, .streakBroken:
            break
        }
    }
}
