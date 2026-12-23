package com.mn.android.domain.reflection

/**
 * Strict decode of an untrusted `tool.request` payload, mirroring the iOS
 * `ReflectionToolCoordinator.decodeRequest`: known tools only, no extra
 * fields anywhere, practice window fixed at 30 days, thought signature
 * bounded. Clamping (query length, limit range) happens at execution time,
 * also like iOS.
 */
object ReflectionToolCodec {

    private const val MAX_THOUGHT_SIGNATURE_CHARS = 2048

    fun decode(payload: Map<String, Any?>): Result<ReflectionToolRequestData> {
        fun invalid(): Result<ReflectionToolRequestData> =
            Result.failure(ReflectionException(ReflectionErrorKind.PROTOCOL_INVALID, "Malformed tool request"))

        if (!payload.keys.allowingOnly(setOf("callID", "tool", "arguments", "thoughtSignature"))) return invalid()
        val callId = payload["callID"] as? String ?: return invalid()
        if (callId.isBlank()) return invalid()
        val toolName = payload["tool"] as? String ?: return invalid()
        if (toolName != "practiceSummary" && toolName != "findReflections") return invalid()
        @Suppress("UNCHECKED_CAST")
        val arguments = payload["arguments"] as? Map<String, Any?> ?: return invalid()

        val thoughtSignature: String? = when (val raw = payload["thoughtSignature"]) {
            null -> null
            is String -> {
                if (raw.isEmpty() || raw.length > MAX_THOUGHT_SIGNATURE_CHARS) return invalid()
                raw
            }
            else -> return invalid()
        }

        return when (toolName) {
            "practiceSummary" -> {
                if (!arguments.keys.allowingOnly(setOf("daysBack"))) return invalid()
                val daysBack = when (val raw = arguments["daysBack"]) {
                    null -> 30
                    is Number -> {
                        val value = raw.toInt()
                        if (raw.toDouble() != value.toDouble() || value != 30) return invalid()
                        value
                    }
                    else -> return invalid()
                }
                Result.success(
                    ReflectionToolRequestData(
                        callId = callId,
                        toolName = toolName,
                        daysBack = daysBack,
                        thoughtSignature = thoughtSignature,
                    )
                )
            }
            else -> {
                if (!arguments.keys.allowingOnly(setOf("query", "limit"))) return invalid()
                val query: String? = when (val raw = arguments["query"]) {
                    null -> null
                    is String -> raw
                    else -> return invalid()
                }
                val limit = when (val raw = arguments["limit"]) {
                    is Number -> {
                        val value = raw.toInt()
                        if (raw.toDouble() != value.toDouble()) return invalid()
                        value
                    }
                    else -> return invalid()
                }
                Result.success(
                    ReflectionToolRequestData(
                        callId = callId,
                        toolName = toolName,
                        query = query,
                        limit = limit,
                        thoughtSignature = thoughtSignature,
                    )
                )
            }
        }
    }

    private fun Set<String>.allowingOnly(allowed: Set<String>): Boolean = all { it in allowed }
}
