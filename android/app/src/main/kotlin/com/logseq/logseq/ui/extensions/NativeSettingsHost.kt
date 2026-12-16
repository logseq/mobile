package com.logseq.logseq.ui.extensions

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.logseq.logseq.ui.DeltosKeycap
import com.logseq.logseq.ui.DeltosOutlinedActionButton
import com.logseq.logseq.ui.LocalAppUnscaledDensity
import com.logseq.logseq.ui.LocalDeltosUiLanguage
import com.logseq.logseq.ui.ProvideForwardedAppDensity
import com.logseq.logseq.ui.ShortcutHelp
import com.logseq.logseq.ui.isShortcutHelpKeyEvent
import com.logseq.logseq.ui.rememberShortcutHelpStrings
import com.logseq.logseq.ui.scaledViewportDp
import dev.lui.LocalLuiSemanticColors
import dev.lui.LocalLuiThemeDark
import dev.lui.LuiExtensionContext
import dev.lui.LuiExtensionEventSchema
import dev.lui.LuiExtensionProperty
import dev.lui.LuiExtensionRegistry
import dev.lui.LuiExtensionValueKind

private const val NATIVE_SETTINGS_HOST_FINGERPRINT =
    "lui-extension-v1|20:native-settings-host|profiles:android/kotlin|standard-children:1|children:|" +
        "properties:10:actions-id:int:required:none,10:layout-tag:string:required:none," +
        "10:primary-id:int:required:none,11:scroll-body:bool:required:none," +
        "12:secondary-id:int:optional:none,5:title:string:required:none," +
        "8:body-tag:string:optional:none|events:7:dismiss[]"

/**
 * App-owned native Settings host for Android.
 * Replaces LUI's narrow ModalBottomSheet (640dp cap, focusable DragHandle grey box,
 * and nested fixed-height scroll measurement race) with a crisp, uniform E-Paper
 * dialog that adapts cleanly to both 10.3" tablets (two-column) and phones (single-column).
 */
internal fun LuiExtensionRegistry.registerNativeSettingsHost() {
    register(
        identifier = "native-settings-host",
        fingerprint = NATIVE_SETTINGS_HOST_FINGERPRINT,
        acceptsStandardChildren = true,
        properties = listOf(
            LuiExtensionProperty("title", LuiExtensionValueKind.STRING, required = true),
            LuiExtensionProperty("layout-tag", LuiExtensionValueKind.STRING, required = true),
            LuiExtensionProperty("body-tag", LuiExtensionValueKind.STRING, required = false),
            LuiExtensionProperty("primary-id", LuiExtensionValueKind.INTEGER, required = true),
            LuiExtensionProperty("secondary-id", LuiExtensionValueKind.INTEGER, required = false),
            LuiExtensionProperty("actions-id", LuiExtensionValueKind.INTEGER, required = true),
            LuiExtensionProperty("scroll-body", LuiExtensionValueKind.BOOLEAN, required = true),
        ),
        events = listOf(LuiExtensionEventSchema("dismiss")),
    ) {
        NativeSettingsHostDialog(this)
    }
}

@Composable
private fun NativeSettingsHostDialog(context: LuiExtensionContext) {
    val title = context.string("title").orEmpty()
    val layoutTag = context.string("layout-tag").orEmpty()
    val bodyTag = context.string("body-tag")
    val primaryId = context.int("primary-id")?.toLong() ?: return
    val secondaryId = context.int("secondary-id")?.toLong()
    val actionsId = context.int("actions-id")?.toLong() ?: return
    val scrollBody = context.flag("scroll-body")

    val colors = MaterialTheme.colorScheme
    val dark = LocalLuiThemeDark.current ?: isSystemInDarkTheme()
    val sheetBackground = when {
        !dark -> Color.White
        colors.background == Color.Black -> Color(0xFF1C1C1E)
        else -> colors.background
    }
    val cardBackground = when {
        !dark -> Color.White
        colors.background == Color.Black -> Color(0xFF2E2E30)
        else -> Color(0xFF143D48)
    }
    val outerBorderColor = colors.onSurface.copy(alpha = 0.24f)
    val cardBorderColor = colors.onSurface.copy(alpha = 0.20f)
    val dividerColor = colors.onSurface.copy(alpha = 0.14f)

    val configuration = LocalConfiguration.current
    val density = LocalDensity.current
    val unscaledDensity = LocalAppUnscaledDensity.current
    val uiLanguage = LocalDeltosUiLanguage.current
    val shortcutStrings = rememberShortcutHelpStrings(uiLanguage)

    val availableWidth = scaledViewportDp(configuration.screenWidthDp, density, unscaledDensity)
    val availableHeight = scaledViewportDp(configuration.screenHeightDp, density, unscaledDensity)
    val isTabletWidth = availableWidth >= 760.dp
    val horizontalMargin = if (isTabletWidth) 32.dp else 8.dp
    val verticalMargin = if (isTabletWidth) 24.dp else if (availableHeight < 480.dp) 10.dp else 16.dp
    val bodyHorizontalPadding = if (isTabletWidth) 24.dp else 12.dp
    val maxDialogWidth = (if (isTabletWidth) 920.dp else 640.dp).coerceAtMost(availableWidth)
    val bodyHeightCap = (availableHeight - 132.dp).coerceAtLeast(180.dp)
    val maxUnscrolledBodyHeight = (availableHeight * 0.72f)
        .coerceAtMost(bodyHeightCap)
        .coerceAtLeast(minOf(320.dp, bodyHeightCap))
    val showShortcutsAction = layoutTag == "layout.settings.sheet"
    val showExpandedShortcutsAction = availableWidth >= 460.dp && density.fontScale < 1.5f

    val existingSemantics = LocalLuiSemanticColors.current
    val hostSemanticColors = existingSemantics + mapOf(
        "background" to sheetBackground,
        "surface" to cardBackground,
        "card" to cardBackground,
        "border" to cardBorderColor,
    )

    Dialog(
        onDismissRequest = { context.emit("dismiss") },
        properties = DialogProperties(
            dismissOnBackPress = true,
            dismissOnClickOutside = true,
            usePlatformDefaultWidth = false,
        ),
    ) {
        ProvideForwardedAppDensity(density, unscaledDensity) {
            MaterialTheme(
                colorScheme = colors.copy(
                    background = sheetBackground,
                    surface = cardBackground,
                    outlineVariant = cardBorderColor,
                ),
            ) {
                CompositionLocalProvider(
                    LocalLuiSemanticColors provides hostSemanticColors,
                ) {
                    Surface(
                        modifier = Modifier
                            .widthIn(max = maxDialogWidth)
                            .heightIn(max = availableHeight)
                            .fillMaxWidth()
                            .padding(horizontal = horizontalMargin, vertical = verticalMargin)
                            .onPreviewKeyEvent { event ->
                                if (event.type == KeyEventType.KeyDown && event.key == Key.Escape) {
                                    context.emit("dismiss")
                                    return@onPreviewKeyEvent true
                                }
                                if (isShortcutHelpKeyEvent(event)) {
                                    ShortcutHelp.visible = !ShortcutHelp.visible
                                    return@onPreviewKeyEvent true
                                }
                                false
                            }
                            .then(if (layoutTag.isNotEmpty()) Modifier.testTag(layoutTag) else Modifier)
                            .semantics { testTagsAsResourceId = true },
                        shape = RoundedCornerShape(24.dp),
                        color = sheetBackground,
                        contentColor = colors.onSurface,
                        tonalElevation = 0.dp,
                        shadowElevation = 0.dp,
                        border = BorderStroke(1.dp, outerBorderColor),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            // Uniform opaque header with no focusable DragHandle
                            if (title.isNotEmpty() || showShortcutsAction) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(
                                            horizontal = if (isTabletWidth) 24.dp else 18.dp,
                                            vertical = if (availableHeight < 480.dp) 12.dp else 18.dp,
                                        ),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Text(
                                        text = title,
                                        modifier = Modifier.weight(1f),
                                        style = MaterialTheme.typography.headlineSmall.copy(
                                            fontWeight = FontWeight.SemiBold,
                                        ),
                                        color = colors.onSurface,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (showShortcutsAction) {
                                        if (showExpandedShortcutsAction) {
                                            DeltosOutlinedActionButton(
                                                onClick = { ShortcutHelp.visible = true },
                                                enabled = true,
                                                modifier = Modifier.testTag("button.settings.shortcuts"),
                                                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 7.dp),
                                            ) {
                                                Icon(
                                                    imageVector = Icons.Outlined.Keyboard,
                                                    contentDescription = null,
                                                    modifier = Modifier.size(17.dp),
                                                )
                                                Spacer(Modifier.width(6.dp))
                                                Text(
                                                    text = shortcutStrings.settingsButtonLabel,
                                                    style = MaterialTheme.typography.labelMedium.copy(
                                                        fontWeight = FontWeight.Medium,
                                                    ),
                                                    maxLines = 1,
                                                )
                                                Spacer(Modifier.width(6.dp))
                                                DeltosKeycap(keys = shortcutStrings.openKeyHint)
                                            }
                                        } else {
                                            DeltosOutlinedActionButton(
                                                onClick = { ShortcutHelp.visible = true },
                                                enabled = true,
                                                modifier = Modifier
                                                    .defaultMinSize(minWidth = 38.dp, minHeight = 36.dp)
                                                    .testTag("button.settings.shortcuts")
                                                    .semantics { contentDescription = shortcutStrings.title },
                                                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                                            ) {
                                                Icon(
                                                    imageVector = Icons.Outlined.Keyboard,
                                                    contentDescription = null,
                                                    modifier = Modifier.size(18.dp),
                                                )
                                            }
                                        }
                                    }
                                }
                                HorizontalDivider(thickness = 1.dp, color = dividerColor)
                            }

                            if (scrollBody) {
                                BoxWithConstraints(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .weight(1f, fill = false),
                                ) {
                                    val useTwoColumns = secondaryId != null && maxWidth >= 700.dp
                                    val scrollModifier = Modifier
                                        .fillMaxWidth()
                                        .verticalScroll(rememberScrollState())
                                        .then(if (!bodyTag.isNullOrEmpty()) Modifier.testTag(bodyTag) else Modifier)
                                        .padding(horizontal = bodyHorizontalPadding, vertical = 18.dp)
                                    if (useTwoColumns) {
                                        Row(
                                            modifier = scrollModifier,
                                            horizontalArrangement = Arrangement.spacedBy(20.dp),
                                            verticalAlignment = Alignment.Top,
                                        ) {
                                            Box(modifier = Modifier.weight(1f)) {
                                                context.child(primaryId)
                                            }
                                            Box(modifier = Modifier.weight(1f)) {
                                                context.child(secondaryId)
                                            }
                                        }
                                    } else {
                                        Column(
                                            modifier = scrollModifier,
                                            verticalArrangement = Arrangement.spacedBy(20.dp),
                                        ) {
                                            context.child(primaryId)
                                            if (secondaryId != null) {
                                                context.child(secondaryId)
                                            }
                                        }
                                    }
                                }
                            } else {
                                // Runtime log owns its own internal scroll viewport below fixed filter toolbars.
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .weight(1f, fill = false)
                                        .heightIn(min = minOf(320.dp, maxUnscrolledBodyHeight), max = maxUnscrolledBodyHeight),
                                ) {
                                    context.child(primaryId)
                                }
                            }

                            HorizontalDivider(thickness = 1.dp, color = dividerColor)
                            Box(modifier = Modifier.fillMaxWidth()) {
                                context.child(actionsId)
                            }
                        }
                    }
                }
            }
        }
    }
}
