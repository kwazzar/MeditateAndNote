package com.mn.android.domain.reflection

import kotlinx.coroutines.flow.Flow

/**
 * The model side of a reflection turn. Production is the cloud SSE service;
 * `unavailable` means there is no usable endpoint/token, mirroring the iOS
 * generator factory — never a silent fallback to another provider.
 */
interface ReflectionGenerator {
    fun stream(request: ReflectionGenerationRequestData): Flow<ReflectionStreamEvent>
}

/** Executes one decoded tool request against on-device data. */
interface ReflectionToolExecutor {
    suspend fun execute(
        request: ReflectionToolRequestData,
        excludeSessionId: String,
        beforeMillis: Long,
    ): Result<ReflectionToolOutcome>
}

data class ReflectionToolOutcome(
    val result: ReflectionToolResultData,
    val sourceNoteIds: List<String>,
)
