package com.logseq.logseq.ui.extensions

import android.os.Build
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.chrisbanes.haze.HazeInput
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.glass.GlassStyle
import dev.chrisbanes.haze.glass.hazeGlass
import dev.chrisbanes.haze.rememberHazeState
import dev.lui.LocalLuiThemeDark

/** Shared capture state for the small floating chrome surfaces. */
val LocalLogseqHazeState = compositionLocalOf<HazeState?> { null }

/**
 * Android Liquid Glass implemented with Haze's source-backed Glass renderer.
 * Only small floating chrome surfaces use the Glass effect; scrolling content
 * is captured as the backdrop source and is otherwise ordinary Compose drawing.
 */
@Composable
fun Modifier.logseqLiquidGlass(
    shape: RoundedCornerShape,
    elevation: Dp = 8.dp,
    showOutline: Boolean = true,
): Modifier {
    val state = LocalLogseqHazeState.current ?: rememberHazeState()
    val colors = MaterialTheme.colorScheme
    val dark = LocalLuiThemeDark.current ?: isSystemInDarkTheme()
    val tint = when {
        Build.VERSION.SDK_INT < 33 -> (if (dark) Color(0xff242424) else colors.surface).copy(alpha = 0.82f)
        dark -> Color(0xff3f3f3f).copy(alpha = 0.48f)
        else -> Color.Unspecified
    }
    val style = remember(shape, dark, tint) {
        GlassStyle.regular.then {
            shape(shape)
            // Centered light reads as a white dot inside small circular chrome.
            lightPosition(Alignment.TopCenter)
            if (dark) {
                // Regular follows the system appearance. Use its dark optics
                // when Logseq's own appearance setting selects dark mode.
                specularIntensity(0.38f)
                edgeShadow(Color.Black.copy(alpha = 0.32f))
                ambientResponse(0.08f)
                contrast(0.08f)
                whitePoint(-0.22f)
                chromaMultiplier(1.1f)
            }
            if (tint != Color.Unspecified) tint(tint)
        }
    }
    val outline = if (showOutline && dark) {
        Modifier.border(1.dp, colors.onSurface.copy(alpha = 0.12f), shape)
    } else Modifier
    return this
        .shadow(
            elevation = elevation,
            shape = shape,
            clip = false,
            ambientColor = Color.Black.copy(alpha = 0.16f),
            spotColor = Color.Black.copy(alpha = 0.20f),
        )
        .then(outline)
        .hazeGlass(
            input = HazeInput.Backdrop(state),
            style = style,
        )
}

@Composable
fun LogseqLiquidGlassSurface(
    shape: RoundedCornerShape,
    modifier: Modifier = Modifier,
    elevation: Dp = 8.dp,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(modifier.logseqLiquidGlass(shape, elevation), content = content)
}
