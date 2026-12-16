package com.logseq.logseq.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.logseq.logseq.EditorAppearance
import com.logseq.logseq.EditorCursorShape
import com.logseq.logseq.runtime.LogseqRuntime
import kotlin.math.abs

@Composable
internal fun EditorAppearanceDialog(runtime: LogseqRuntime) {
    val preferences = runtime.editorAppearance
    val strings = rememberEditorAppearanceStrings(runtime.effectiveLanguage)
    EditorAppearanceDialog(
        value = preferences.value,
        strings = strings,
        onUpdate = preferences::update,
        onOpenShortcuts = { ShortcutHelp.visible = true },
        onDismiss = runtime::closeEditorAppearance,
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun EditorAppearanceDialog(
    value: EditorAppearance,
    strings: EditorAppearanceStrings,
    onUpdate: (EditorAppearance) -> Unit,
    onOpenShortcuts: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val uiPercent = clampUiScalePercent(value.uiPercent)

    DeltosEPaperDialog(
        onDismissRequest = onDismiss,
        testTag = "dialog.settings.editor",
        title = strings.title,
        maxWidth = 720.dp,
        footerLeading = {
            DeltosTextActionButton(
                onClick = onOpenShortcuts,
                modifier = Modifier.testTag("button.editor-appearance.shortcuts"),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
            ) {
                Icon(
                    imageVector = Icons.Outlined.Keyboard,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    text = strings.shortcutsButton,
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        },
        confirmLabel = strings.done,
        onConfirm = onDismiss,
        onToggleShortcutHelp = onOpenShortcuts,
    ) {
        // 1. Static WYSIWYG writing sample (inherits scaled LocalDensity once; no animation on e-paper)
        EditorAppearancePreviewCard(
            appearance = value,
            strings = strings,
        )

        // 2. Separate, independent Note text size (70..200%) and Interface scale (80..160%)
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val sideBySide = maxWidth >= 560.dp
            if (sideBySide) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    NoteTextScaleSection(
                        sizePercent = value.sizePercent,
                        strings = strings,
                        onDecrease = { onUpdate(value.resized(-10)) },
                        onIncrease = { onUpdate(value.resized(10)) },
                        onReset = { onUpdate(value.copy(sizePercent = 100)) },
                        modifier = Modifier.weight(1f),
                    )
                    UiScaleSection(
                        uiPercent = uiPercent,
                        strings = strings,
                        onDecrease = {
                            onUpdate(value.copy(uiPercent = clampUiScalePercent(uiPercent - UI_SCALE_STEP_PERCENT)))
                        },
                        onIncrease = {
                            onUpdate(value.copy(uiPercent = clampUiScalePercent(uiPercent + UI_SCALE_STEP_PERCENT)))
                        },
                        onReset = {
                            onUpdate(value.copy(uiPercent = UI_SCALE_DEFAULT_PERCENT))
                        },
                        modifier = Modifier.weight(1f),
                    )
                }
            } else {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    NoteTextScaleSection(
                        sizePercent = value.sizePercent,
                        strings = strings,
                        onDecrease = { onUpdate(value.resized(-10)) },
                        onIncrease = { onUpdate(value.resized(10)) },
                        onReset = { onUpdate(value.copy(sizePercent = 100)) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    UiScaleSection(
                        uiPercent = uiPercent,
                        strings = strings,
                        onDecrease = {
                            onUpdate(value.copy(uiPercent = clampUiScalePercent(uiPercent - UI_SCALE_STEP_PERCENT)))
                        },
                        onIncrease = {
                            onUpdate(value.copy(uiPercent = clampUiScalePercent(uiPercent + UI_SCALE_STEP_PERCENT)))
                        },
                        onReset = {
                            onUpdate(value.copy(uiPercent = UI_SCALE_DEFAULT_PERCENT))
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        // 3. Cursor shape selector (4-across on wide tablets, 2x2 on medium, 1-column on very narrow)
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            DeltosDialogSectionHeader(title = strings.cursorShapeSection)
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxWidth()
                    .selectableGroup(),
            ) {
                val rows = when {
                    maxWidth >= 540.dp -> listOf(EditorCursorShape.entries)
                    maxWidth >= 280.dp -> listOf(
                        listOf(EditorCursorShape.Line, EditorCursorShape.BoldLine),
                        listOf(EditorCursorShape.Underline, EditorCursorShape.Block),
                    )
                    else -> EditorCursorShape.entries.map { listOf(it) }
                }
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    rows.forEach { group ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(IntrinsicSize.Min),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            group.forEach { shape ->
                                CursorShapeOptionCard(
                                    shape = shape,
                                    label = strings.cursorLabel(shape),
                                    selected = value.cursor == shape,
                                    onSelect = { onUpdate(value.copy(cursor = shape)) },
                                    modifier = Modifier
                                        .weight(1f)
                                        .fillMaxHeight(),
                                )
                            }
                        }
                    }
                }
            }
        }

        // 4. Separate cursor blink toggle with calm e-paper guidance and crisp keyboard focus
        val blinkInteraction = remember { MutableInteractionSource() }
        val blinkFocused by blinkInteraction.collectIsFocusedAsState()
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(16.dp),
            color = if (blinkFocused) colors.onSurface.copy(alpha = 0.05f) else colors.surfaceContainerLowest,
            contentColor = colors.onSurface,
            tonalElevation = 0.dp,
            shadowElevation = 0.dp,
            border = BorderStroke(
                width = if (blinkFocused) 2.dp else 1.dp,
                color = if (blinkFocused) colors.onSurface else colors.onSurface.copy(alpha = 0.20f),
            ),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .toggleable(
                        value = value.blink,
                        role = Role.Switch,
                        interactionSource = blinkInteraction,
                        indication = null,
                        onValueChange = { onUpdate(value.copy(blink = it)) },
                    )
                    .testTag("switch.editor-cursor.blink")
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = strings.cursorBlink,
                        style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium),
                        color = colors.onSurface,
                    )
                    Text(
                        text = strings.cursorHint,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant,
                    )
                }
                Switch(
                    checked = value.blink,
                    onCheckedChange = null,
                    colors = deltosHighContrastSwitchColors(),
                )
            }
        }
    }
}

@Composable
private fun NoteTextScaleSection(
    sizePercent: Int,
    strings: EditorAppearanceStrings,
    onDecrease: () -> Unit,
    onIncrease: () -> Unit,
    onReset: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    AppearanceScaleSection(
        title = strings.textSizeSection,
        percent = sizePercent,
        minPercent = 70,
        maxPercent = 200,
        defaultPercent = 100,
        strings = strings,
        resetTag = "button.editor-size.reset",
        decreaseTag = "button.editor-size.decrease",
        labelTag = "label.editor-size",
        increaseTag = "button.editor-size.increase",
        onDecrease = onDecrease,
        onIncrease = onIncrease,
        onReset = onReset,
        modifier = modifier,
    ) {
        Spacer(Modifier.height(12.dp))
        HorizontalDivider(thickness = 1.dp, color = colors.onSurface.copy(alpha = 0.12f))
        Spacer(Modifier.height(10.dp))
        Text(
            text = strings.textSizeHint,
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun UiScaleSection(
    uiPercent: Int,
    strings: EditorAppearanceStrings,
    onDecrease: () -> Unit,
    onIncrease: () -> Unit,
    onReset: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    AppearanceScaleSection(
        title = strings.uiScaleSection,
        percent = uiPercent,
        minPercent = UI_SCALE_MIN_PERCENT,
        maxPercent = UI_SCALE_MAX_PERCENT,
        defaultPercent = UI_SCALE_DEFAULT_PERCENT,
        strings = strings,
        resetTag = "button.ui-scale.reset",
        decreaseTag = "button.ui-scale.decrease",
        labelTag = "label.ui-scale",
        increaseTag = "button.ui-scale.increase",
        onDecrease = onDecrease,
        onIncrease = onIncrease,
        onReset = onReset,
        modifier = modifier,
    ) {
        Spacer(Modifier.height(12.dp))
        HorizontalDivider(thickness = 1.dp, color = colors.onSurface.copy(alpha = 0.12f))
        Spacer(Modifier.height(10.dp))

        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            DeltosKeycapHint(strings.shortcutIncrease, strings.larger)
            DeltosKeycapHint(strings.shortcutDecrease, strings.smaller)
            DeltosKeycapHint(strings.shortcutReset, strings.formatPercent(100))
            DeltosKeycapHint(strings.shortcutSettings, strings.settingsLabel)
        }
        Spacer(Modifier.height(6.dp))
        Text(
            text = strings.uiScaleHint,
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
        )
    }
}

@Composable
private fun AppearanceScaleSection(
    title: String,
    percent: Int,
    minPercent: Int,
    maxPercent: Int,
    defaultPercent: Int,
    strings: EditorAppearanceStrings,
    resetTag: String,
    decreaseTag: String,
    labelTag: String,
    increaseTag: String,
    onDecrease: () -> Unit,
    onIncrease: () -> Unit,
    onReset: () -> Unit,
    modifier: Modifier = Modifier,
    footer: @Composable () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        DeltosDialogSectionHeader(
            title = title,
            trailing = {
                DeltosTextActionButton(
                    onClick = onReset,
                    enabled = percent != defaultPercent,
                    modifier = Modifier.testTag(resetTag),
                ) {
                    Text(
                        text = strings.reset,
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium),
                        maxLines = 1,
                    )
                }
            },
        )
        DeltosDialogCard(contentPadding = PaddingValues(14.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                DeltosOutlinedActionButton(
                    onClick = onDecrease,
                    enabled = percent > minPercent,
                    modifier = Modifier
                        .defaultMinSize(minWidth = 48.dp, minHeight = 46.dp)
                        .testTag(decreaseTag),
                    contentPadding = PaddingValues(0.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Remove,
                        contentDescription = strings.smaller,
                        modifier = Modifier.size(22.dp),
                    )
                }

                Text(
                    text = strings.formatPercent(percent),
                    modifier = Modifier
                        .weight(1f)
                        .testTag(labelTag),
                    style = MaterialTheme.typography.titleLarge.copy(
                        fontSize = 20.sp,
                        fontWeight = FontWeight.SemiBold,
                        fontFeatureSettings = "tnum",
                    ),
                    color = colors.onSurface,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    softWrap = false,
                )

                DeltosOutlinedActionButton(
                    onClick = onIncrease,
                    enabled = percent < maxPercent,
                    modifier = Modifier
                        .defaultMinSize(minWidth = 48.dp, minHeight = 46.dp)
                        .testTag(increaseTag),
                    contentPadding = PaddingValues(0.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Add,
                        contentDescription = strings.larger,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }

            Spacer(Modifier.height(14.dp))
            AppearanceScaleTrack(
                percent = percent,
                minPercent = minPercent,
                maxPercent = maxPercent,
                defaultPercent = defaultPercent,
                formatPercent = strings::formatPercent,
            )

            footer()
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun EditorAppearancePreviewCard(
    appearance: EditorAppearance,
    strings: EditorAppearanceStrings,
) {
    val colors = MaterialTheme.colorScheme
    val inkColor = colors.onSurface
    val uiPercent = clampUiScalePercent(appearance.uiPercent)
    val stateSummary = listOf(
        "${strings.textShortLabel} ${strings.formatPercent(appearance.sizePercent)}",
        "${strings.uiShortLabel} ${strings.formatPercent(uiPercent)}",
        strings.cursorLabel(appearance.cursor),
        if (appearance.blink) strings.cursorBlinkingState else strings.cursorSteadyState,
    ).joinToString(" · ")

    DeltosDialogCard(
        containerColor = colors.onSurface.copy(alpha = 0.03f),
        borderColor = colors.onSurface.copy(alpha = 0.22f),
        contentPadding = PaddingValues(14.dp),
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = strings.previewLabel,
                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                color = colors.onSurfaceVariant,
                modifier = Modifier
                    .align(Alignment.CenterVertically)
                    .padding(end = 12.dp),
            )
            Text(
                text = stateSummary,
                style = MaterialTheme.typography.labelMedium.copy(
                    fontWeight = FontWeight.Medium,
                    fontFeatureSettings = "tnum",
                ),
                color = colors.onSurface,
                modifier = Modifier.align(Alignment.CenterVertically),
            )
        }
        Spacer(Modifier.height(10.dp))
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(12.dp),
            color = colors.surfaceContainerLowest,
            contentColor = inkColor,
            tonalElevation = 0.dp,
            shadowElevation = 0.dp,
            border = BorderStroke(1.dp, colors.onSurface.copy(alpha = 0.16f)),
        ) {
            // LocalDensity already applies uiPercent once; appearance.scale applies note text size.
            val lineHeightSp = 22.sp * appearance.scale
            val fontSizeSp = 17.sp * appearance.scale
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 56.dp)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                val bulletRowHeight = with(LocalDensity.current) { lineHeightSp.toDp() }
                Box(
                    modifier = Modifier.height(bulletRowHeight),
                    contentAlignment = Alignment.Center,
                ) {
                    Canvas(modifier = Modifier.size(6.dp)) {
                        drawCircle(color = inkColor.copy(alpha = 0.72f))
                    }
                }
                StaticCursorSampleText(
                    text = strings.previewSample,
                    caretOffset = strings.previewCaretOffset,
                    shape = appearance.cursor,
                    inkColor = inkColor,
                    style = MaterialTheme.typography.bodyLarge.copy(
                        fontSize = fontSizeSp,
                        lineHeight = lineHeightSp,
                        color = inkColor,
                    ),
                    maxLines = 2,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun AppearanceScaleTrack(
    percent: Int,
    minPercent: Int,
    maxPercent: Int,
    defaultPercent: Int,
    formatPercent: (Int) -> String,
) {
    val colors = MaterialTheme.colorScheme
    val span = (maxPercent - minPercent).coerceAtLeast(1).toFloat()
    val fraction = ((percent - minPercent) / span).coerceIn(0f, 1f)
    val defaultFraction = ((defaultPercent - minPercent) / span).coerceIn(0f, 1f)
    val activeInk = colors.onSurface
    val trackInk = colors.onSurface.copy(alpha = 0.18f)
    val surfaceColor = colors.surfaceContainerLowest

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(14.dp),
        ) {
            val trackHeight = 3.dp.toPx()
            val centerY = size.height / 2f
            val pad = 5.dp.toPx()
            val usableWidth = (size.width - pad * 2f).coerceAtLeast(1f)
            val corner = CornerRadius(trackHeight / 2f, trackHeight / 2f)
            val isRtl = layoutDirection == LayoutDirection.Rtl
            fun xFor(valueFraction: Float): Float =
                if (isRtl) size.width - pad - usableWidth * valueFraction
                else pad + usableWidth * valueFraction

            // Full track
            drawRoundRect(
                color = trackInk,
                topLeft = Offset(pad, centerY - trackHeight / 2f),
                size = Size(usableWidth, trackHeight),
                cornerRadius = corner,
            )
            // Filled portion up to current value (mirrored in RTL to match placeRelative labels)
            val startX = xFor(0f)
            val thumbX = xFor(fraction)
            drawRoundRect(
                color = activeInk,
                topLeft = Offset(minOf(startX, thumbX), centerY - trackHeight / 2f),
                size = Size(abs(thumbX - startX), trackHeight),
                cornerRadius = corner,
            )
            // Subtle tick at 100% default
            val defaultX = xFor(defaultFraction)
            drawLine(
                color = activeInk.copy(alpha = 0.55f),
                start = Offset(defaultX, centerY - 5.dp.toPx()),
                end = Offset(defaultX, centerY + 5.dp.toPx()),
                strokeWidth = 1.5.dp.toPx(),
            )
            // Static position marker
            drawCircle(
                color = surfaceColor,
                radius = 6.dp.toPx(),
                center = Offset(thumbX, centerY),
            )
            drawCircle(
                color = activeInk,
                radius = 4.5.dp.toPx(),
                center = Offset(thumbX, centerY),
            )
        }
        // Position default label directly under the default tick mark
        Layout(
            modifier = Modifier.fillMaxWidth(),
            content = {
                Text(
                    text = formatPercent(minPercent),
                    style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                    color = colors.onSurfaceVariant,
                    maxLines = 1,
                )
                Text(
                    text = formatPercent(defaultPercent),
                    style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                    color = colors.onSurfaceVariant,
                    maxLines = 1,
                )
                Text(
                    text = formatPercent(maxPercent),
                    style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                    color = colors.onSurfaceVariant,
                    maxLines = 1,
                )
            },
        ) { measurables, constraints ->
            val loose = constraints.copy(minWidth = 0, minHeight = 0)
            val minLabel = measurables[0].measure(loose)
            val defaultLabel = measurables[1].measure(loose)
            val maxLabel = measurables[2].measure(loose)
            val width = constraints.maxWidth
            val height = maxOf(minLabel.height, defaultLabel.height, maxLabel.height)
            val padPx = 5.dp.roundToPx()
            val gapPx = 6.dp.roundToPx()
            val usable = (width - padPx * 2).coerceAtLeast(1)
            val maxX = (width - maxLabel.width).coerceAtLeast(0)
            val idealDefaultX = padPx + (usable * defaultFraction).toInt() - defaultLabel.width / 2
            val minDefaultX = minLabel.width + gapPx
            val maxDefaultX = (maxX - defaultLabel.width - gapPx).coerceAtLeast(minDefaultX)
            val defaultX = idealDefaultX.coerceIn(minDefaultX, maxDefaultX)
            layout(width, height) {
                minLabel.placeRelative(0, 0)
                if (defaultX + defaultLabel.width <= maxX - gapPx) {
                    defaultLabel.placeRelative(defaultX, 0)
                }
                maxLabel.placeRelative(maxX, 0)
            }
        }
    }
}

@Composable
private fun CursorShapeOptionCard(
    shape: EditorCursorShape,
    label: String,
    selected: Boolean,
    onSelect: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val cardShape = RoundedCornerShape(14.dp)
    val interactionSource = remember { MutableInteractionSource() }
    val focused by interactionSource.collectIsFocusedAsState()
    val border = when {
        focused -> BorderStroke(2.dp, colors.primary)
        selected -> BorderStroke(2.dp, colors.onSurface)
        else -> BorderStroke(1.dp, colors.onSurface.copy(alpha = 0.22f))
    }
    val background = when {
        selected || focused -> colors.onSurface.copy(alpha = 0.06f)
        else -> colors.surfaceContainerLowest
    }

    Surface(
        modifier = modifier,
        shape = cardShape,
        color = background,
        contentColor = colors.onSurface,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = border,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .clip(cardShape)
                .selectable(
                    selected = selected,
                    role = Role.RadioButton,
                    interactionSource = interactionSource,
                    indication = null,
                    onClick = onSelect,
                )
                .testTag("option.editor-cursor.${shape.id}")
                .padding(12.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                CursorSpecimenBadge(shape = shape, selected = selected)
                HighContrastRadioIndicator(selected = selected)
            }
            Spacer(Modifier.height(10.dp))
            Text(
                text = label,
                style = MaterialTheme.typography.bodyMedium.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                ),
                color = colors.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun CursorSpecimenBadge(
    shape: EditorCursorShape,
    selected: Boolean,
) {
    val colors = MaterialTheme.colorScheme
    val inkColor = colors.onSurface
    Surface(
        shape = RoundedCornerShape(8.dp),
        color = colors.surfaceContainerLowest,
        contentColor = inkColor,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = BorderStroke(
            width = 1.dp,
            color = if (selected) inkColor.copy(alpha = 0.48f) else inkColor.copy(alpha = 0.20f),
        ),
    ) {
        Box(
            modifier = Modifier
                .defaultMinSize(minWidth = 50.dp, minHeight = 32.dp)
                .padding(horizontal = 10.dp, vertical = 4.dp),
            contentAlignment = Alignment.Center,
        ) {
            StaticCursorSampleText(
                text = "Aa",
                caretOffset = 1,
                shape = shape,
                inkColor = inkColor,
                style = MaterialTheme.typography.titleMedium.copy(
                    fontSize = 18.sp,
                    lineHeight = 22.sp,
                    fontWeight = FontWeight.Normal,
                    color = inkColor,
                ),
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun HighContrastRadioIndicator(selected: Boolean) {
    val ink = MaterialTheme.colorScheme.onSurface
    Canvas(modifier = Modifier.size(20.dp)) {
        val strokeWidth = if (selected) 2.dp.toPx() else 1.5.dp.toPx()
        val radius = (size.minDimension - strokeWidth) / 2f
        drawCircle(
            color = if (selected) ink else ink.copy(alpha = 0.45f),
            radius = radius,
            style = Stroke(strokeWidth),
        )
        if (selected) {
            drawCircle(
                color = ink,
                radius = radius * 0.52f,
            )
        }
    }
}

/**
 * Draws a static caret matching EditorCursorDecoration's geometry (1dp thin, 3dp bold,
 * 2dp underline, 1dp stroked + 0.14 alpha block) without blinking or animations.
 */
@Composable
private fun StaticCursorSampleText(
    text: String,
    caretOffset: Int,
    shape: EditorCursorShape,
    inkColor: Color,
    style: TextStyle,
    maxLines: Int,
    modifier: Modifier = Modifier,
) {
    var layout by remember(text, style.fontSize) { mutableStateOf<TextLayoutResult?>(null) }

    Text(
        text = text,
        style = style,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        onTextLayout = { layout = it },
        modifier = modifier
            .clipToBounds()
            .drawWithContent {
                drawContent()
                val result = layout ?: return@drawWithContent
                val sampleText = result.layoutInput.text.text
                if (sampleText.isEmpty()) return@drawWithContent
                val offset = caretOffset.coerceIn(0, sampleText.lastIndex)
                val line = result.getLineForOffset(offset)
                if (line >= result.lineCount) return@drawWithContent
                if (result.isLineEllipsized(line) && offset >= result.getLineEnd(line, visibleEnd = true)) {
                    return@drawWithContent
                }
                val caret = result.getCursorRect(offset)
                val top = caret.top
                val bottom = caret.bottom
                val height = bottom - top
                if (height <= 0f || bottom <= 0f || top >= size.height) return@drawWithContent

                when (shape) {
                    EditorCursorShape.Line -> {
                        val lineWidth = 1.dp.toPx()
                        val left = (caret.left - lineWidth / 2f)
                            .coerceIn(0f, (size.width - lineWidth).coerceAtLeast(0f))
                        drawRect(inkColor, Offset(left, top), Size(lineWidth, height))
                    }
                    EditorCursorShape.BoldLine -> {
                        val lineWidth = 3.dp.toPx()
                        val left = (caret.left - lineWidth / 2f)
                            .coerceIn(0f, (size.width - lineWidth).coerceAtLeast(0f))
                        drawRect(inkColor, Offset(left, top), Size(lineWidth, height))
                    }
                    EditorCursorShape.Underline -> {
                        val glyph = result.getBoundingBox(offset)
                        val width = (glyph.width.takeIf { it > 0f } ?: (height * 0.5f))
                            .coerceAtLeast(3.dp.toPx())
                        val thickness = 2.dp.toPx()
                        drawRect(inkColor, Offset(glyph.left, bottom - thickness), Size(width, thickness))
                    }
                    EditorCursorShape.Block -> {
                        val glyph = result.getBoundingBox(offset)
                        val width = (glyph.width.takeIf { it > 0f } ?: (height * 0.5f))
                            .coerceAtLeast(3.dp.toPx())
                        val border = 1.dp.toPx()
                        drawRect(inkColor.copy(alpha = 0.14f), Offset(glyph.left, top), Size(width, height))
                        drawRect(
                            color = inkColor,
                            topLeft = Offset(glyph.left + border / 2f, top + border / 2f),
                            size = Size((width - border).coerceAtLeast(0f), (height - border).coerceAtLeast(0f)),
                            style = Stroke(border),
                        )
                    }
                }
            },
    )
}
