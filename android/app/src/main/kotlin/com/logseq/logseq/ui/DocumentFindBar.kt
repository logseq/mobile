package com.logseq.logseq.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreInterceptKeyBeforeSoftKeyboard
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

internal fun formatDocumentFindStatus(query: String, position: Int, count: Int): String {
    if (query.isEmpty()) return ""
    val safeCount = count.coerceAtLeast(0)
    if (safeCount == 0) return "0 / 0"
    val safePosition = position.coerceIn(0, safeCount)
    return "$safePosition / $safeCount"
}

/**
 * Computes the vertical offset (in px) needed to move the floating find card just below
 * [matchBoundsInRoot] when the match overlaps the card's default top-end resting bounds.
 * Always evaluates against the canonical resting rectangle (never the displaced card bounds)
 * so positioning cannot oscillate or feed back into itself, and clamps within [hostBoundsInRoot].
 */
internal fun floatingFindCardOffsetY(
    hostBoundsInRoot: Rect,
    cardSize: IntSize,
    matchBoundsInRoot: Rect?,
    marginPx: Int,
    clearancePx: Int,
    isRtl: Boolean,
): Int {
    if (matchBoundsInRoot == null || cardSize.width <= 0 || cardSize.height <= 0 || hostBoundsInRoot.height <= 0f) {
        return 0
    }
    if (matchBoundsInRoot.width <= 0f && matchBoundsInRoot.height <= 0f) {
        return 0
    }
    val defaultTop = hostBoundsInRoot.top + marginPx
    val defaultBottom = defaultTop + cardSize.height
    val defaultLeft = if (isRtl) {
        hostBoundsInRoot.left + marginPx
    } else {
        hostBoundsInRoot.right - marginPx - cardSize.width
    }
    val defaultRight = defaultLeft + cardSize.width

    val overlapsHorizontally = matchBoundsInRoot.right > defaultLeft - clearancePx &&
        matchBoundsInRoot.left < defaultRight + clearancePx
    val overlapsVertically = matchBoundsInRoot.bottom > defaultTop - clearancePx &&
        matchBoundsInRoot.top < defaultBottom + clearancePx
    if (!overlapsHorizontally || !overlapsVertically) return 0

    val desiredTop = matchBoundsInRoot.bottom + clearancePx
    val maxTop = (hostBoundsInRoot.bottom - marginPx - cardSize.height).coerceAtLeast(defaultTop)
    val clampedTop = desiredTop.coerceIn(defaultTop, maxTop)
    return (clampedTop - defaultTop).roundToInt().coerceAtLeast(0)
}

/**
 * Compact, floating, non-modal in-document find card for calm high-contrast
 * tablet and e-paper workflows. Renders without animations, dimming, or document
 * reflow while staying compact at 160% UI scale and on narrow screens.
 */
@Composable
internal fun DocumentFindBar(
    query: String,
    position: Int,
    count: Int,
    focusRevision: Int,
    strings: DocumentFindStrings,
    onQueryChange: (String) -> Unit,
    onStep: (backwards: Boolean) -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val focusManager = LocalFocusManager.current
    val inputFocusRequester = remember { FocusRequester() }
    val inputInteraction = remember { MutableInteractionSource() }
    val inputFocused by inputInteraction.collectIsFocusedAsState()
    val consumedBarKeys = remember { mutableSetOf<Int>() }
    val consumedInputKeys = remember { mutableSetOf<Int>() }

    var fieldValue by remember {
        mutableStateOf(TextFieldValue(query, TextRange(0, query.length)))
    }
    if (query != fieldValue.text) {
        fieldValue = TextFieldValue(query, TextRange(query.length))
    }

    fun dismissBar() {
        focusManager.clearFocus(force = true)
        onClose()
    }

    fun handleEnter(event: KeyEvent, beforeIme: Boolean): Boolean {
        if (event.key != Key.Enter && event.key != Key.NumPadEnter) return false
        val code = event.nativeKeyEvent.keyCode
        if (event.type == KeyEventType.KeyUp) return consumedInputKeys.remove(code)
        if (event.type != KeyEventType.KeyDown || event.isCtrlPressed || event.isAltPressed || event.isMetaPressed) return false
        // Some IMEs commit a newline for Shift+Enter in a search field.
        // Leave plain Enter available for candidate confirmation and the IME search action.
        if (beforeIme && !event.isShiftPressed) return false
        consumedInputKeys.add(code)
        if (fieldValue.text.isNotEmpty()) onStep(event.isShiftPressed)
        return true
    }

    val statusText = formatDocumentFindStatus(query, position, count)
    val hasMatches = count > 0
    val noMatches = query.isNotEmpty() && count <= 0

    BoxWithConstraints(modifier = modifier) {
        // Moving the input between Row and Column would remount it and select
        // the query again as soon as the first result count appears.
        val stackActions = maxWidth < 360.dp
        val cardWidth = minOf(388.dp, maxWidth)

        Surface(
            modifier = Modifier
                .widthIn(max = cardWidth)
                .fillMaxWidth()
                .onPreviewKeyEvent { event ->
                    val nativeCode = event.nativeKeyEvent.keyCode
                    if (event.type == KeyEventType.KeyUp && consumedBarKeys.remove(nativeCode)) {
                        return@onPreviewKeyEvent true
                    }
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when {
                        event.key == Key.Escape && !event.isCtrlPressed && !event.isAltPressed && !event.isMetaPressed -> {
                            consumedBarKeys.add(nativeCode)
                            dismissBar()
                            true
                        }
                        event.key == Key.F3 && !event.isCtrlPressed && !event.isAltPressed && !event.isMetaPressed -> {
                            consumedBarKeys.add(nativeCode)
                            if (fieldValue.text.isNotEmpty()) onStep(event.isShiftPressed)
                            true
                        }
                        else -> false
                    }
                }
                .testTag("bar.document-find")
                .semantics { testTagsAsResourceId = true },
            shape = RoundedCornerShape(14.dp),
            color = colors.surfaceContainerLowest,
            contentColor = colors.onSurface,
            tonalElevation = 0.dp,
            shadowElevation = 0.dp,
            border = BorderStroke(1.5.dp, colors.onSurface.copy(alpha = 0.44f)),
        ) {
            val inputSlot: @Composable (Modifier) -> Unit = { fieldModifier ->
                val shape = RoundedCornerShape(9.dp)
                val borderWidth = if (inputFocused) 2.dp else 1.dp
                val borderColor = when {
                    inputFocused -> colors.onSurface
                    noMatches -> colors.error.copy(alpha = 0.78f)
                    else -> colors.onSurface.copy(alpha = 0.30f)
                }
                Surface(
                    modifier = fieldModifier.heightIn(min = 34.dp),
                    shape = shape,
                    color = colors.surfaceContainerLowest,
                    contentColor = colors.onSurface,
                    tonalElevation = 0.dp,
                    shadowElevation = 0.dp,
                    border = BorderStroke(borderWidth, borderColor),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 8.dp, end = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Search,
                            contentDescription = null,
                            tint = colors.onSurfaceVariant,
                            modifier = Modifier.size(16.dp),
                        )
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .padding(vertical = 6.dp),
                            contentAlignment = Alignment.CenterStart,
                        ) {
                            if (fieldValue.text.isEmpty()) {
                                Text(
                                    text = strings.placeholder,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            LaunchedEffect(focusRevision) {
                                if (fieldValue.text.isNotEmpty()) {
                                    fieldValue = fieldValue.copy(selection = TextRange(0, fieldValue.text.length))
                                }
                                inputFocusRequester.requestFocus()
                            }
                            BasicTextField(
                                value = fieldValue,
                                onValueChange = { next ->
                                    val changed = next.text != fieldValue.text
                                    fieldValue = next
                                    if (changed) onQueryChange(next.text)
                                },
                                singleLine = true,
                                interactionSource = inputInteraction,
                                textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface),
                                cursorBrush = SolidColor(colors.onSurface),
                                keyboardOptions = KeyboardOptions(
                                    imeAction = ImeAction.Search,
                                    autoCorrectEnabled = false,
                                ),
                                keyboardActions = KeyboardActions(
                                    onSearch = { if (fieldValue.text.isNotEmpty()) onStep(false) },
                                ),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .focusRequester(inputFocusRequester)
                                    .onPreInterceptKeyBeforeSoftKeyboard { handleEnter(it, beforeIme = true) }
                                    .onPreviewKeyEvent { handleEnter(it, beforeIme = false) }
                                    .testTag("field.document-find.query")
                                    .semantics { contentDescription = strings.fieldLabel },
                            )
                        }
                        if (fieldValue.text.isNotEmpty()) {
                            FindBarIconButton(
                                icon = Icons.Outlined.Close,
                                contentDescription = strings.clearLabel,
                                enabled = true,
                                outlined = false,
                                compact = true,
                                onClick = {
                                    fieldValue = TextFieldValue("")
                                    onQueryChange("")
                                    runCatching { inputFocusRequester.requestFocus() }
                                },
                                modifier = Modifier.testTag("button.document-find.clear"),
                            )
                        }
                    }
                }
            }

            val controlsSlot: @Composable (Modifier) -> Unit = { rowModifier ->
                Row(
                    modifier = rowModifier,
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.End),
                ) {
                    if (statusText.isNotEmpty()) {
                        Surface(
                            modifier = Modifier.weight(1f, fill = false).widthIn(max = 110.dp),
                            shape = RoundedCornerShape(7.dp),
                            color = if (noMatches) colors.error.copy(alpha = 0.08f) else colors.onSurface.copy(alpha = 0.05f),
                            contentColor = if (noMatches) colors.error else colors.onSurface,
                            tonalElevation = 0.dp,
                            shadowElevation = 0.dp,
                            border = BorderStroke(
                                width = 1.dp,
                                color = if (noMatches) colors.error.copy(alpha = 0.48f) else colors.onSurface.copy(alpha = 0.22f),
                            ),
                        ) {
                            Text(
                                text = statusText,
                                style = MaterialTheme.typography.labelMedium.copy(
                                    fontWeight = FontWeight.SemiBold,
                                    fontFeatureSettings = "tnum",
                                ),
                                color = if (noMatches) colors.error else colors.onSurface,
                                maxLines = 1,
                                softWrap = false,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier
                                    .padding(horizontal = 6.dp, vertical = 4.dp)
                                    .testTag("label.document-find.count")
                                    .semantics {
                                        contentDescription = strings.formatMatchDescription(position, count)
                                    },
                            )
                        }
                    }
                    FindBarIconButton(
                        icon = Icons.Outlined.KeyboardArrowUp,
                        contentDescription = strings.previousMatch,
                        enabled = hasMatches,
                        outlined = true,
                        onClick = { onStep(true) },
                        modifier = Modifier.testTag("button.document-find.previous"),
                    )
                    FindBarIconButton(
                        icon = Icons.Outlined.KeyboardArrowDown,
                        contentDescription = strings.nextMatch,
                        enabled = hasMatches,
                        outlined = true,
                        onClick = { onStep(false) },
                        modifier = Modifier.testTag("button.document-find.next"),
                    )
                    FindBarIconButton(
                        icon = Icons.Outlined.Close,
                        contentDescription = strings.closeLabel,
                        enabled = true,
                        outlined = true,
                        onClick = ::dismissBar,
                        modifier = Modifier.testTag("button.document-find.close"),
                    )
                }
            }

            if (stackActions) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    inputSlot(Modifier.fillMaxWidth())
                    controlsSlot(Modifier.fillMaxWidth())
                }
            } else {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    inputSlot(Modifier.weight(1f))
                    controlsSlot(Modifier)
                }
            }
        }
    }
}

@Composable
private fun FindBarIconButton(
    icon: ImageVector,
    contentDescription: String,
    enabled: Boolean,
    outlined: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    val interactionSource = remember { MutableInteractionSource() }
    val focused by interactionSource.collectIsFocusedAsState()
    val shape = RoundedCornerShape(8.dp)
    val buttonSize = if (compact) 28.dp else 32.dp
    val iconSize = if (compact) 16.dp else 18.dp
    val borderWidth = if (focused && enabled) 2.dp else if (outlined) 1.dp else 0.dp
    val borderColor = when {
        !enabled -> colors.onSurface.copy(alpha = 0.14f)
        focused -> colors.onSurface
        else -> colors.onSurface.copy(alpha = 0.28f)
    }
    val containerColor = when {
        focused && enabled -> colors.onSurface.copy(alpha = 0.08f)
        outlined -> colors.surfaceContainerLowest
        else -> colors.surfaceContainerLowest.copy(alpha = 0f)
    }
    val tint = if (enabled) colors.onSurface else colors.onSurface.copy(alpha = 0.34f)

    Box(
        modifier = modifier
            .defaultMinSize(minWidth = buttonSize, minHeight = buttonSize)
            .clip(shape)
            .background(containerColor, shape)
            .then(
                if (borderWidth > 0.dp) Modifier.deltosFocusBorder(true, borderColor, shape, borderWidth)
                else Modifier
            )
            .clickable(
                enabled = enabled,
                role = Role.Button,
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            )
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(iconSize),
        )
    }
}
