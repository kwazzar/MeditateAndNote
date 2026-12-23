package com.mn.android.domain.reflection

/**
 * The reflection aggregate, reached through the CoreJNI JSON bridge: Swift
 * owns every transition and its invariants, Kotlin owns the stored bytes.
 * Writes answer with the updated view so the caller never re-reads.
 */
interface ReflectionRepository {
    suspend fun load(id: String): Result<ReflectionView>

    /** The single unfinished conversation, if any (latest updatedAt wins). */
    suspend fun active(): ReflectionView?

    suspend fun create(snapshot: ReflectionSnapshot): Result<ReflectionView>

    suspend fun appendUser(id: String, text: String, atMillis: Long): Result<ReflectionView>

    suspend fun appendModel(
        id: String,
        callId: String,
        text: String,
        atMillis: Long,
    ): Result<ReflectionView>

    suspend fun appendTrace(
        id: String,
        trace: ReflectionTraceData,
        atMillis: Long,
    ): Result<ReflectionView>

    suspend fun setProposal(id: String, body: String, atMillis: Long): Result<ReflectionView>

    suspend fun markSaved(id: String, noteId: String, atMillis: Long): Result<ReflectionView>

    suspend fun delete(id: String)

    /** Saved-reflection excerpts matching [query] in title or text, newest first. */
    suspend fun savedExcerpts(query: String, limit: Int): List<ReflectionExcerptData>

    /** Last-[daysBack] practice excluding one session, via the Swift store core. */
    suspend fun practiceSummary(
        excludeSessionId: String,
        beforeMillis: Long,
        daysBack: Int,
        currentStreak: Int,
    ): PracticeSummaryData?
}

interface ReflectionConsentStore {
    fun hasAcknowledgedCloudProcessing(): Boolean
    fun acknowledgeCloudProcessing()
}
