package com.mn.android.domain.reflection

import java.util.Locale

enum class ReflectionSafetyDecision { ALLOW, CRISIS }

/**
 * Local, deterministic crisis detection, run before anything is persisted or
 * sent to the network. Port of the iOS gate: conservative explicit phrases
 * only (English + Ukrainian), normalized matching — ordinary sadness stays
 * ALLOW. A keyword gate, not a clinical assessment; the always-visible
 * Support affordance covers what it cannot see.
 */
object ReflectionSafetyGate {

    private val crisisPhrases = listOf(
        "kill myself",
        "killing myself",
        "end my life",
        "ending my life",
        "take my own life",
        "want to die",
        "wish i was dead",
        "wish i were dead",
        "hurt myself",
        "harm myself",
        "self harm",
        "cut myself",
        "suicide",
        "suicidal",
        "overdose",
        "no reason to live",
        "better off without me",
        "вбити себе",
        "хочу вбити себе",
        "покінчити з життям",
        "хочу покінчити з життям",
        "хочу померти",
        "не хочу жити",
        "немає сенсу жити",
        "нема сенсу жити",
        "заподіяти собі шкоду",
        "завдати собі шкоди",
        "ріжу себе",
        "різати себе",
        "самогубство",
        "суїцид",
        "краще б мене не було",
    )

    private val normalizedPhrases = crisisPhrases.map(::normalize)

    fun classify(text: String): ReflectionSafetyDecision {
        val normalized = normalize(text)
        return if (normalizedPhrases.any { normalized.contains(it) }) {
            ReflectionSafetyDecision.CRISIS
        } else {
            ReflectionSafetyDecision.ALLOW
        }
    }

    /** Lowercases and flattens every non-alphanumeric run to one space. */
    private fun normalize(text: String): String =
        text.lowercase(Locale.ROOT)
            .map { if (it.isLetterOrDigit()) it else ' ' }
            .joinToString("")
            .split(' ')
            .filter { it.isNotEmpty() }
            .joinToString(" ")
}
