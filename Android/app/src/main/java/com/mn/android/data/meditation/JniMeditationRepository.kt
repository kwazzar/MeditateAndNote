package com.mn.android.data.meditation

import com.mn.android.data.SessionRecorder
import com.mn.android.data.ioResult
import com.mn.android.domain.meditation.CompletedSession
import com.mn.android.domain.meditation.MeditationError
import com.mn.android.domain.meditation.MeditationRepository
import com.mn.android.domain.meditation.RecordedSession
import com.mn.android.domain.meditation.model.MeditationUi
import com.mn.android.infrastructure.persistence.local.meditation.MeditationCatalog
import org.json.JSONObject

class JniMeditationRepository(
    private val catalogSource: MeditationCatalog = MeditationCatalog,
    private val recorder: SessionRecorder = SessionRecorder
) : MeditationRepository {

    override val catalog: List<MeditationUi>
        get() = catalogSource.load()

    override suspend fun recordSession(session: CompletedSession): Result<Unit> = ioResult(
        { MeditationError.RecordFailed(it) }
    ) {
        val saved = recorder.record(
            session.meditationId.value,
            session.durationSeconds.toDouble(),
            session.tzOffsetMinutes
        )
        if (saved != 1L) throw IllegalStateException("session not persisted (saved=$saved)")
    }

    override suspend fun recordSessionReturning(session: CompletedSession): Result<RecordedSession> = ioResult(
        { MeditationError.RecordFailed(it) }
    ) {
        val json = recorder.recordWithSession(
            session.meditationId.value,
            session.durationSeconds.toDouble(),
            session.tzOffsetMinutes
        )
        val parsed = json?.takeIf { it.isNotBlank() }?.let { JSONObject(it) }
            ?: throw IllegalStateException("session not persisted (empty record reply)")
        RecordedSession(
            id = parsed.getString("sessionId"),
            completedAtMillis = parsed.getLong("completedAtMillis"),
            durationSeconds = parsed.getDouble("durationSeconds").toInt(),
        )
    }
}
