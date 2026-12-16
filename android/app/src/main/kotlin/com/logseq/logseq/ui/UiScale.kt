package com.logseq.logseq.ui

import android.view.KeyEvent as AndroidKeyEvent
import androidx.compose.foundation.border
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.key.KeyEvent as ComposeKeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

internal const val UI_SCALE_MIN_PERCENT = 80
internal const val UI_SCALE_MAX_PERCENT = 160
internal const val UI_SCALE_DEFAULT_PERCENT = 100
internal const val UI_SCALE_STEP_PERCENT = 10

/**
 * Captures the platform's unscaled density once at the app root so nested providers
 * and modal windows never multiply the UI scale factor more than once.
 */
internal val LocalAppUnscaledDensity = staticCompositionLocalOf<Density?> { null }

/**
 * Exposes the resolved Deltos UI language to native Compose extensions (such as
 * NativeSettingsHost) that sit inside the LUI tree without direct runtime access.
 */
internal val LocalDeltosUiLanguage = staticCompositionLocalOf { DeltosUiLanguage.En }

internal fun clampUiScalePercent(uiPercent: Int): Int =
    uiPercent.coerceIn(UI_SCALE_MIN_PERCENT, UI_SCALE_MAX_PERCENT)

/**
 * Scales only [Density.density] and keeps [Density.fontScale] untouched because
 * Compose converts `sp` using `value * fontScale * density`. Scaling both would
 * square font sizes.
 */
internal fun scaledAppDensity(baseDensity: Density, uiPercent: Int): Density {
    val factor = clampUiScalePercent(uiPercent) / 100f
    return Density(
        density = baseDensity.density * factor,
        fontScale = baseDensity.fontScale,
    )
}

@Composable
internal fun rememberScaledAppDensity(uiPercent: Int): Pair<Density, Density> {
    val unscaled = LocalAppUnscaledDensity.current ?: LocalDensity.current
    val scaled = remember(unscaled, uiPercent) { scaledAppDensity(unscaled, uiPercent) }
    return unscaled to scaled
}

/**
 * Re-applies the current app [LocalDensity] inside Android Dialog/Popup/Sheet windows,
 * which otherwise create a new AndroidComposeView that resets LocalDensity to the
 * unscaled platform density.
 */
@Composable
internal fun ProvideForwardedAppDensity(
    density: Density,
    unscaledDensity: Density?,
    content: @Composable () -> Unit,
) {
    CompositionLocalProvider(
        LocalAppUnscaledDensity provides (unscaledDensity ?: density),
        LocalDensity provides density,
        content = content,
    )
}

/**
 * Converts a platform configuration dp dimension (which uses the unscaled system
 * density) into effective dp under the active scaled [LocalDensity].
 */
internal fun scaledViewportDp(
    unscaledDp: Int,
    currentDensity: Density,
    unscaledDensity: Density?,
): Dp {
    val ratio = if (unscaledDensity != null && unscaledDensity.density > 0f) {
        (currentDensity.density / unscaledDensity.density).coerceAtLeast(0.5f)
    } else {
        1f
    }
    return (unscaledDp / ratio).dp
}

internal fun Modifier.deltosFocusBorder(
    focused: Boolean,
    color: Color,
    shape: Shape,
    width: Dp = 2.dp,
): Modifier = if (focused) border(width, color, shape) else this

/**
 * Matches Ctrl+/ , Ctrl+?, Meta+/ , Meta+? across international layouts (including
 * German QWERTZ where '/' is Shift+7 and '?' is Shift+ß) for dialogs whose own
 * Android window does not route key events through MainActivity.
 */
internal fun isShortcutHelpKey(
    keyCode: Int,
    character: Int,
    ctrl: Boolean,
    alt: Boolean,
    meta: Boolean,
): Boolean {
    if (ctrl == meta || alt) return false
    return character == '/'.code ||
        character == '?'.code ||
        keyCode == AndroidKeyEvent.KEYCODE_NUMPAD_DIVIDE ||
        (character == 0 && keyCode == AndroidKeyEvent.KEYCODE_SLASH)
}

internal fun isShortcutHelpKeyEvent(event: ComposeKeyEvent): Boolean {
    if (event.type != KeyEventType.KeyDown) return false
    val native = event.nativeKeyEvent
    val withoutPrimary = native.metaState and
        (AndroidKeyEvent.META_CTRL_MASK or AndroidKeyEvent.META_META_MASK).inv()
    return isShortcutHelpKey(
        keyCode = native.keyCode,
        character = native.getUnicodeChar(withoutPrimary),
        ctrl = event.isCtrlPressed,
        alt = event.isAltPressed,
        meta = event.isMetaPressed,
    )
}
