package com.mn.android.settings

import com.mn.android.domain.settings.AppLanguage
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

class AppLocaleTest {

    @Test
    fun system_resolvesFromLanguage() {
        assertEquals("uk", AppLanguage.SYSTEM.resolvedCode("uk-UA"))
        assertEquals("ru", AppLanguage.SYSTEM.resolvedCode("ru-RU"))
        assertEquals("en", AppLanguage.SYSTEM.resolvedCode("pl-PL"))
        assertEquals("en", AppLanguage.SYSTEM.resolvedCode("en-US"))
        assertEquals("en", AppLanguage.SYSTEM.resolvedCode(""))
    }

    @Test
    fun explicitOverridesSystem() {
        assertEquals("ru", AppLanguage.RUSSIAN.resolvedCode("uk-UA"))
        assertEquals("uk", AppLanguage.UKRAINIAN.resolvedCode("ru-RU"))
        assertEquals("en", AppLanguage.ENGLISH.resolvedCode("uk-UA"))
    }

    @Test
    fun fromTag_handlesNullAndUnknown() {
        assertEquals(AppLanguage.SYSTEM, AppLanguage.fromTag(null))
        assertEquals(AppLanguage.SYSTEM, AppLanguage.fromTag("xx"))
        assertEquals(AppLanguage.UKRAINIAN, AppLanguage.fromTag("uk"))
        assertEquals(AppLanguage.RUSSIAN, AppLanguage.fromTag("ru"))
        assertEquals(AppLanguage.ENGLISH, AppLanguage.fromTag("en"))
    }
}
