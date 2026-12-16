package com.logseq.logseq

import android.content.Context
import android.view.KeyEvent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.core.content.edit
import java.net.URI

internal enum class EditorCursorShape(val id: String) {
    Line("line"), BoldLine("bold-line"), Underline("underline"), Block("block");
    companion object {
        fun fromId(id: String?) = entries.firstOrNull { it.id == id } ?: BoldLine
    }
}

internal data class EditorAppearance(
    val sizePercent: Int = 100,
    val cursor: EditorCursorShape = EditorCursorShape.BoldLine,
    val blink: Boolean = false,
    val uiPercent: Int = 100,
) {
    val scale: Float get() = sizePercent / 100f
    fun resized(change: Int) = copy(sizePercent = (sizePercent + change).coerceIn(70, 200))
}

internal val LocalEditorAppearance = staticCompositionLocalOf { EditorAppearance() }

internal class EditorAppearancePreferences(context: Context) {
    private val preferences = context.getSharedPreferences("deltos.editor-appearance", Context.MODE_PRIVATE)
    var value by mutableStateOf(EditorAppearance(
        sizePercent = preferences.getInt("sizePercent", 100).coerceIn(70, 200),
        cursor = EditorCursorShape.fromId(preferences.getString("cursor", null)),
        blink = preferences.getBoolean("blink", false),
        uiPercent = preferences.getInt("uiPercent", 100).coerceIn(80, 160),
    ))
        private set

    fun update(next: EditorAppearance) {
        value = next.copy(sizePercent = next.sizePercent.coerceIn(70, 200), uiPercent = next.uiPercent.coerceIn(80, 160))
        preferences.edit {
            putInt("sizePercent", value.sizePercent)
            putInt("uiPercent", value.uiPercent)
            putString("cursor", value.cursor.id)
            putBoolean("blink", value.blink)
        }
    }
}

internal enum class EditorShortcutAction { Increase, Decrease, Reset, OpenSettings, Find, Search, Help }

internal fun editorShortcutAction(event: KeyEvent): EditorShortcutAction? {
    if (event.action != KeyEvent.ACTION_DOWN) return null
    val withoutControl = event.metaState and (KeyEvent.META_CTRL_MASK or KeyEvent.META_META_MASK).inv()
    return editorShortcutAction(event.keyCode, event.getUnicodeChar(withoutControl),
        event.isCtrlPressed, event.isAltPressed, event.isMetaPressed)
}

/** Interpret characters as well as key codes so German '+' and the numpad work. */
internal fun editorShortcutAction(keyCode: Int, character: Int, ctrl: Boolean, alt: Boolean, meta: Boolean): EditorShortcutAction? {
    if (ctrl == meta || alt) return null
    return when {
        keyCode == KeyEvent.KEYCODE_F -> EditorShortcutAction.Find
        keyCode == KeyEvent.KEYCODE_K -> EditorShortcutAction.Search
        com.logseq.logseq.ui.isShortcutHelpKey(keyCode, character, ctrl, alt, meta) -> EditorShortcutAction.Help
        character == ','.code || (character == 0 && keyCode == KeyEvent.KEYCODE_COMMA) -> EditorShortcutAction.OpenSettings
        keyCode == KeyEvent.KEYCODE_NUMPAD_ADD || (character == 0 && keyCode == KeyEvent.KEYCODE_PLUS) || character == '+'.code || character == '='.code -> EditorShortcutAction.Increase
        keyCode == KeyEvent.KEYCODE_NUMPAD_SUBTRACT || (character == 0 && keyCode == KeyEvent.KEYCODE_MINUS) || character == '-'.code -> EditorShortcutAction.Decrease
        keyCode == KeyEvent.KEYCODE_0 || keyCode == KeyEvent.KEYCODE_NUMPAD_0 -> EditorShortcutAction.Reset
        else -> null
    }
}

/** One registered destination for the Settings row and incoming app links. */
internal enum class EditorSettingsDestination(val id: String, val url: String) {
    General("general", "logseq://settings/general"),
    Editor("editor", "logseq://settings/editor");
    companion object {
        fun resolve(url: String?): EditorSettingsDestination? {
            val uri = runCatching { URI(url ?: return null) }.getOrNull() ?: return null
            return resolve(uri.scheme, uri.host, uri.path).takeIf { uri.rawQuery == null && uri.fragment == null && uri.port == -1 && uri.userInfo == null }
        }
        private fun resolve(scheme: String?, host: String?, path: String?) =
            entries.firstOrNull { scheme == "logseq" && host == "settings" && path == "/${it.id}" }
    }
}
