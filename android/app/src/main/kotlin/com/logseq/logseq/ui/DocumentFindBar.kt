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
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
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
import androidx.compose.ui.unit.dp

internal fun formatDocumentFindStatus(query: String, position: Int, count: Int): String {
    if (query.isEmpty()) return ""
    val safeCount = count.coerceAtLeast(0)
    if (safeCount == 0) return "0 / 0"
    val safePosition = position.coerceIn(0, safeCount)
    return "$safePosition / $safeCount"
}

/**
 * Slim, non-modal, keyboard-first in-document find strip designed for calm high-contrast
 * tablet and e-paper workflows.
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

    val statusText = formatDocumentFindStatus(query, position, count)
    val hasMatches = count > 0
    val noMatches = query.isNotEmpty() && count <= 0

    Surface(
        modifier = modifier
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
        color = colors.surfaceContainerLowest,
        contentColor = colors.onSurface,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                val stackActions = maxWidth < 340.dp
                val inputSlot: @Composable (Modifier) -> Unit = { fieldModifier ->
                    val shape = RoundedCornerShape(10.dp)
                    val borderWidth = if (inputFocused) 2.dp else 1.dp
                    val borderColor = when {
                        inputFocused -> colors.onSurface
                        noMatches -> colors.error.copy(alpha = 0.72f)
                        else -> colors.onSurface.copy(alpha = 0.30f)
                    }
                    Surface(
                        modifier = fieldModifier.heightIn(min = 38.dp),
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
                                .padding(start = 10.dp, end = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.Search,
                                contentDescription = null,
                                tint = colors.onSurfaceVariant,
                                modifier = Modifier.size(18.dp),
                            )
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .padding(vertical = 7.dp),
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
                                        .onPreviewKeyEvent { event ->
                                            val nativeCode = event.nativeKeyEvent.keyCode
                                            if (event.type == KeyEventType.KeyUp && consumedInputKeys.remove(nativeCode)) {
                                                return@onPreviewKeyEvent true
                                            }
                                            if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                                            if ((event.key == Key.Enter || event.key == Key.NumPadEnter) &&
                                                !event.isCtrlPressed && !event.isAltPressed && !event.isMetaPressed
                                            ) {
                                                consumedInputKeys.add(nativeCode)
                                                if (fieldValue.text.isNotEmpty()) onStep(event.isShiftPressed)
                                                return@onPreviewKeyEvent true
                                            }
                                            false
                                        }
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

                val controlsSlot: @Composable () -> Unit = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (statusText.isNotEmpty()) {
                            Surface(
                                shape = RoundedCornerShape(8.dp),
                                color = if (noMatches) colors.error.copy(alpha = 0.08f) else colors.onSurface.copy(alpha = 0.05f),
                                contentColor = if (noMatches) colors.error else colors.onSurface,
                                tonalElevation = 0.dp,
                                shadowElevation = 0.dp,
                                border = BorderStroke(
                                    width = 1.dp,
                                    color = if (noMatches) colors.error.copy(alpha = 0.45f) else colors.onSurface.copy(alpha = 0.18f),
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
                                    modifier = Modifier
                                        .padding(horizontal = 8.dp, vertical = 6.dp)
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
                            .widthIn(max = 720.dp)
                            .fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        inputSlot(Modifier.fillMaxWidth())
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            controlsSlot()
                        }
                    }
                } else {
                    Row(
                        modifier = Modifier
                            .widthIn(max = 720.dp)
                            .fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        inputSlot(Modifier.weight(1f))
                        controlsSlot()
                    }
                }
            }
            HorizontalDivider(thickness = 1.dp, color = colors.onSurface.copy(alpha = 0.22f))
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
) {
    val colors = MaterialTheme.colorScheme
    val interactionSource = remember { MutableInteractionSource() }
    val focused by interactionSource.collectIsFocusedAsState()
    val shape = RoundedCornerShape(9.dp)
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
            .defaultMinSize(minWidth = 36.dp, minHeight = 36.dp)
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
            modifier = Modifier.size(19.dp),
        )
    }
}
