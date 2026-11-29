package com.mn.android.infrastructure.persistence.local.settings

import android.content.Context
import android.content.SharedPreferences
import com.mn.android.domain.theme.ThemeSelectionStore
import com.mn.android.domain.theme.model.MainTheme

/**
 * Android side of the Swift `ThemeManager` storage
 * (`MeditateAndNote/Services/Theme/ThemeManager.swift`): one theme key.
 *
 * Key `selectedMainTheme` matches the Swift `storageKey` so the two platforms
 * stay readable side by side; storage is per-platform (SharedPreferences here,
 * UserDefaults there), nothing shared.
 */
object MnThemeStore : ThemeSelectionStore {

    private const val PREFS = "theme"
    private const val KEY = "selectedMainTheme"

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

    override var selected: MainTheme
        get() = MainTheme.fromStorageKey(prefs?.getString(KEY, null))
        set(value) {
            // commit, not apply: the theme is picked once and must survive the
            // user swiping the app away right after the tap — the async flush
            // can take seconds under the startup load and dies with the
            // process. The neighbours use apply(); a lost theme is visible.
            prefs?.edit()?.putString(KEY, value.storageKey)?.commit()
        }
}
