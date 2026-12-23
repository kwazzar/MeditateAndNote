package com.mn.android.data.reflection

import android.content.Context
import com.mn.android.domain.reflection.ReflectionConsentStore

/**
 * Where reflection conversations live: one opaque Swift-encoded JSON document
 * per conversation in SharedPreferences (the AIDraftSessionStorage precedent).
 * Kotlin never parses the document — the reflection scale is one active
 * conversation plus saved ones, so a scan-all read is fine.
 */
class ReflectionConversationStorage(context: Context) {

    private val prefs = context.applicationContext
        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun load(id: String): String? = prefs.getString(KEY_PREFIX + id, null)

    fun save(id: String, document: String) {
        prefs.edit().putString(KEY_PREFIX + id, document).apply()
    }

    fun delete(id: String) {
        prefs.edit().remove(KEY_PREFIX + id).apply()
    }

    /** Every (conversationId, document) pair currently stored. */
    fun all(): List<Pair<String, String>> =
        prefs.all.entries.mapNotNull { (key, value) ->
            if (key.startsWith(KEY_PREFIX) && value is String) {
                key.removePrefix(KEY_PREFIX) to value
            } else {
                null
            }
        }

    private companion object {
        const val PREFS = "reflection_conversations"
        const val KEY_PREFIX = "conv_"
    }
}

/** The cloud-processing acknowledgement, same key name as the iOS store. */
class ReflectionConsentStorage(context: Context) : ReflectionConsentStore {

    private val prefs = context.applicationContext
        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    override fun hasAcknowledgedCloudProcessing(): Boolean =
        prefs.getBoolean(KEY_ACKNOWLEDGED, false)

    override fun acknowledgeCloudProcessing() {
        prefs.edit().putBoolean(KEY_ACKNOWLEDGED, true).apply()
    }

    private companion object {
        const val PREFS = "reflection_consent"
        const val KEY_ACKNOWLEDGED = "reflection.cloudProcessingAcknowledged"
    }
}
