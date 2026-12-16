package com.logseq.logseq.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

/**
 * Shared calm, high-contrast E-Paper dialog container for native Deltos settings dialogs.
 * Avoids blur, elevation tinting, and animations while adapting cleanly to phone and 10.3" tablets,
 * forwarding the active LocalDensity without double scaling and supporting hardware keyboard navigation.
 */
@Composable
internal fun DeltosEPaperDialog(
    onDismissRequest: () -> Unit,
    testTag: String,
    title: String,
    dismissible: Boolean = true,
    maxWidth: Dp = 680.dp,
    headerTrailing: @Composable (RowScope.() -> Unit)? = null,
    pinnedHeader: @Composable (ColumnScope.() -> Unit)? = null,
    footerLeading: @Composable (RowScope.() -> Unit)? = null,
    confirmLabel: String,
    confirmEnabled: Boolean = true,
    confirmTestTag: String? = null,
    onConfirm: () -> Unit,
    onToggleShortcutHelp: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val borderColor = colors.onSurface.copy(alpha = 0.24f)
    val dividerColor = colors.onSurface.copy(alpha = 0.14f)
    val appDensity = LocalDensity.current
    val unscaledDensity = LocalAppUnscaledDensity.current

    Dialog(
        onDismissRequest = { if (dismissible) onDismissRequest() },
        properties = DialogProperties(
            dismissOnBackPress = dismissible,
            dismissOnClickOutside = dismissible,
            usePlatformDefaultWidth = false,
        ),
    ) {
        ProvideForwardedAppDensity(appDensity, unscaledDensity) {
            BoxWithConstraints(
                modifier = Modifier.fillMaxWidth(),
                contentAlignment = Alignment.Center,
            ) {
                val compact = this.maxWidth < 400.dp
                val outerHorizontalPadding = if (compact) 8.dp else 16.dp
                val outerVerticalPadding = if (compact) 12.dp else 20.dp
                val headerHorizontalPadding = if (compact) 16.dp else 24.dp
                val bodyHorizontalPadding = if (compact) 14.dp else 20.dp
                val bodyVerticalPadding = if (compact) 14.dp else 18.dp
                val confirmInteraction = remember { MutableInteractionSource() }
                val confirmFocused by confirmInteraction.collectIsFocusedAsState()

                Surface(
                    modifier = Modifier
                        .widthIn(max = maxWidth)
                        .fillMaxWidth()
                        .padding(horizontal = outerHorizontalPadding, vertical = outerVerticalPadding)
                        .onPreviewKeyEvent { event ->
                            if (event.type == KeyEventType.KeyDown && event.key == Key.Escape && dismissible) {
                                onDismissRequest()
                                return@onPreviewKeyEvent true
                            }
                            if (onToggleShortcutHelp != null && isShortcutHelpKeyEvent(event)) {
                                onToggleShortcutHelp()
                                return@onPreviewKeyEvent true
                            }
                            false
                        }
                        .testTag(testTag)
                        .semantics { testTagsAsResourceId = true },
                    shape = RoundedCornerShape(24.dp),
                    color = colors.surfaceContainerLowest,
                    contentColor = colors.onSurface,
                    tonalElevation = 0.dp,
                    shadowElevation = 0.dp,
                    border = BorderStroke(1.dp, borderColor),
                ) {
                    Column(modifier = Modifier.fillMaxWidth()) {
                        // Fixed calm header
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = headerHorizontalPadding, vertical = if (compact) 14.dp else 18.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                text = title,
                                modifier = Modifier.weight(1f),
                                style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.onSurface,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (headerTrailing != null) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    content = headerTrailing,
                                )
                            }
                        }
                        HorizontalDivider(thickness = 1.dp, color = dividerColor)

                        if (pinnedHeader != null) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = bodyHorizontalPadding, vertical = 12.dp),
                                content = pinnedHeader,
                            )
                            HorizontalDivider(thickness = 1.dp, color = dividerColor)
                        }

                        // Scrollable body keeps header and confirm action always reachable
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f, fill = false)
                                .verticalScroll(rememberScrollState())
                                .padding(horizontal = bodyHorizontalPadding, vertical = bodyVerticalPadding),
                            verticalArrangement = Arrangement.spacedBy(if (compact) 14.dp else 18.dp),
                            content = content,
                        )

                        // Fixed footer
                        HorizontalDivider(thickness = 1.dp, color = dividerColor)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = bodyHorizontalPadding, vertical = if (compact) 10.dp else 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            if (footerLeading != null) {
                                Row(
                                    modifier = Modifier.weight(1f),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    content = footerLeading,
                                )
                            } else {
                                Box(modifier = Modifier.weight(1f))
                            }
                            Box(
                                modifier = Modifier
                                    .deltosFocusBorder(
                                        focused = confirmFocused,
                                        color = colors.onSurface,
                                        shape = CircleShape,
                                        width = 2.dp,
                                    )
                                    .padding(if (confirmFocused) 2.dp else 0.dp),
                            ) {
                                Button(
                                    onClick = onConfirm,
                                    enabled = confirmEnabled,
                                    interactionSource = confirmInteraction,
                                    modifier = if (confirmTestTag != null) Modifier.testTag(confirmTestTag) else Modifier,
                                    shape = CircleShape,
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = colors.primary,
                                        contentColor = colors.onPrimary,
                                        disabledContainerColor = colors.onSurface.copy(alpha = 0.12f),
                                        disabledContentColor = colors.onSurface.copy(alpha = 0.38f),
                                    ),
                                    elevation = ButtonDefaults.buttonElevation(
                                        defaultElevation = 0.dp,
                                        pressedElevation = 0.dp,
                                        focusedElevation = 0.dp,
                                        hoveredElevation = 0.dp,
                                        disabledElevation = 0.dp,
                                    ),
                                    contentPadding = PaddingValues(horizontal = 24.dp, vertical = 11.dp),
                                ) {
                                    Text(
                                        text = confirmLabel,
                                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold),
                                        maxLines = 1,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DeltosDialogSectionHeader(
    title: String,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
) {
    FlowRow(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 2.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier
                .align(Alignment.CenterVertically)
                .padding(end = 8.dp),
        )
        if (trailing != null) {
            Box(modifier = Modifier.align(Alignment.CenterVertically)) {
                trailing()
            }
        }
    }
}

@Composable
internal fun DeltosDialogCard(
    modifier: Modifier = Modifier,
    containerColor: Color = MaterialTheme.colorScheme.surfaceContainerLowest,
    borderColor: Color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.20f),
    contentPadding: PaddingValues = PaddingValues(14.dp),
    content: @Composable ColumnScope.() -> Unit,
) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        color = containerColor,
        contentColor = MaterialTheme.colorScheme.onSurface,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = BorderStroke(1.dp, borderColor),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(contentPadding),
            content = content,
        )
    }
}

@Composable
internal fun DeltosOutlinedActionButton(
    onClick: () -> Unit,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
    content: @Composable RowScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val interactionSource = remember { MutableInteractionSource() }
    val focused by interactionSource.collectIsFocusedAsState()
    val borderWidth = if (focused) 2.dp else 1.dp
    val borderColor = when {
        !enabled -> colors.onSurface.copy(alpha = 0.14f)
        focused -> colors.onSurface
        else -> colors.onSurface.copy(alpha = 0.34f)
    }
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        interactionSource = interactionSource,
        modifier = modifier,
        shape = RoundedCornerShape(12.dp),
        border = BorderStroke(width = borderWidth, color = borderColor),
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = if (focused && enabled) colors.onSurface.copy(alpha = 0.06f) else colors.surfaceContainerLowest,
            contentColor = colors.onSurface,
            disabledContainerColor = colors.surfaceContainerLowest,
            disabledContentColor = colors.onSurface.copy(alpha = 0.38f),
        ),
        contentPadding = contentPadding,
        content = content,
    )
}

@Composable
internal fun DeltosTextActionButton(
    onClick: () -> Unit,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
    content: @Composable RowScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val interactionSource = remember { MutableInteractionSource() }
    val focused by interactionSource.collectIsFocusedAsState()
    val shape = RoundedCornerShape(10.dp)
    TextButton(
        onClick = onClick,
        enabled = enabled,
        interactionSource = interactionSource,
        shape = shape,
        modifier = modifier.deltosFocusBorder(
            focused = focused && enabled,
            color = colors.onSurface,
            shape = shape,
            width = 2.dp,
        ),
        contentPadding = contentPadding,
        colors = ButtonDefaults.textButtonColors(
            containerColor = if (focused && enabled) colors.onSurface.copy(alpha = 0.06f) else Color.Transparent,
            contentColor = colors.onSurface,
            disabledContentColor = colors.onSurface.copy(alpha = 0.36f),
        ),
        content = content,
    )
}

@Composable
internal fun DeltosKeycap(
    keys: String,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(6.dp),
        color = colors.surfaceContainerLowest,
        contentColor = colors.onSurface,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = BorderStroke(1.dp, colors.onSurface.copy(alpha = 0.34f)),
    ) {
        Text(
            text = keys,
            style = MaterialTheme.typography.labelSmall.copy(
                fontWeight = FontWeight.SemiBold,
                fontFeatureSettings = "tnum",
            ),
            color = colors.onSurface,
            maxLines = 1,
            softWrap = false,
            modifier = Modifier.padding(horizontal = 7.dp, vertical = 3.dp),
        )
    }
}

@Composable
internal fun DeltosKeycapHint(
    keys: String,
    label: String,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        DeltosKeycap(keys = keys)
        Text(
            text = label,
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
        )
    }
}

@Composable
internal fun deltosHighContrastSwitchColors(): SwitchColors {
    val colors = MaterialTheme.colorScheme
    return SwitchDefaults.colors(
        checkedThumbColor = colors.onPrimary,
        checkedTrackColor = colors.primary,
        checkedBorderColor = colors.primary,
        uncheckedThumbColor = colors.onSurface.copy(alpha = 0.78f),
        uncheckedTrackColor = colors.surfaceContainerLowest,
        uncheckedBorderColor = colors.onSurface.copy(alpha = 0.54f),
    )
}

@Composable
internal fun DeltosStatusNotice(
    text: String,
    modifier: Modifier = Modifier,
    testTag: String? = null,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
        color = colors.onSurface.copy(alpha = 0.05f),
        contentColor = colors.onSurface,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = BorderStroke(1.dp, colors.onSurface.copy(alpha = 0.24f)),
    ) {
        SelectionContainer {
            Text(
                text = text,
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurface,
                modifier = Modifier
                    .then(if (testTag != null) Modifier.testTag(testTag) else Modifier)
                    .padding(horizontal = 12.dp, vertical = 10.dp),
            )
        }
    }
}
