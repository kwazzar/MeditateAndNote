package com.mn.android.presentation.theme

import com.mn.android.domain.theme.ThemeSelectionStore
import com.mn.android.domain.theme.model.MainTheme
import com.mn.android.presentation.theme.ui.MnThemeManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards `select` as the one write path: the picker used to write the store
 * directly, which left `theme` — the state every `MnTheme.*` color reads —
 * stale until the process restarted.
 */
class MnThemeManagerTest {

    private class FakeThemeStore(initial: MainTheme = MainTheme.DARK_ZEN) : ThemeSelectionStore {
        override var selected: MainTheme = initial
    }

    @Test
    fun select_movesTheObservableStateAndPersistsThroughTheStore() {
        val store = FakeThemeStore()
        val manager = MnThemeManager(MainTheme.DARK_ZEN, store, isPro = { true })

        manager.select(MainTheme.OBSIDIAN)

        assertEquals(MainTheme.OBSIDIAN, manager.theme)
        assertEquals(MainTheme.OBSIDIAN, store.selected)
    }

    @Test
    fun select_refusesALockedThemeWithoutTheEntitlement() {
        val store = FakeThemeStore()
        val manager = MnThemeManager(MainTheme.DARK_ZEN, store, isPro = { false })

        assertTrue(manager.isLocked(MainTheme.OBSIDIAN))
        manager.select(MainTheme.OBSIDIAN)

        assertEquals(MainTheme.DARK_ZEN, manager.theme)
        assertEquals(MainTheme.DARK_ZEN, store.selected)
    }

    @Test
    fun isLocked_freeThemesStayAvailableWithoutTheEntitlement() {
        val manager = MnThemeManager(MainTheme.DARK_ZEN, FakeThemeStore(), isPro = { false })

        assertFalse(manager.isLocked(MainTheme.DARK_ZEN))
        assertFalse(manager.isLocked(MainTheme.BREATHING))
    }

    @Test
    fun init_clampsALockedPickForRenderingButNeverWritesTheStore() {
        val store = FakeThemeStore(MainTheme.OBSIDIAN)
        val manager = MnThemeManager(MainTheme.OBSIDIAN, store, isPro = { false })

        // iOS `ThemeManager.init` behaves the same: the clamp is display-only
        // so a paying user whose entitlement cache lagged at launch keeps
        // the stored premium pick.
        assertEquals(MainTheme.DARK_ZEN, manager.theme)
        assertEquals(MainTheme.OBSIDIAN, store.selected)
    }
}