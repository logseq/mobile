package com.logseq.logseq.ui

import android.view.KeyEvent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onPreviewKeyEvent
import com.logseq.logseq.editorShortcutAction
import com.logseq.logseq.EditorShortcutAction

@Composable
internal fun Modifier.editorShortcuts(onAction: (EditorShortcutAction) -> Boolean): Modifier {
    val consumed = remember { mutableSetOf<Int>() }
    fun handle(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_UP && consumed.remove(event.keyCode)) return true
        if (event.action != KeyEvent.ACTION_DOWN) return false
        val action = editorShortcutAction(event) ?: return false
        if (!onAction(action)) return false
        consumed.add(event.keyCode)
        return true
    }
    // Let a physical-keyboard IME resolve the layout before evaluating shortcuts.
    return onPreviewKeyEvent { handle(it.nativeKeyEvent) }
}
