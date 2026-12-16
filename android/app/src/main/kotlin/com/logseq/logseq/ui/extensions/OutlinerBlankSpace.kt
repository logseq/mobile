package com.logseq.logseq.ui.extensions

import androidx.compose.foundation.focusable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import com.logseq.logseq.runtime.NativeEditorInput
import com.logseq.logseq.ui.DocumentFind
import org.json.JSONObject
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import dev.lui.LuiExtensionContext
import dev.lui.LuiExtensionEventSchema
import dev.lui.LuiExtensionProperty
import dev.lui.LuiExtensionRegistry
import dev.lui.LuiExtensionValueKind
import org.json.JSONArray

private class BlankSpaceRows {
    var surface: LayoutCoordinates? = null
    val markers = mutableMapOf<Any, Pair<String, LayoutCoordinates>>()
    val rows = mutableMapOf<Any, Pair<String, LayoutCoordinates>>()

    fun bounds(coordinates: LayoutCoordinates): Rect? {
        val parent = surface?.takeIf { it.isAttached } ?: return null
        if (!coordinates.isAttached) return null
        val origin = parent.localPositionOf(coordinates, Offset.Zero)
        return Rect(origin.x, origin.y, origin.x + coordinates.size.width, origin.y + coordinates.size.height)
    }
}

private val LocalBlankSpaceRows = compositionLocalOf<BlankSpaceRows?> { null }

internal class OutlineViewport {
    val height = mutableIntStateOf(0)
    var coordinates: LayoutCoordinates? = null
}

internal val LocalOutlineViewport = compositionLocalOf<OutlineViewport?> { null }

internal fun blankSpaceTarget(
    position: Offset,
    edges: List<Pair<String, String>>,
    rows: List<Pair<String, Rect>>,
    markers: List<Pair<String, Rect>>,
): Pair<String, String>? {
    if (rows.any { (_, bounds) -> position.y in bounds.top..bounds.bottom } ||
        markers.any { (kind, bounds) -> kind == "protected" && bounds.height > 0 &&
            position.y in bounds.top..bounds.bottom }) return null
    return edges.mapNotNull { (uuid, edge) ->
        val bounds = rows.firstOrNull { it.first == uuid }?.second ?: return@mapNotNull null
        // Each journal's own title gap bounds its upper writing area. The marker
        // immediately at a row's top contributes no blank space.
        val start = markers.filter { it.first == "start" && it.second.top < bounds.top - 0.5f }
            .maxOfOrNull { it.second.top }
        val distance = when {
            edge == "first" && start != null && position.y >= start && position.y < bounds.top &&
                markers.none { (kind, barrier) -> kind == "stop" && barrier.top >= start &&
                    barrier.top <= position.y } -> bounds.top - position.y
            edge == "last" && position.y > bounds.bottom &&
                markers.none { (kind, barrier) -> kind == "stop" && barrier.top >= bounds.bottom &&
                    barrier.top <= position.y } -> position.y - bounds.bottom
            else -> return@mapNotNull null
        }
        Triple(uuid, edge, distance)
    }.minByOrNull { it.third }?.let { it.first to it.second }
}

@Composable
internal fun outlinerBlankSpaceRow(uuid: String, mainRow: Boolean): Modifier {
    val registry = LocalBlankSpaceRows.current
    val key = remember(uuid) { Any() }
    DisposableEffect(registry, key) {
        onDispose { registry?.rows?.remove(key) }
    }
    return if (registry == null || !mainRow) Modifier else Modifier.onGloballyPositioned {
        registry.rows[key] = uuid to it
    }
}

internal fun LuiExtensionRegistry.registerOutlinerBlankSpace() {
    register(
        "outliner-blank-space",
        "lui-extension-v1|20:outliner-blank-space|profiles:android/kotlin|standard-children:1|children:|" +
            "properties:5:edges:string:required:none,8:document:string:required:none,8:selected:bool:required:none|" +
            "events:4:edit[4:edge:string:required,4:uuid:string:required],8:keyboard[5:value:string:required]",
        acceptsStandardChildren = true,
        properties = listOf(
            LuiExtensionProperty("edges", LuiExtensionValueKind.STRING, required = true),
            LuiExtensionProperty("selected", LuiExtensionValueKind.BOOLEAN, required = true),
            LuiExtensionProperty("document", LuiExtensionValueKind.STRING, required = true),
        ),
        events = listOf(LuiExtensionEventSchema("edit", listOf(
            LuiExtensionProperty("edge", LuiExtensionValueKind.STRING, required = true),
            LuiExtensionProperty("uuid", LuiExtensionValueKind.STRING, required = true),
        )), LuiExtensionEventSchema("keyboard", listOf(
            LuiExtensionProperty("value", LuiExtensionValueKind.STRING, required = true)
        ))),
    ) { OutlinerBlankSpace(this) }
    register(
        "outliner-blank-marker",
        "lui-extension-v1|21:outliner-blank-marker|profiles:android/kotlin|standard-children:1|children:|properties:4:kind:string:required:none|events:",
        acceptsStandardChildren = true,
        properties = listOf(LuiExtensionProperty("kind", LuiExtensionValueKind.STRING, required = true)),
        events = emptyList(),
    ) {
        val registry = LocalBlankSpaceRows.current
        val kind = string("kind").orEmpty()
        val key = remember { Any() }
        DisposableEffect(registry, key) { onDispose { registry?.markers?.remove(key) } }
        Box(Modifier.fillMaxWidth().onGloballyPositioned { registry?.markers?.set(key, kind to it) }) { Children() }
    }
    register(
        "outliner-blank-row",
        "lui-extension-v1|18:outliner-blank-row|profiles:android/kotlin|standard-children:1|children:|properties:8:block-id:string:required:none|events:",
        acceptsStandardChildren = true,
        properties = listOf(LuiExtensionProperty("block-id", LuiExtensionValueKind.STRING, required = true)),
        events = emptyList(),
    ) {
        val uuid = string("block-id").orEmpty()
        val keys = LocalOutlineKeys.current
        Box(Modifier.fillMaxWidth().then(outlinerBlankSpaceRow(uuid, true))
            .onKeyEvent { keys?.blockKey(it, uuid) == true }) { Children() }
    }
}

@Composable
private fun OutlinerBlankSpace(context: LuiExtensionContext) {
    val registry = remember { BlankSpaceRows() }
    val encoded = context.string("edges").orEmpty()
    val edges = remember(encoded) {
        runCatching {
            val array = JSONArray(encoded)
            buildList {
                for (i in 0 until array.length()) {
                    val group = array.getJSONObject(i)
                    add(group.getString("first") to "first")
                    add(group.getString("last") to "last")
                }
            }
        }.getOrDefault(emptyList())
    }
    val currentEdges by rememberUpdatedState(edges)
    val currentContext by rememberUpdatedState(context)
    val blocked by rememberUpdatedState(LocalSidebarBlocksMain.current)
    val surface = remember {
        DocumentFind.Surface { command, source, offset ->
            NativeEditorInput.flush()
            val payload = JSONObject().put("command", command).put("source", source).put("offset", offset)
            currentContext.emit("keyboard", "value" to payload.toString())
        }
    }
    val selected = context.bool("selected") == true
    val focus = remember { FocusRequester() }
    DisposableEffect(surface) {
        DocumentFind.attach(surface)
        onDispose { DocumentFind.detach(surface) }
    }
    val document = context.string("document").orEmpty()
    LaunchedEffect(document) { DocumentFind.receive(surface, document) }
    LaunchedEffect(selected, blocked, DocumentFind.visible) {
        if (selected && !blocked && !DocumentFind.visible) focus.requestFocus()
    }
    val outlineViewport = remember { OutlineViewport() }
    CompositionLocalProvider(LocalBlankSpaceRows provides registry, LocalOutlineKeys provides surface,
        LocalOutlineViewport provides outlineViewport) {
        Box(Modifier.fillMaxSize().focusRequester(focus)
            .onSizeChanged { outlineViewport.height.intValue = it.height }
            .onPreviewKeyEvent { selected && !blocked && surface.blockKey(it) }
            .focusable(enabled = selected && !blocked)
            .onGloballyPositioned {
                registry.surface = it
                outlineViewport.coordinates = it
            }.pointerInput(registry) {
            awaitEachGesture {
                // Observe after children: links, controls, text selection and scrolling take priority.
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val finalDown = awaitPointerEvent(PointerEventPass.Final).changes.firstOrNull { it.id == down.id }
                if (finalDown?.isConsumed != false) return@awaitEachGesture
                if (blocked || currentEdges.isEmpty()) return@awaitEachGesture
                val candidates = registry.rows.values.mapNotNull { (uuid, coordinates) ->
                    registry.bounds(coordinates)?.let { uuid to it }
                }
                val markers = registry.markers.values.mapNotNull { (kind, coordinates) ->
                    registry.bounds(coordinates)?.let { kind to it }
                }
                val target = blankSpaceTarget(down.position, currentEdges, candidates, markers)
                    ?: return@awaitEachGesture
                // Own a confirmed blank-area tap before enlarged neighbouring touch targets claim its up event.
                finalDown.consume()
                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    val change = event.changes.singleOrNull { it.id == down.id } ?: break
                    if (blocked || change.isConsumed || event.changes.any { it.id != down.id && it.pressed } ||
                        (change.position - down.position).getDistance() > viewConfiguration.touchSlop ||
                        change.uptimeMillis - down.uptimeMillis >= viewConfiguration.longPressTimeoutMillis) break
                    if (!change.pressed) {
                        if ((target.first to target.second) in currentEdges) {
                            change.consume()
                            currentContext.emit("edit", "uuid" to target.first, "edge" to target.second)
                        }
                        break
                    }
                    if (awaitPointerEvent(PointerEventPass.Final).changes.any { it.isConsumed }) break
                }
            }
        }) { context.Children() }
    }
}
