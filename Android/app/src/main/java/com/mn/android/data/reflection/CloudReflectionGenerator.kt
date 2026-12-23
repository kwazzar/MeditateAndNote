package com.mn.android.data.reflection

import com.google.android.gms.tasks.Task
import com.google.firebase.auth.FirebaseAuth
import com.mn.android.domain.reflection.ReflectionErrorKind
import com.mn.android.domain.reflection.ReflectionException
import com.mn.android.domain.reflection.ReflectionGenerationRequestData
import com.mn.android.domain.reflection.ReflectionGenerator
import com.mn.android.domain.reflection.ReflectionStreamEvent
import com.mn.android.domain.reflection.ReflectionToolCodec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.IOException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** A bearer token for the reflection proxy, or null when unavailable. */
fun interface ReflectionTokenProvider {
    suspend fun token(): String?
}

/**
 * Anonymous Firebase auth for the reflection proxy. Any failure (no valid
 * google-services config, network, no user) answers null and the generator
 * surfaces the typed `unavailable` — never a silent fallback.
 */
class FirebaseReflectionTokenProvider : ReflectionTokenProvider {

    override suspend fun token(): String? = try {
        val auth = FirebaseAuth.getInstance()
        val user = auth.currentUser ?: auth.signInAnonymously().awaitTask().user
        user?.getIdToken(false)?.awaitTask()?.token
    } catch (error: Exception) {
        if (error is CancellationException) throw error
        null
    }
}

suspend fun <T> Task<T>.awaitTask(): T = suspendCancellableCoroutine { continuation ->
    addOnSuccessListener { result ->
        if (continuation.isActive) continuation.resume(result)
    }
    addOnFailureListener { error ->
        if (continuation.isActive) continuation.resumeWithException(error)
    }
    addOnCanceledListener {
        if (continuation.isActive) continuation.cancel()
    }
}

/**
 * The cloud SSE client, mirroring the iOS `CloudReflectionService` semantics:
 * blank-line dispatched `event:`/`data:` pairs, `tool.request` ends the
 * stream (the ViewModel executes the tool and re-posts with the trace),
 * `done` requires a prior `completed`. No buffering of the whole body —
 * text deltas stream live.
 */
class CloudReflectionGenerator(
    private val endpoint: String,
    private val tokenProvider: ReflectionTokenProvider,
) : ReflectionGenerator {

    init {
        // Same library-load touch as the other hand-written entry points.
        Class.forName("com.mn.core.ReflectionConversation")
    }

    override fun stream(request: ReflectionGenerationRequestData): Flow<ReflectionStreamEvent> = flow {
        if (endpoint.isBlank()) {
            throw ReflectionException(ReflectionErrorKind.UNAVAILABLE, "no reflection endpoint configured")
        }
        val token = tokenProvider.token()
            ?: throw ReflectionException(ReflectionErrorKind.UNAVAILABLE, "no auth token available")

        val connection = (URL(endpoint).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = CONNECT_TIMEOUT_MS
            readTimeout = READ_TIMEOUT_MS
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "text/event-stream")
            setRequestProperty("Authorization", "Bearer $token")
        }
        try {
            connection.outputStream.use { it.write(buildBody(request).toByteArray(Charsets.UTF_8)) }
            val status = connection.responseCode
            if (status !in 200..299) {
                // The provider error body may quote the prompt: drop unread.
                connection.errorStream?.close()
                throw ReflectionException(
                    if (status == 429) ReflectionErrorKind.QUOTA_EXCEEDED else ReflectionErrorKind.PROVIDER_UNAVAILABLE,
                    "proxy answered $status",
                )
            }
            consume(connection.inputStream.bufferedReader())
        } catch (error: SocketTimeoutException) {
            throw ReflectionException(ReflectionErrorKind.TIMEOUT, error.message)
        } catch (error: CancellationException) {
            throw error
        } catch (error: ReflectionException) {
            throw error
        } catch (error: IOException) {
            throw ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
        } finally {
            connection.disconnect()
        }
    }.flowOn(Dispatchers.IO)

    private suspend fun kotlinx.coroutines.flow.FlowCollector<ReflectionStreamEvent>.consume(
        reader: BufferedReader,
    ) {
        var eventName = ""
        val dataLines = mutableListOf<String>()
        var accumulated = ""
        var completedCallId: String? = null
        var finished = false

        suspend fun dispatch() {
            when (eventName) {
                "text.delta" -> {
                    val text = JSONObject(dataLines.joinToString("\n")).optString("text")
                    if (text.isNotEmpty()) {
                        accumulated += text
                        emit(ReflectionStreamEvent.TextDelta(text))
                    }
                }
                "tool.request" -> {
                    val payload = jsonToMap(JSONObject(dataLines.joinToString("\n")))
                        as? Map<String, Any?>
                        ?: throw ReflectionException(
                            ReflectionErrorKind.PROTOCOL_INVALID,
                            "Malformed tool request",
                        )
                    val request = ReflectionToolCodec.decode(payload).getOrElse { throw it }
                    emit(ReflectionStreamEvent.ToolRequest(request))
                    finished = true
                }
                "completed" -> {
                    completedCallId = JSONObject(dataLines.joinToString("\n")).optString("callID")
                }
                "done" -> {
                    val callId = completedCallId
                        ?: throw ReflectionException(
                            ReflectionErrorKind.PROTOCOL_INVALID,
                            "Done arrived without a completed response",
                        )
                    emit(ReflectionStreamEvent.Completed(callId, accumulated))
                    finished = true
                }
                "error" -> {
                    val kind = JSONObject(dataLines.joinToString("\n")).optString("error")
                    throw ReflectionException(
                        when (kind) {
                            "quota_exceeded" -> ReflectionErrorKind.QUOTA_EXCEEDED
                            "timeout" -> ReflectionErrorKind.TIMEOUT
                            else -> ReflectionErrorKind.PROVIDER_UNAVAILABLE
                        },
                        kind,
                    )
                }
                else -> throw ReflectionException(
                    ReflectionErrorKind.PROTOCOL_INVALID,
                    "Unknown app event: $eventName",
                )
            }
            eventName = ""
            dataLines.clear()
        }

        reader.use {
            while (true) {
                val line = it.readLine() ?: break
                when {
                    line == "" || line == "\r" -> {
                        if (eventName.isNotEmpty()) {
                            dispatch()
                            if (finished) return
                        }
                    }
                    line.startsWith("event:") -> eventName = line.removePrefix("event:").trim()
                    line.startsWith("data:") -> dataLines += line.removePrefix("data:").trim()
                }
            }
            if (!finished && eventName.isNotEmpty()) dispatch()
        }
        if (!finished) {
            throw ReflectionException(ReflectionErrorKind.PROTOCOL_INVALID, "Stream ended before done")
        }
    }

    /** The bounded wire body, mirroring `ReflectionRemoteProtocol.proxyRequestBody`. */
    private fun buildBody(request: ReflectionGenerationRequestData): String {
        val messages = JSONArray()
        request.messages.takeLast(MAX_MESSAGES).forEach { message ->
            messages.put(
                JSONObject().apply {
                    put("id", message.id)
                    put("role", message.role)
                    if (message.source != null) put("source", message.source) else put("source", JSONObject.NULL)
                    if (message.sourceCallId != null) {
                        put("sourceCallID", message.sourceCallId)
                    } else {
                        put("sourceCallID", JSONObject.NULL)
                    }
                    put("text", message.text.take(MAX_MESSAGE_CHARS))
                    put("createdAt", message.createdAtMillis / 1000.0)
                }
            )
        }
        val traces = JSONArray()
        request.toolTracesRaw.takeLast(MAX_TOOL_TRACES).forEach { raw ->
            runCatching { traces.put(JSONObject(raw)) }
        }
        return JSONObject().apply {
            put("conversationID", request.conversationId)
            put("mode", request.mode)
            put(
                "meditation",
                JSONObject().apply {
                    put("meditationID", request.snapshot.meditationId)
                    put("title", request.snapshot.title)
                    put("category", request.snapshot.category)
                    put("completedAt", request.snapshot.completedAtMillis / 1000.0)
                    put("durationSeconds", request.snapshot.durationSeconds)
                },
            )
            put("messages", messages)
            put("toolTraces", traces)
        }.toString()
    }

    private fun jsonToMap(value: Any?): Any? = when (value) {
        is JSONObject -> value.keys().asSequence().associateWith { jsonToMap(value.opt(it)) }
        is JSONArray -> List(value.length()) { jsonToMap(value.opt(it)) }
        JSONObject.NULL -> null
        else -> value
    }

    private companion object {
        const val CONNECT_TIMEOUT_MS = 30_000
        const val READ_TIMEOUT_MS = 120_000
        const val MAX_MESSAGES = 8
        const val MAX_MESSAGE_CHARS = 2000
        const val MAX_TOOL_TRACES = 3
    }
}
