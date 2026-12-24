package com.mn.android.data.reflection

import com.mn.android.domain.reflection.PracticeSummaryData
import com.mn.android.domain.reflection.ReflectionErrorKind
import com.mn.android.domain.reflection.ReflectionException
import com.mn.android.domain.reflection.ReflectionExcerptData
import com.mn.android.domain.reflection.ReflectionMessageView
import com.mn.android.domain.reflection.ReflectionProposalView
import com.mn.android.domain.reflection.ReflectionRepository
import com.mn.android.domain.reflection.ReflectionSnapshot
import com.mn.android.domain.reflection.ReflectionToolArgumentsData
import com.mn.android.domain.reflection.ReflectionToolResultData
import com.mn.android.domain.reflection.ReflectionTraceData
import com.mn.android.domain.reflection.ReflectionView
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Reflection aggregate access through the CoreJNI JSON bridge. Every write
 * decodes → mutates → re-encodes in Swift; this class only carries the
 * opaque document between storage and bridge and projects the view the UI
 * reads.
 */
class JniReflectionRepository(
    private val storage: ReflectionConversationStorage,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
) : ReflectionRepository {

    override suspend fun load(id: String): Result<ReflectionView> = ioResult {
        val document = storage.load(id)
            ?: throw ReflectionException(ReflectionErrorKind.INVALID_INPUT, "conversation not found: $id")
        viewOf(document)
    }

    override suspend fun active(): ReflectionView? = withContext(ioDispatcher) {
        storage.all()
            .mapNotNull { (_, document) -> runCatching { viewOf(document) }.getOrNull() }
            .filter { !it.isSaved }
            .maxByOrNull { it.updatedAtMillis }
    }

    override suspend fun create(snapshot: ReflectionSnapshot): Result<ReflectionView> = ioResult {
        val id = UUID.randomUUID().toString()
        val envelope = JSONObject(
            ReflectionBridge.createConversation(
                id,
                snapshot.sessionId,
                snapshot.meditationId,
                snapshot.title,
                snapshot.category,
                snapshot.completedAtMillis,
                snapshot.durationSeconds,
            )
        )
        val document = conversationDocument(envelope)
        // Swift re-encodes the id uppercase (uuidString); the storage key must
        // be the id the view reports back, or later mutations miss the document.
        val savedId = JSONObject(document).getString("id")
        storage.save(savedId, document)
        viewOf(document)
    }

    override suspend fun appendUser(id: String, text: String, atMillis: Long): Result<ReflectionView> =
        mutate(id) { document -> ReflectionBridge.appendUser(document, text, atMillis) }

    override suspend fun appendModel(
        id: String,
        callId: String,
        text: String,
        atMillis: Long,
    ): Result<ReflectionView> =
        mutate(id) { document -> ReflectionBridge.appendModel(document, callId, text, atMillis) }

    override suspend fun appendTrace(
        id: String,
        trace: ReflectionTraceData,
        atMillis: Long,
    ): Result<ReflectionView> =
        mutate(id) { document ->
            ReflectionBridge.appendTrace(document, traceJson(trace).toString(), atMillis)
        }

    override suspend fun setProposal(id: String, body: String, atMillis: Long): Result<ReflectionView> =
        mutate(id) { document -> ReflectionBridge.setProposal(document, body, atMillis) }

    override suspend fun markSaved(id: String, noteId: String, atMillis: Long): Result<ReflectionView> =
        mutate(id) { document -> ReflectionBridge.markSaved(document, noteId, atMillis) }

    override suspend fun delete(id: String) {
        withContext(ioDispatcher) { storage.delete(id) }
    }

    override suspend fun savedExcerpts(query: String, limit: Int): List<ReflectionExcerptData> =
        withContext(ioDispatcher) {
            val term = query.lowercase()
            storage.all()
                .mapNotNull { (_, document) -> runCatching { viewOf(document) }.getOrNull() }
                .filter { it.isSaved && it.proposal != null && it.savedNoteId != null }
                .filter { view ->
                    term.isEmpty() ||
                        view.snapshot.title.contains(term, ignoreCase = true) ||
                        view.proposal!!.body.contains(term, ignoreCase = true)
                }
                .sortedByDescending { it.updatedAtMillis }
                .take(limit.coerceIn(1, 3))
                .map { view ->
                    ReflectionExcerptData(
                        noteId = view.savedNoteId!!,
                        title = view.snapshot.title,
                        dateMillis = view.proposal!!.createdAtMillis,
                        text = view.proposal.body.take(MAX_EXCERPT_CHARS),
                    )
                }
        }

    override suspend fun practiceSummary(
        excludeSessionId: String,
        beforeMillis: Long,
        daysBack: Int,
        currentStreak: Int,
    ): PracticeSummaryData? = withContext(ioDispatcher) {
        runCatching {
            val envelope = JSONObject(
                ReflectionBridge.practiceSummary(excludeSessionId, beforeMillis, daysBack, currentStreak)
            )
            if (!envelope.optBoolean("ok", false)) return@runCatching null
            val summary = envelope.getJSONObject("summary")
            PracticeSummaryData(
                sessionCount = summary.optInt("sessionCount"),
                totalMinutes = summary.optInt("totalMinutes"),
                currentStreakDays = summary.optInt("currentStreakDays"),
            )
        }.getOrNull()
    }

    // MARK: - Bridge plumbing

    private suspend fun mutate(
        id: String,
        command: (String) -> String,
    ): Result<ReflectionView> = ioResult {
        val document = storage.load(id)
            ?: throw ReflectionException(ReflectionErrorKind.INVALID_INPUT, "conversation not found: $id")
        val updated = conversationDocument(JSONObject(command(document)))
        storage.save(id, updated)
        viewOf(updated)
    }

    private fun viewOf(document: String): ReflectionView {
        val envelope = JSONObject(ReflectionBridge.conversationView(document))
        if (!envelope.optBoolean("ok", false)) {
            throw ReflectionException(errorKind(envelope.optString("error")))
        }
        val view = envelope.getJSONObject("view")
        val snapshot = view.getJSONObject("snapshot")
        val messages = view.optJSONArray("messages") ?: JSONArray()
        val traces = view.optJSONArray("toolTraces") ?: JSONArray()
        val proposalObject = view.optJSONObject("proposal")
        return ReflectionView(
            id = view.getString("id"),
            sessionId = view.getString("sessionId"),
            status = view.getString("status"),
            messages = List(messages.length()) { index ->
                val message = messages.getJSONObject(index)
                ReflectionMessageView(
                    id = message.getString("id"),
                    role = message.getString("role"),
                    source = message.optString("source").takeIf { it.isNotEmpty() && it != "null" },
                    sourceCallId = message.optString("sourceCallID").takeIf { it.isNotEmpty() && it != "null" },
                    text = message.getString("text"),
                    createdAtMillis = message.getLong("createdAtMillis"),
                )
            },
            toolTracesRaw = List(traces.length()) { traces.getJSONObject(it).toString() },
            proposal = proposalObject?.let {
                ReflectionProposalView(
                    body = it.getString("body"),
                    createdAtMillis = it.getLong("createdAtMillis"),
                )
            },
            savedNoteId = view.optString("savedNoteID").takeIf { it.isNotEmpty() && it != "null" },
            modelFollowUpCount = view.optInt("modelFollowUpCount"),
            createdAtMillis = view.getLong("createdAtMillis"),
            updatedAtMillis = view.getLong("updatedAtMillis"),
            snapshot = ReflectionSnapshot(
                sessionId = view.getString("sessionId"),
                meditationId = snapshot.getString("meditationID"),
                title = snapshot.getString("title"),
                category = snapshot.getString("category"),
                completedAtMillis = snapshot.getLong("completedAtMillis"),
                durationSeconds = snapshot.getDouble("durationSeconds"),
            ),
        )
    }

    private fun conversationDocument(envelope: JSONObject): String {
        if (!envelope.optBoolean("ok", false)) {
            throw ReflectionException(errorKind(envelope.optString("error")))
        }
        return envelope.getJSONObject("conversation").toString()
    }

    private fun errorKind(raw: String): ReflectionErrorKind = when (raw) {
        "conversationSaved" -> ReflectionErrorKind.CONVERSATION_SAVED
        "followUpLimitReached" -> ReflectionErrorKind.FOLLOW_UP_LIMIT
        "duplicateResponse" -> ReflectionErrorKind.DUPLICATE_RESPONSE
        "differentSavedNote" -> ReflectionErrorKind.DIFFERENT_SAVED_NOTE
        "missingProposal" -> ReflectionErrorKind.MISSING_PROPOSAL
        "duplicateToolTrace" -> ReflectionErrorKind.DUPLICATE_TOOL_TRACE
        else -> ReflectionErrorKind.INVALID_INPUT
    }

    private fun traceJson(trace: ReflectionTraceData): JSONObject {
        val arguments = JSONObject()
        when (val args = trace.arguments) {
            is ReflectionToolArgumentsData.Practice -> arguments.put("daysBack", args.daysBack)
            is ReflectionToolArgumentsData.Find -> {
                if (args.query != null) arguments.put("query", args.query) else arguments.put("query", JSONObject.NULL)
                arguments.put("limit", args.limit)
            }
        }
        val result: Any = when (val res = trace.result) {
            null -> JSONObject.NULL
            is ReflectionToolResultData.Practice -> JSONObject().apply {
                put("sessionCount", res.summary.sessionCount)
                put("totalMinutes", res.summary.totalMinutes)
                put("currentStreakDays", res.summary.currentStreakDays)
            }
            is ReflectionToolResultData.Reflections -> JSONArray().apply {
                res.excerpts.forEach { excerpt ->
                    put(
                        JSONObject().apply {
                            put("noteId", excerpt.noteId)
                            put("title", excerpt.title)
                            put("dateMillis", excerpt.dateMillis)
                            put("text", excerpt.text)
                        }
                    )
                }
            }
        }
        return JSONObject().apply {
            put("callID", trace.callId)
            put("tool", trace.toolName)
            put("arguments", arguments)
            put("result", result)
            put("sourceNoteIDs", JSONArray(trace.sourceNoteIds))
            trace.thoughtSignature?.let { put("thoughtSignature", it) }
        }
    }

    private suspend inline fun <T> ioResult(crossinline block: () -> T): Result<T> =
        withContext(ioDispatcher) { runCatching { block() } }

    private companion object {
        const val MAX_EXCERPT_CHARS = 500
    }
}
