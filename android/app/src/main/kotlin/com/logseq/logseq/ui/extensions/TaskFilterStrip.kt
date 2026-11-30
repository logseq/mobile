package com.logseq.logseq.ui.extensions

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.core.view.HapticFeedbackConstantsCompat
import androidx.core.view.ViewCompat
import dev.lui.LuiExtensionContext
import dev.lui.LuiExtensionProperty
import dev.lui.LuiExtensionRegistry
import dev.lui.LuiExtensionValueKind
import kotlin.math.roundToInt

internal fun LuiExtensionRegistry.registerTaskFilterStrip() {
    register(
        "task-filter-strip",
        "lui-extension-v1|17:task-filter-strip|profiles:android/kotlin,ios/swiftui|standard-children:1|children:|properties:8:selected:string:required:none|events:",
        acceptsStandardChildren = true,
        properties = listOf(LuiExtensionProperty("selected", LuiExtensionValueKind.STRING, required = true)),
    ) { TaskFilterStrip(this) }
    register(
        "task-filter-label",
        "lui-extension-v1|17:task-filter-label|profiles:android/kotlin,ios/swiftui|standard-children:1|children:|properties:8:selected:bool:required:none|events:",
        acceptsStandardChildren = true,
        properties = listOf(LuiExtensionProperty("selected", LuiExtensionValueKind.BOOLEAN, required = true)),
    ) { TaskFilterLabel(this) }
}

private val filterEasing = CubicBezierEasing(0.23f, 1f, 0.32f, 1f)

@Composable
private fun TaskFilterStrip(context: LuiExtensionContext) {
    val selected = context.string("selected")
    val view = LocalView.current
    var previous by remember { mutableStateOf(selected) }
    LaunchedEffect(selected) {
        if (selected != previous) {
            ViewCompat.performHapticFeedback(view, HapticFeedbackConstantsCompat.SEGMENT_TICK)
            previous = selected
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        for (child in context.children) key(child) { context.child(child) }
    }
}

@Composable
private fun TaskFilterLabel(context: LuiExtensionContext) {
    val progress by animateFloatAsState(
        targetValue = if (context.bool("selected") == true) 1f else 0f,
        animationSpec = tween(200, easing = filterEasing),
        label = "Task filter selection",
    )
    val children = context.children
    if (children.size != 2) return
    Layout(
        modifier = Modifier.clipToBounds(),
        content = {
            context.child(children[0])
            Box(
                Modifier.clearAndSetSemantics {}.graphicsLayer {
                    alpha = ((progress - 0.32f) / 0.68f).coerceIn(0f, 1f)
                },
            ) { context.child(children[1]) }
        },
    ) { items, constraints ->
        // The surrounding button adds 14 dp of horizontal padding per side.
        val collapsedWidth = 44.dp.roundToPx()
        val expandedMinimum = 76.dp.roundToPx()
        val gap = 8.dp.roundToPx()
        val icon = items[0].measure(Constraints(maxWidth = constraints.maxWidth, maxHeight = constraints.maxHeight))
        val label = items[1].measure(Constraints(
            maxWidth = (constraints.maxWidth - icon.width - gap).coerceAtLeast(0),
            maxHeight = constraints.maxHeight,
        ))
        val expandedWidth = maxOf(expandedMinimum, icon.width + gap + label.width)
        val width = (collapsedWidth + (expandedWidth - collapsedWidth) * progress).roundToInt()
            .coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = maxOf(icon.height, label.height).coerceIn(constraints.minHeight, constraints.maxHeight)
        val iconInset = (((collapsedWidth - icon.width).coerceAtLeast(0) / 2f) * (1 - progress)).roundToInt()
        layout(width, height) {
            icon.placeRelative(iconInset, (height - icon.height) / 2)
            label.placeRelative(iconInset + icon.width + gap, (height - label.height) / 2)
        }
    }
}
