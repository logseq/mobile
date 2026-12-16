package com.logseq.logseq.ui.extensions

import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.style.ResolvedTextDirection
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import com.logseq.logseq.EditorAppearance
import com.logseq.logseq.EditorCursorShape
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.isActive

/** Draws only the caret. Compose retains input, selection, IME and accessibility. */
@Composable
internal fun EditorCursorDecoration(
    state: TextFieldState,
    appearance: EditorAppearance,
    layout: () -> TextLayoutResult?,
    interaction: MutableInteractionSource,
    scroll: ScrollState,
    enabled: Boolean,
    color: Color,
    visualOffset: () -> Int,
    content: @Composable () -> Unit,
) {
    val focused by interaction.collectIsFocusedAsState()
    var visible by remember { mutableStateOf(true) }
    LaunchedEffect(focused, enabled, appearance.blink) {
        visible = true
        if (focused && enabled && appearance.blink) {
            snapshotFlow { state.selection to state.text.length }.collectLatest {
                visible = true
                while (isActive) {
                    delay(600)
                    visible = !visible
                }
            }
        }
    }
    Box(Modifier.fillMaxWidth().clipToBounds().drawWithContent {
        drawContent()
        if (!focused || !enabled || !state.selection.collapsed || !visible) return@drawWithContent
        val result = layout() ?: return@drawWithContent
        val text = result.layoutInput.text.text
        val offset = visualOffset().coerceIn(0, text.length)
        val caret = result.getCursorRect(offset)
        val top = caret.top - scroll.value
        val bottom = caret.bottom - scroll.value
        val height = bottom - top
        if (height <= 0f || bottom <= 0f || top >= size.height) return@drawWithContent
        val lineWidth = if (appearance.cursor == EditorCursorShape.BoldLine) 3.dp.toPx() else 1.dp.toPx()
        if (appearance.cursor == EditorCursorShape.Line || appearance.cursor == EditorCursorShape.BoldLine) {
            val left = (caret.left - lineWidth / 2).coerceIn(0f, (size.width - lineWidth).coerceAtLeast(0f))
            drawRect(color, Offset(left, top), Size(lineWidth, height))
        } else {
            // Bounding boxes account for variable-width text, surrogate pairs and RTL.
            // At a line end use a compact empty cell without spanning the next line.
            val glyph = if (offset < text.length && text[offset] != '\n') result.getBoundingBox(offset) else null
            val desiredWidth = (glyph?.width?.takeIf { it > 0f } ?: height * 0.5f).coerceAtLeast(3.dp.toPx())
            val edge = caret.left.coerceIn(0f, size.width)
            val rtl = result.getParagraphDirection(offset) == ResolvedTextDirection.Rtl
            val width = if (glyph != null) desiredWidth else minOf(desiredWidth, if (rtl) edge else size.width - edge)
            val left = glyph?.left ?: if (rtl) edge - width else edge
            if (width < 3.dp.toPx()) {
                val border = 1.dp.toPx()
                drawRect(color, Offset((edge - border / 2).coerceIn(0f, (size.width - border).coerceAtLeast(0f)), top), Size(border, height))
                return@drawWithContent
            }
            when (appearance.cursor) {
                EditorCursorShape.Underline -> drawRect(color, Offset(left, bottom - 2.dp.toPx()), Size(width, 2.dp.toPx()))
                EditorCursorShape.Block -> {
                    // A translucent fill and outline preserve the character under the caret.
                    val border = 1.dp.toPx()
                    drawRect(color.copy(alpha = 0.14f), Offset(left, top), Size(width, height))
                    drawRect(color, Offset(left + border / 2, top + border / 2),
                        Size((width - border).coerceAtLeast(0f), (height - border).coerceAtLeast(0f)), style = Stroke(border))
                }
            }
        }
    }) { content() }
}
