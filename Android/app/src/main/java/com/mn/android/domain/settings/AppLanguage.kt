package com.mn.android.domain.settings

import java.util.Locale

/**
 * App language selection. Mirrors iOS `AppLanguage` enum.
 */
enum class AppLanguage(
    /** IETF language tag; null = follow system. */
    val tag: String?,
    /** Display name in the *selected* language (native spelling). */
    val displayName: String
) {
    SYSTEM(null, "System"),
    ENGLISH("en", "English"),
    UKRAINIAN("uk", "Українська"),
    RUSSIAN("ru", "Русский");

    /** Resolve to the actual IETF tag used for resources. */
    fun resolvedCode(systemLanguage: String = Locale.getDefault().language): String =
        when (this) {
            ENGLISH -> "en"
            UKRAINIAN -> "uk"
            RUSSIAN -> "ru"
            SYSTEM -> when {
                systemLanguage.startsWith("uk") -> "uk"
                systemLanguage.startsWith("ru") -> "ru"
                else -> "en"
            }
        }

    companion object {
        fun fromTag(tag: String?) = values().firstOrNull { it.tag == tag } ?: SYSTEM
    }
}
