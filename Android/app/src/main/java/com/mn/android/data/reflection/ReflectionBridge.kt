package com.mn.android.data.reflection

/**
 * Kotlin stub for the Swift `@_cdecl` reflection bridge
 * (`ReflectionBridge.swift` in MeditateAndNoteCoreJNI).
 *
 * Division of labour mirrors AIDraft: Swift owns the aggregate and every
 * transition, Kotlin owns the stored bytes. Each call answers with one JSON
 * envelope — `{"ok":true,"conversation":{…}}` or
 * `{"ok":false,"error":"<kind>"}` — and the conversation document itself is
 * opaque here: it round-trips through SharedPrefs untouched.
 */
object ReflectionBridge {

    init {
        // Force the .so load via a generated class (same trick as
        // SessionRecorder): hand-written externals have no loader hook.
        Class.forName("com.mn.core.ReflectionConversation")
    }

    external fun createConversation(
        conversationId: String,
        sessionId: String,
        meditationId: String,
        title: String,
        category: String,
        completedAtMillis: Long,
        durationSeconds: Double,
    ): String

    external fun conversationView(conversationJson: String): String

    external fun appendUser(conversationJson: String, text: String, atMillis: Long): String

    external fun appendModel(
        conversationJson: String,
        callId: String,
        text: String,
        atMillis: Long,
    ): String

    external fun appendTrace(conversationJson: String, traceJson: String, atMillis: Long): String

    external fun setProposal(conversationJson: String, body: String, atMillis: Long): String

    external fun markSaved(conversationJson: String, noteId: String, atMillis: Long): String

    external fun practiceSummary(
        excludeSessionId: String,
        beforeMillis: Long,
        daysBack: Int,
        currentStreak: Int,
    ): String
}
