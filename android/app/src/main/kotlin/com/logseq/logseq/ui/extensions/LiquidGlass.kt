package com.logseq.logseq.ui.extensions

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.lui.luiThemeColor

/**
 * Lightweight Android counterpart of the iOS Liquid Glass treatment.
 *
 * Android has no system backdrop material for floating in-window controls. The
 * shared semantic contract is therefore rendered as a translucent, luminous
 * surface rather than a capture-and-blur pass, keeping scrolling and editing
 * inexpensive while preserving the glass silhouette, tint, rim, and highlight.
 */
@Composable
fun Modifier.logseqLiquidGlass(
    shape: Shape,
    elevation: Dp = 10.dp,
): Modifier {
    val scheme = MaterialTheme.colorScheme
    val base = luiThemeColor("glass") ?: scheme.surfaceContainerHigh
    val outline = luiThemeColor("border") ?: scheme.outlineVariant
    val dark = scheme.surface.luminance() < 0.5f
    val baseAlpha = if (dark) 0.54f else 0.72f
    val highlight = lerp(base, Color.White, if (dark) 0.22f else 0.34f)
    val lower = lerp(base, Color.Black, if (dark) 0.10f else 0.025f)
    val brush = Brush.verticalGradient(
        0f to highlight.copy(alpha = baseAlpha),
        0.42f to base.copy(alpha = baseAlpha - if (dark) 0.04f else 0.06f),
        1f to lower.copy(alpha = baseAlpha - if (dark) 0.08f else 0.10f),
    )
    return this
        .shadow(
            elevation = elevation,
            shape = shape,
            clip = false,
            ambientColor = Color.Black.copy(alpha = if (dark) 0.36f else 0.16f),
            spotColor = Color.Black.copy(alpha = if (dark) 0.42f else 0.20f),
        )
        .clip(shape)
        .background(brush)
        .border(
            BorderStroke(1.dp, outline.copy(alpha = if (dark) 0.42f else 0.56f)),
            shape,
        )
}

@Composable
fun LogseqLiquidGlassSurface(
    shape: Shape,
    modifier: Modifier = Modifier,
    elevation: Dp = 10.dp,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(modifier.logseqLiquidGlass(shape, elevation), content = content)
}

@Composable
fun Modifier.logseqCircleLiquidGlass(): Modifier = logseqLiquidGlass(CircleShape, elevation = 7.dp)

@Composable
fun Modifier.logseqCapsuleLiquidGlass(): Modifier = logseqLiquidGlass(CircleShape)

@Composable
fun Modifier.logseqRoundedLiquidGlass(radius: Dp): Modifier =
    logseqLiquidGlass(RoundedCornerShape(radius), elevation = 8.dp)
