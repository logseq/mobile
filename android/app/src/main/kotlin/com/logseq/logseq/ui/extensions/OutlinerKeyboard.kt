package com.logseq.logseq.ui.extensions

import android.view.KeyEvent
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent as ComposeKeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import com.logseq.logseq.ui.DocumentFind

internal val LocalOutlineKeys = compositionLocalOf<DocumentFind.Surface?> { null }

internal fun blockCommand(code: Int, shift: Boolean, ctrl: Boolean, meta: Boolean, alt: Boolean): String? {
    if (ctrl && meta || alt && (ctrl || meta)) return null
    if (code == KeyEvent.KEYCODE_DPAD_UP || code == KeyEvent.KEYCODE_DPAD_DOWN) {
        val up = code == KeyEvent.KEYCODE_DPAD_UP
        return when {
            shift && (alt || meta) -> if (up) "moveUp" else "moveDown"
            ctrl && !shift -> if (up) "collapse" else "expand"
            meta && !shift -> if (up) "first" else "last"
            ctrl || alt -> null
            shift -> if (up) "extendUp" else "extendDown"
            up -> "up"
            else -> "down"
        }
    }
    if (alt) return null
    if (ctrl || meta) return when (code) {
        KeyEvent.KEYCODE_A -> "selectAll"
        KeyEvent.KEYCODE_C -> "copy"
        KeyEvent.KEYCODE_X -> "cut"
        KeyEvent.KEYCODE_MOVE_HOME -> "first"
        KeyEvent.KEYCODE_MOVE_END -> "last"
        KeyEvent.KEYCODE_ENTER -> "task"
        else -> null
    }.takeUnless { shift }
    return when (code) {
        KeyEvent.KEYCODE_TAB -> if (shift) "outdent" else "indent"
        KeyEvent.KEYCODE_DPAD_LEFT -> "left"
        KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> "right"
        KeyEvent.KEYCODE_ESCAPE -> "unselect"
        KeyEvent.KEYCODE_DEL, KeyEvent.KEYCODE_FORWARD_DEL -> "delete"
        else -> null
    }
}

internal fun DocumentFind.Surface.blockKey(event: ComposeKeyEvent, row: String = ""): Boolean {
    if (DocumentFind.visible || event.type != KeyEventType.KeyDown) return false
    val command = blockCommand(event.nativeKeyEvent.keyCode, event.isShiftPressed,
        event.isCtrlPressed, event.isMetaPressed, event.isAltPressed) ?: return false
    // A row control retains its own activation and accessibility actions.
    if (row.isNotEmpty() && (focusedEditor == row || event.key !in listOf(Key.DirectionUp, Key.DirectionDown,
            Key.DirectionLeft, Key.DirectionRight))) return false
    send(command, row, 0)
    return true
}
