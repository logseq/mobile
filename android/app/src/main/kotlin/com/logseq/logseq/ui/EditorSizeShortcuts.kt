package com.logseq.logseq.ui

import android.view.KeyEvent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onPreInterceptKeyBeforeSoftKeyboard
import androidx.compose.ui.input.key.onPreviewKeyEvent
import com.logseq.logseq.editorShortcutAction
import com.logseq.logseq.runtime.LogseqRuntime

@Composable
internal fun Modifier.editorSizeShortcuts(runtime: LogseqRuntime): Modifier {
    val consumed = remember { mutableSetOf<Int>() }
    fun handle(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_UP && consumed.remove(event.keyCode)) return true
        if (event.action != KeyEvent.ACTION_DOWN) return false
        val action = editorShortcutAction(event) ?: return false
        if (!runtime.handleEditorShortcut(action)) return false
        consumed.add(event.keyCode)
        return true
    }
    return onPreInterceptKeyBeforeSoftKeyboard { handle(it.nativeKeyEvent) }
        .onPreviewKeyEvent { handle(it.nativeKeyEvent) }
}
