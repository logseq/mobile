package com.logseq.logseq.ui.extensions

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.CubicBezierEasing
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
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.core.view.HapticFeedbackConstantsCompat
import androidx.core.view.ViewCompat
import dev.lui.LuiExtensionContext
import dev.lui.LuiExtensionProperty
import dev.lui.LuiExtensionRegistry
import dev.lui.LuiExtensionValueKind

internal fun LuiExtensionRegistry.registerTaskFilterStrip() {
    register(
        "task-filter-strip",
        "lui-extension-v1|17:task-filter-strip|profiles:android/kotlin,ios/swiftui|standard-children:1|children:|properties:8:selected:string:required:none|events:",
        acceptsStandardChildren = true,
        properties = listOf(LuiExtensionProperty("selected", LuiExtensionValueKind.STRING, required = true)),
    ) { TaskFilterStrip(this) }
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
        for (child in context.children) {
            key(child) {
                Box(Modifier.animateContentSize(animationSpec = tween(200, easing = filterEasing))) {
                    context.child(child)
                }
            }
        }
    }
}
