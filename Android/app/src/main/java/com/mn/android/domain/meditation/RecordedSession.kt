package com.mn.android.domain.meditation

/**
 * A session after Swift persisted it: its real id and completion time.
 * The guided-reflection snapshot is built from exactly these values, and
 * `practiceSummary` excludes this session by id — so the id must come from
 * the record, never be re-minted in Kotlin.
 */
data class RecordedSession(
    val id: String,
    val completedAtMillis: Long,
    val durationSeconds: Int,
)
