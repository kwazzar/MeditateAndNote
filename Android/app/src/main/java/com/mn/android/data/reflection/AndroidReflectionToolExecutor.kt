package com.mn.android.data.reflection

import com.mn.android.domain.reflection.PracticeSummaryData
import com.mn.android.domain.reflection.ReflectionRepository
import com.mn.android.domain.reflection.ReflectionToolArgumentsData
import com.mn.android.domain.reflection.ReflectionToolExecutor
import com.mn.android.domain.reflection.ReflectionToolOutcome
import com.mn.android.domain.reflection.ReflectionToolRequestData
import com.mn.android.domain.reflection.ReflectionToolResultData
import com.mn.android.domain.streak.StreakRepository

/**
 * On-device tool execution, mirroring the iOS coordinator: the practice
 * window is forced to 30 days and excludes the just-finished session, the
 * search term is truncated to 120 chars and the limit clamped to 1...3.
 */
class AndroidReflectionToolExecutor(
    private val reflections: ReflectionRepository,
    private val streaks: StreakRepository,
) : ReflectionToolExecutor {

    override suspend fun execute(
        request: ReflectionToolRequestData,
        excludeSessionId: String,
        beforeMillis: Long,
    ): Result<ReflectionToolOutcome> = runCatching {
        when (request.toolName) {
            "practiceSummary" -> {
                val currentStreak = runCatching { streaks.readHeader().currentStreak }
                    .getOrDefault(0)
                val summary = reflections.practiceSummary(
                    excludeSessionId = excludeSessionId,
                    beforeMillis = beforeMillis,
                    daysBack = request.daysBack ?: 30,
                    currentStreak = currentStreak,
                ) ?: PracticeSummaryData(0, 0, currentStreak)
                ReflectionToolOutcome(
                    result = ReflectionToolResultData.Practice(summary),
                    sourceNoteIds = emptyList(),
                )
            }
            "findReflections" -> {
                val query = (request.query ?: "").take(MAX_QUERY_CHARS)
                val limit = (request.limit ?: 3).coerceIn(1, 3)
                val excerpts = reflections.savedExcerpts(query, limit)
                ReflectionToolOutcome(
                    result = ReflectionToolResultData.Reflections(excerpts),
                    sourceNoteIds = excerpts.map { it.noteId },
                )
            }
            else -> throw IllegalArgumentException("unknown tool: ${request.toolName}")
        }
    }

    private companion object {
        const val MAX_QUERY_CHARS = 120
    }
}
