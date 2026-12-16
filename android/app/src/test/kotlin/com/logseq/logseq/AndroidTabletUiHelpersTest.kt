package com.logseq.logseq

import android.view.KeyEvent
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.logseq.logseq.ui.DeltosUiLanguage
import com.logseq.logseq.ui.UI_SCALE_MAX_PERCENT
import com.logseq.logseq.ui.UI_SCALE_MIN_PERCENT
import com.logseq.logseq.ui.clampUiScalePercent
import com.logseq.logseq.ui.documentFindStrings
import com.logseq.logseq.ui.filterShortcutHelpGroups
import com.logseq.logseq.ui.formatDocumentFindStatus
import com.logseq.logseq.ui.isShortcutHelpKey
import com.logseq.logseq.ui.scaledAppDensity
import com.logseq.logseq.ui.scaledViewportDp
import com.logseq.logseq.ui.shortcutHelpGroups
import com.logseq.logseq.ui.shortcutHelpStrings
import org.junit.Assert.*
import org.junit.Test

class AndroidTabletUiHelpersTest {
    @Test fun scaledAppDensityClampsRangeAndNeverDoubleScalesFontScale() {
        val base = Density(density = 2.0f, fontScale = 1.25f)

        val defaultDensity = scaledAppDensity(base, 100)
        assertEquals(2.0f, defaultDensity.density, 0.0001f)
        assertEquals(1.25f, defaultDensity.fontScale, 0.0001f)

        val enlarged = scaledAppDensity(base, 150)
        assertEquals(3.0f, enlarged.density, 0.0001f)
        assertEquals(1.25f, enlarged.fontScale, 0.0001f)

        val compact = scaledAppDensity(base, 80)
        assertEquals(1.6f, compact.density, 0.0001f)
        assertEquals(1.25f, compact.fontScale, 0.0001f)

        assertEquals(UI_SCALE_MIN_PERCENT, clampUiScalePercent(20))
        assertEquals(UI_SCALE_MAX_PERCENT, clampUiScalePercent(240))
        assertEquals(2.0f * 0.8f, scaledAppDensity(base, 10).density, 0.0001f)
        assertEquals(2.0f * 1.6f, scaledAppDensity(base, 300).density, 0.0001f)
    }

    @Test fun scaledViewportDpAccountsForActiveDensityRatio() {
        val base = Density(density = 2.0f, fontScale = 1.0f)
        val at160 = scaledAppDensity(base, 160)
        val at80 = scaledAppDensity(base, 80)

        assertEquals(1000.dp.value, scaledViewportDp(1000, base, base).value, 0.01f)
        assertEquals(625.dp.value, scaledViewportDp(1000, at160, base).value, 0.01f)
        assertEquals(1250.dp.value, scaledViewportDp(1000, at80, base).value, 0.01f)
        assertEquals(1000.dp.value, scaledViewportDp(1000, at160, null).value, 0.01f)
    }

    @Test fun documentFindStatusFormattingHandlesEmptyNoMatchAndPositions() {
        assertEquals("", formatDocumentFindStatus("", 0, 0))
        assertEquals("", formatDocumentFindStatus("", 1, 3))
        assertEquals("0 / 0", formatDocumentFindStatus("note", 0, 0))
        assertEquals("0 / 0", formatDocumentFindStatus("note", 2, 0))
        assertEquals("1 / 4", formatDocumentFindStatus("note", 1, 4))
        assertEquals("4 / 4", formatDocumentFindStatus("note", 9, 4))
        assertEquals("0 / 4", formatDocumentFindStatus("note", -1, 4))
    }

    @Test fun shortcutHelpFiltersByLabelKeycapCategoryAndMultilingualKeywords() {
        for (language in DeltosUiLanguage.entries) {
            val all = shortcutHelpGroups(language)
            assertTrue(all.size >= 4)
            assertEquals(all, filterShortcutHelpGroups(all, ""))
            assertEquals(all, filterShortcutHelpGroups(all, "   "))

            val findMatches = filterShortcutHelpGroups(all, "find")
            assertTrue("Find shortcut must be discoverable in $language", findMatches.isNotEmpty())

            val zoomMatches = filterShortcutHelpGroups(all, "zoom")
            assertTrue("Zoom shortcuts must be discoverable in $language", zoomMatches.isNotEmpty())

            val none = filterShortcutHelpGroups(all, "nonexistent-token-xyz")
            assertTrue(none.isEmpty())

            assertTrue(documentFindStrings(language).placeholder.isNotBlank())
            assertTrue(documentFindStrings(language).formatMatchDescription(2, 5).contains("2"))
            assertTrue(documentFindStrings(language).formatMatchDescription(0, 0).isNotBlank())
            assertTrue(shortcutHelpStrings(language).title.isNotBlank())
        }

        val german = shortcutHelpGroups(DeltosUiLanguage.De)
        val germanFind = filterShortcutHelpGroups(german, "suche dokument")
        assertEquals(1, germanFind.size)
        assertEquals("navigation", germanFind.single().id)
        assertTrue(filterShortcutHelpGroups(german, "globale suche").isNotEmpty())
        assertTrue(filterShortcutHelpGroups(german, "verschieben").isNotEmpty())
        assertTrue(filterShortcutHelpGroups(german, "ausklappen").isNotEmpty())
        assertTrue(filterShortcutHelpGroups(german, "dokumentanfang").isNotEmpty())
        assertTrue(filterShortcutHelpGroups(german, "zeilenanfang").isNotEmpty())
        assertTrue(filterShortcutHelpGroups(german, "wort").isNotEmpty())
        assertTrue(filterShortcutHelpGroups(german, "80 160").isNotEmpty())
    }

    @Test fun shortcutHelpKeyDetectionCoversCtrlMetaSlashQuestionAndNumpad() {
        assertTrue(isShortcutHelpKey(KeyEvent.KEYCODE_SLASH, '/'.code, ctrl = true, alt = false, meta = false))
        assertTrue(isShortcutHelpKey(KeyEvent.KEYCODE_SLASH, '?'.code, ctrl = true, alt = false, meta = false))
        assertTrue(isShortcutHelpKey(KeyEvent.KEYCODE_7, '/'.code, ctrl = true, alt = false, meta = false))
        assertTrue(isShortcutHelpKey(KeyEvent.KEYCODE_MINUS, '?'.code, ctrl = false, alt = false, meta = true))
        assertTrue(isShortcutHelpKey(KeyEvent.KEYCODE_NUMPAD_DIVIDE, 0, ctrl = true, alt = false, meta = false))
        assertTrue(isShortcutHelpKey(KeyEvent.KEYCODE_SLASH, 0, ctrl = false, alt = false, meta = true))

        assertFalse(isShortcutHelpKey(KeyEvent.KEYCODE_SLASH, '/'.code, ctrl = false, alt = false, meta = false))
        assertFalse(isShortcutHelpKey(KeyEvent.KEYCODE_SLASH, '/'.code, ctrl = true, alt = false, meta = true))
        assertFalse(isShortcutHelpKey(KeyEvent.KEYCODE_SLASH, '/'.code, ctrl = true, alt = true, meta = false))
        assertFalse(isShortcutHelpKey(KeyEvent.KEYCODE_F, 'f'.code, ctrl = true, alt = false, meta = false))
    }
}
