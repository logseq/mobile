package com.logseq.logseq.ui.extensions

import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollDispatcher
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.ResolvedTextDirection
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp
import com.logseq.logseq.EditorAppearance
import com.logseq.logseq.EditorCursorShape
import com.logseq.logseq.ui.DocumentFind
import com.logseq.logseq.ui.DocumentMatch
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.isActive
import kotlin.math.abs

// Replacing a selection can leave the caret at the same coordinates.
// Compare snapshot identities to avoid scanning long blocks for equality.
private class CaretTarget(
    val viewportHeight: Int,
    val rect: Rect,
    val selection: TextRange,
    val textIdentity: CharSequence,
) {
    override fun equals(other: Any?): Boolean =
        other is CaretTarget &&
            viewportHeight == other.viewportHeight &&
            rect == other.rect &&
            selection == other.selection &&
            textIdentity === other.textIdentity

    override fun hashCode(): Int {
        var result = viewportHeight
        result = 31 * result + rect.hashCode()
        result = 31 * result + selection.hashCode()
        result = 31 * result + System.identityHashCode(textIdentity)
        return result
    }
}

private fun CaretTarget.scrollDelta(
    viewport: OutlineViewport,
    field: LayoutCoordinates?,
): Float? {
    val container = viewport.coordinates?.takeIf { it.isAttached } ?: return null
    val target = field?.takeIf { it.isAttached } ?: return null
    val originY = container.localPositionOf(target, Offset.Zero).y
    val top = originY + rect.top
    val bottom = originY + rect.bottom
    return when {
        top < -1f -> -top
        bottom > viewportHeight + 1f -> viewportHeight - bottom
        else -> 0f
    }
}

// Place the requester outside BasicTextField's own scrollable. The list
// must reveal the line plus the toolbar even when the field has no scroll range.
@Composable
internal fun Modifier.followEditorCaret(
    blockId: String,
    state: TextFieldState,
    scroll: ScrollState,
    hit: DocumentMatch?,
    layout: () -> TextLayoutResult?,
    visualOffset: () -> Int,
    expectedVisualLength: () -> Int,
): Modifier {
    val chrome = LocalBottomChromeHeight.current ?: return this
    val viewport = LocalOutlineViewport.current ?: return this
    val requester = remember { BringIntoViewRequester() }
    val dispatcher = remember { NestedScrollDispatcher() }
    val connection = remember { object : NestedScrollConnection {} }
    var fieldCoordinates by remember { mutableStateOf<LayoutCoordinates?>(null) }
    val gap = with(LocalDensity.current) { 8.dp.toPx() }
    val currentOffset by rememberUpdatedState(visualOffset)
    val currentLayout by rememberUpdatedState(layout)
    val currentVisualLength by rememberUpdatedState(expectedVisualLength)
    var focused by remember { mutableStateOf(false) }
    if (focused || hit != null) {
        LaunchedEffect(blockId, state, scroll, chrome, viewport, gap, hit) {
            snapshotFlow {
                val text = state.text
                val selection = state.selection
                val height = viewport.height.intValue
                val result = currentLayout() ?: return@snapshotFlow null
                if (height == 0) return@snapshotFlow null
                // Skip the pre-layout snapshot emitted before BasicTextField produces
                // the matching TextLayoutResult, avoiding a duplicate getCursorRect and frame.
                if (hit == null && result.layoutInput.text.length != currentVisualLength()) {
                    return@snapshotFlow null
                }
                val offset = (hit?.start ?: currentOffset()).coerceIn(0, result.layoutInput.text.length)
                val caret = result.getCursorRect(offset).translate(0f, -scroll.value.toFloat())
                val extra = minOf(chrome.intValue + gap, (height - caret.height).coerceAtLeast(0f))
                val rect = caret.copy(bottom = caret.bottom + extra, right = caret.left + 1f)
                CaretTarget(height, rect, selection, text)
            }.collectLatest { target ->
                if (target == null) return@collectLatest
                if (target.scrollDelta(viewport, fieldCoordinates) == 0f) return@collectLatest
                // Let the lazy list measure the new line before asking it to scroll.
                withFrameNanos { }
                // Move the list once instead of animating every wrapped line on e-paper.
                val delta = target.scrollDelta(viewport, fieldCoordinates)
                if (delta != null) {
                    if (delta == 0f) return@collectLatest
                    val moved = dispatcher.dispatchPostScroll(
                        Offset.Zero, Offset(0f, delta), NestedScrollSource.SideEffect,
                    )
                    if (abs(moved.y - delta) <= 1f) return@collectLatest
                }
                requester.bringIntoView(target.rect)
            }
        }
    }
    val highlight = if (hit != null) {
        val result = layout()
        if (result != null && hit.end <= result.layoutInput.text.length) {
            remember(hit, result) { result.getPathForRange(hit.start, hit.end).getBounds() }
        } else null
    } else null
    fun reportHighlight(coordinates: LayoutCoordinates?) {
        if (hit != null && highlight != null && coordinates != null && coordinates.isAttached) {
            val origin = coordinates.positionInRoot() + Offset(0f, -scroll.value.toFloat())
            DocumentFind.reportBounds(hit, highlight.translate(origin))
        }
    }
    if (hit != null && highlight != null) {
        // Stepping between matches can leave the field in exactly the same place.
        LaunchedEffect(hit, highlight, scroll) {
            snapshotFlow { scroll.value }.collect { reportHighlight(fieldCoordinates) }
        }
    }
    return bringIntoViewRequester(requester)
        .nestedScroll(connection, dispatcher)
        .onFocusChanged { focused = it.isFocused }
        .onGloballyPositioned { coordinates ->
            fieldCoordinates = coordinates
            reportHighlight(coordinates)
        }
}

/** Compose retains input, selection, IME and accessibility. */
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
