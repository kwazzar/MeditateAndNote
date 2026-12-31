package com.mn.android.infrastructure.persistence.local.settings

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList
import androidx.appcompat.app.AppCompatDelegate
import com.mn.android.domain.settings.AppLanguage

/**
 * Persisted app language selection.
 * SharedPreferences key must match iOS `app.language`.
 */
object AppLocaleStore {
    private const val PREFS = "app_locale"
    private const val KEY = "app.language"

    @Volatile
    private var prefs: SharedPreferences? = null

    fun configure(context: Context) {
        if (prefs == null) {
            synchronized(this) {
                if (prefs == null) {
                    prefs = context.applicationContext
                        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                }
            }
        }
    }

    fun selected(context: Context): AppLanguage {
        val p = prefs ?: context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return AppLanguage.fromTag(p.getString(KEY, null))
    }

    fun set(context: Context, language: AppLanguage) {
        prefs?.edit()?.putString(KEY, language.tag)?.apply()
    }
}

/**
 * Context wrapper that applies the selected app locale.
 * Uses per-app locales API (AppCompat 1.6+, minSdk 28 handled via AppCompatDelegate).
 */
object AppLocale {

    /**
     * Wrap a Context so that resources resolve in the selected language.
     * Call this in `attachBaseContext` of Application and Activity.
     */
    @SuppressLint("ApplySharedPref")
    fun wrap(context: Context, selection: AppLanguage = SYSTEM): Context {
        return when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> {
                val locale = if (selection.tag != null) Locale(selection.tag) else Locale.getDefault()
                val localeList = LocaleList.forLanguageTags(selection.tag ?: "")
                context.createConfigurationContext(
                    context.resources.configuration.apply {
                        setLocales(localeList)
                    }
                )
            }
            else -> {
                val locale = if (selection.tag != null) Locale(selection.tag) else Locale.getDefault()
                val config = context.resources.configuration
                config.setLocale(locale)
                context.createConfigurationContext(config)
            }
        }
    }

    /** Resolved language code for this context (for AI prompts). */
    fun languageCode(context: Context): String {
        val selection = AppLocaleStore.selected(context.applicationContext)
        return selection.resolvedCode()
    }
}
