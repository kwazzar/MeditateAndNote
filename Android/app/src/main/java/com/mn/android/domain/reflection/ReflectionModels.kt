package com.mn.android.domain.reflection

/**
 * Kotlin mirrors of the Core reflection contracts. The aggregate itself lives
 * in Swift (`ReflectionConversation`); these are the flat copies the UI and
 * the ViewModel orchestration work with — the same split as MeditationUi.
 */

data class ReflectionSnapshot(
    val sessionId: String,
    val meditationId: String,
    val title: String,
    val category: String,
    val completedAtMillis: Long,
    val durationSeconds: Double,
)

data class ReflectionMessageView(
    val id: String,
    val role: String,
    val source: String?,
    val sourceCallId: String?,
    val text: String,
    val createdAtMillis: Long,
)

data class ReflectionProposalView(
    val body: String,
    val createdAtMillis: Long,
)

data class ReflectionView(
    val id: String,
    val sessionId: String,
    val status: String,
    val messages: List<ReflectionMessageView>,
    /** Raw Swift-encoded trace objects, embedded verbatim in the wire body. */
    val toolTracesRaw: List<String>,
    val proposal: ReflectionProposalView?,
    val savedNoteId: String?,
    val modelFollowUpCount: Int,
    val createdAtMillis: Long,
    val updatedAtMillis: Long,
    val snapshot: ReflectionSnapshot,
) {
    val isSaved: Boolean get() = status == "saved"
    val isFinishable: Boolean get() = proposal != null && !isSaved
}

data class ReflectionWireMessage(
    val id: String,
    val role: String,
    val source: String?,
    val sourceCallId: String?,
    val text: String,
    val createdAtMillis: Long,
)

data class ReflectionGenerationRequestData(
    val conversationId: String,
    val snapshot: ReflectionSnapshot,
    /** "followUp" or "proposal" — the wire mode strings. */
    val mode: String,
    val messages: List<ReflectionWireMessage>,
    val toolTracesRaw: List<String>,
)

sealed interface ReflectionStreamEvent {
    data class TextDelta(val text: String) : ReflectionStreamEvent
    data class ToolRequest(val request: ReflectionToolRequestData) : ReflectionStreamEvent
    data class Completed(val callId: String, val text: String) : ReflectionStreamEvent
}

data class ReflectionToolRequestData(
    val callId: String,
    val toolName: String,
    /** Bare arguments as decoded from the wire (already validated). */
    val daysBack: Int? = null,
    val query: String? = null,
    val limit: Int? = null,
    val thoughtSignature: String? = null,
)

enum class ReflectionErrorKind {
    UNAVAILABLE,
    QUOTA_EXCEEDED,
    TIMEOUT,
    PROVIDER_UNAVAILABLE,
    CANCELLED,
    PROTOCOL_INVALID,
    CONVERSATION_SAVED,
    FOLLOW_UP_LIMIT,
    DUPLICATE_RESPONSE,
    DIFFERENT_SAVED_NOTE,
    MISSING_PROPOSAL,
    DUPLICATE_TOOL_TRACE,
    INVALID_INPUT,
}

class ReflectionException(
    val kind: ReflectionErrorKind,
    message: String? = null,
) : Exception(message ?: kind.name)

data class PracticeSummaryData(
    val sessionCount: Int,
    val totalMinutes: Int,
    val currentStreakDays: Int,
)

data class ReflectionExcerptData(
    val noteId: String,
    val title: String,
    val dateMillis: Long,
    val text: String,
)

sealed interface ReflectionToolArgumentsData {
    data class Practice(val daysBack: Int) : ReflectionToolArgumentsData
    data class Find(val query: String?, val limit: Int) : ReflectionToolArgumentsData
}

sealed interface ReflectionToolResultData {
    data class Practice(val summary: PracticeSummaryData) : ReflectionToolResultData
    data class Reflections(val excerpts: List<ReflectionExcerptData>) : ReflectionToolResultData
}

data class ReflectionTraceData(
    val callId: String,
    val toolName: String,
    val arguments: ReflectionToolArgumentsData,
    val result: ReflectionToolResultData?,
    val sourceNoteIds: List<String>,
    val thoughtSignature: String? = null,
)
