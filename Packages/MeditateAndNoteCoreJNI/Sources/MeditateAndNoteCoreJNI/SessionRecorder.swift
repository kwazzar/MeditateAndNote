//
//  SessionRecorder.swift
//  MeditateAndNoteCoreJNI
//
//  Kotlin calls this on session completion: Swift builds a `MeditationSession`
//  (JSON payload written here, never parsed in Kotlin) and saves it through
//  the Kotlin session store — the same shape the iOS `CoreDataSessionStore`
//  write path uses.
//

import Foundation
import MeditateAndNoteCore
import SwiftJava
import SwiftJavaJNICore

private let logger = Logger(subsystem: "com.mn.core", category: "SessionRecorder")

private func persistSession(
    meditationId: String,
    seconds: Double,
    tzOffsetMinutes: Int32
) async -> MeditationSession? {
    let store = KotlinMeditationSessionStore()
    let session = MeditationSession(
        meditationId: MeditationID(rawValue: meditationId),
        duration: SessionDuration(seconds: seconds)
    )
    // Swift-on-Android resolves TimeZone.current to UTC (no tzdata), so the
    // caller passes the JVM's current offset — same rule as ReminderSchedule.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: Int(tzOffsetMinutes) * 60) ?? .current
    do {
        try store.saveSync(session)
    } catch {
        logger.warning("SessionRecorder: save failed: \(error)")
        return nil
    }
    // The session is persisted; now update streak for the session's day.
    // Retry up to 3 times with short delays — a transient failure (disk full,
    // SharedPreferences contention) should not permanently lose the streak day.
    var marked: StreakSnapshot?
    for attempt in 1...3 {
        do {
            let streak = KotlinStreakActivityStore()
            marked = streakMarkMeditation(
                streak.load()
                    ?? StreakSnapshot(activities: [], currentStreak: 0, longestStreak: 0, lastCountedDay: nil),
                completedAt: session.completedAt,
                calendar: calendar
            )
            try streak.saveSync(marked!)
            break
        } catch {
            logger.warning("SessionRecorder: streak update failed (attempt \(attempt)/3): \(error)")
            if attempt < 3 {
                try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
            }
        }
    }
    // If all retries failed, the streak day will be missing until a future
    // session on the same day triggers another update. This is a known
    // limitation — a robust fix would persist a pending-streak marker.
    return session
}

@_cdecl("Java_com_mn_android_data_SessionRecorder_record")
public func Java_com_mn_android_data_SessionRecorder_record(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    meditationId: jstring?,
    seconds: jdouble,
    tzOffsetMinutes: jint
) -> jlong {
    let id = String(fromJNI: meditationId, in: environment)
    // Bridge async persistSession to synchronous JNI return
    let semaphore = DispatchSemaphore(value: 0)
    var result: jlong = 0
    Task {
        let session = await persistSession(meditationId: id, seconds: seconds, tzOffsetMinutes: tzOffsetMinutes)
        result = session != nil ? 1 : 0
        semaphore.signal()
    }
    semaphore.wait()
    return result
}

/// Same write as `record`, but answers with the recorded session as JSON:
/// `{"sessionId":"…","completedAtMillis":…,"durationSeconds":…}` (empty string
/// on failure). The guided-reflection entry needs the real session id — it
/// becomes the reflection snapshot's session, and `practiceSummary` excludes
/// exactly it, mirroring the iOS completion flow.
@_cdecl("Java_com_mn_android_data_SessionRecorder_recordWithSession")
public func Java_com_mn_android_data_SessionRecorder_recordWithSession(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    meditationId: jstring?,
    seconds: jdouble,
    tzOffsetMinutes: jint
) -> jstring? {
    let id = String(fromJNI: meditationId, in: environment)
    guard let session = persistSession(meditationId: id, seconds: seconds, tzOffsetMinutes: tzOffsetMinutes) else {
        return "".getJNILocalRefValue(in: environment)
    }
    let payload: [String: Any] = [
        "sessionId": session.id.rawValue.uuidString,
        "completedAtMillis": Int64(session.completedAt.timeIntervalSince1970 * 1000),
        "durationSeconds": session.duration.seconds,
    ]
    let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
    return String(decoding: data, as: UTF8.self).getJNILocalRefValue(in: environment)
}