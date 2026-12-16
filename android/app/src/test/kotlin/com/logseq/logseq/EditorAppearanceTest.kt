package com.logseq.logseq

import android.view.KeyEvent
import com.logseq.logseq.ui.DocumentMatch
import com.logseq.logseq.ui.documentMatches
import com.logseq.logseq.ui.extensions.blockCommand
import org.junit.Assert.*
import org.junit.Test

class EditorAppearanceTest {
    @Test fun defaultsAreSteadyAndResizingIsBounded() {
        val value = EditorAppearance()
        assertEquals(EditorCursorShape.BoldLine, value.cursor)
        assertFalse(value.blink)
        assertEquals(70, value.resized(-1000).sizePercent)
        assertEquals(200, value.resized(1000).sizePercent)
        assertEquals(1.1f, value.resized(10).scale, 0.001f)
        assertEquals(EditorCursorShape.BoldLine, EditorCursorShape.fromId("future-shape"))
    }
    @Test fun shortcutsRespectLayoutsModifiersAndNumpad() {
        fun action(key: Int = KeyEvent.KEYCODE_UNKNOWN, c: Char = ' ', ctrl: Boolean = true, alt: Boolean = false) =
            editorShortcutAction(key, c.code, ctrl, alt, false)
        assertEquals(EditorShortcutAction.Increase, action(c = '+'))
        assertEquals(EditorShortcutAction.Increase, action(c = '='))
        assertEquals(EditorShortcutAction.Increase, action(KeyEvent.KEYCODE_NUMPAD_ADD))
        assertEquals(EditorShortcutAction.Decrease, action(c = '-'))
        assertEquals(EditorShortcutAction.Decrease, action(KeyEvent.KEYCODE_NUMPAD_SUBTRACT))
        assertEquals(EditorShortcutAction.Reset, action(KeyEvent.KEYCODE_0))
        assertEquals(EditorShortcutAction.Reset, action(KeyEvent.KEYCODE_NUMPAD_0))
        assertEquals(EditorShortcutAction.OpenSettings, action(c = ','))
        assertNull(action(c = ',', ctrl = false))
        assertNull(action(c = ',', alt = true))
        assertNull(action(c = '+', ctrl = false))
        assertNull(action(c = '+', alt = true))
        assertNull(editorShortcutAction(KeyEvent.KEYCODE_PLUS, '+'.code, true, false, true))
        assertNull(action(KeyEvent.KEYCODE_V, 'v'))
        assertNull(action(KeyEvent.KEYCODE_MINUS, 'ß'))
        assertEquals(EditorShortcutAction.Decrease, editorShortcutAction(KeyEvent.KEYCODE_MINUS, 0, true, false, false))
    }
    @Test fun documentAndApplicationCommandsSupportBothModifierFamilies() {
        for (mac in listOf(false, true)) {
            fun action(code: Int, symbol: Int = 0) = editorShortcutAction(code, symbol, !mac, false, mac)
            assertEquals(EditorShortcutAction.Find, action(KeyEvent.KEYCODE_F))
            assertEquals(EditorShortcutAction.Search, action(KeyEvent.KEYCODE_K))
            assertEquals(EditorShortcutAction.Increase, action(KeyEvent.KEYCODE_PLUS, '+'.code))
            assertEquals(EditorShortcutAction.Decrease, action(KeyEvent.KEYCODE_MINUS, '-'.code))
            assertEquals(EditorShortcutAction.Help, action(KeyEvent.KEYCODE_SLASH, '/'.code))
            assertNull(action(KeyEvent.KEYCODE_RIGHT_BRACKET, ']'.code))
            assertEquals("moveUp", blockCommand(KeyEvent.KEYCODE_DPAD_UP, true, false, mac, !mac))
            assertEquals("selectAll", blockCommand(KeyEvent.KEYCODE_A, false, !mac, mac, false))
        }
        assertEquals("extendUp", blockCommand(KeyEvent.KEYCODE_DPAD_UP, true, false, false, false))
        assertEquals("right", blockCommand(KeyEvent.KEYCODE_ENTER, false, false, false, false))
        assertEquals("collapse", blockCommand(KeyEvent.KEYCODE_DPAD_UP, false, true, false, false))
        assertNull(blockCommand(KeyEvent.KEYCODE_DPAD_UP, true, true, false, true))
    }

    @Test fun documentMatchesAreOrderedByBlockThenUtf16Position() {
        val rows = listOf("z" to "📝 Äpfel äpfel", "a" to "ÄPFEL")
        assertEquals(listOf(DocumentMatch("z", 3, 8), DocumentMatch("z", 9, 14),
            DocumentMatch("a", 0, 5)), documentMatches(rows, "äpfel"))
        assertTrue(documentMatches(rows, "").isEmpty())
    }

    @Test fun settingsDestinationUsesAStableRegisteredLink() {
        assertEquals(EditorSettingsDestination.General, EditorSettingsDestination.resolve("logseq://settings/general"))
        assertEquals(EditorSettingsDestination.Editor, EditorSettingsDestination.resolve("logseq://settings/editor"))
        assertNull(EditorSettingsDestination.resolve("logseq://settings/unknown"))
        assertNull(EditorSettingsDestination.resolve("https://settings/editor"))
        assertNull(EditorSettingsDestination.resolve("logseq://settings/editor?other=1"))
        assertNull(EditorSettingsDestination.resolve("logseq://settings/editor#other"))
        assertNull(EditorSettingsDestination.resolve("logseq://settings/editor/more"))
        assertEquals("logseq://settings/editor", AndroidAppEntryParser.deepLink("logseq://settings/editor")?.get("url"))
        for (invalid in listOf("logseq://settings/editor?other=1", "logseq://settings/editor#other",
                "logseq://user@settings/editor", "logseq://settings:123/editor", "logseq://settings/unknown")) {
            assertNull(AndroidAppEntryParser.deepLink(invalid))
        }
    }
}
